import Combine
import Foundation
import IBChatKit
import MatrixRustSDK
import os
import OSLog
import UIKit

/// A signed-in account: the client, its sync loop, the room list and push.
/// It is the `ChatHost` the conversation views in Vendor/ talk to.
@MainActor
final class ChatSession: ObservableObject, ChatHost {
    let client: Client
    let userID: String
    let rooms = RoomListModel()
    /// The #one episode list, one per account, from sign-in on (Thorsten, 2026-12-06): the Blog
    /// tab knows an article's episode even before #one was opened (BlogMedia).
    lazy var episodes = EpisodesModel(source: EpisodesModel.source(token: { [weak self] in
        await MainActor.run { try? self?.client.session().accessToken }
    }, refresh: self.tokenRefresh))
    let mentions = MentionsModel()
    /// Who this account blocked: one list for the whole app (ios#609).
    let blocked = BlockedPeople()
    /// "Für dich": mentions, threads you are in, rooms with news.
    let forYou = ForYouModel()
    /// Thread names (de.iphoneblog.thread.name), for the thread screen, Threads and "Für dich".
    let threadNames = ThreadNames()
    /// Threads marked "ungelesen", here or on the web (ThreadMarks).
    let threadMarks = ThreadMarks()
    /// Blog articles read here or on the web: the dots on the Blog list (ArticleReads, ios#414).
    let articleReads = ArticleReads()
    /// Rooms marked "ungelesen" (RoomMarks).
    private(set) lazy var roomMarks = RoomMarks { [weak self] roomID, marked in
        guard let room = try self?.client.getRoom(roomId: roomID) else { throw URLError(.resourceUnavailable) }
        try await room.setUnreadFlag(newValue: marked)
    }
    let notificationPrefs = NotificationPrefs()
    /// Requests and conversations of two (hub#234).
    let directMessages = DirectMessages()
    let activePeople = ActivePeople()
    let memberSearch = ServerOffer()
    /// Asked once a day: a list that is gone says so itself (PersonPosts).
    let personPosts = ServerOffer(answerLasts: 86_400)
    /// Stumm, Normal, Folgen (StepsModel, contract version 2).
    private let steps = StepsModel()
    let router: Router
    /// The Blog room and whether this person may use #one-Chat; set once sync runs.
    @Published private(set) var blogRoomID: String?
    @Published private(set) var isOneMember = false

    @Published private(set) var syncState: SyncServiceState = .idle
    @Published private(set) var displayName: String? {
        // The conversation views name the first own comment with it before the room has a
        // profile for it (ios#456).
        didSet { for screens in ChatScreens.all { screens.setOwnProfile(userID: userID, displayName: displayName) } }
    }
    /// The profile picture, small, for Ich; nil without one. Set only by ChatSession+Avatar.
    @Published var avatar: UIImage?

    /// #one-Chat's first room ("Allgemein"); the push-rule mode is read from it.
    @Published private(set) var oneChannelID: String?
    /// The #one rooms in their order, from the server's list (GET /_iphoneblog/v1/rooms,
    /// 2026-11-14_interfaces.md "The #one rooms"), else from the space #one's children.
    /// A non-member gets them locked: listed, not opened.
    @Published private(set) var oneRooms: [OneRoom] = []
    struct OneRoom: Identifiable, Equatable, Codable {
        let id: String
        var name: String
        var topic: String?
        var locked: Bool
    }
    /// The space's children in the order the space lists them (the fallback's order).
    private var spaceOrder: [String] = []
    private var oneRoomID: String?
    /// The server answered that #one's alias does not exist: no #one for this account.
    private var oneAliasMissing = false
    private var membershipWatch: AnyCancellable?
    private var membershipBack: AnyCancellable?
    private var membershipTimer: Task<Void, Never>?
    var badgeWatch: AnyCancellable?
    var stepsWatch: AnyCancellable?
    var directMessagesWatch: AnyCancellable?
    var sharedRoomsWatch: AnyCancellable?
    private var oneRoomNames: AnyCancellable?
    /// Called once AuthGuard is sure the session is over (AppModel signs out).
    var onAuthLost: (() -> Void)?
    /// Checks every token error before anyone signs out (AuthGuard).
    private(set) lazy var authGuard = AuthGuard(probes: authProbes,
                                                report: { MetricsReporter.shared.breadcrumb($0) }) { [weak self] reason in
        guard let self, !self.stopped else { return }
        self.log.error("session over: \(reason, privacy: .public)")
        self.onAuthLost?()
    }
    private var membershipRetry: Task<Void, Never>?

    /// The app's own calls' backoff (ChatSession+REST).
    var apiPause = RequestPause()

    /// New messages the SDK does not count: behind a reaction, an edit or a thread reply (hub#148).
    private(set) lazy var hiddenNews = HiddenNewsFinder(rooms: rooms, me: userID, send: { [weak self] body in
        guard let self else { throw CancellationError() }
        return try await api("POST", HiddenNews.path, body: body)
    }, recount: { [weak self] in self?.countsAsk.arrived() })

    /// New and read: the marks' data and the one sender of receipts (ChatSession+News, ios#551).
    private(set) lazy var news = SessionNews(session: self)
    /// A room that a push or a link leads to and nobody knows here.
    private(set) lazy var finder = makeRoomFinder()

    /// Sending goes on after a network failure (ios#606).
    private lazy var sending = SendQueueKeeper(client: client)
    private var syncService: SyncService?
    private var stateHandle: TaskHandle?
    private var pushToken: Data?
    private let log = Logger(subsystem: Brand.bundleID, category: "session")

