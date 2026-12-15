//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Where a room or a thread opens (ios#416, rule 2 of the read-state rules): the reading position
// is the newest message this account has seen, which is its read receipt, so it is the same on
// every device and in the web chat. A room opens with the first unread message on top; with
// nothing unread, at the end, without "Zum Ende springen". Scrolling back and leaving is not
// remembered: a receipt never moves back (Thorsten, 2026-12-15, "bottom").
//
// It replaces the device-only ChatReadPositions (PR 48), which kept the message at the top of
// the screen per room in UserDefaults; `removeStoredPositions` clears what it left.
//
// Rooms ask the server before the screen opens: the receipts (main and unthreaded, public and
// private) from the SDK, then the messages after the newest of them (/context). A thread takes
// its first new reply from ChatThreadActivity (issue 240), by the same receipts.

import Foundation
import MatrixRustSDK

public final class ChatReadStart: @unchecked Sendable {
    public static let shared = ChatReadStart()

    private let lock = NSLock()
    /// Start messages being opened: the table puts these at the top of the screen, not the bottom
    /// where Element X puts a permalink.
    private var opening: Set<String> = []
    /// Start messages show no highlight ("what does the green mean?"); a search hit does.
    private var quiet: Set<String> = []
    /// Per room, the main-timeline events the reader's receipts named since the room opened.
    private var seen: [String: [String]] = [:]

    public init() { }

