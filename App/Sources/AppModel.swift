import Combine
import Foundation
import MatrixRustSDK
import OSLog

/// The app's top-level state: signed out, or signed in with one `ChatSession`.
@MainActor
final class AppModel: ObservableObject {
    enum State {
        case starting
        case signedOut
        case signingIn
        case signedIn(ChatSession)
    }

    @Published private(set) var state: State = .starting {
        didSet {
            // The Blog files need the account's Matrix token (Thorsten, 2026-11-30: signed out,
            // no blog). Read at each call, so a refreshed token counts.
            if case .signedIn = state { router.signedIn = true } else { router.signedIn = false }
            if case .signedIn(let session) = state {
                DiscussionStore.shared.token = { [weak session] in try? session?.client.session().accessToken }
                DiscussionStore.shared.refresh = session.tokenRefresh
                // Playback progress goes to the account's progress service (ADR-0001 §7). Another
                // account's episode stops first and saves its place there (ios#594).
                if PlaybackProgress.shared.owner != session.userID {
                    EpisodePlayers.shared.stopAll()
                    PlaybackProgress.shared.use(session.userID)
                }
                ProgressSync.shared.account = { [weak session] in session?.progressAccount() }
                Task { await ProgressSync.shared.sync() }
                // The episode list from the start (the kept page at once, then the route), so
                // an article's video or podcast plays in the app's player (BlogMedia). Asked again
                // after a failure (ios#607): "#one ist gerade nicht erreichbar." stayed until the
                // app came back to the front. A refusal is an answer.
                session.keepAsking { [weak session] in
                    guard let episodes = session?.episodes else { return true }
                    await episodes.load()
                    return episodes.error == nil || episodes.refused
                }
            } else {
                DiscussionStore.shared.token = { nil }
                // Only the comments: to the chat nobody blocked would be a list it knows, which goes before the
                // sync's own. It forgets the last account's by itself (ChatKitBlocked).
                DiscussionStore.shared.setBlocked([])
                // Signed out, progress stays on the device.
                ProgressSync.shared.account = { nil }
            }
            openPendingLink()
        }
    }
    /// Navigation lives here, not in the session: the Blog tab exists signed out too.
    let router = Router()
    /// The Blog tab's one web view, for the app's whole life. The root view builds a new tab
    /// bar when the sign-in state changes; a web model owned by the tab came new with it and
    /// loaded the blog again, several at once during a restore, which raced at beta's staff
    /// gate (Philip's 500, build 220, 2026-11-20).
    /// Made when the Blog tab first asks for it, or by `blogPreload`: whoever reads it makes it.
    private(set) lazy var blogWeb = makeBlogWeb()
    private let makeBlogWeb: @MainActor () -> BlogWebModel
    private lazy var blogPreload = BlogPreload { [weak self] in _ = self?.blogWeb }

    /// The tabs are on screen (MainView), signed in or out.
    func tabsAppeared() {
        // Asks for the page only when the Blog tab is tapped again: read here, it was made at every start.
        router.blogHome = { [weak self] in self?.blogWeb.goHome() }
        StartTrace.onFirstMessages = { [weak self] in self?.blogPreload.messagesShown() }
        blogPreload.begin()
    }

    /// The search over blog and #one, one for the app's life: opened again after a hit, it
    /// shows what it showed (SiteSearchView).
    lazy var siteSearch = SiteSearchModel()
    @Published var errorMessage: String?
    /// True when the server offers only username and password (a test server).
    /// Our own server signs in through the blog only.
    @Published private(set) var offersPasswordLogin = false
    /// Set after an explicit sign-out so the next login uses an ephemeral browser session
    /// instead of silently reusing Safari's previous WordPress/MAS session on shared devices.
    private(set) var requireFreshLogin = false

    let homeserverURL: String
    /// A chat link that arrived while the app was still starting; opened once it knows whether
    /// someone is signed in.
    private var pendingLinkURL: URL?
    private let store: SessionStore
    private let contacts: RememberedContacts
    private var pendingClient: (client: Client, storeID: String)?
    /// Keeps the SDK's auth-error callback registered while signed in.
    private var authErrorHandle: TaskHandle?
    /// The delegate itself: the SDK may hold it weakly.
    private var authErrorDelegate: AuthErrorDelegate?
    private let log = Logger(subsystem: Brand.bundleID, category: "auth")

