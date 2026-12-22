//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Unread room messages the SDK does not see (hub#148).

import Combine
import Foundation

/// **A new message behind a reaction, an edit or a thread reply still marks its room.** The SDK's
/// room list syncs only the newest event of each room. When that event is no room message, the
/// SDK counts 0 unread, whatever came before it, and the room had no mark until it was opened.
///
/// So for such a room the app asks the server for the latest events and this account's receipts,
/// in one answer (a sliding sync request of its own, without a position: the app's sync is
/// untouched), and decides itself (`unread`). The SDK's own way, automatic back-pagination, is
/// no way: it passes over a receipt that sits on a thread reply and then counts old messages, so
/// rooms read to the end showed up to 600 unread.
///
/// **In doubt no mark**: no receipt among the latest events, an error, no network.
enum HiddenNews {
    /// An event as the decision sees it.
    struct Event: Equatable {
        enum Kind: Equatable {
            /// A message in the room's own timeline.
            case message
            case threadReply
            /// A reaction or an edit of that event.
            case about(String)
            /// State, a redaction, a redacted message, a thread name.
            case other
        }

        let id: String
        let sender: String
        let date: Date
        let kind: Kind

        init(id: String, sender: String, date: Date, kind: Kind) {
            self.id = id
            self.sender = sender
            self.date = date
            self.kind = kind
        }

        init?(_ json: [String: Any]) {
            guard let id = json["event_id"] as? String, let type = json["type"] as? String else { return nil }
            self.id = id
            sender = json["sender"] as? String ?? ""
            date = Date(timeIntervalSince1970: ((json["origin_server_ts"] as? NSNumber)?.doubleValue ?? 0) / 1000)
            let relation = (json["content"] as? [String: Any])?["m.relates_to"] as? [String: Any]
            let target = relation?["event_id"] as? String
            let redacted = (json["unsigned"] as? [String: Any])?["redacted_because"] != nil
            if json["state_key"] != nil || redacted {
                kind = .other
            } else if let target, ["m.annotation", "m.replace"].contains(relation?["rel_type"] as? String) {
                kind = .about(target)
            } else if !Self.messageTypes.contains(type) {
                kind = .other
            } else {
                kind = relation?["rel_type"] as? String == "m.thread" ? .threadReply : .message
            }
        }

        /// What the SDK counts as unread too (`marks_as_unread`).
        private static let messageTypes: Set<String> = [
            "m.room.message", "m.room.encrypted", "m.sticker", "m.poll.start", "org.matrix.msc3381.poll.start",
            "m.poll.end", "org.matrix.msc3381.poll.end",
        ]
    }

    // MARK: The decision

    /// The times of the room messages this account has not read, newest first; empty for none and
    /// for "cannot tell". `events`: the room's latest, newest first, thread replies included.
    /// `receipts`: the events of this account's receipts for the room, main or unthreaded.
    ///
    /// The newest receipt decides, on whatever event it sits: one on a thread reply covers every
    /// room message before it. An own message, or an own reaction or edit on a room message,
    /// reads up to there as well, as the SDK has it. When neither is among the events, the older
    /// ones are not known, and nothing is marked.
    static func unread(newestFirst events: [Event], receipts: Set<String>, me: String) -> [Date] {
        let roomMessages = Set(events.filter { $0.kind == .message }.map(\.id))
        var unread: [Date] = []
        for event in events {
            if receipts.contains(event.id) { return unread }
            if event.sender == me {
                switch event.kind {
                case .message: return unread
                case .about(let target) where roomMessages.contains(target): return unread
                default: continue
                }
            }
            if event.kind == .message { unread.append(event.date) }
        }
        return []
    }

    // MARK: Which rooms

    /// The rooms whose newest event is no room message, with that event, from the answer the app
    /// has anyway (`ReadPushCounts.syncPath`: one timeline event per room).
    static func newestHidden(fromSync json: [String: Any]) -> [String: String] {
        let joined = (json["rooms"] as? [String: Any])?["join"] as? [String: Any] ?? [:]
        return joined.compactMapValues { value in
            let timeline = (value as? [String: Any])?["timeline"] as? [String: Any]
            guard let last = (timeline?["events"] as? [[String: Any]])?.last, let event = Event(last),
                  event.kind != .message else { return nil }
            return event.id
        }
    }

    // MARK: The request

    static let path = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync?timeout=0"
    /// The latest events asked for per room.
    static let limit = 100

    /// These rooms' latest events and receipts, nothing else. Its own `conn_id`, and no `pos`:
    /// each request starts afresh, beside the SDK's connection.
    static func body(rooms: [String]) -> Data? {
        let room: [String: Any] = ["required_state": [[String]](), "timeline_limit": limit]
        return try? JSONSerialization.data(withJSONObject: [
            "conn_id": "hidden-news",
            "room_subscriptions": Dictionary(uniqueKeysWithValues: Set(rooms).map { ($0, room) }),
            "extensions": ["receipts": ["enabled": true, "lists": [String](), "rooms": rooms] as [String: Any]],
        ] as [String: Any])
    }

