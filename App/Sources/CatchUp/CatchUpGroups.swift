//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Aufholen, the stack** (hub#202, design C, Thorsten 2026-12-24: "Bei Catchup: Konzept C. Stapel.
// Aber in Version 1.2"). One group after the other: a room's own new posts, or one thread. What is
// new comes from the red dots alone (ChatNewsStore, hub#189): there is no second count here.
// Looking reads nothing; only "Gelesen" does, through the same ReadSender as every other reading.

import Foundation
import IBChatKit

/// One card of the stack: a room's own posts (`root` nil) or one thread.
@MainActor
struct CatchUpGroup: Hashable, Identifiable {
    let roomID: String
    let root: String?
    /// The newest post known in it, for the order.
    let newest: Date
    /// That post, when known: "Gelesen" without a loaded card reads up to it and no further.
    var newestID: String? = nil
    /// A place on Stumm: only these posts, the new ones that mean me, are on its card (nil: all).
    var mineOnly: Set<String>? = nil

    var id: ChatNewsStore.Place { .init(roomID: roomID, root: root) }
}

/// What the store says, as groups. Rooms set to "Aus" and hidden threads are left out: they show
/// their own dot, but count for nothing above them (C18), and the stack is above them.
enum CatchUpGroups {
    /// Where the stack looks.
    struct Places {
        /// With their own posts and their threads.
        var rooms: [String]
        /// Rooms without a tile or a row of their own: their threads alone. A new article in the Blog
        /// room is a post of it and marks nothing in the chat (C49).
        var threadsOf: Set<String> = []
    }

    @MainActor
    static func current(in store: ChatNewsStore, _ places: Places) -> [CatchUpGroup] {
        var groups: [CatchUpGroup] = []
        for id in places.rooms + places.threadsOf {
            guard let room = store.rooms[id], !leavesOut(room) else { continue }
            if places.threadsOf.contains(id) {
                // Only its threads, below.
            } else if room.step == .muted {
                if let group = mine(in: store, roomID: id, root: nil) { groups.append(group) }
            } else if hasOwnNews(room, in: store) {
                let newest = room.posts.max { $0.date < $1.date }
                groups.append(.init(roomID: id, root: nil, newest: newest?.date ?? .distantPast, newestID: newest?.id))
            }
            for root in store.threadsWithNews(roomID: id) {
                guard let thread = room.threads.first(where: { $0.root == root }) else { continue }
                if thread.step.step == .muted {
                    if let group = mine(in: store, roomID: id, root: root) { groups.append(group) }
                    continue
                }
                let newest = thread.replies.max { $0.date < $1.date }
                groups.append(.init(roomID: id, root: root, newest: newest?.date ?? .distantPast, newestID: newest?.id))
            }
        }
        // The newest first, as the Threads list orders threads with news.
        return groups.sorted { $0.newest == $1.newest ? $0.id.hashValue < $1.id.hashValue : $0.newest > $1.newest }
    }

    /// A room the member is not in is not in the stack (hub#202).
    @MainActor
    static func leavesOut(_ room: ChatNews.Room) -> Bool { !room.isMember }

    /// A place on Stumm, by itself or through its room (contract "Stumm / Normal / Folgen"), is in
    /// the stack only by the new posts that mean me, as "Für dich" counts them (C59, Thorsten
    /// 2026-12-24: "Trotzdem zeigen"), and its card shows those alone. Without one, or with
    /// "Erwähnungen und Antworten" off, it is not there. A thread let back into a muted room is
    /// in as any thread on Normal or Folgen.
    @MainActor
    static func mine(in store: ChatNewsStore, roomID: String, root: String?) -> CatchUpGroup? {
        let mine = store.newMine(roomID: roomID, root: root)
        guard let newest = mine.max(by: { $0.date < $1.date }) else { return nil }
        return .init(roomID: roomID, root: root, newest: newest.date, newestID: newest.id, mineOnly: Set(mine.map(\.id)))
    }

    /// The room's own posts, without its threads: new ones, or the room marked "ungelesen".
    @MainActor
    static func hasOwnNews(_ room: ChatNews.Room, in store: ChatNewsStore) -> Bool {
        if room.isMarkedUnread { return true }
        // Nil: news, but not all of it loaded yet.
        guard let count = store.newCount(roomID: room.id, root: nil) else { return true }
        return count > 0
    }