    init(homeserverURL: String = MatrixClientFactory.homeserverURL(), store: SessionStore = SessionStore(),
         contacts: RememberedContacts = RememberedContacts(),
         makeBlogWeb: @escaping @MainActor () -> BlogWebModel = { BlogWebModel(start: BlogTab.startURL) }) {
        self.homeserverURL = homeserverURL
        self.store = store
        self.contacts = contacts
        self.makeBlogWeb = makeBlogWeb
    }

    // MARK: - Links

    /// A chat link (ours on chat.iphoneblog.de, or matrix.to) from outside the app or tapped in
    /// it: signed in, the room, thread or message in the app; signed out, the web chat, which
    /// shows what it may. False for any other address, which the caller opens as before.
    @discardableResult
    func open(_ url: URL) -> Bool {
        #if DEBUG
        // A UI test that shares a running app moves it to its start place (Router.applyStart).
        if let start = TestStart.environment(url) {
            router.applyStart(start)
            return true
        }
        #endif
        // A way to buy #one (App Review 3.1.3(f)): handled, so nothing opens, not even Safari.
        if BlogLinks.isPurchase(url, blogHost: nil) { return true }
        // A person's link: their profile, signed in; signed out the browser as before, since a
        // profile needs a session.
        if let user = ChatLink.userID(url) {
            switch state {
            case .signedIn(let session):
                LinkOpener.close()
                session.openUser(userID: user)
                return true
            case .starting, .signingIn:
                // Opened once the session is back, like a chat link.
                pendingLinkURL = url
                return true
            default:
                return false
            }
        }
        guard let link = ChatLink.parse(url) else { return false }
        switch state {
        case .starting, .signingIn:
            // Opened once signed in: a link that arrives at launch, or while a sign-in is under
            // way, waits for the session instead of going to the web chat.
            pendingLinkURL = url
        case .signedIn(let session):
            Task { await session.open(link) }
        case .signedOut:
            router.presentedURL = url
        }
        return true
    }

    private func openPendingLink() {
        guard let url = pendingLinkURL else { return }
        switch state {
        case .starting, .signingIn: return
        default: break
        }
        pendingLinkURL = nil
        open(url)
    }

    // MARK: - Start

    /// Once per app process. SwiftUI runs the root view's task again when iOS rebuilds the scene
    /// while the process lives on; a second restore built a second client beside the running
    /// one, and the two refreshed the same token 45 ms apart, which MAS treats as reuse and
    /// answers by revoking the session (server logs, 2026-11-17).
    private var restoreStarted = false

    func restore() async {
        StartTrace.begin()
        defer { StartTrace.mark("restore done") }
        guard !restoreStarted else { return }
        restoreStarted = true
        #if DEBUG
        // UI tests open a chat link as iOS would hand one over (IPHONEBLOG_OPEN_URL).
        if let link = TestSwitches.value("IPHONEBLOG_OPEN_URL"), let url = URL(string: link) {
            open(url)
        }
        // UI tests of the signed-out app start without the session a member test left behind.
        if TestSwitches.isOn("IPHONEBLOG_SIGNED_OUT") {
            // Its warm start too, as a sign-out in the app forgets it: else the next test's
            // "first" sign-in starts with #one known (ios#578's slow sign-in test, red once).
            if let stored = store.load() { WarmStart.forget(for: stored.userID) }
            store.delete()
            state = .signedOut
            return
        }
        // A test that signs in as someone else does not inherit the last test's session.
        if let user = TestSwitches.value("IPHONEBLOG_DEV_USER"), let stored = store.load(),
           !stored.userID.hasPrefix("@\(user):") {
            store.delete()
        }
        #endif
        guard let stored = store.load() else {
            #if DEBUG
            // Screenshots and UI tests against a test server sign in by themselves.
            let env = TestSwitches.environment
            if let user = env["IPHONEBLOG_DEV_USER"], let password = env["IPHONEBLOG_DEV_PASSWORD"] {
                await signIn(username: user, password: password, atLaunch: true)
                return
            }
            #endif
            state = .signedOut
            await probeServer()
            return
        }
        await restore(stored)
    }

    /// Without a network the app waits for it and says so (ios#573): the session is still on the
    /// phone, and only the server can end it (AuthGuard, `sessionLost`). A start that fails for
    /// another reason tries twice more, then offers the sign-in; the session and the store stay.
    @Published private(set) var waitingForConnection = false
    private var restoreRetry: AnyCancellable?
    private var retryPending = false
    /// Failures in a row that were not about the network.
    private var otherRestoreFailures = 0

