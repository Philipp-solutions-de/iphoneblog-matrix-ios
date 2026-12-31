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
// Rooms ask before the screen opens: the read state (ChatKitReadState, the app's ReadState) reads
// the receipts the sync brought (main and unthreaded, public and private) and names the newest's
// event (ios#446: nothing here compares receipts), then the server gives the messages after it
// (/context). A thread takes its first new reply from ChatThreadActivity (issue 240), by the same
// read state.

import Foundation
import MatrixRustSDK

public final class ChatReadStart: @unchecked Sendable {
    public static let shared = ChatReadStart()

    private let lock = NSLock()
    /// Messages a screen is about to open on, without the "Lädt" toast.
    private var opening: Set<String> = []
    /// Of these, the first unread messages. Only they go to the top; a reply a link named is a
    /// jump like any other (ChatJump).
    private var unread: Set<String> = []
    /// The first unread messages screens are opening on, until the table knows that it stands
    /// there (settled). It asks again when the timeline changes in between, and that is no jump
    /// either. No clock ends this: on a busy device the second ask came more than a second later
    /// (ios#551). One per opening, as `opening` and `unread`: the start of a second room the app
    /// gets ready meanwhile ended the first room's opening, and its second ask went to the middle
    /// as a jump (ios#582).
    private var settling: Set<String> = []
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

    /// How long a room waits for its read position before it opens at the end (C23). A test that is
    /// about the position itself gives a busy machine longer; only test launches set DEV_USER.
    public nonisolated static let patience: Duration = {
        let env = ProcessInfo.processInfo.environment
        guard env["IPHONEBLOG_DEV_USER"] != nil, let seconds = env["IPHONEBLOG_READ_START_WAIT"].flatMap(Int.init) else { return .seconds(5) }
        return .seconds(seconds)
    }()

    // MARK: Choosing the start

    /// Where a room or a thread opens.
    public enum Start: Equatable, Sendable {
        /// The first new post: the last read one stands above it (C19).
        case at(String)
        /// Nothing new (C20).
        case end
        /// It could not be found out: at the end, where nothing is read by itself (C23).
        case notFound
    }

    /// One event after the receipt, as the server's /context gives it.
    public struct Event: Equatable, Sendable {
        public let id: String
        public let sender: String
        public let type: String
        /// `m.relates_to.rel_type`: a thread reply (`m.thread`) or an edit (`m.replace`) is not a
        /// message of the room's own timeline.
        public let relType: String?
        /// Its content is gone, and with it the thread it was in.
        public let isDeleted: Bool

        public init(id: String, sender: String, type: String, relType: String? = nil, isDeleted: Bool = false) {
            self.id = id
            self.sender = sender
            self.type = type
            self.relType = relType
            self.isDeleted = isDeleted
        }

        static let messageTypes: Set<String> = ["m.room.message", "m.room.encrypted", "m.sticker",
                                                "m.poll.start", "org.matrix.msc3381.poll.start"]

