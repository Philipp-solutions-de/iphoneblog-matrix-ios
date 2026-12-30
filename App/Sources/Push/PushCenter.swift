import OSLog
import UIKit
import UserNotifications

/// Connects iOS push to the signed-in session: asks for permission, hands the APNs token to
/// Sygnal through `ChatSession.registerPusher`, and opens the room when a push is tapped.
@MainActor
final class PushCenter: NSObject, ObservableObject {
    static let shared = PushCenter()

    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined

    private var token: Data?
    private weak var session: ChatSession?
    /// A push or a room shortcut tapped while the app was still starting; opened once the session
    /// is there.
    private var pendingTap: [AnyHashable: Any]?
    private let log = Logger(subsystem: Brand.bundleID, category: "push")

    /// Called once the account is signed in. Asks nothing: iOS's question comes from PushPrimer on
    /// the first visit to #one (App Review asks for permission requests in context). If
    /// pushes were allowed before, this registers at once.
    func attach(_ session: ChatSession) async {
        self.session = session
        UNUserNotificationCenter.current().delegate = self
        // Before iOS is asked anything: its notification service can take a minute to answer after a
        // boot (see `detach`), and the reader waits for what they tapped.
        if let pendingTap {
            self.pendingTap = nil
            open(userInfo: pendingTap)
        }
        await refreshAuthorization()
        if authorization == .authorized || authorization == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
        if let token { session.registerPusher(token: token) }
    }

    /// iOS's question, after PushPrimer's sentence on what is pushed.
    func requestPermission() async {
        // Screenshot runs (IPHONEBLOG_NO_PUSH_PROMPT=1) keep the system prompt off the screen.
        #if DEBUG
        if TestSwitches.isOn("IPHONEBLOG_NO_PUSH_PROMPT") { return }
        #endif
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        await refreshAuthorization()
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    func detach() async {
        await session?.unregisterPusher()
        session = nil
        // Not awaited: on a just-booted simulator the call waited 144 s for the notification
        // daemon and held sign-out with it (ShareSenderTests, 2026-12-03). The server made no
        // pusher call in that time.
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(0) }
    }

    func refreshAuthorization() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    fileprivate func didRegister(token: Data) {
        self.token = token
        guard let session else { return }
        session.registerPusher(token: token)
    }

    fileprivate func didFailToRegister(_ error: Error) {
        log.error("APNs registration failed: \(error.localizedDescription, privacy: .public)")
    }

    fileprivate func handleAction(_ response: UNNotificationResponse) async -> Bool {
        await PushActionHandler.handle(response, session: session)
    }

    fileprivate func open(userInfo: [AnyHashable: Any]) {
        let roomID = userInfo["room_id"] as? String, isRequest = PushActions.isRequest(userInfo)
        guard roomID != nil || isRequest else { return }
        guard let session else {
            pendingTap = userInfo
            return
        }
        if isRequest {
            // Answered meanwhile, it opens as what it is now: a conversation.
            return session.finder.openRequest(roomID) { if let roomID { session.router.open(.room(roomID), from: .outside) } }
        }
        guard let roomID else { return }
        // Before anything is said about the room: whether it is a conversation, for one (RoomFinder).
        if session.finder.takes(roomID, from: .outside, open: { [weak self] in self?.open(userInfo: userInfo) }) { return }
        // A push opens where Ich › Chat-Ansicht says, whatever tab was on screen (Router.chatTab).
        // It opens at the message it was for (ios#551, C27).
        let eventID = userInfo["event_id"] as? String
        // A conversation of two has no threads: a reply in one stands among its messages (hub#234).
        if let threadRoot = userInfo["thread_root"] as? String, !session.directMessages.isConversation(roomID) {
            if let eventID, !session.router.isOnScreen(roomID: roomID, threadRootEventID: threadRoot) {
                ChatScreens.provider(for: session.router.chatTab()).focus(roomID: roomID, threadRootEventID: threadRoot, eventID: eventID, isNews: true)
            }
            // The extension takes the root from the event's thread relation.
            session.noteThreadRoot(threadRoot, in: roomID)
            session.router.open(.thread(.init(roomID: roomID, rootEventID: threadRoot)), from: .outside)
        } else if let eventID {
            session.router.open(.message(roomID: roomID, eventID: eventID), from: .outside)
        } else {
            session.router.open(.room(roomID), from: .outside)
        }
    }

    #if DEBUG
    /// A UI test cannot tap a push from the server: IPHONEBLOG_TAP_PUSH is what the push carries
    /// (JSON), tapped before the session is there, as the tap that starts the app, or
    /// IPHONEBLOG_TAP_PUSH_AFTER seconds later. IPHONEBLOG_OPEN_PUSH is the notification of a reply,
    /// <room>|<event>|<thread root>, tapped before the session is there (ios#668).
    fileprivate func tapForTests() {
        if let parts = TestSwitches.value("IPHONEBLOG_OPEN_PUSH")?.split(separator: "|").map(String.init), parts.count == 3 {
            return open(userInfo: ["room_id": parts[0], "event_id": parts[1], "thread_root": parts[2]])
        }
        guard let json = TestSwitches.value("IPHONEBLOG_TAP_PUSH"),
              let push = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return }
        guard let seconds = TestSwitches.value("IPHONEBLOG_TAP_PUSH_AFTER").flatMap(Double.init) else { return open(userInfo: push) }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            open(userInfo: push)
        }
    }
    #endif

    /// A room from the app icon's menu (RoomShortcuts) opens as a tapped push for that room does:
    /// at once, or when the session is there.
    @discardableResult
    func open(shortcut item: UIApplicationShortcutItem) -> Bool {
        guard let roomID = RoomShortcuts.roomID(of: item) else { return false }
        open(userInfo: ["room_id": roomID])
        return true
    }
}

extension PushCenter: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // In the foreground the room list shows the message; a banner would only repeat it. Nor
        // the push's number on the icon: while the app runs, the icon follows the tab badges,
        // and the server's count left a number there after everything was read (ios#366).
        // So the place has not rung, whatever the extension noted: its next post may (RingsOnce).
        RingsOnce.didNotRing(userInfo: notification.request.content.userInfo)
        return []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        // A button under the push (Antworten, 👍, Gelesen) works in the background and opens
        // nothing; a tap on the push itself opens its room or thread.
        if await PushCenter.shared.handleAction(response) { return }
        let userInfo = response.notification.request.content.userInfo
        await MainActor.run { PushCenter.shared.open(userInfo: userInfo) }
    }
}

/// The UIKit side of push: iOS delivers the device token to the app delegate.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Set before launch ends, so a tap that started the app reaches us.
        UNUserNotificationCenter.current().delegate = PushCenter.shared
        // The buttons under a push; the notification extension names the category per push.
        UNUserNotificationCenter.current().setNotificationCategories(PushActions.categories)
        #if DEBUG
        PushCenter.shared.tapForTests()
        #endif
        return true
    }

    /// The app icon's room shortcuts (RoomShortcuts): the one that started the app comes with the
    /// scene, later ones through the scene's delegate.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { PushCenter.shared.open(shortcut: item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = ShortcutSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushCenter.shared.didRegister(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushCenter.shared.didFailToRegister(error)
    }

    /// Portrait, except a #one video in full screen (OrientationGate).
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationGate.mask
    }
}