    private func restore(_ stored: StoredSession) async {
        do {
            let client = try await MatrixClientFactory.makeClient(homeserverURL: stored.homeserverURL,
                                                                  storeID: stored.storeID,
                                                                  sessionDelegate: KeychainSessionDelegate(store: store, storeID: stored.storeID),
                                                                  restoring: stored.slidingSyncVersion)
            try await client.restoreSession(session: stored.sdkSession)
            try await begin(client, atLaunch: true)
            stopRetrying()
        } catch {
            log.error("restore failed: \(String(describing: error), privacy: .public)")
            switch Self.restoreFailure(error, offline: ConnectionStatus.shared.state == .offline) {
            case .refused:
                signedOutAfterRestore(nil)
            case .network:
                otherRestoreFailures = 0
                retry(stored, sayingOffline: true)
            case .other:
                otherRestoreFailures += 1
                if otherRestoreFailures < 3 {
                    retry(stored, sayingOffline: false)
                } else {
                    signedOutAfterRestore(String(localized: "Deine Anmeldung ließ sich auf diesem Gerät nicht öffnen. Bitte melde dich wieder an."))
                }
            }
        }
    }

    private func stopRetrying() {
        waitingForConnection = false
        retryPending = false
        restoreRetry = nil
        otherRestoreFailures = 0
    }

    /// The sign-in screen, as before the fix: nothing is deleted until the member signs in anew.
    private func signedOutAfterRestore(_ message: String?) {
        stopRetrying()
        if let message { errorMessage = message }
        state = .signedOut
        Task { await probeServer() }
    }

    /// Tries again when the network comes back, and every 15 s meanwhile. `sayingOffline`: the
    /// start screen says that the connection is missing.
    private func retry(_ stored: StoredSession, sayingOffline: Bool) {
        waitingForConnection = sayingOffline
        retryPending = true
        guard restoreRetry == nil else { return }
        let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect().map { _ in () }
        let back = ConnectionStatus.shared.$cameBack.dropFirst().map { _ in () }
        restoreRetry = back.merge(with: tick)
            .sink { [weak self] _ in
                guard let self, case .starting = self.state, self.retryPending else { return }
                self.retryPending = false
                Task { await self.restore(stored) }
            }
    }

    enum RestoreFailure: Equatable { case refused, network, other }