    /// The way in, as it stands. "Nichts Neues" only once the server has answered for everything: at
    /// the start, or without a connection, nobody can say it.
    @MainActor
    static func wayIn(_ store: ChatNewsStore, _ places: Places) -> CatchUpWayIn {
        if let summary = summary(current(in: store, places)) { return .news(summary) }
        return store.knowsAll && places.rooms.contains { store.rooms[$0] != nil } ? .nothing : .unknown
    }

    /// What is new: "3 Räume, 4 Threads". Nil when nothing is.
    @MainActor
    static func summary(_ groups: [CatchUpGroup]) -> String? {
        let rooms = Set(groups.filter { $0.root == nil }.map(\.roomID)).count
        let threads = groups.filter { $0.root != nil }.count
        var parts: [String] = []
        if rooms > 0 { parts.append(rooms == 1 ? "1 Raum" : "\(rooms) Räume") }
        if threads > 0 { parts.append(threads == 1 ? "1 Thread" : "\(threads) Threads") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// "Aufholen" in the hub and in the iPad's Foyer. It always has its place there (Thorsten 2026-12-28,
/// "Ja, immer zeigen"): coming and going with the news, it moved "Threads", "Direkt" and the rooms
/// under the finger (ios#639). Only with news does it open the stack.
enum CatchUpWayIn: Equatable {
    case news(String)
    case nothing
    /// Not answered yet: it claims neither.
    case unknown

    var hasNews: Bool { if case .news = self { true } else { false } }

    /// The line beside or under the name.
    var line: String? {
        switch self {
        case .news(let summary): summary
        case .nothing: "Nichts Neues"
        case .unknown: nil
        }
    }

    /// What VoiceOver reads.
    var spoken: String { "Aufholen, " + (line ?? "wird geladen") }
}

/// One walk through the stack, from opening it to closing it.
@MainActor
final class CatchUpWalk: ObservableObject {
    enum Outcome: Equatable { case read, leftUnread }

    /// The cards in the order they come; what arrives on the way goes to the end.
    @Published private(set) var groups: [CatchUpGroup]
    /// What was decided for each card before the current one.
    @Published private(set) var decisions: [Outcome] = []

    init(groups: [CatchUpGroup]) { self.groups = groups }

    var index: Int { decisions.count }
    var current: CatchUpGroup? { groups.indices.contains(index) ? groups[index] : nil }
    var isAtEnd: Bool { current == nil }
    /// The card behind the current one.
    var next: CatchUpGroup? { groups.indices.contains(index + 1) ? groups[index + 1] : nil }
    /// "3 von 7".
    var position: (number: Int, total: Int) { (min(index + 1, groups.count), groups.count) }
    var readCount: Int { decisions.filter { $0 == .read }.count }
    /// What stayed unread, in the stack's order, each once.
    var leftUnread: [CatchUpGroup] {
        var seen = Set<ChatNewsStore.Place>()
        return zip(groups, decisions).filter { group, outcome in
            outcome == .leftUnread && last(group.id)?.outcome == .leftUnread && seen.insert(group.id).inserted
        }.map(\.0)
    }

    func decide(_ outcome: Outcome) {
        guard current != nil else { return }
        decisions.append(outcome)
    }

    /// The store moved: a group with news that is not in the stack yet joins at the end. A group
    /// read on the way that has a newer post comes again; one left unread does not. A read one
    /// still listed is the store before its receipt: it does not come again.
    func update(with now: [CatchUpGroup]) {
        let waiting = Set(groups[index...].map(\.id))
        for group in now where !waiting.contains(group.id) {
            switch last(group.id) {
            case nil: groups.append(group)
            case let (decided, .read)? where group.newest > decided.newest: groups.append(group)
            default: break
            }
        }
    }

    /// Somebody was blocked or unblocked, here or on another device (ios#609): a card not decided yet
    /// goes where nothing new is left, the open one too, and one with news again comes at the end.
    func blockedChanged(_ now: [CatchUpGroup]) {
        let places = Set(now.map(\.id))
        let rest = groups[index...].filter { places.contains($0.id) }
        if rest.count < groups.count - index { groups = groups[..<index] + rest }
        update(with: now)
    }

    /// The latest decision for a place, nil when none was made.
    private func last(_ place: ChatNewsStore.Place) -> (group: CatchUpGroup, outcome: Outcome)? {
        Array(zip(groups, decisions)).last { $0.0.id == place }.map { ($0.0, $0.1) }
    }
}