    init(client: Client, router: Router) throws {
        self.client = client
        self.router = router
        userID = try client.userId()
        rooms.marks = roomMarks
        AvatarStore.shared.client = client
        foregroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.iconMayHaveChanged() }
        }
        refreshWatch = NotificationCenter.default.addObserver(forName: KeychainSessionDelegate.didSave, object: nil,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.authGuard.noteRefresh() }
        }
    }

    private var refreshWatch: NSObjectProtocol?
    /// Removes delivered pushes this account has read (ios#417).
    private let readPushes = ReadPushSweeper()

    var roomListService: RoomListService {
        // Only read after start(); the views exist only once sync runs.
        syncService!.roomListService() // swiftlint:disable:this force_unwrapping
    }

    /// Starts sliding sync and the room list. Safe to call again after `stop()`.
    func start() async throws {
        StartTrace.mark("session start")
        // The kept list before anything counts (direct messages, Für dich), then every change
        // from the sync (ios#609).
        await blocked.follow(client)
        if syncService == nil {
            // Asks for nothing yet: "Gespeichert" is read when a list or a player shows it.
            SavedVideos.shared.attach(to: self)
            // The send queue reports how far an upload is; the message row shows it as a bar.
            client.enableSendQueueUploadProgress(enable: true)
            // Offline mode: on a network error or a server that is down, the SDK waits and
            // reconnects by itself, with backoff, instead of stopping for good: the app showed
            // nothing new until a tester killed it.
            let service = try await client.syncService().withOfflineMode().finish()
            syncService = service
            stateHandle = service.state(listener: SyncStateObserver { [weak self] state in
                Task { @MainActor in self?.syncStateChanged(state) }
            })
            try await rooms.attach(to: service.roomListService())
            StartTrace.mark("sync service built")
            connectionWatch = ConnectionStatus.shared.$cameBack.dropFirst()
                .sink { [weak self] _ in
                    Task { @MainActor in
                        // The network is back: the app's own calls go out at once again (ios#572).
                        self?.apiPause.networkBack()
                        self?.restartSyncNow()
                        self?.resumeSending()
                    }
                }
        }
        await syncService?.start()
        StartTrace.mark("sync started")
        // What the last run could not send goes out now, not only once its room is opened.
        Task { [weak self] in
            guard let self else { return }
            await sending.attach(to: client)
            resumeSending()
        }
        // **A warm launch** shows what the phone knows at once: the rooms, membership and the
        // #one list from the last run (WarmStart), the timelines from the SDK's event cache.
        // The server's answers replace them in the background; no spinner waits for a round
        // trip (2026-11-20, docs/performance.md).
        // **A first launch**, or a new account, looks the rooms up in the background too: waited
        // for here, a slow server kept the signed-out screen up after the sign-in had worked, 59 s
        // with the lookups held 30 s (ios#578). #one says that it loads meanwhile (ios#572).
        let warm = startedOnce ? nil : WarmStart.load(for: userID)
        startedOnce = true
        if let warm {
            apply(warm)
            StartTrace.mark("warm start applied")
        }
        // Which rooms are conversations, before anything counts, reads or draws them.
        attachDirectMessages()
        router.looksFor = { [weak self] in self?.finder.takes($0, from: $1, open: $2) == true }
        // The one receipt lookup for mentions and threads (ios#412), before anything asks it.
        attachReadState()
        // The conversation views (ChatScreens: Element's).
        for screens in ChatScreens.all { try await screens.start(host: self) }
        StartTrace.mark("chat screens ready")
        attachModels()
        let lookup = Task { [weak self] in
            guard let self else { return }
            await resolveRooms()
        }
        roomLookup = lookup
        // With a warm start that knows the rooms nothing waits.
        if isBlogUnknown || !router.membershipKnown { roomsWaitEnds = Date().addingTimeInterval(Self.roomsWait) }
        // A server that fails these lookups keeps them open for good (the SDK asks again and again).
        // The rooms of a warm start are enough for the marks (ios#578).
        Task { [weak self] in
            guard await Self.value(of: lookup, within: .seconds(Self.roomsWait)) == nil else { return }
            self?.startMarks()
        }
        Task { [weak self] in
            await lookup.value
            // Signed out meanwhile: nothing attaches to, or is saved for, the session that ended.
            guard let self, !stopped else { return }
            StartTrace.mark("rooms resolved")
            await loadOneRooms()
            placeAgain()
            saveWarmStart()
            StartTrace.fresh()
            // The marks' own request, once everything the first screen shows is there.
            startMarks()
        }
        // The bots, the name and the picture load beside the screens, not before them: each is a
        // round trip (2026-11-20, docs/performance.md). Each is asked again until it is answered
        // (ios#607): one failed answer left them missing until the next start.
        keepAsking { [weak self] in await self?.loadBots() ?? true }
        keepAsking { [weak self] in await self?.loadDeletedAccounts() ?? true }
        keepAsking { [weak self] in await self?.loadDisplayName() ?? true }
        keepAsking { [weak self] in await self?.loadAvatar() ?? true }
        log.info("sync started")
    }

    /// The start's look at the Blog room and #one (resolveRooms), cancelled when the session ends.
    private var roomLookup: Task<Void, Never>?
    /// The Blog room's lookup has answered, or failed. A link opened before waits for it, or a
    /// link into the Blog room took it for a room the reader is not in (ios#578: a first sign-in
    /// no longer waits for the lookups).
    private var blogLookupDone = false

    private func waitForBlogLookup() async {
        guard blogRoomID == nil, !blogLookupDone else { return }
        router.notice = "Der Link öffnet sich, sobald der Server antwortet."
        // At most a minute and a half: a server that never answers opens the link as before.
        for _ in 0..<360 where !blogLookupDone && !stopped {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// How long Für dich's list waits for the rooms at most, and the marks for the start's lookup
    /// where a warm start knows the rooms.
    private static let roomsWait: TimeInterval = 30
    /// Nil where a warm start knew the rooms.
    private var roomsWaitEnds: Date?

    /// Returns once the start's lookup of the Blog room and #one is over, or `roomsWait` after the
    /// start: without them a reply under an article counts as a message in a chat room.
    func waitForRooms() async {
        guard let roomLookup, let left = roomsWaitEnds?.timeIntervalSinceNow, left > 0 else { return }
        _ = await Self.value(of: roomLookup, within: .seconds(left))
    }

    /// Before a first read is asked for again (ios#578): at least `pause`, and as long as the app is
    /// in the background or its own requests are paused after an error; who asks again has failed,
    /// so the others go first (`RequestPause.isPausedForRepeats`). Over at once when the
    /// session ends or the caller is cancelled; both ask nothing after it.
    func waitToAskAgain(_ pause: Duration) async {
        let until = ContinuousClock.now + pause
        while !stopped, !Task.isCancelled, ContinuousClock.now < until || !inForeground || apiPause.isPausedForRepeats() {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// The rooms came after Für dich had stopped waiting for them: its rows are placed again.
    private func placeAgain() {
        if let end = roomsWaitEnds, Date() >= end { mentions.reload() }
    }

    /// The server has not said yet which room is the Blog: an entry of Für dich may be a reply under
    /// an article, and opened as a chat room it would be the wrong place.
    var isBlogUnknown: Bool { blogRoomID == nil && !blogMissing }
    /// The server answered that there is no Blog room.
    @Published private var blogMissing = false
    private var badgeStarted = false, marksStarted = false

    /// Opens an entry of Für dich once the Blog room is known; at most a minute and a half, then it
    /// says so and opens nothing. The last tap counts, and none after the reader went elsewhere.
    func openOnceBlogIsKnown(_ open: @escaping @MainActor () -> Void) {
        entryWait?.cancel()
        guard isBlogUnknown else { return open() }
        router.notice = "Das öffnet sich, sobald der Server antwortet."
        let path = router.places.forYouPath
        entryWait = Task { [weak self] in
            for _ in 0..<360 {
                guard let self, !stopped, !Task.isCancelled, router.tab == .forYou, router.places.forYouPath == path else { return }
                if !isBlogUnknown { return open() }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let self, !stopped, !Task.isCancelled else { return }
            router.notice = "Der Server hat noch nicht geantwortet. Versuch es später noch einmal."
        }
    }
    private var entryWait: Task<Void, Never>?

    /// The red dots, Für dich's number and the app icon's. Only once the Blog room and #one are
    /// known: counted without them, a number would be too high and go down again. No dot is better
    /// than a wrong one (ios#578).
    private func startMarks() {
        startBadge()
        guard badgeStarted, !marksStarted, !stopped else { return }
        marksStarted = true
        news.start()
        directMessages.setInFront(inForeground)
        startActivePeople()
        activePeople.setInFront(inForeground)
        attachMemberSearch()
        memberSearch.setInFront(inForeground)
        attachPersonPosts()
        personPosts.setInFront(inForeground)
    }

    /// The numbers alone, which cost no request.
    private func startBadge() {
        guard !badgeStarted, !stopped, !isBlogUnknown, router.membershipKnown else { return }
        badgeStarted = true
        watchBadge()
    }

    /// Finds the Blog room, joining it if needed. A lookup without an answer is made again with the
    /// next look at the membership.
    private func lookForBlog() async {
        let answer = await resolution(Self.alias("IPHONEBLOG_BLOG_ALIAS", Brand.blogRoomAlias))
        // Signed out while the lookups hung (ios#578): the router is the next session's now.
        guard !stopped else { return }
        switch answer {
        case .room(let id):
            blogMissing = false
            blogRoomID = id
            router.blogRoomID = id
            rooms.hidden = [id]
            // Everyone signed in reads the Blog room; it is public, so join it once.
            if (try? client.getRoom(roomId: id)) == nil {
                _ = try? await client.joinRoomById(roomId: id)
            }
            articleReads.attach(to: self, roomID: id)
        case .missing:
            blogMissing = true
            log.error("blog room alias does not resolve")
        case .failed:
            log.error("no answer about the blog room")
        }
    }

    /// Mentions, thread names and marks, Für dich, the notification settings and the steps. At once,
    /// also at a first sign-in: what needs the rooms takes them when they come (ios#578).
    private func attachModels() {
        mentions.attach(to: self)
        threadNames.attach(to: self)
        threadMarks.attach(to: self)
        forYou.attach(to: self)
        notificationPrefs.attach(to: self)
        steps.beforeLeavingStumm = { [weak self] in await self?.news.leaveStumm($0, root: $1) }
        steps.mutesConversation = { [weak self] in await self?.readConversation($0) }
        steps.attach(to: self, prefs: notificationPrefs)
        news.attach()
        // Pushes read elsewhere leave the lock screen (ios#417).
        readPushes.attach(roomsChanged: rooms.$rooms.map { _ in () }.eraseToAnyPublisher())
    }

    // MARK: Keeping sync alive

    private var restartTask: Task<Void, Never>?
    /// The network came back, or "Nochmal": a stopped sync starts at once, not after its backoff.
    private var connectionWatch: AnyCancellable?
    private var restartAttempt = 0
    private var inForeground = true

    /// Sync ended in an error: if the token was lost, the session ends (whoami → api(),
    /// onAuthLost); otherwise it starts again after 1, 2, 4 … 60 s with jitter, while the app is
    /// in front. A running sync resets the count.
    private func restartSyncNow() {
        guard inForeground, !stopped, syncState != .running else { return }
        restartTask?.cancel()
        restartTask = nil
        restartAttempt = 0
        Task { await syncService?.start() }
    }

    private func resumeSending() {
        guard inForeground, !stopped else { return }
        sending.resume()
    }

    private func syncStateChanged(_ state: SyncServiceState) {
        syncState = state
        sending.syncChanged(isRunning: state == .running)
        // The banner says so while the sync is stuck on the network (ConnectionStatus).
        switch state {
        case .error, .offline: ConnectionStatus.shared.syncStruggles(true)
        case .running: ConnectionStatus.shared.syncStruggles(false)
        default: break
        }
        switch state {
        case .running:
            restartAttempt = 0
            blocked.syncRuns(client)
            restartTask?.cancel()
        case .error, .terminated:
            // A stopped session's sync ends as .terminated: that is the end, not an outage.
            guard inForeground, !stopped, restartTask == nil || restartTask?.isCancelled == true else { return }
            let delay = min(60, pow(2, Double(restartAttempt))) * Double.random(in: 0.8...1.2)
            restartAttempt += 1
            log.info("sync stopped; restart in \(delay, format: .fixed(precision: 1)) s")
            restartTask = Task { [weak self] in
                if case .error = state { _ = try? await self?.api("GET", "/_matrix/client/v3/account/whoami") }
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.inForeground, !self.stopped else { return }
                self.restartTask = nil
                await self.syncService?.start()
            }
        default:
            break
        }
    }

    /// The app went to the background: stop syncing, as Element X does (iOS cuts the connection
    /// anyway, and a dead long-poll is what left the app without updates).
    func enterBackground() async {
        inForeground = false
        restartTask?.cancel()
        restartTask = nil
        sending.pause()
        news.setInFront(false)
        directMessages.setInFront(false)
        activePeople.setInFront(false)
        memberSearch.setInFront(false)
        personPosts.setInFront(false)
        await BackgroundStop.run(stop: { await syncService?.stop() }, isInFront: { inForeground && !stopped },
                                 restart: { await syncService?.start() })
    }

    /// The app is in front again: sync at once, and look at what changed meanwhile.
    func enterForeground() async {
        guard !stopped else { return }
        inForeground = true
        restartAttempt = 0
        resumeSending()
        await syncService?.start()
        mentions.reload()
        // The web may have marked a thread "ungelesen" meanwhile.
        threadMarks.reload()
        news.setInFront(true)
        directMessages.setInFront(true)
        activePeople.setInFront(true)
        memberSearch.setInFront(true)
        personPosts.setInFront(true)
        // Another device may have switched a thread's notifications (hub#197).
        Task { await notificationPrefs.readThreads() }
    }

    /// Finds the Blog room (joining it if needed, it is open to everyone) and the #one room,
    /// whose presence among the joined rooms makes someone a member. A lapsed membership drops
    /// the room and locks #one-Chat on the next sync.
    private func resolveRooms() async {
        // The three addresses at once: one after another they cost three round trips.
        async let blog: Void = lookForBlog()
        async let oneAlias = resolution(Self.alias("IPHONEBLOG_ONE_ALIAS", Brand.oneRoomAlias))
        async let channelAlias = resolution(Self.alias("IPHONEBLOG_CHANNEL_ALIAS", Brand.oneChannelAlias))
        await blog
        guard !stopped else { return }
        blogLookupDone = true
        let oneAnswer = await oneAlias, channelAnswer = await channelAlias
        guard !stopped else { return }
        // Only an answer changes them (ios#572): a lookup that failed keeps what the last one
        // (or the warm start) knew.
        takeOneRoom(oneAnswer)
        if case .room(let channel) = channelAnswer { oneChannelID = channel }
        StartTrace.mark("aliases")
        await refreshMembership()
        guard !stopped else { return }
        firstLookDone = true
        StartTrace.mark("membership")
        // The space may not have synced yet at this first look, and the room list may then go
        // quiet: look again a few times soon, rather than waiting for the 5-minute timer.
        membershipRetry = Task { [weak self] in
            for delay in [2, 5, 10, 20, 40] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, !self.isOneMember || self.isBlogUnknown else { return }
                await self.refreshMembership()
            }
        }
        // The network is back (or "Nochmal"): look again while the server has not answered
        // (ios#572), past the requests' backoff, which would refuse the look unsent.
        membershipBack = ConnectionStatus.shared.$cameBack.dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.apiPause.networkBack()
                guard !self.router.membershipKnown || self.isBlogUnknown else { return }
                Task { await self.refreshMembership() }
            }
        // The bot invites and removes; every change in the room list is a moment to look again,
        // and a slow timer catches an invite that arrives while nothing else moves.
        membershipWatch = rooms.$rooms
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.refreshMembership() } }
        // A #one room loaded before the sync named it gets its name once the sync has it (issue 363).
        oneRoomNames = rooms.$rooms
            .receive(on: RunLoop.main)
            .sink { [weak self] summaries in self?.nameOneRooms(from: summaries) }
        // Für dich's badge, the rooms' mention counts and the app icon (ChatSession+Badge).
        startBadge()
        membershipTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await self?.refreshMembership()
            }
        }
    }

    /// #one membership is the space #one (2026-11-14_interfaces.md, "Matrix Blog feed"): a member
    /// is joined or invited. Invites to the space and its children are accepted here, and
    /// #one-Chat lists exactly the space's children.
    /// "No" only when the server said so (ios#572): a request that failed or took too long says
    /// nothing, and the membership stays as it was (unknown right after a sign-in: #one shows that
    /// it loads). The retries and the room-list watch look again.
    func refreshMembership() async {
        let wasKnown = router.membershipKnown
        // The start's own lookup is over and had no answer: asked again (ios#578).
        if firstLookDone, isBlogUnknown {
            await lookForBlog()
            if !isBlogUnknown { mentions.reload() }
        }
        await lookAtMembership()
        // The first answer after an unknown start: the rooms, then the warm start, the share
        // sheet's rooms and the icon's (ios#572). Not in setMembership: apply(warm) calls it before
        // the rooms are there.
        if Self.savesAfterAnswer(wasKnown: wasKnown, nowKnown: router.membershipKnown, firstLookDone: firstLookDone) {
            await loadOneRooms()
            mentions.reload()
            saveWarmStart()
        }
        if firstLookDone { startMarks() }
    }

    /// `firstLookDone`: the start's own look is over. That one is followed by the start's own load
    /// and save (start()), and a second load there would cost the first launch a round trip.
    nonisolated static func savesAfterAnswer(wasKnown: Bool, nowKnown: Bool, firstLookDone: Bool) -> Bool {
        firstLookDone && !wasKnown && nowKnown
    }

    /// Set after the start's first look at the membership (resolveRooms).
    private var firstLookDone = false

    private func lookAtMembership() async {
        if oneRoomID == nil, !oneAliasMissing {
            takeOneRoom(await resolution(Self.alias("IPHONEBLOG_ONE_ALIAS", Brand.oneRoomAlias)))
        }
        // Right after a sign-in the space has often not synced yet: the server says whether we
        // are in it, so a member is not shown the guests' screens for the first minute (a chat
        // link opened at sign-in showed a Blog reply's discussion without the reply).
        let stored = oneRoomID.flatMap { try? client.getRoom(roomId: $0) }?.membership()
        var joined: Bool?
        if let one = oneRoomID, stored == nil { joined = await joinedOnServer(one) }
        switch Self.access(oneRoomID: oneRoomID, aliasMissing: oneAliasMissing, stored: stored, joinedOnServer: joined) {
        case .unknown:
            return
        case .no:
            setMembership(false, channels: [])
            return
        case .invited:
            if let one = oneRoomID { _ = try? await client.joinRoomById(roomId: one) }
        case .joined:
            break
        }
        guard let one = oneRoomID else { return }
        // A space with no rooms (the test chat's #one, issue 253) let the listing hang, and the
        // membership never landed: the hub stayed empty. Joined to the space is a member, so after
        // 15 s the listing counts as empty and the membership goes through.
        let listing = Task { [client] () -> [String] in
            var order: [String] = []
            if let list = try? await client.spaceService().spaceRoomList(spaceId: one) {
                try? await list.paginate()
                for child in await list.rooms() {
                    order.append(child.roomId)
                    if child.state == .invited || child.state == nil {
                        _ = try? await client.joinRoomById(roomId: child.roomId)
                    }
                }
            }
            return order
        }
        let listed = await Self.value(of: listing, within: .seconds(15))
        if listed?.isEmpty ?? true { log.notice("space #one lists no rooms; member all the same") }
        // A listing that was too slow says nothing about the rooms: the known ones stay. Emptied,
        // the next room-list load found no rooms, and the #one tab showed only a spinner (red-main-2).
        let order = Self.spaceOrder(listed: listed, known: spaceOrder)
        spaceOrder = order
        setMembership(true, channels: Set(order))
    }

    /// The task's result, or nil when it takes longer than `limit`; the task runs on regardless.
    /// A listing that never returns must not hold up what waits on it (issue 253).
    nonisolated static func value<T: Sendable>(of task: Task<T, Never>, within limit: Duration) async -> T? {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let finish: @Sendable (T?) -> Void = { value in
                let first = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: value) }
            }
            Task { finish(await task.value) }
            Task { try? await Task.sleep(for: limit); finish(nil) }
        }
    }

    /// Whether the server has this account joined to a room the store does not know yet; nil
    /// when it gave no usable answer (ios#572).
    private func joinedOnServer(_ roomID: String) async -> Bool? {
        guard let data = try? await api("GET", "/_matrix/client/v3/joined_rooms"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rooms = json["joined_rooms"] as? [String] else { return nil }
        return rooms.contains(roomID)
    }

    /// Whether the #one tab must ask for its rooms again: a list that came back empty (an access
    /// outage on the server, issue 253) is never right, since non-members get the rooms locked.
    static func oneRoomsNeedReload(_ rooms: [OneRoom]) -> Bool { rooms.isEmpty }

    /// The rooms after a load: an empty answer is never right (issue 253), so it keeps the rooms
    /// the tab already shows. Replaced by nothing, the open room turned into a spinner for good
    /// (red-main-2, the endpoint's retry 30 s after start-up).
    static func oneRooms(loaded: [OneRoom], shown: [OneRoom]) -> [OneRoom] {
        loaded.isEmpty ? shown : loaded
    }

    /// The space's order after a listing: nil (too slow, issue 253) keeps the known order.
    nonisolated static func spaceOrder(listed: [String]?, known: [String]) -> [String] { listed ?? known }

    /// Loads the #one rooms again when the list is empty: when the tab appears and when the app
    /// returns to the front. Access that comes back on the server changes neither the membership
    /// nor the connection, the two other triggers, so without this the hub stayed empty until a
    /// restart (issue 253).
    func reloadOneRoomsIfEmpty() async {
        guard Self.oneRoomsNeedReload(oneRooms) else { return }
        await loadOneRooms()
    }

    /// Fetches the #one room list (names, order, locked for non-members); without the server's
    /// endpoint (the test server), the space's children as the joined rooms name them.
    func loadOneRooms() async {
        // Start-up and the #one tab both ask. A load that is already running may have begun
        // before resolveRooms() refreshed the space's order (a warm start: the tab asks first,
        // with the stored order); joining it would keep a room added meanwhile out of the
        // chips. So the second asker waits for it and then loads once more; any further
        // askers join that second load.
        if let running = oneRoomsLoad {
            oneRoomsAgain = true
            await running.value
            if let next = oneRoomsLoad, next != running { return await next.value }
            guard oneRoomsAgain else { return }
        }
        oneRoomsAgain = false
        let load = Task { await fetchOneRooms() }
        oneRoomsLoad = load
        await load.value
        if oneRoomsLoad == load { oneRoomsLoad = nil }
    }

    private var oneRoomsLoad: Task<Void, Never>?
    /// Someone asked while a load was running: load again once it is done.
    private var oneRoomsAgain = false

    private func fetchOneRooms() async {
        StartTrace.mark("one rooms: load")
        defer { StartTrace.mark("one rooms: loaded \(oneRooms.count)") }
        struct Response: Decodable {
            struct Room: Decodable {
                let room_id: String // swiftlint:disable:this identifier_name
                // Rooms come from the space #one since 2026-11-20; one made in Element may have
                // no name (the server sends "") and no alias (the app never reads alias).
                let name: String?
                let topic: String?
                let locked: Bool?
            }
            let rooms: [Room]
        }
        var answer: Data?
        do {
            answer = try await api("GET", "/_iphoneblog/v1/rooms")
        } catch {
            // A server without the endpoint (the test server) has answered: the space is the list.
            if let status = MatrixREST.status(of: error), Self.answered(status: status) { oneRoomsAnswered = true }
        }
        // An answer that does not decode would be the same next time.
        if answer != nil { oneRoomsAnswered = true }
        if let data = answer, let response = try? JSONDecoder().decode(Response.self, from: data) {
            let list = response.rooms.map { room in
                let shown = Self.oneRoomName(id: room.room_id, candidates: [
                    room.name, (try? client.getRoom(roomId: room.room_id))?.displayName(),
                ], stored: stored(room.room_id))
                return OneRoom(id: room.room_id, name: shown, topic: room.topic.flatMap { $0.isEmpty ? nil : $0 },
                               locked: room.locked ?? !isOneMember)
            }
            let kept = Self.oneRooms(loaded: list, shown: oneRooms)
            if kept != oneRooms { oneRooms = kept }
            askForOneRoomsAgain()
            return
        }
        let ids = spaceOrder.isEmpty ? rooms.channelIDs.sorted() : spaceOrder
        let list = ids.map { id in
            OneRoom(id: id, name: Self.oneRoomName(id: id, candidates: [
                rooms.rooms.first { $0.id == id }?.name, (try? client.getRoom(roomId: id))?.displayName(),
            ], stored: stored(id)), topic: nil, locked: !isOneMember)
        }
        let kept = Self.oneRooms(loaded: list, shown: oneRooms)
        if kept != oneRooms { oneRooms = kept }
        askForOneRoomsAgain()
    }

    /// The endpoint failed (no network, a timeout, a server error), or a member has no rooms yet:
    /// asked again from half a minute on, for the rooms, their topics and their order (issue 363,
    /// ios#607: once was not enough). The sync names rooms meanwhile.
    private func askForOneRoomsAgain() {
        guard !oneRoomsAsking, !hasOneRoomsAnswer else { return }
        oneRoomsAsking = true
        keepAsking(first: .seconds(30), afterFailure: true) { [weak self] in
            guard let self else { return true }
            if !hasOneRoomsAnswer { await loadOneRooms() }
            guard hasOneRoomsAnswer else { return false }
            oneRoomsAsking = false
            return true
        }
    }

    var hasOneRoomsAnswer: Bool {
        Self.isOneRoomsAnswer(answered: oneRoomsAnswered, rooms: oneRooms, isMember: isOneMember)
    }

    /// Whether the #one rooms need no more asking. For a member an empty list is never right
    /// (issue 253): the space's listing was slow, the server without the endpoint had answered 404,
    /// and the #one tab kept its spinner until the reader left it (ios#607). Without #one an empty
    /// list is right, and nobody asks on.
    nonisolated static func isOneRoomsAnswer(answered: Bool, rooms: [OneRoom], isMember: Bool) -> Bool {
        answered && (!rooms.isEmpty || !isMember)
    }

    /// The rooms endpoint answered once in this session (issue 363).
    private var oneRoomsAnswered = false
    /// It is being asked again.
    private var oneRoomsAsking = false

    /// Shown for a #one room whose name nobody knows yet, until the sync names it (issue 363).
    static let unnamedOneRoom = "…"

    /// Whether a name can stand on a room pill: not empty, not the placeholder, and never a
    /// room ID, which some fallbacks (the SDK, the room list) give for a room not yet named.
    static func isReadableRoomName(_ name: String?, id: String) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return false }
        return name != id && !name.hasPrefix("!") && !name.hasPrefix("#!") && name != unnamedOneRoom
    }

    /// The name a #one room shows (issue 363): the first readable candidate, in order, else the
    /// name it had before (this launch or the last one), else the placeholder. Never its ID.
    static func oneRoomName(id: String, candidates: [String?], stored: String?) -> String {
        if let name = candidates.first(where: { isReadableRoomName($0, id: id) }) ?? nil { return name }
        if isReadableRoomName(stored, id: id), let stored { return stored }
        return unnamedOneRoom
    }

    /// The rooms with names the sync has given since (issue 363): a room still without a readable
    /// name takes the room list's once it is one. The rest stay as they are.
    static func named(_ list: [OneRoom], from summaries: [RoomSummary]) -> [OneRoom] {
        list.map { room in
            guard !isReadableRoomName(room.name, id: room.id),
                  let name = summaries.first(where: { $0.id == room.id })?.name,
                  isReadableRoomName(name, id: room.id) else { return room }
            var room = room
            room.name = name
            return room
        }
    }

    /// The name a room had in the list before this load, if any.
    private func stored(_ id: String) -> String? {
        oneRooms.first { $0.id == id }?.name
    }

    /// Puts the sync's names on rooms that have none yet, and keeps them for the next launch.
    private func nameOneRooms(from summaries: [RoomSummary]) {
        let list = Self.named(oneRooms, from: summaries)
        guard list != oneRooms else { return }
        oneRooms = list
        saveWarmStart()
    }

    private func setMembership(_ member: Bool, channels: Set<String>) {
        // A session that ended keeps no say over the router, which the next one uses.
        guard !stopped else { return }
        // The channel alias may not resolve (an older server); then the space's first child.
        if oneChannelID == nil || !(channels.isEmpty || channels.contains(oneChannelID!)) { // swiftlint:disable:this force_unwrapping
            if let first = channels.sorted().first { oneChannelID = first }
        }
        if member != isOneMember { isOneMember = member }
        if router.isMember != member { router.isMember = member }
        if !router.membershipKnown { router.membershipKnown = true }
        if rooms.channelIDs != channels { rooms.channelIDs = channels }
    }

    /// The last run's rooms and membership, for a warm launch (WarmStart).
    private var startedOnce = false

    private func apply(_ warm: WarmStart) {
        if let blog = warm.blogRoomID {
            blogRoomID = blog
            router.blogRoomID = blog
            rooms.hidden = [blog]
        }
        oneRoomID = warm.oneRoomID
        oneChannelID = warm.oneChannelID
        spaceOrder = warm.spaceOrder
        // A file from before ios#572 says "no" also when nothing was known: that is unknown.
        if let member = warm.membership { setMembership(member, channels: Set(warm.channels)) }
        // A list kept by an earlier build may hold a room ID as a name (issue 363).
        let kept = warm.oneRooms.map { room in
            var room = room
            room.name = Self.oneRoomName(id: room.id, candidates: [room.name], stored: nil)
            return room
        }
        if kept != oneRooms { oneRooms = kept }
    }

    /// Kept after every fresh look at the server, so the next launch starts from it.
    private func saveWarmStart() {
        // An ended session saves nothing: the next account's warm start, share sheet and icon
        // menu are not its (ios#578).
        guard !stopped else { return }
        // Nothing while the server has not answered about #one (ios#572): saved, the unknown
        // became a "no" at the next launch, and the share sheet lost its rooms.
        guard Self.savesWarmStart(membershipKnown: router.membershipKnown) else { return }
        WarmStart(blogRoomID: blogRoomID, oneRoomID: oneRoomID, oneChannelID: oneChannelID, isMember: isOneMember,
                  channels: rooms.channelIDs.sorted(), spaceOrder: spaceOrder, oneRooms: oneRooms,
                  membershipKnown: true).save(for: userID)
        // The share extension's room picker: the #one rooms this member writes in.
        ShareTargets(userID: userID,
                     rooms: ShareTargets.rooms(from: oneRooms.map { ($0.id, $0.name, $0.locked) },
                                               joined: isOneMember ? rooms.channelIDs : [],
                                               textOnly: Set([blogRoomID].compactMap { $0 }))).save()
        // The app icon's menu: the same rooms as the room bar.
        RoomShortcuts.update(oneRooms)
    }

    nonisolated static func savesWarmStart(membershipKnown: Bool) -> Bool { membershipKnown }

    /// Resolves an alias of this account's own server. Another server's alias would send the
    /// homeserver over federation, which can take minutes to give up; the app has none.
    private func resolve(_ alias: String) async -> ResolvedRoomAlias? {
        guard Self.isOwnServer(alias, userID: userID) else { return nil }
        return try? await client.resolveRoomAlias(roomAlias: alias)
    }

    /// An alias lookup: the room, the server's "no such alias", or no answer (ios#572).
    enum AliasResolution: Equatable { case room(String), missing, failed }

    func resolution(_ alias: String) async -> AliasResolution {
        guard Self.isOwnServer(alias, userID: userID) else {
            log.error("alias \(alias, privacy: .public) is not on this server")
            return .missing
        }
        do {
            // The SDK answers nil for the server's 404 (M_NOT_FOUND) and throws for the rest.
            guard let room = try await client.resolveRoomAlias(roomAlias: alias) else { return .missing }
            return .room(room.roomId)
        } catch {
            log.error("alias \(alias, privacy: .public) did not resolve: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    nonisolated static func isOwnServer(_ alias: String, userID: String) -> Bool {
        alias.split(separator: ":").last == userID.split(separator: ":").last
    }

    /// The #one space's ID from a lookup; one that failed changes nothing.
    private func takeOneRoom(_ result: AliasResolution) {
        (oneRoomID, oneAliasMissing) = Self.oneRoom(after: result, known: oneRoomID, missing: oneAliasMissing)
    }

    nonisolated static func oneRoom(after result: AliasResolution, known: String?, missing: Bool) -> (id: String?, missing: Bool) {
        switch result {
        case .room(let id): (id, false)
        case .missing: (nil, true)
        case .failed: (known, missing)
        }
    }

    /// What the server has said about #one (ios#572). `stored`: the space in the SDK's store;
    /// `joinedOnServer`: joined_rooms, asked only when the store has no space (nil: no answer).
    enum Access: Equatable { case unknown, no, invited, joined }

    nonisolated static func access(oneRoomID: String?, aliasMissing: Bool, stored: Membership?, joinedOnServer: Bool?) -> Access {
        guard oneRoomID != nil else { return aliasMissing ? .no : .unknown }
        switch stored {
        case .joined?: return .joined
        case .invited?: return .invited
        case .some: return .no
        case nil:
            guard let joinedOnServer else { return .unknown }
            return joinedOnServer ? .joined : .no
        }
    }

    /// Room aliases from brand.env; debug runs against a test server may name others.
    private static func alias(_ key: String, _ fallback: String) -> String {
        #if DEBUG
        if let value = TestSwitches.value(key), !value.isEmpty { return value }
        #endif
        return fallback
    }

    deinit {
        membershipTimer?.cancel()
        membershipRetry?.cancel()
    }

    /// Set by `stop()`: the session is over on this device. Its calls fail at once instead of
    /// sending a revoked token to the server, and its AuthGuard no longer reports anything.
    private(set) var stopped = false

    /// The session ends, before anything is cleared: from here on its late answers write nothing
    /// (ios#578). `stop()` follows.
    func markEnding() {
        stopped = true
        sending.stop()
        // These two keep what they know on the device, and wrote it back after it was cleared.
        steps.detach()
        directMessages.stop()
        activePeople.stop()
        memberSearch.stop()
        personPosts.stop()
    }

    func stop() async {
        stopped = true
        sending.stop()
        steps.detach()
        ChatSteps.shared.reset()
        news.stop()
        finder.stop()
        directMessages.stop()
        activePeople.stop()
        memberSearch.stop()
        personPosts.stop()
        blocked.stop()
        readPushes.detach()
        articleReads.stop()
        SavedVideos.shared.detach(from: self)
        authGuard.cancel()
        pusherRegistration?.cancel()
        restartTask?.cancel()
        roomLookup?.cancel()
        membershipRetry?.cancel()
        membershipTimer?.cancel()
        await syncService?.stop()
    }

    // MARK: - ChatHost

    /// ChatKit opens only roots: the Threads list, a thread's card in its room (the room's timeline
    /// shows no replies) and "Threads mit Neuem".
    func openThread(roomID: String, rootEventID: String) {
        noteThreadRoot(rootEventID, in: roomID)
        router.open(.thread(.init(roomID: roomID, rootEventID: rootEventID)))
    }

    /// `eventID` is a thread's root, as a place that names only roots says: its thread then opens
    /// without asking the server first, also without a connection after a restart (ios#560).
    func noteThreadRoot(_ eventID: String, in roomID: String) {
        threadRelations[roomID + "|" + eventID] = .some(nil)
    }

    func openUser(userID: String) {
        // A deleted account has no profile to show: no sheet, so its ID never appears.
        guard !DeletedAccounts.isDeleted(userID) else { return }
        router.profile = Router.Person(userID: userID, shareNow: false)
    }

    func shareContact(userID: String) {
        guard router.isMember, !DeletedAccounts.isDeleted(userID), ContactShare.canShare(with: userID, me: self.userID) else { return }
        router.profile = Router.Person(userID: userID, shareNow: true)
    }

    func openRoom(roomID: String) {
        router.open(.room(roomID))
    }

    func openURL(_ url: URL) {
        if let user = ChatLink.userID(url) {
            openUser(userID: user)
            return
        }
        if let link = ChatLink.parse(url) {
            Task { await open(link) }
            return
        }
        router.openExternal(url)
    }

    /// A chat link: a thread reply opens its thread, any other message its room, scrolled to and
    /// highlighted; a room link the room. The link names no thread, so the event says (as the
    /// web chat does). A thread opens on the linked reply; a Blog thread in the Blog tab.
    func open(_ link: ChatLink) async {
        await waitForBlogLookup()
        // Ended meanwhile (the wait ends with the session too): the router is the next one's.
        guard !stopped else { return }
        let roomID: String
        if link.room.hasPrefix("#") {
            let resolved = await resolve(link.room)
            guard !stopped else { return }
            guard let resolved else {
                router.notice = "Diesen Raum gibt es nicht, oder du kannst ihn nicht öffnen."
                return
            }
            roomID = resolved.roomId
        } else {
            roomID = link.room
        }
        let isBlog = roomID == blogRoomID
        let isJoined = (try? client.getRoom(roomId: roomID))?.membership() == .joined
        // The event is read only in a room the reader is in; elsewhere the server refuses anyway.
        let relation: String?? = if let eventID = link.eventID, isJoined || isBlog {
            await threadRelation(of: eventID, in: roomID)
        } else {
            nil
        }
        guard !stopped else { return }
        switch ChatLinkTarget.decide(roomID: roomID, eventID: link.eventID, isJoined: isJoined, isBlog: isBlog,
                                     relation: relation) {
        case .noAccess:
            router.notice = "Diesen Raum kannst du nicht öffnen. Vielleicht bist du dort nicht Mitglied."
        case .room(let roomID):
            router.open(.room(roomID))
        case .message(let roomID, let eventID):
            router.open(.message(roomID: roomID, eventID: eventID))
        case .thread(let roomID, let root, let eventID):
            // The thread opens on the linked reply, not where the reader stopped.
            if !router.isOnScreen(roomID: roomID, threadRootEventID: root) {
                ChatScreens.provider(for: router.chatTab()).focus(roomID: roomID, threadRootEventID: root, eventID: eventID, isNews: false)
            }
            router.open(.thread(.init(roomID: roomID, rootEventID: root)))
        case .discussion(let root):
            // Router.open shows a Blog-room thread as the article's discussion.
            router.open(.thread(.init(roomID: roomID, rootEventID: root)))
        }
    }

    /// The thread an event replies in, from the event itself (GET /rooms/{id}/event/{id}).
    /// The root of the thread `eventID` is a reply in, from its m.thread relation; nil for an
    /// event in no thread (a root among them) and when the event cannot be fetched.
    func threadRoot(of eventID: String, in roomID: String) async -> String? {
        guard case .some(.some(let root)) = await threadRelation(of: eventID, in: roomID) else { return nil }
        return root
    }

    /// nil: the server could not be asked. .some(nil): the event is in no thread. .some(root):
    /// a reply in the thread of `root`.
    /// An event's relation never changes, so each answer is asked once per session. A thread
    /// opened before then opens without a connection: its screen waits for this answer, and
    /// without one it asked again for 30 s behind a spinner (ios#560).
    func threadRelation(of eventID: String, in roomID: String) async -> String?? {
        let key = roomID + "|" + eventID
        if let known = threadRelations[key] { return .some(known) }
        guard let data = try? await api("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/event/\(MatrixREST.segment(eventID))"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var root: String?
        if let relates = (json["content"] as? [String: Any])?["m.relates_to"] as? [String: Any],
           relates["rel_type"] as? String == "m.thread" {
            root = relates["event_id"] as? String
        }
        threadRelations[key] = .some(root)
        return .some(root)
    }

    /// The answers of `threadRelation`, by room and event: .some(nil) for an event in no thread.
    private var threadRelations: [String: String?] = [:]

    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool {
        router.isOnScreen(roomID: roomID, threadRootEventID: threadRootEventID)
    }

    // MARK: The app icon's badge (ChatSession+Badge)

    /// What the app last wrote on the icon, and its own count (IconBadge).
    var iconBadge = IconBadge()
    /// The server's unread counts per room and thread, Für dich's number (ForYouBadge, ios#485) and
    /// the numbers in places on Folgen (ChatNews).
    var serverCounts: ReadPushCounts.Counts?
    /// Those that mean the reader (ForYouSteps), from the same answer.
    var serverHighlights = ReadPushCounts.Counts()
    private(set) lazy var countsAsk = CountsAsk(posts: { ChatNewsStore.shared.followedNews },
                                                ask: { [weak self] in await self?.askServerCounts() },
                                                show: { [weak self] in self?.takeServerCounts(fromSync: $0) })
    private var foregroundWatch: NSObjectProtocol?

    // MARK: GIFs aus dem Chat

    /// #one rooms and their threads, for #one members; never the Blog room (gif-library.md).
    func offersGIFs(roomID: String) -> Bool {
        isOneMember && roomID != blogRoomID && oneRooms.contains { $0.id == roomID }
    }

    /// The Blog room's discussions take text only, for everyone (#bugs, 2026-12-07).
    func isTextOnly(roomID: String) -> Bool {
        roomID == blogRoomID
    }

    /// The Blog room's threads are the article discussions (#236).
    func isDiscussionRoom(roomID: String) -> Bool {
        roomID == blogRoomID
    }

    /// Who replied in a discussion, from the server's thread relations (complete, unlike the
    /// loaded timeline); the bot's start post and deleted replies do not count, as on the web
    /// (chat-web#79). A few pages at most.
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String> {
        let room = MatrixREST.segment(roomID), root = MatrixREST.segment(rootEventID)
        var senders = Set<String>()
        var from: String?
        for _ in 0..<10 {
            var path = "/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.thread?limit=100"
            if let from { path += "&from=\(MatrixREST.segment(from))" }
            guard let data = try? await api("GET", path) else { break }
            let page = Self.threadSenders(data)
            senders.formUnion(page.senders)
            guard let next = page.next else { break }
            from = next
        }
        return senders
    }

    /// The senders of the messages in a page of `GET /rooms/{room}/relations/{root}/m.thread`
    /// (`chunk`; m.room.message only, deleted replies left out), and the page after it (`next_batch`).
    nonisolated static func threadSenders(_ data: Data) -> (senders: Set<String>, next: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], nil) }
        let chunk = json["chunk"] as? [[String: Any]] ?? []
        let senders = chunk.compactMap { event -> String? in
            let unsigned = event["unsigned"] as? [String: Any]
            let content = event["content"] as? [String: Any]
            guard event["type"] as? String == "m.room.message", unsigned?["redacted_because"] == nil,
                  content.map({ !$0.isEmpty }) ?? true else { return nil }
            return event["sender"] as? String
        }
        return (Set(senders), json["next_batch"] as? String)
    }

    func pickGIF(roomID: String, send: @escaping @MainActor (_ mxc: String, _ width: Int?, _ height: Int?, _ size: Int?) -> Void) {
        router.gifPick = GIFPickRequest(roomID: roomID) { gif in send(gif.mxc, gif.width, gif.height, gif.size) }
    }

    func gifNeedsTags(sha256: String) async -> Bool {
        guard isOneMember else { return false }
        return (try? await GIFLibraryAPI(session: self).lookup(sha256: sha256).needsTag) ?? false
    }

    func tagGIF(sha256: String, tags: [String]) async {
        _ = try? await GIFLibraryAPI(session: self).addTags(tags, to: sha256)
    }

    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?) {
        switch GIFTags.parse(text) {
        case .success(let tags): (tags, nil)
        case .failure(.badTag(let why)): ([], why)
        case .failure: ([], "Die Schlagworte stimmen nicht.")
        }
    }

    func showMessage(_ text: String) {
        router.notice = text
    }

    // MARK: - Bots

    /// The accounts the chat server lists as bots (GET /_iphoneblog/v1/bots): marked "Bot" in the
    /// timeline. Debug runs against a test server may name them (IPHONEBLOG_BOTS).
    /// False when the server gave no answer: no network, a timeout, a server error. A server
    /// without the list (4xx) has answered.
    @discardableResult
    func loadBots() async -> Bool {
        #if DEBUG
        if let list = TestSwitches.value("IPHONEBLOG_BOTS"), !list.isEmpty {
            let bots = Set(list.split(separator: ",").map(String.init))
            for screens in ChatScreens.all { screens.setBots(bots) }
            SharedStorage.bots = bots
            return true
        }
        #endif
        let base = client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/_iphoneblog/v1/bots") else { return true }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        guard status == 200 else { return Self.answered(status: status) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let bots = json["bots"] as? [String] else { return true }
        for screens in ChatScreens.all { screens.setBots(Set(bots)) }
        SharedStorage.bots = Set(bots)
        return true
    }

    /// Whether an HTTP status is an answer worth keeping: asking again changes nothing after a
    /// 4xx, except 408 and 429, which ask to wait; a 5xx is the server's trouble (ios#607).
    nonisolated static func answered(status: Int) -> Bool {
        (400..<500).contains(status) && status != 408 && status != 429
    }

    /// The account's own display name; false without an answer.
    func loadDisplayName() async -> Bool {
        do {
            displayName = try await client.displayName()
            return true
        } catch {
            return Self.isRefusal(error)
        }
    }

    // MARK: - Deleted accounts

    /// The accounts their owners deleted (`de.iphoneblog.deleted`, DeletedAccounts): shown as
    /// "Gelöschtes Konto" in every conversation view. Read again at most every ten minutes.
    /// False when no room answered.
    @discardableResult
    func loadDeletedAccounts(force: Bool = false) async -> Bool {
        let store = DeletedAccountsStore.shared
        store.onChange = { ids in for screens in ChatScreens.all { screens.setDeletedAccounts(ids) } }
        return await store.load(session: self, force: force)
    }

    func erasedReplies(roomID: String, rootEventID: String) async -> [DeletedAccounts.Tombstone] {
        // A thread opening also refreshes the list, when it is older than ten minutes.
        Task { await loadDeletedAccounts() }
        return await DeletedAccountsStore.shared.tombstones(roomID: roomID, rootEventID: rootEventID, session: self)
    }

    // MARK: - Push

    /// Registers this device with our Sygnal. Called with the APNs token after sign-in and
    /// whenever iOS hands out a new token. Asked again until the server takes it (ios#607):
    /// without it no notification arrives. The SDK repeats a server error by itself, but not a
    /// failed connection. A newer token and sign-out end the asking.
    func registerPusher(token: Data) {
        pushToken = token
        pusherRegistration?.cancel()
        pusherRegistration = Task { [weak self] in
            await self?.askUntilAnswered { [weak self] in await self?.setPusher(token: token) ?? true }
        }
    }

    private var pusherRegistration: Task<Void, Never>?

    /// One registration; false when the server gave no answer. A refusal is an answer: asking
    /// again would get the same.
    private func setPusher(token: Data) async -> Bool {
        let identifiers = PusherIdentifiers(pushkey: token.base64EncodedString(), appId: Brand.pusherAppID)
        do {
            try await client.setPusher(identifiers: identifiers,
                                       kind: .http(data: HttpPusherData(url: Brand.pushGatewayURL,
                                                                        format: .eventIdOnly,
                                                                        defaultPayload: Self.pushPayload)),
                                       appDisplayName: Brand.appName,
                                       deviceDisplayName: UIDevice.current.name,
                                       profileTag: nil,
                                       lang: Locale.preferredLanguages.first ?? "de",
                                       append: false)
            log.info("pusher registered")
            return true
        } catch {
            log.error("pusher registration failed: \(error.localizedDescription, privacy: .public)")
            return Task.isCancelled || Self.isRefusal(error)
        }
    }

    /// What Sygnal puts into every push for this device, beside the event and room id: the
    /// notification extension fetches the message and writes the text. mutable-content wakes the
    /// extension. The category gives the push its buttons (PushActions) even when the extension
    /// cannot run.
    nonisolated static let pushPayload: String = {
        let message = #""aps":{"mutable-content":1,"category":"message","alert":{"loc-key":"Notification","loc-args":[]}}"#
        #if DIRECT_MESSAGES
        return "{\(message),\"\(RequestPush.understoodKey)\":1}"
        #else
        return "{\(message)}"
        #endif
    }()

    /// Removes this device's pusher, before signing out.
    func unregisterPusher() async {
        pusherRegistration?.cancel()
        pusherRegistration = nil
        guard let pushToken else { return }
        let identifiers = PusherIdentifiers(pushkey: pushToken.base64EncodedString(), appId: Brand.pusherAppID)
        try? await client.deletePusher(identifiers: identifiers)
    }

    /// The account page on the sign-in service (name, password, devices).
    func accountURL() async -> URL? {
        guard let string = try? await client.accountUrl(action: nil) else { return nil }
        return URL(string: string)
    }
}

