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
        if let badge = PushBadge.badge(from: userInfo, blockedUnread: SharedStorage.blockedUnread) { content.badge = badge }
        #if DIRECT_MESSAGES
        if PushActions.isRequest(userInfo) { return fillRequest(content, from: request.content) }
        #endif
        guard let roomID = userInfo["room_id"] as? String,
              let eventID = userInfo["event_id"] as? String else {
            return deliver()
        }
        content.threadIdentifier = roomID
        // Antworten, 👍 and Gelesen from the start: a push the extension cannot fill still has
        // its room and event, which is all an action needs.
        content.categoryIdentifier = PushActions.messageCategory

        task = Task {
            // Meanwhile: the pushes on the lock screen that were read elsewhere (ios#471).
            async let readElsewhere = Self.pushesReadElsewhere()
            let viaSDK: Outcome<PushFill>
            do {
                viaSDK = try await Deadline.run(seconds: 12) { await Self.fillViaSDK(roomID: roomID, eventID: eventID) }
            } catch {
                viaSDK = Outcome(problem: String(describing: error))
            }
            var fill = viaSDK.value
            if fill == nil {
                fill = await Self.fillDirect(roomID: roomID, eventID: eventID)
                SharedStorage.lastPushProblem = "\(Date().formatted(.iso8601)) sdk: \(viaSDK.problem ?? "timed out")"
                    + (fill == nil ? "; direct failed too" : "")
            }
            fill?.apply(to: content)
            // A failed fill leaves the push's thread unknown: then it is taken off no count.
            let arriving = fill.map { ReadPushCounts.Timeline(roomID: roomID, root: $0.threadID) }
            if let (pushes, counts) = await readElsewhere {
                let read = ReadPushCounts.read(pushes, counts: counts, arriving: arriving)
                if !read.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: read) }
            }
            // Rings once, until I look (RingsOnce). Last, and the silent one is a copy: what iOS
            // shows when the time runs out still rings.
            let filled = fill == nil ? nil : ReadPushCounts.Push(id: request.identifier, userInfo: content.userInfo)
            if let filled, !Task.isCancelled {
                let verdict = await Self.ringsOnce(filled, eventID: eventID)
                if verdict.followed { content.userInfo[PushActions.followedKey] = true }
                if !verdict.rings, let silent = content.mutableCopy() as? UNMutableNotificationContent {
                    silent.sound = nil
                    silent.interruptionLevel = .passive
                    bestAttempt = silent
                }
            }
            deliver()
        }
    }

    #if DIRECT_MESSAGES
    /// A request (hub#234): who asks, and no buttons, since it is answered in the app. Without a name
    /// the push's own words.
    private func fillRequest(_ content: UNMutableNotificationContent, from push: UNNotificationContent) {
        content.title = push.title.isEmpty ? RequestPush.title : push.title
        content.body = push.body.isEmpty ? RequestPush.anonymousBody : push.body
        content.categoryIdentifier = ""
        guard let roomID = push.userInfo["room_id"] as? String else { return deliver() }
        content.threadIdentifier = roomID
        let eventID = push.userInfo["event_id"] as? String
        task = Task {
            var name = await Self.requester(roomID: roomID)
            if name == nil, let eventID, !Task.isCancelled {
                // An expired token: the SDK refreshes it on its way.
                _ = try? await Deadline.run(seconds: 12) { await Self.fillViaSDK(roomID: roomID, eventID: eventID) }
                name = await Self.requester(roomID: roomID)
            }
            if let name {
                content.title = RequestPush.title
                content.body = RequestPush.body(name: name)
            }
            deliver()
        }
    }

    private static func requester(roomID: String) async -> String? {
        guard let stored = SessionStore().load(),
              let body = try? JSONSerialization.data(withJSONObject: RequestPush.body),
              let request = MatrixREST.request("POST", homeserver: stored.homeserverURL, path: RequestPush.path,
                                               token: stored.accessToken, body: body, timeout: 6),
              let answer = try? await MatrixREST.send(request), answer.status == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else { return nil }
        return RequestPush.name(in: json, roomID: roomID, me: stored.userID)
    }
    #endif

    /// The delivered message pushes and the server's unread counts for their rooms (ReadPushCounts),
    /// or nil: no pushes, no session, or no answer within 8 seconds.
    private static func pushesReadElsewhere() async -> ([ReadPushCounts.Push], ReadPushCounts.Counts)? {
        try? await Deadline.run(seconds: 8) {
            let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
            let pushes = delivered.compactMap {
                ReadPushCounts.Push(id: $0.request.identifier, userInfo: $0.request.content.userInfo)
            }
            guard !pushes.isEmpty, let stored = SessionStore().load(),
                  let counts = await ReadPushCounts.fetch(homeserver: stored.homeserverURL, token: stored.accessToken,
                                                          rooms: Array(Set(pushes.map(\.roomID)))) else { return nil }
            return (pushes, counts)
        } ?? nil
    }

    /// Whether this push rings; keeps what the next one needs and removes the push it replaces.
    /// Asked after the fill, not beside it: the SDK may just have refreshed an expired token.
    private static func ringsOnce(_ arriving: ReadPushCounts.Push, eventID: String) async -> RingsOnce.Verdict {
        let answer = try? await Deadline.run(seconds: 5) { () -> RingsOnce.Answer? in
            guard let stored = SessionStore().load() else { return nil }
            return await RingsOnce.ask(homeserver: stored.homeserverURL, token: stored.accessToken,
                                       me: stored.userID, roomID: arriving.roomID)
        }
        let verdict = RingsOnce.verdict(event: eventID, place: .init(roomID: arriving.roomID, root: arriving.threadRoot),
                                        answer: answer, state: RingsOnce.stored,
                                        reportsFollowed: SharedStorage.reportsFollowed(in: arriving.roomID))
        RingsOnce.stored = verdict.state
        if verdict.followed {
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications().compactMap {
                ReadPushCounts.Push(id: $0.request.identifier, userInfo: $0.request.content.userInfo)
            }
            let replaced = RingsOnce.replaced(delivered, by: arriving)
            if !replaced.isEmpty { center.removeDeliveredNotifications(withIdentifiers: replaced) }
        }
        return verdict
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
        do {
            guard let client = try await MatrixClientFactory.standaloneClient(roomID: roomID, process: "notification-extension")?.client else {
                return Outcome(problem: "no session in the keychain")
            }
            let notifications = try await client.notificationClient(processSetup: .multipleProcesses)
            let status = try await notifications.getNotification(roomId: roomID, eventId: eventID)
            guard case .event(let item) = status else { return Outcome(problem: "no event: \(status)") }
            return Outcome(value: fill(from: item, bots: SharedStorage.bots))
        } catch {
            return Outcome(problem: String(describing: error))
        }
    }

    static func fill(from item: NotificationItem, bots: Set<String>) -> PushFill {
        let sender: String
        if case .timeline(let event) = item.event {
            sender = PushText.senderName(item.senderInfo.displayName, userID: event.senderId())
        } else {
            sender = item.senderInfo.displayName.map(UserIDText.shortening) ?? "Jemand"
        }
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
        if case .timeline(let event) = item.event {
            fill.senderID = event.senderId()
            fill.eventTime = UInt64(event.timestamp())
        }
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
        guard let stored = SessionStore().load(), URL(string: stored.homeserverURL) != nil else { return nil }
        func get(_ path: String...) async -> [String: Any]? {
            guard let request = MatrixREST.request(homeserver: stored.homeserverURL,
                                                   path: "/_matrix/client/v3/" + path.map(MatrixREST.segment).joined(separator: "/"),
                                                   token: stored.accessToken, timeout: 6),
                  let answer = try? await MatrixREST.send(request), answer.status == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any]
        }
        guard let event = await get("rooms", roomID, "event", eventID),
              let content = event["content"] as? [String: Any],
              let sender = event["sender"] as? String else { return nil }
        async let member = get("rooms", roomID, "state", "m.room.member", sender)
        async let name = get("rooms", roomID, "state", "m.room.name", "")
        let senderName = PushText.senderName(await member?["displayname"] as? String, userID: sender)
        let roomName = await name?["name"] as? String
        let fromBot = SharedStorage.bots.contains(sender)
        let threadID = PushText.threadRoot(ofContent: content)
        var fill = PushFill(threadID: threadID)
        fill.fromBot = fromBot
        fill.senderID = sender
        fill.eventTime = (event["origin_server_ts"] as? NSNumber)?.uint64Value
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

    static func text(of type: MessageType) -> String {
        switch type {
        // Plain text on the lock screen: no markdown, links or HTML (PushText).
        case .text(let c): PushText.plain(body: c.body, formattedBody: html(c.formatted))
        case .notice(let c): PushText.plain(body: c.body, formattedBody: html(c.formatted))
        case .emote(let c): PushText.emote(body: c.body, formattedBody: html(c.formatted))
        case .image(let c): PushText.caption(c.caption, formattedBody: html(c.formattedCaption))
        case .video: "Video"
        case .audio: "Audio"
        case .file(let c): c.filename
        case .gallery: "Bilder"
        case .location: "Standort"
        case .other(_, let body): UserIDText.shortening(body)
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
    /// The event's server time (ms), so the app can remove the push once it is read elsewhere
    /// (ReadPushes, ios#417).
    var eventTime: UInt64?

    func apply(to content: UNMutableNotificationContent) {
        if let senderID { content.userInfo[PushActions.senderKey] = senderID }
        if let eventTime { content.userInfo[PushActions.eventTimeKey] = NSNumber(value: eventTime) }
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