    /// Per room the times of its unread messages, from the answer; rooms without any are left out.
    static func unread(fromAnswer json: [String: Any], me: String) -> [String: [Date]] {
        let extensions = json["extensions"] as? [String: Any]
        let receipts = (extensions?["receipts"] as? [String: Any])?["rooms"] as? [String: Any]
        var result: [String: [Date]] = [:]
        for (roomID, value) in json["rooms"] as? [String: Any] ?? [:] {
            let timeline = (value as? [String: Any])?["timeline"] as? [[String: Any]] ?? []
            let content = (receipts?[roomID] as? [String: Any])?["content"] as? [String: Any] ?? [:]
            let dates = unread(newestFirst: timeline.reversed().compactMap(Event.init), receipts: own(content, me: me), me: me)
            if !dates.isEmpty { result[roomID] = dates }
        }
        return result
    }

    /// This account's receipts that count for the room's timeline: unthreaded or "main", public
    /// or private. A thread's own receipt says nothing about the room.
    private static func own(_ content: [String: Any], me: String) -> Set<String> {
        Set(content.compactMap { eventID, types in
            let types = types as? [String: Any]
            let counts = ["m.read", "m.read.private"].contains { type in
                guard let receipt = (types?[type] as? [String: Any])?[me] as? [String: Any] else { return false }
                let thread = receipt["thread_id"] as? String
                return thread == nil || thread == "main"
            }
            return counts ? eventID : nil
        })
    }
}

/// Asks for the rooms `HiddenNews` is about, and keeps their marks until they are read.
///
/// **Beside the list, never before it** (hub#151): it starts from the server's counts, which come
/// after the rooms are on screen, asks a few rooms at a time, one request after the other, and
/// each room once per newest event, whatever the answer.
@MainActor
final class HiddenNewsFinder {
    /// Rooms per request.
    static let batch = 3

    private unowned let rooms: RoomListModel
    private let me: String
    private let send: @MainActor (Data) async throws -> Data
    /// Reads a room's receipts from the sync into `ReadState`, and asks it.
    private let refresh: @MainActor (String) async -> Void
    private let isUnread: @MainActor (String, Date) -> Bool

    /// The newest hidden events the server named last, by room.
    private var newest: [String: String] = [:]
    /// The event each room was asked for.
    private var asked: [String: String] = [:]
    private var queue: [String] = []
    private var worker: Task<Void, Never>?
    private var readCheck: Task<Void, Never>?
    private var readWatch: AnyCancellable?
    /// The unread messages found, by room.
    private var found: [String: [Date]] = [:]

    init(rooms: RoomListModel, me: String,
         send: @escaping @MainActor (Data) async throws -> Data,
         refresh: @escaping @MainActor (String) async -> Void = { await ReadState.shared.refresh(roomID: $0, root: nil) },
         isUnread: @escaping @MainActor (String, Date) -> Bool = { ReadState.shared.isUnread(roomID: $0, root: nil, date: $1) }) {
        self.rooms = rooms
        self.me = me
        self.send = send
        self.refresh = refresh
        self.isUnread = isUnread
        rooms.onUpdate = { [weak self] in self?.roomsMoved() }
        readWatch = ReadState.shared.$revision.dropFirst().removeDuplicates()
            .sink { [weak self] _ in self?.show() }
    }

    /// The server's answer with each room's newest event.
    func look(fromSync json: [String: Any]) {
        newest = HiddenNews.newestHidden(fromSync: json)
        ask()
        checkRead()
    }

    /// The room list moved: a room the server named may be in it only now, and the sync may have
    /// brought a receipt from another device.
    private func roomsMoved() {
        ask()
        checkRead()
    }

    private func ask() {
        guard rooms.hasLoaded else { return }
        let shown = rooms.rooms.filter { !rooms.hidden.contains($0.id) }
        for room in Self.toAsk(shown, newest: newest, asked: &asked) where !queue.contains(room) { queue.append(room) }
        guard worker == nil, !queue.isEmpty else { return }
        worker = Task { [weak self] in
            while let part = self?.nextBatch() { await self?.fetch(part) }
            self?.worker = nil
        }
    }

    /// The rooms to ask for now, each once per newest hidden event. A room the SDK counts messages
    /// in has its mark and is not asked for that event later either.
    nonisolated static func toAsk(_ rooms: [RoomSummary], newest: [String: String], asked: inout [String: String]) -> [String] {
        rooms.compactMap { room in
            guard let event = newest[room.id], asked[room.id] != event else { return nil }
            asked[room.id] = event
            return room.sdkUnread == 0 ? room.id : nil
        }
    }

    private func nextBatch() -> [String]? {
        guard !queue.isEmpty else { return nil }
        defer { queue.removeFirst(min(Self.batch, queue.count)) }
        return Array(queue.prefix(Self.batch))
    }

    private func fetch(_ part: [String]) async {
        guard let body = HiddenNews.body(rooms: part), let data = try? await send(body),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let unread = HiddenNews.unread(fromAnswer: json, me: me)
        for room in part { found[room] = unread[room] }
        show()
    }

    /// The marks follow the reading: this device's receipts at once, other devices' with the sync.
    private func show() {
        for (room, dates) in found {
            let left = dates.filter { isUnread(room, $0) }
            found[room] = left.isEmpty ? nil : left
        }
        rooms.hiddenUnread = found.mapValues(\.count)
    }

    /// Read elsewhere: the sync's receipts for the marked rooms, a moment after the last move.
    private func checkRead() {
        guard !found.isEmpty else { return }
        readCheck?.cancel()
        readCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            for room in self.found.keys.sorted() { await self.refresh(room) }
        }
    }
}
