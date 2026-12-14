import MatrixRustSDK
import UserNotifications

/// Turns Sygnal's bare push (event id and room id) into "Name in #channel: text".
/// It opens the app's Matrix store from the shared app group with the shared session and
/// asks the SDK's notification client for the event. No encryption: nothing to decrypt.
/// When that fails or takes too long, it reads the event and the names straight from the
/// homeserver with the stored token (Thorsten, 2026-12-01: two pushes said only "Neue
/// Nachricht"), and keeps why in `SharedStorage.lastPushProblem`.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttempt: UNMutableNotificationContent?
    private var task: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        content.title = Brand.appName
        content.body = "Neue Nachricht"
        content.sound = .default
        bestAttempt = content

        let userInfo = request.content.userInfo
        // The server's count on the icon: the push carries it as `unread_count`, and without
        // this the icon stayed as it was until the app was opened (PushBadge, ios#373).
        if let badge = PushBadge.badge(from: userInfo) { content.badge = badge }
        guard let roomID = userInfo["room_id"] as? String,
              let eventID = userInfo["event_id"] as? String else {
            return deliver()
        }
        content.threadIdentifier = roomID
        // Antworten, 👍 and Gelesen from the start: a push the extension cannot fill still has
        // its room and event, which is all an action needs.
        content.categoryIdentifier = PushActions.messageCategory

        task = Task {
            let viaSDK = await Self.within(seconds: 12) { await Self.fillViaSDK(roomID: roomID, eventID: eventID) }
            var fill = viaSDK.value
            if fill == nil {
                fill = await Self.fillDirect(roomID: roomID, eventID: eventID)
                SharedStorage.lastPushProblem = "\(Date().formatted(.iso8601)) sdk: \(viaSDK.problem ?? "timed out")"
                    + (fill == nil ? "; direct failed too" : "")
            }
            fill?.apply(to: content)
            deliver()
        }
    }

    override func serviceExtensionTimeWillExpire() {
        task?.cancel()
        deliver()
    }

    private func deliver() {
        guard let handler = contentHandler, let content = bestAttempt else { return }
        contentHandler = nil
        handler(content)
    }

    /// The SDK's way: the event from the shared store and the server, with room and sender names.
    private static func fillViaSDK(roomID: String, eventID: String) async -> Outcome<PushFill> {
        let store = SessionStore()
        guard let stored = store.load() else { return Outcome(problem: "no session in the keychain") }
        do {
            let client = try await MatrixClientFactory.makeClient(homeserverURL: stored.homeserverURL,
                                                                  storeID: stored.storeID,
                                                                  sessionDelegate: KeychainSessionDelegate(store: store, storeID: stored.storeID),
                                                                  process: "notification-extension")
            try await client.restoreSessionWith(session: stored.sdkSession, roomLoadSettings: .one(roomId: roomID))
            let notifications = try await client.notificationClient(processSetup: .multipleProcesses)
            let status = try await notifications.getNotification(roomId: roomID, eventId: eventID)
            guard case .event(let item) = status else { return Outcome(problem: "no event: \(status)") }
            return Outcome(value: fill(from: item, bots: SharedStorage.bots))
        } catch {
            return Outcome(problem: String(describing: error))
        }
    }

    static func fill(from item: NotificationItem, bots: Set<String>) -> PushFill {
        let sender = item.senderInfo.displayName ?? "Jemand"
        let room = item.roomInfo.displayName
        var fill = PushFill()
        let fromBot: Bool
        if case .timeline(let event) = item.event { fromBot = bots.contains(event.senderId()) } else { fromBot = false }
        if item.roomInfo.isDirect {
            fill.title = sender
        } else {
            // One "#" ("#one-Chat" carries its own), and "· Thread" for a thread reply (PushText).
            fill.title = PushText.title(room: room, inThread: item.threadId != nil)
            // A bot (the blog's article posts): no sender line, "#Blog" and then the title.
            if !fromBot { fill.subtitle = sender }
        }
        fill.threadID = item.threadId
        fill.fromBot = fromBot
        if case .timeline(let event) = item.event { fill.senderID = event.senderId() }
        if case .timeline(let event) = item.event,
           case .messageLike(let messageLike) = try? event.content(),
           case .roomMessage(let type, _) = messageLike {
            fill.body = fromBot ? PushText.withoutRoomPing(Self.text(of: type)) : Self.text(of: type)
        }
        return fill
    }

    /// Without the SDK: the event, the sender's and the room's names over the client API, with the
    /// stored access token. No room name: a direct chat, titled with the sender.
    private static func fillDirect(roomID: String, eventID: String) async -> PushFill? {
        guard let stored = SessionStore().load(), let base = URL(string: stored.homeserverURL) else { return nil }
        func get(_ path: String...) async -> [String: Any]? {
            var url = base.appending(path: "_matrix/client/v3")
            for part in path { url = url.appending(path: part) }
            var request = URLRequest(url: url, timeoutInterval: 6)
            request.setValue("Bearer \(stored.accessToken)", forHTTPHeaderField: "Authorization")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let event = await get("rooms", roomID, "event", eventID),
              let content = event["content"] as? [String: Any],
              let sender = event["sender"] as? String else { return nil }
        async let member = get("rooms", roomID, "state", "m.room.member", sender)
        async let name = get("rooms", roomID, "state", "m.room.name", "")
        let senderName = await member?["displayname"] as? String ?? PushText.localPart(sender)
        let roomName = await name?["name"] as? String
        let fromBot = SharedStorage.bots.contains(sender)
        let threadID = PushText.threadRoot(ofContent: content)
        var fill = PushFill(threadID: threadID)
        fill.fromBot = fromBot
        fill.senderID = sender
        if let roomName, !roomName.isEmpty {
            fill.title = PushText.title(room: roomName, inThread: threadID != nil)
            if !fromBot { fill.subtitle = senderName }
        } else {
            fill.title = senderName
        }
        if event["type"] as? String == "m.room.message" {
            let text = PushText.body(ofContent: content)
            fill.body = fromBot ? PushText.withoutRoomPing(text) : text
        }
        return fill
    }

    /// `work`'s result, or nil with "timed out" once `seconds` passed: the SDK can hang on the
    /// store, and the extension has about 30 seconds in all.
    private static func within<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async -> Outcome<T>) async -> Outcome<T> {
        await withCheckedContinuation { continuation in
            let once = Once()
            Task {
                let result = await work()
                if once.claim() { continuation.resume(returning: result) }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if once.claim() { continuation.resume(returning: Outcome(problem: "timed out after \(Int(seconds)) s")) }
            }
        }
    }

    static func text(of type: MessageType) -> String {
        switch type {
        // Plain text on the lock screen: no markdown, links or HTML (PushText).
        case .text(let c): PushText.plain(body: c.body, formattedBody: html(c.formatted))
        case .notice(let c): PushText.plain(body: c.body, formattedBody: html(c.formatted))
        case .emote(let c): "* " + PushText.plain(body: c.body, formattedBody: html(c.formatted))
        case .image(let c): c.caption ?? "Bild"
        case .video: "Video"
        case .audio: "Audio"
        case .file(let c): c.filename
        case .gallery: "Bilder"
        case .location: "Standort"
        case .other(_, let body): body
        }
    }

    private static func html(_ formatted: FormattedBody?) -> String? {
        guard let formatted, case .html = formatted.format else { return nil }
        return formatted.body
    }
}

/// What a push shows once the event is known.
struct PushFill: Sendable {
    var title: String?
    var subtitle: String?
    var body: String?
    var threadID: String?
    /// Who wrote it, so an answer from the push mentions them (PushActions).
    var senderID: String?
    /// The blog's bot: an article push, with "Gelesen" only.
    var fromBot = false

    func apply(to content: UNMutableNotificationContent) {
        if let senderID { content.userInfo[PushActions.senderKey] = senderID }
        content.categoryIdentifier = PushActions.category(fromBot: fromBot)
        if let title { content.title = title }
        if let subtitle { content.subtitle = subtitle }
        if let body { content.body = body }
        if let threadID {
            content.userInfo[PushActions.threadRootKey] = threadID
            content.threadIdentifier = threadID
        }
    }
}

/// A result, or why there is none.
struct Outcome<T: Sendable>: Sendable {
    var value: T?
    var problem: String?
}

/// True for the first caller only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
