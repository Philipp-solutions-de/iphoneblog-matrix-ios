import Combine
import Foundation
import IBChatKit
import MatrixRustSDK
import OSLog

/// **One receipt lookup** (ios#412): `ReadState` answers "read up to here" for @Mentions, Für dich
/// and the thread lists. It reads this account's receipts from the SDK's store, which the sync
/// fills, and asks the server an event's time once.
extension ChatSession {
    func attachReadState() {
        // Kept across launches, so that a push's button knows them too (ReceiptRule).
        sharedRoomsWatch = $oneRooms.combineLatest(rooms.$channelIDs).receive(on: RunLoop.main).sink { [weak self] list, channels in
            guard !list.isEmpty || !channels.isEmpty else { return }
            let known = channels.union(list.map(\.id)).union([self?.blogRoomID].compactMap { $0 })
            if SharedStorage.sharedRooms != known { SharedStorage.sharedRooms = known }
        }
        // What a receipt says itself: its time stands in for an event the server no longer has.
        var sent: [String: Date] = [:]
        ReadState.shared.signIn(userID: userID, receipts: { [weak self] roomID, thread in
            guard let self, let room = try? client.getRoom(roomId: roomID) else { return [] }
            let receiptThread: ReceiptThread = switch thread {
            case .main: .main
            case .unthreaded: .unthreaded
            case .thread(let root): .thread(threadRootEventId: root)
            }
            var events: [String] = []
            for type in [ReceiptType.read, .readPrivate] {
                if let receipt = try? await room.loadUserReceipt(receiptType: type, thread: receiptThread, userId: userID) {
                    events.append(receipt.eventId)
                    sent[receipt.eventId] = receipt.receipt.timestamp.map { Date(timeIntervalSince1970: Double($0) / 1000) }
                }
            }
            return events
        }, eventTime: { [weak self] roomID, eventID in
            guard let self else { return nil }
            // The receipt on the join of a room not read yet (InviteReceipts): the marks know its time.
            if let room = ChatNewsStore.shared.rooms[roomID], room.joinEvent == eventID, let joined = room.joined { return joined }
            do {
                let data = try await api("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/event/\(MatrixREST.segment(eventID))")
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                return (json?["origin_server_ts"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            } catch {
                return MatrixREST.status(of: error) == 404 ? sent[eventID] : nil
            }
        })
    }
}

/// **What the timelines saw, and the menus' "gelesen"** (ios#551): all of it through ReadSender.
extension ChatSession {
    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool) {
        Task {
            await news.sender.read(.seen(eventID, root: threadRootEventID), roomID: roomID,
                                   date: ReadState.shared.knownDate(eventID: eventID), isPrivate: isPrivate)
            // Before the server has answered for the room, the rule does not know what stands
            // behind the post.
            if threadRootEventID == nil, ChatNewsStore.shared.mark(roomID: roomID) == nil {
                await catchUpMainReceipt(roomID: roomID, eventID: eventID, isPrivate: isPrivate)
            }
        }
    }

    func markRead(_ reading: ChatNews.Reading, roomID: String, newest: (eventID: String, date: Date)?) {
        Task { await news.sender.read(reading, roomID: roomID, newest: newest) }
    }

    /// A room's menu: all of it read, or the "ungelesen" flag.
    func markRoom(_ roomID: String, unread: Bool) {
        if unread { Task { await forYou.setRoomMark(roomID, marked: true) } } else { markRead(.room, roomID: roomID, newest: nil) }
    }

    /// Opening a room marked "ungelesen" takes the mark away, one the sync has not told of included.
    func didOpenRoom(roomID: String, isMarkedUnread: Bool) {
        Task { await roomMarks.open(roomID, isMarked: isMarkedUnread) }
    }

    /// "Alles gelesen" for the rooms: each one with its threads.
    func markAllRoomsRead() {
        for room in oneRooms where !room.locked { markRead(.room, roomID: room.id, newest: nil) }
    }

    func send(_ receipt: ChatNews.Receipt, roomID: String, isPrivate: Bool) async throws {
        guard let room = try client.getRoom(roomId: roomID) else { throw URLError(.resourceUnavailable) }
        let thread: ReceiptThread = switch receipt.scope {
        case .main: .main
        case .unthreaded: .unthreaded
        case .thread(let root): .thread(threadRootEventId: root)
        }
        let rule = ReceiptRule.receipt(in: roomID, thread: thread, isPrivate: isPrivate)
        try await room.sendSingleReceipt(receiptType: rule.type, thread: rule.thread, eventId: receipt.eventID)
    }

    /// The server answered and will answer the same next time.
    nonisolated static func isRefusal(_ error: Error) -> Bool {
        guard case ClientError.MatrixApi(_, let code, _, _) = error else { return false }
        return ["M_INVALID_PARAM", "M_NOT_FOUND", "M_FORBIDDEN", "M_BAD_JSON", "M_UNRECOGNIZED"].contains(code)
    }
}

/// **Hidden events at the room's end.** A room push rule set to "notify" matches every event in the
/// room, a reaction's redaction included, and the server counts it as a notification that no
/// timeline ever shows, so no receipt reaches it: a room kept 1 on the server, and with it the app
/// icon's badge. So the receipt goes on the newest event of the room's own timeline when everything
/// after the message read is hidden: redactions, reactions, edits, state, thread names. It is the
/// room's own receipt, never one for everything: that would read thread replies nobody saw (C12).
extension ChatSession {
    func catchUpMainReceipt(roomID: String, eventID: String, isPrivate: Bool) async {
        guard let data = try? await api("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/messages?dir=b&limit=30"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chunk = json["chunk"] as? [[String: Any]],
              let main = UnthreadedReceipt.mainTarget(read: eventID, newestFirst: chunk.map(UnthreadedReceipt.Event.init)),
              main != eventID, let ts = chunk.first(where: { $0["event_id"] as? String == main })?["origin_server_ts"] as? Double else { return }
        await news.sender.read(.seen(main, root: nil), roomID: roomID, date: Date(timeIntervalSince1970: ts / 1000), isPrivate: isPrivate)
    }
}

/// The rule for the unthreaded receipt, apart so a unit test can hold it.
enum UnthreadedReceipt {
    struct Event: Equatable {
        let id: String
        /// Shown as its own row somewhere: a message in the room or in a thread, a poll, a sticker.
        let isVisible: Bool
        /// Where the server files it, as far as the event shows: "main" for a room message, a
        /// redaction (it carries no relation) or a state event; a root for a thread reply; nil
        /// for a reaction or edit, which goes with the event it relates to (`relatesTo`).
        let thread: String?
        let relatesTo: String?