    /// UI and perf tests sign in as the same test accounts again and again, and a receipt one test
    /// left in a shared room (Allgemein) would open the next test's room in the middle, away from
    /// the messages it looks for (as the device-only positions did, PR 48). Test launches
    /// therefore open at the end unless they ask for this (ReadPositionUITests). Not behind DEBUG:
    /// ChatKit's Perf configuration has none, and only test launches set IPHONEBLOG_DEV_USER.
    nonisolated static let isOn: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["IPHONEBLOG_DEV_USER"] == nil || env["IPHONEBLOG_READ_START"] == "1"
    }()

    // MARK: Choosing the start

    /// One event after the receipt, as the server's /context gives it.
    public struct Event: Equatable, Sendable {
        public let id: String
        public let sender: String
        public let type: String
        /// `m.relates_to.rel_type`: a thread reply (`m.thread`) or an edit (`m.replace`) is not a
        /// message of the room's own timeline.
        public let relType: String?

        public init(id: String, sender: String, type: String, relType: String? = nil) {
            self.id = id
            self.sender = sender
            self.type = type
            self.relType = relType
        }

        static let messageTypes: Set<String> = ["m.room.message", "m.room.encrypted", "m.sticker",
                                                "m.poll.start", "org.matrix.msc3381.poll.start"]

        /// A message the room's timeline shows as a row of its own.
        var isMessage: Bool {
            Self.messageTypes.contains(type) && relType != "m.thread" && relType != "m.replace"
        }
    }

    /// The message the room opens on: the oldest message of someone else after the receipt, in
    /// the room's own timeline. A message of the reader's own reads everything before it (you
    /// read what you answered). Nil when nothing is unread: the room opens at the end.
    /// - Parameter events: the events after the receipt, oldest first.
    public static func firstUnread(after events: [Event], ownUserID: String) -> String? {
        var first: String?
        for event in events where event.isMessage {
            if event.sender == ownUserID {
                first = nil
            } else if first == nil {
                first = event.id
            }
        }
        return first
    }

    /// Of the events this account's receipts name, the newest by server time: the reading position.
    public static func newest(_ receipted: [(eventID: String, time: UInt64)]) -> String? {
        receipted.max { $0.time < $1.time }?.eventID
    }

    /// The first unread message of a room, asked of the server, or nil (nothing unread, no
    /// receipt, or no answer within `timeout`: the room then opens at the end).
    @MainActor
    public static func room(client: Client, roomID: String, ownUserID: String, timeout: Duration = .seconds(2)) async -> String? {
        guard isOn else { return nil }
        let lookup = Task { await lookUp(client: client, roomID: roomID, ownUserID: ownUserID) }
        let deadline = Task { try? await Task.sleep(for: timeout); lookup.cancel() }
        let result = await lookup.value
        deadline.cancel()
        return result
    }

    private static func lookUp(client: Client, roomID: String, ownUserID: String) async -> String? {
        guard let room = try? client.getRoom(roomId: roomID) else { return nil }
        var receipted = Set<String>()
        for thread in [ReceiptThread.main, .unthreaded] {
            for type in [ReceiptType.read, .readPrivate] {
                if let receipt = try? await room.loadUserReceipt(receiptType: type, thread: thread, userId: ownUserID) {
                    receipted.insert(receipt.eventId)
                }
            }
        }
        guard !receipted.isEmpty, !Task.isCancelled else { return nil }
        let contexts = await withTaskGroup(of: Context?.self) { group in
            for eventID in receipted {
                group.addTask { await context(client: client, roomID: roomID, eventID: eventID) }
            }
            var all: [Context] = []
            for await context in group { if let context { all.append(context) } }
            return all
        }
        guard let newest = newest(contexts.map { ($0.eventID, $0.time) }),
              let context = contexts.first(where: { $0.eventID == newest }) else { return nil }
        return firstUnread(after: context.after, ownUserID: ownUserID)
    }

    private struct Context {
        let eventID: String
        let time: UInt64
        let after: [Event]
    }

    /// The receipt's event and the messages after it (about 50; a room further behind opens on
    /// the oldest of these that is someone else's).
    private static func context(client: Client, roomID: String, eventID: String) async -> Context? {
        let filter = #"{"types":["m.room.message","m.room.encrypted","m.sticker","m.poll.start","org.matrix.msc3381.poll.start"]}"#
        let pathAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        guard let session = try? client.session(),
              let room = roomID.addingPercentEncoding(withAllowedCharacters: pathAllowed),
              let event = eventID.addingPercentEncoding(withAllowedCharacters: pathAllowed),
              let query = filter.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v3/rooms/\(room)/context/\(event)?limit=100&filter=\(query)") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONDecoder().decode(ContextResponse.self, from: data),
              let time = body.event?.origin_server_ts else { return nil }
        let after = (body.events_after ?? []).compactMap { raw -> Event? in
            guard let id = raw.event_id, let sender = raw.sender, let type = raw.type else { return nil }
            return Event(id: id, sender: sender, type: type, relType: raw.content?.relates_to?.rel_type)
        }
        return Context(eventID: eventID, time: time, after: after)
    }

    // swiftlint:disable identifier_name
    private struct ContextResponse: Decodable {
        struct Raw: Decodable {
            struct Content: Decodable {
                struct Relation: Decodable { let rel_type: String? }
                let relates_to: Relation?
                enum CodingKeys: String, CodingKey { case relates_to = "m.relates_to" }
            }
            let event_id: String?
            let sender: String?
            let type: String?
            let origin_server_ts: UInt64?
            let content: Content?
        }
        let event: Raw?
        let events_after: [Raw]?
    }
    // swiftlint:enable identifier_name

    // MARK: Opening

    /// The start message of a screen about to open: put at the top, without the "Lädt" toast or
    /// a highlight.
    func start(_ eventID: String?) -> String? {
        guard let eventID else { return nil }
        lock.lock()
        opening.insert(eventID)
        quiet.insert(eventID)
        lock.unlock()
        return eventID
    }

    /// A reply a link named, opened like a start message (no "Lädt" toast; the newest message if
    /// the event is gone) but highlighted.
    func link(_ eventID: String) -> String {
        lock.lock()
        opening.insert(eventID)
        lock.unlock()
        return eventID
    }

    /// Whether this focused event is a start message, which gets no highlight.
    func isQuiet(_ eventID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return quiet.contains(eventID)
    }

    func isOpening(_ eventID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return opening.contains(eventID)
    }

    /// The table scrolled to a start message; from now on the event is an ordinary one.
    func didOpen(_ eventID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return opening.remove(eventID) != nil
    }

    // MARK: Seen this visit (the Neu divider, ChatRoomCoordinator.moveFullyRead)

    /// A read receipt went out for this event (Element X's TimelineController).
    func noteSeen(room: String, thread: String?, event: String) {
        guard thread == nil else { return }
        lock.lock()
        defer { lock.unlock() }
        seen[room, default: []].append(event)
    }

    /// The events seen in the room since the last call.
    func takeSeen(room: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return seen.removeValue(forKey: room) ?? []
    }

    // MARK: Clean-up

    /// Removes the positions the device-only store (ChatReadPositions, up to ios#416) left in
    /// UserDefaults: `readpos.index` and one `readpos.<user>.<room>.<thread>` per room or thread.
    public static func removeStoredPositions(from defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: "readpos.index") != nil else { return }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("readpos.") {
            defaults.removeObject(forKey: key)
        }
    }
}