    /// What a failed restore means. Only the sign-in service's "invalid_grant" ends the session
    /// here; a token error alone proves nothing (AuthGuard decides once the session runs), and a
    /// 403 is about one request.
    nonisolated static func restoreFailure(_ error: Error, offline: Bool) -> RestoreFailure {
        let text = String(describing: error)
        if text.contains("invalid_grant") { return .refused }
        if offline { return .network }
        if let url = error as? URLError {
            let network: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost,
                                               .cannotFindHost, .timedOut, .dnsLookupFailed, .dataNotAllowed,
                                               .internationalRoamingOff, .secureConnectionFailed]
            return network.contains(url.code) ? .network : .other
        }
        if ["M_UNKNOWN_TOKEN", "M_FORBIDDEN"].contains(where: text.contains) { return .other }
        let network = ["Connection refused", "ConnectError", "connect error", "error trying to connect", "timed out",
                       "Timeout", "dns error", "Network is unreachable", "network is unreachable",
                       "Connection reset", "connection closed", "reqwest::Error"]
        return network.contains(where: text.contains) ? .network : .other
    }

    /// Asks the server which sign-in it offers. Only a test server offers passwords.
    private func probeServer() async {
        do {
            let client = try await freshClient()
            let details = await client.client.homeserverLoginDetails()
            offersPasswordLogin = details.supportsPasswordLogin() && !details.supportsOauthLogin()
        } catch {
            log.error("server probe failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Sign in

    /// Step 1 of the blog sign-in: the address to open in the system's web sheet.
    func oauthLoginURL() async throws -> URL {
        let (client, _) = try await freshClient()
        let data = try await client.urlForOauth(oauthConfiguration: Self.oauthConfiguration,
                                                prompt: nil, loginHint: nil, deviceId: nil, additionalScopes: nil)
        guard let url = URL(string: data.loginUrl()) else { throw AuthError.badURL }
        return url
    }

    /// Step 2: the sign-in service sent the browser back to our scheme.
    func completeOAuth(callbackURL: URL) async {
        guard let (client, storeID) = pendingClient else { return }
        state = .signingIn
        do {
            try await client.loginWithOauthCallback(callbackUrl: callbackURL.absoluteString)
            try persist(client, storeID: storeID)
            try await begin(client)
        } catch {
            fail(error)
        }
    }

    func cancelOAuth() {
        state = .signedOut
    }

    /// Username and password, for test servers only. `atLaunch`: a debug run signing in by itself
    /// as it starts, which opens as a restored session would.
    func signIn(username: String, password: String, atLaunch: Bool = false) async {
        state = .signingIn
        do {
            let (client, storeID) = try await freshClient()
            try await client.login(username: username, password: password,
                                   initialDeviceName: "\(Brand.appName) iOS", deviceId: nil)
            try persist(client, storeID: storeID)
            try await begin(client, atLaunch: atLaunch)
        } catch {
            fail(error)
        }
    }

    func signOut() async {
        guard case .signedIn(let session) = state else { return }
        requireFreshLogin = true
        authErrorHandle = nil
        // Each step's time in the log: CI's share test waited 2 to 6 minutes in here now and then
        // (ShareSenderTests, 2026-12-01), a local run 0.1 s.
        let started = Date()
        func step(_ name: String) {
            log.notice("sign-out: \(name, privacy: .public) after \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
        }
        await PushCenter.shared.detach()
        step("pusher removed")
        await session.stop()
        step("sync stopped")
        try? await session.client.logout()
        step("logged out")
        if let stored = store.load() { MatrixClientFactory.deleteStore(storeID: stored.storeID) }
        forgetAccount(userID: session.userID)
    }

    /// Talks to the server, which can take its time; a test gives a slow one (SessionLostTests).
    var detachPush: @MainActor () async -> Void = { await PushCenter.shared.detach() }

    /// The server no longer knows this session (revoked in the sign-in service, or the server
    /// was reset), as AuthGuard established: MAS refused the refresh token, or the token kept
    /// being refused while MAS answered. Signs out on this device, without calling the server,
    /// and says why.
    func sessionLost(_ lost: ChatSession) async {
        guard case .signedIn(let session) = state, session === lost else { return }
        log.error("session lost: the server refused the token")
        // Before the router is cleared: a lookup that answers meanwhile must not reach it (ios#578).
        session.markEnding()
        authErrorHandle = nil
        // The screen changes first: stopping sync and removing the pusher talk to a server that
        // no longer accepts the token and may take their time doing so.
        let stored = store.load()
        forgetAccount(userID: session.userID)
        router.notice = String(localized: "Du wurdest abgemeldet. Bitte melde dich wieder an.")
        await detachPush()
        await session.stop()
        if let stored { MatrixClientFactory.deleteStore(storeID: stored.storeID) }
    }

    // MARK: - Helpers

    /// What both sign-outs clear on this device, in this order (ios#403): the keychain's session
    /// and the contact details of the last share, the warm start, the share sheet's rooms and the
    /// app icon's, a half-finished sign-in, every chat screen,
    /// navigation, avatars, and then the state. The Matrix store and the server's side are the
    /// caller's: `signOut` does them first, `sessionLost` after.
    func forgetAccount(userID: String) {
        store.delete()
        contacts.forget(userID: userID)
        WarmStart.forget(for: userID)
        StepsKept.forget(userID: userID)
        DirectMessages.forget(userID: userID)
        SharedStorage.sharedRooms = []
        RoomShortcuts.clear()
        pendingClient = nil
        for screens in ChatScreens.all { screens.reset() }
        router.reset()
        AvatarStore.shared.reset()
        DeletedAccountsStore.shared.reset()
        state = .signedOut
        // Which sign-in the server offers, for the next one: asked only at launch before, so a
        // test server's password form never showed after a sign-out (ios#578's second account).
        Task { await probeServer() }
    }

    static var oauthConfiguration: OAuthConfiguration {
        OAuthConfiguration(clientName: Brand.appName,
                           redirectUri: Brand.oauthRedirectURI,
                           clientUri: Brand.oauthClientURI,
                           logoUri: Brand.oauthLogoURI,
                           tosUri: Brand.oauthTermsURI,
                           policyUri: Brand.oauthPolicyURI,
                           staticRegistrations: staticRegistrations(clientID: Brand.oauthClientID))
    }

    /// The static MAS client, keyed by homeserver and issuer as the SDK looks them up. WordPress's
    /// web-login accepts only tokens of this client. Empty client id: dynamic registration.
    static func staticRegistrations(clientID: String) -> [String: String] {
        guard !clientID.isEmpty else { return [:] }
        var keys = [Brand.homeserverURL, Brand.oauthIssuerURL]
        keys += keys.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 + "/" }
        return Dictionary(keys.map { ($0, clientID) }, uniquingKeysWith: { first, _ in first })
    }

    /// A client without a session, kept until sign-in finishes.
    private func freshClient() async throws -> (client: Client, storeID: String) {
        if let pendingClient { return pendingClient }
        // One build at a time (ios#578): the probe after a sign-out and a sign-in tapped meanwhile
        // share it, so the login and its callback use the same client.
        let made = try await clientBuild.value { [homeserverURL, store] in
            let storeID = UUID().uuidString
            let client = try await MatrixClientFactory.makeClient(homeserverURL: homeserverURL,
                                                                  storeID: storeID,
                                                                  sessionDelegate: KeychainSessionDelegate(store: store, storeID: storeID))
            return PendingClient(client: client, storeID: storeID)
        }
        // Another client was taken meanwhile: that one stays, this one's store goes.
        if let pendingClient {
            if pendingClient.storeID != made.storeID { MatrixClientFactory.deleteStore(storeID: made.storeID) }
            return pendingClient
        }
        pendingClient = (made.client, made.storeID)
        return (made.client, made.storeID)
    }

    /// A client built for a sign-in, before it has a session.
    private struct PendingClient: @unchecked Sendable {
        let client: Client
        let storeID: String
    }

    private let clientBuild = SharedBuild<PendingClient>()

    private func persist(_ client: Client, storeID: String) throws {
        do {
            try store.save(StoredSession(client.session(), storeID: storeID))
        } catch {
            // Without a keychain (an unsigned test build) the app still works until it quits.
            log.error("could not keep the session: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// `atLaunch`: the session the app starts with (a restore), not a sign-in while it runs.
    private func begin(_ client: Client, atLaunch: Bool = false) async throws {
        let session = try ChatSession(client: client, router: router)
        // Only this session's own end counts: a session signed out before keeps its AuthGuard
        // and its thread-name loads for a moment, and their verdict on the revoked token must not
        // end the session signed in since (2026-12-06: signed in, #one flashed, signed out).
        session.onAuthLost = { [weak self, weak session] in
            Task { if let session { await self?.sessionLost(session) } }
        }
        // The SDK reports the same "unknown token" when its refresh merely hit a restarting MAS;
        // AuthGuard checks before anything ends (Alex's logouts on deploy days).
        let delegate = AuthErrorDelegate { [weak session] isSoftLogout in
            // A soft logout never wipes anything: AuthGuard keeps checking until the refresh works.
            Task { @MainActor in session?.authGuard.suspect(from: "sdk", errcode: isSoftLogout ? "M_UNKNOWN_TOKEN_soft" : "M_UNKNOWN_TOKEN") }
        }
        authErrorDelegate = delegate
        authErrorHandle = try? client.setDelegate(delegate: delegate)
        pendingClient = nil
        // Sync first: the screens and the conversation views read its room list service.
        do {
            try await session.start()
        } catch {
            // A start that failed half-way leaves no second client syncing beside the next try
            // (two refreshes of one token: MAS revoked the session, 2026-11-17).
            authErrorHandle = nil
            authErrorDelegate = nil
            await session.stop()
            throw error
        }
        requireFreshLogin = false
        // A launch signed in opens on its own tab (#one, the iPad's Mediathek, or the last tab;
        // ios#541) before the session shows, so a link that waited for it still wins. A sign-in
        // later stays where the reader signed in.
        if atLaunch { router.openSignedInLaunch() }
        state = .signedIn(session)
        router.showSignIn = false
        if !TestSwitches.isRunningTests {
            await PushCenter.shared.attach(session)
        }
    }

    private func fail(_ error: Error) {
        log.error("sign-in failed: \(error.localizedDescription, privacy: .public)")
        errorMessage = String(localized: "Anmeldung fehlgeschlagen. Bitte versuch es noch einmal.")
        state = .signedOut
    }
}

enum AuthError: Error {
    case badURL
}

/// The SDK's "unknown token" callback (sync and its own calls). It also fires when the refresh
/// itself failed for a reason that says nothing about the session, so it only starts a check.
private final class AuthErrorDelegate: ClientDelegate, @unchecked Sendable {
    let onError: (Bool) -> Void
    init(_ onError: @escaping (Bool) -> Void) { self.onError = onError }
    func didReceiveAuthError(isSoftLogout: Bool) { onError(isSoftLogout) }
    func onBackgroundTaskErrorReport(taskName: String, error: BackgroundTaskFailureReason) {}
}