        /// A message the room's timeline shows as a row of its own.
        var isMessage: Bool {
            !isDeleted && Self.messageTypes.contains(type) && relType != "m.thread" && relType != "m.replace"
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

    /// Where a room opens: what the marks know (ChatNewsStore), else the server is asked. The room
    /// waits for the answer behind its spinner. Two round trips (the receipts, then /context) took
    /// more than 2 s on a slow network or a slow Mac (ios#535); 5 s gives them room, a fast network
    /// answers as before.
    @MainActor
    public static func room(client: Client, roomID: String, ownUserID: String, timeout: Duration = patience) async -> Start {
        guard isOn else { return .end }
        let asked = await ChatOpeningWait.start(limit: timeout, refresh: {
            await ChatReads.refresh(roomID: roomID, root: nil)
        }, known: { () -> Start? in
            // The first new post stays the first, whatever came after it. "Nothing new" can be old:
            // the app was away, and the end would then read what came meanwhile.
            guard case .firstNew(let eventID) = ChatNewsStore.shared.opening(roomID: roomID, root: nil) else { return nil }
            return .at(eventID)
        }, ask: { await lookUp(client: client, roomID: roomID, ownUserID: ownUserID) })
        return start(asked: asked ?? .notFound, known: ChatNewsStore.shared.sureOpening(roomID: roomID, root: nil))
    }

    // MARK: A late answer (ios#587)

    /// How long after it opened a room that did not find its place goes on asking: as long as a
    /// thread waits for a missing answer. Who read at the end for longer is not moved.
    public nonisolated static let lateLimit: Duration = .seconds(20)

    /// A room that opened at its end without its place asks again, past the patience of its opening.
    /// Nil: no answer within `limit`, or the room closed (the task is cancelled, and the lookup with it).
    @MainActor
    public static func late(client: Client, roomID: String, ownUserID: String, within limit: Duration) async -> Start? {
        guard isOn, limit > .zero else { return nil }
        let working = Task { await lookUp(client: client, roomID: roomID, ownUserID: ownUserID) }
        return await withTaskCancellationHandler {
            await ChatOpeningWait.answer(within: limit) { await working.value }
        } onCancel: {
            working.cancel()
        }
    }

    /// What a room that opened at its end without its place does when the answer comes.
    public enum Late: Equatable, Sendable {
        /// Nothing to do: no answer and the marks know no first new post either, or the reader has
        /// the list. "Zum ersten Neuen" stays. Marks that learned the first new post meanwhile count
        /// as the answer (`goes`), as the room's start trusts them.
        case stays
        /// Nothing is new after all: the button goes.
        case nothingNew
        /// To the first new post, once.
        case goes(String)
        /// The first new post already stands whole on screen: no move, the "Neu" line goes above it.
        case shows(String)
    }

    /// The marks are asked fresh at the moment of moving: another device may have read meanwhile,
    /// and the late answer then names an old post.
    /// - Parameters:
    ///   - mayMove: the room is in front, the app active, and the reader neither writes nor has
    ///     opened anything from it (the list's own touches are the visit rule's).
    ///   - isShown: whether a post stands whole on screen.
    public static func late(answer: Start?, known: ChatNews.Opening?, mayMove: Bool, isShown: (String) -> Bool) -> Late {
        let first: String
        if known == .end { return .nothingNew }
        if case .firstNew(let eventID) = known {
            first = eventID
        } else {
            switch answer {
            case .at(let eventID): first = eventID
            case .end: return .nothingNew
            case .notFound, nil: return .stays
            }
        }
        if isShown(first) { return .shows(first) }
        return mayMove ? .goes(first) : .stays
    }

    /// The server's answer counts; without one, what is known of the room.
    public static func start(asked: Start, known: ChatNews.Opening?) -> Start {
        asked == .notFound && known == .end ? .end : asked
    }

    @MainActor
    private static func lookUp(client: Client, roomID: String, ownUserID: String) async -> Start {
        await ChatReads.refresh(roomID: roomID, root: nil)
        guard let eventID = ChatReads.readEvent(roomID: roomID, root: nil) else {
            return await known(roomID: roomID, root: nil)
        }
        guard let after = await eventsAfter(client: client, roomID: roomID, eventID: eventID) else { return .notFound }
        if let start = found(firstUnread(after: after, ownUserID: ownUserID), known: ChatNewsStore.shared.opening(roomID: roomID, root: nil)) { return start }
        return await known(roomID: roomID, root: nil)
    }

    /// The events after the receipt can all be thread replies, with a new post behind them. Nil: the
    /// marks know of one and are still to load where it is.
    public static func found(_ firstUnread: String?, known: ChatNews.Opening?) -> Start? {
        firstUnread.map(Start.at) ?? (known == .loading ? nil : .end)
    }

    /// Without a receipt (nothing read here yet, or only by writing) the marks alone can tell; just
    /// after a launch they are still on their way.
    /// "Nothing new" from before the app was away does not count: the marks are waited for while they ask, and
    /// when that failed nobody knows (ios#630).
    /// - Parameter hasNews: the server has named new posts. Then "nothing new" does not count at all.
    @MainActor
    static func known(roomID: String, root: String?, hasNews: Bool = false) async -> Start {
        while !Task.isCancelled {
            let store = ChatNewsStore.shared
            store.complete(.init(roomID: roomID, root: root)) // asks once
            switch store.sureOpening(roomID: roomID, root: root) {
            case .firstNew(let eventID): return .at(eventID)
            case .end where !hasNews: return .end
            case nil where !hasNews && !store.isBehind && store.opening(roomID: roomID, root: root) == .end: return .notFound
            case .endReadingNothing: return .notFound
            case .end, .loading, nil: try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return .notFound
    }

    /// The first new post for the reader's tap, as soon as anybody knows it, at the latest when the marks have
    /// asked for all they lack. They say what they know only then, seconds later on a slow server; an open
    /// thread has its own answer long before (ios#626).
    /// - Parameter asking: the marks' requests. They go on when this is back earlier.
    @MainActor
    static func firstNew(in place: ChatNewsStore.Place, while asking: Task<Void, Never>) async -> String? {
        func known() -> String? {
            if case .firstNew(let eventID) = ChatNewsStore.shared.opening(roomID: place.roomID, root: place.root) { return eventID }
            return ChatMissingReplies.of(place)?.firstNew
        }
        while known() == nil, ChatVisits.shared.visits[place]?.rule.arrival == .fallback {
            if await ChatOpeningWait.answer(within: .milliseconds(100), { await asking.value }) != nil { break }
        }
        return known()
    }

    /// The messages after the receipt's event (about 50; a room further behind opens on the
    /// oldest of these that is someone else's).
    private static func eventsAfter(client: Client, roomID: String, eventID: String) async -> [Event]? {
        let filter = #"{"types":["m.room.message","m.room.encrypted","m.sticker","m.poll.start","org.matrix.msc3381.poll.start"]}"#
        guard let session = try? client.session(),
              let query = filter.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let request = MatrixREST.request(homeserver: client.homeserver(),
                                               path: "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/context/\(MatrixREST.segment(eventID))?limit=100&filter=\(query)",
                                               token: session.accessToken) else {
            return nil
        }
        guard let answer = try? await MatrixREST.send(request), answer.status == 200,
              let body = try? JSONDecoder().decode(ContextResponse.self, from: answer.data) else { return nil }
        return (body.events_after ?? []).compactMap { raw -> Event? in
            guard let id = raw.event_id, let sender = raw.sender, let type = raw.type else { return nil }
            return Event(id: id, sender: sender, type: type, relType: raw.content?.relates_to?.rel_type,
                         isDeleted: raw.unsigned?.redacted_because != nil)
        }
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
            let content: Content?
            struct Unsigned: Decodable {
                struct Redaction: Decodable {}
                let redacted_because: Redaction?
            }
            let unsigned: Unsigned?
        }
        let events_after: [Raw]?
    }
    // swiftlint:enable identifier_name

    // MARK: Opening

    /// The start message of a screen about to open: put at the top, without the "Lädt" toast.
    public func start(_ eventID: String?) -> String? {
        guard let eventID else { return nil }
        lock.lock()
        opening.insert(eventID)
        unread.insert(eventID)
        settling.remove(eventID)
        lock.unlock()
        return eventID
    }

    /// A reply a link named, opened like a start message (no "Lädt" toast; the newest message if
    /// the event is gone) but in the middle and lit up (ChatJump).
    public func link(_ eventID: String) -> String {
        lock.lock()
        opening.insert(eventID)
        settling.remove(eventID)
        lock.unlock()
        return eventID
    }

    func isOpening(_ eventID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return opening.contains(eventID)
    }

    /// The table goes to this message. True for the first unread message a screen opens on; once
    /// that is settled the event is an ordinary one, and going to it again is a jump.
    public func didOpen(_ eventID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        opening.remove(eventID)
        if unread.remove(eventID) != nil {
            settling.insert(eventID)
            return true
        }
        if settling.contains(eventID) { return true }
        // A jump to another message ends the openings (ChatJumpTests.testAJumpElsewhereEndsAnOpening).
        settling.removeAll()
        return false
    }

    /// The opening is over: the table has been told that it stands there, or the reader's finger
    /// is on the list.
    public func settled(_ eventID: String) {
        lock.lock()
        defer { lock.unlock() }
        settling.remove(eventID)
    }

    func isSettling(_ eventID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return settling.contains(eventID)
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