        init(id: String, isVisible: Bool, thread: String? = "main", relatesTo: String? = nil) {
            self.id = id
            self.isVisible = isVisible
            self.thread = thread
            self.relatesTo = relatesTo
        }

        init(_ json: [String: Any]) {
            id = json["event_id"] as? String ?? ""
            let type = json["type"] as? String ?? ""
            let relation = (json["content"] as? [String: Any])?["m.relates_to"] as? [String: Any]
            let kind = relation?["rel_type"] as? String
            let hidden = json["state_key"] != nil
                || type == "m.room.redaction" || type == "m.reaction" || type == ThreadNames.eventType
                || kind == "m.replace" || kind == "m.annotation"
            isVisible = !hidden
            switch kind {
            case "m.thread":
                thread = relation?["event_id"] as? String
                relatesTo = nil
            case "m.annotation", "m.replace":
                thread = nil
                relatesTo = relation?["event_id"] as? String
            default:
                // A redaction of a redacted reaction keeps no relation either; the server files
                // a redaction under "main".
                thread = type == "m.reaction" ? nil : "main"
                relatesTo = nil
            }
        }
    }

    /// The newest hidden event after the message read that the server files under "main", for
    /// the main receipt; the message read itself when there is none. nil when an unseen message
    /// is newer. A reaction or edit counts only when the event it relates to is a room message
    /// in sight; one on a thread reply belongs to that thread, and a main receipt on it is a 400.
    static func mainTarget(read: String, newestFirst: [Event]) -> String? {
        guard target(read: read, newestFirst: newestFirst) != nil else { return nil }
        let byID = Dictionary(newestFirst.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for event in newestFirst {
            if event.id == read { return read }
            if event.thread == "main" { return event.id }
            if event.thread == nil, let parent = event.relatesTo, byID[parent]?.thread == "main" { return event.id }
        }
        return read
    }

    /// The event the unthreaded receipt goes on, given the one the reader's room timeline read
    /// up to and the room's newest events, newest first: the newest event, when nothing between
    /// it and the one read is a visible message; nil when an unseen message is newer, or the
    /// one read is not among them.
    static func target(read: String, newestFirst: [Event]) -> String? {
        guard let newest = newestFirst.first else { return nil }
        for event in newestFirst {
            if event.id == read { return newest.id }
            if event.isVisible { return nil }
        }
        return nil
    }
}