private final class SyncStateObserver: SyncServiceStateObserver, @unchecked Sendable {
    let onChange: (SyncServiceState) -> Void
    init(_ onChange: @escaping (SyncServiceState) -> Void) { self.onChange = onChange }
    func onUpdate(state: SyncServiceState) { onChange(state) }
}

/// What a warm launch shows before the server answers: the last run's room IDs, #one
/// membership and the #one list, per account in UserDefaults. Room IDs and names only, nothing
/// personal (the privacy rule: no personal data kept beyond email, nickname and pictures).
struct WarmStart: Codable, Equatable {
    var blogRoomID: String?
    var oneRoomID: String?
    var oneChannelID: String?
    var isMember: Bool
    var channels: [String]
    var spaceOrder: [String]
    var oneRooms: [ChatSession.OneRoom]
    /// Written since ios#572, always true: the server had answered about #one. Missing in an
    /// older file, where "not a member" may have meant "no answer yet".
    var membershipKnown: Bool?

    /// The membership this file knows: a "no" only from a file that says it was an answer.
    var membership: Bool? {
        if isMember { return true }
        return membershipKnown == true ? false : nil
    }

    private static func key(_ userID: String) -> String { "warmStart." + userID }

    static func load(for userID: String) -> WarmStart? {
        guard let data = UserDefaults.standard.data(forKey: key(userID)) else { return nil }
        return try? JSONDecoder().decode(WarmStart.self, from: data)
    }

    func save(for userID: String) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key(userID))
    }

    static func forget(for userID: String) {
        UserDefaults.standard.removeObject(forKey: key(userID))
        // Signed out: the share extension offers no rooms either.
        ShareTargets.forget()
    }
}

