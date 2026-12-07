import MatrixRustSDK
import OSLog
import UIKit
import UserNotifications

/// Carries out a push's button (PushActions): answer, 👍 or "Gelesen". iOS starts the app in the
/// background for it, also when it was not running, and gives it about 30 seconds. With the app
/// signed in and running, the session's own client sends; otherwise a short-lived client opens the
/// shared store with the stored session, as the notification extension does, under its own
/// cross-process lock holder so it never refreshes the token at the same moment as another client.
@MainActor
enum PushActionHandler {
    private static let log = Logger(subsystem: Brand.bundleID, category: "push-action")

    /// True when `response` was one of our buttons and has been handled.
    static func handle(_ response: UNNotificationResponse, session: ChatSession?) async -> Bool {
        let text = (response as? UNTextInputNotificationResponse)?.userText
        guard let action = PushActions.action(identifier: response.actionIdentifier, text: text) else {
            // An empty answer is no answer; any other identifier is not ours.
            return response.actionIdentifier == PushActions.reply
        }
        let content = response.notification.request.content
        guard let target = PushActions.Target(userInfo: content.userInfo) else {
            log.error("push action without room or event")
            return true
        }
        let background = UIApplication.shared.beginBackgroundTask(withName: "push-action")
        defer { UIApplication.shared.endBackgroundTask(background) }

        do {
            if let session {
                let port = SessionPort(session: session)
                try await within(seconds: 25) { try await perform(action, on: target, port: port) }
                if action != .react {
                    session.didSee(roomID: target.roomID, threadRootEventID: target.threadRoot, eventID: target.eventID, isPrivate: false)
                }
            } else {
                try await within(seconds: 25) {
                    let port = try await StandalonePort.open(roomID: target.roomID)
                    try await perform(action, on: target, port: port)
                }
            }
            log.info("push action done: \(String(describing: action).prefix(5), privacy: .public)")
            if action != .react { await clearDelivered(group: content.threadIdentifier) }
        } catch {
            log.error("push action failed: \(String(describing: error), privacy: .public)")
            if case .reply(let answer) = action { await tellNotSent(answer, target: target, group: content.threadIdentifier) }
        }
        return true
    }

    /// The steps for one action, apart from where the client comes from, so a test can hold them.
    nonisolated static func perform(_ action: PushActions.Action, on target: PushActions.Target, port: PushActionPort) async throws {
        let room = try await port.room(target.roomID)
        switch action {
        case .reply(let text):
            let content = PushActions.replyContent(text, to: target, me: port.userID)
            try await room.send(type: "m.room.message", content: PushActions.json(content))
            // Answering is reading: the pushed message and everything before it in its thread.
            try await room.receipt(eventID: target.eventID, threadRoot: target.threadRoot)
        case .react:
            try await room.send(type: "m.reaction", content: PushActions.json(PushActions.reactionContent(to: target)))
        case .markRead:
            try await room.receipt(eventID: target.eventID, threadRoot: target.threadRoot)
        }
    }

    /// The receipt covers every earlier message of the room or thread, so their pushes go too.
    private static func clearDelivered(group: String) async {
        guard !group.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications().filter { $0.request.content.threadIdentifier == group }.map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// An answer that did not go out stays visible, with its text, and a tap opens the place.
    private static func tellNotSent(_ text: String, target: PushActions.Target, group: String) async {
        let content = UNMutableNotificationContent()
        content.title = "Antwort nicht gesendet"
        content.body = text
        content.threadIdentifier = group
        var info: [String: Any] = ["room_id": target.roomID]
        if let root = target.threadRoot { info[PushActions.threadRootKey] = root }
        content.userInfo = info
        let request = UNNotificationRequest(identifier: "not-sent-\(UUID().uuidString)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    private struct TimedOut: Error {}

    private static func within(seconds: Double, _ work: @escaping @Sendable () async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw TimedOut()
            }
            try await group.next()
            group.cancelAll()
        }
    }
}

/// Where an action gets its room from.
protocol PushActionPort: Sendable {
    var userID: String? { get }
    func room(_ roomID: String) async throws -> PushActionRoom
}

/// The two things an action does in a room.
protocol PushActionRoom: Sendable {
    func send(type: String, content: String) async throws
    /// A public read receipt: in the thread for a thread reply, on the main timeline otherwise,
    /// as the timelines send them.
    func receipt(eventID: String, threadRoot: String?) async throws
}

private struct NoRoom: Error {}

/// The SDK's room.
struct SDKRoom: PushActionRoom, @unchecked Sendable {
    let room: Room

    func send(type: String, content: String) async throws {
        _ = try await room.sendRaw(eventType: type, content: content, requestConfigOverride: nil)
    }

    func receipt(eventID: String, threadRoot: String?) async throws {
        let thread: ReceiptThread = threadRoot.map { ReceiptThread.thread(threadRootEventId: $0) } ?? .main
        try await room.sendSingleReceipt(receiptType: .read, thread: thread, eventId: eventID)
    }
}

/// The running app's session.
struct SessionPort: PushActionPort, @unchecked Sendable {
    let client: Client
    let userID: String?

    @MainActor init(session: ChatSession) {
        client = session.client
        userID = try? session.client.userId()
    }

    func room(_ roomID: String) async throws -> PushActionRoom {
        guard let room = try client.getRoom(roomId: roomID) else { throw NoRoom() }
        return SDKRoom(room: room)
    }
}

/// A client for this one action, from the keychain's session and the shared store.
struct StandalonePort: PushActionPort, @unchecked Sendable {
    let client: Client
    let userID: String?

    static func open(roomID: String, store: SessionStore = SessionStore()) async throws -> StandalonePort {
        guard let stored = store.load() else { throw SessionStoreError.noSession }
        let client = try await MatrixClientFactory.makeClient(homeserverURL: stored.homeserverURL,
                                                              storeID: stored.storeID,
                                                              sessionDelegate: KeychainSessionDelegate(store: store, storeID: stored.storeID),
                                                              process: "push-action")
        try await client.restoreSessionWith(session: stored.sdkSession, roomLoadSettings: .one(roomId: roomID))
        return StandalonePort(client: client, userID: stored.userID)
    }

    func room(_ roomID: String) async throws -> PushActionRoom {
        guard let room = try client.getRoom(roomId: roomID) else { throw NoRoom() }
        return SDKRoom(room: room)
    }
}
