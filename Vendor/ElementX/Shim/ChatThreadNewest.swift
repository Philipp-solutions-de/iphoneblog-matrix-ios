//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The newest reply of each thread in "Threads" (ios#575). The SDK's list is wrong about it twice,
// and a thread just read dropped far down the list:
// - The newest reply on a page from the server gets the time of the thread's first message
//   (matrix-rust-sdk caps a bundled event's time there), so an old thread stood where it began.
// - Every reply that reaches the app takes the newest one's place, an old one that loads with an
//   earlier page of the room too.
// Every reply passes through the list's updates, so the newest is kept here, and its time is looked
// up (ChatThreadTimes). Tested in AppTests (ChatThreadNewestTests).

import Foundation
import MatrixRustSDK

/// One room's threads, over all of its lists.
@MainActor
final class ChatThreadNewest {
    /// A deleted reply gives its place back to the one before it.
    private static let kept = 5

    private let now: () -> Date
    /// By root, the newest reply first.
    private var replies: [String: [ThreadListItemEvent]] = [:]
    /// By root, the reply whose time the list does not say, and when the list named it.
    private(set) var undated: [String: (reply: String, since: Date)] = [:]

    init(now: @escaping () -> Date = { .now }) { self.now = now }

    func take(_ updates: [ThreadListUpdate]) {
        for update in updates {
            switch update {
            case .append(let values), .reset(let values): values.forEach(take)
            case .pushFront(let value), .pushBack(let value), .insert(_, let value), .set(_, let value): take(value)
            case .clear, .popFront, .popBack, .remove, .truncate: break
            }
        }
    }

    func take(_ item: ThreadListItem) {
        guard var reply = item.latestEvent else { return }
        let root = item.rootEvent.eventId, known = replies[root] ?? [], open = undated[root]
        let same = known.first { $0.eventId == reply.eventId }
        if reply.timestamp > item.rootEvent.timestamp {
            if let open, open.reply == reply.eventId || Self.date(reply) >= open.since {
                undated[root] = nil
            } else if let open, var first = known.first(where: { $0.eventId == open.reply }) {
                // An old one: the one without a time is newer.
                first.timestamp = max(first.timestamp, reply.timestamp)
                put(first, root: root)
            }
        } else if let same {
            // Again, edited or with its writer's name: what is known of its time stays.
            reply.timestamp = same.timestamp
        } else {
            // From a page of the server, for which it is the newest: at least as new as those known.
            reply.timestamp = max(reply.timestamp, known.first?.timestamp ?? 0)
            undated[root] = (reply.eventId, now())
        }
        put(reply, root: root)
    }

    private func put(_ reply: ThreadListItemEvent, root: String) {
        var known = (replies[root] ?? []).filter { $0.eventId != reply.eventId }
        let isOpen = undated[root]?.reply == reply.eventId
        let index = isOpen ? 0 : known.firstIndex { $0.timestamp <= reply.timestamp && $0.eventId != undated[root]?.reply }
        known.insert(reply, at: index ?? known.endIndex)
        replies[root] = Array(known.prefix(Self.kept))
    }

    /// The times the list does not say, from somewhere else; nil where that does not know either.
    /// Whether it helped.
    @discardableResult
    func learn(_ time: (_ root: String, _ reply: String) -> Date?) -> Bool {
        var isNew = false
        for (root, open) in undated {
            guard let date = time(root, open.reply) else { continue }
            undated[root] = nil
            isNew = true
            guard var reply = replies[root]?.first(where: { $0.eventId == open.reply }) else { continue }
            reply.timestamp = UInt64(max(0, date.timeIntervalSince1970 * 1000).rounded())
            put(reply, root: root)
        }
        return isNew
    }

    /// The reply's time; nil while it is not known.
    func date(_ reply: String, root: String) -> Date? {
        guard undated[root]?.reply != reply else { return nil }
        return replies[root]?.first { $0.eventId == reply }.map(Self.date)
    }

    /// Where the thread stands; nil while that is not known.
    func date(_ item: ThreadListItem) -> Date? {
        guard undated[item.rootEvent.eventId] == nil else { return nil }
        let item = corrected(item)
        return Self.date(item.latestEvent ?? item.rootEvent)
    }

    private static func date(_ event: ThreadListItemEvent) -> Date { Date(timeIntervalSince1970: TimeInterval(event.timestamp) / 1000) }

    /// The item with its newest reply. Where every known one is deleted the last stays: when the
    /// next one was written is not known here. The same for one by a person this account blocked.
    func corrected(_ item: ThreadListItem, deleted: Set<String> = [], blocked: Set<String> = []) -> ThreadListItem {
        take(item)
        guard let known = replies[item.rootEvent.eventId] else { return item }
        var item = item
        item.latestEvent = known.first { !deleted.contains($0.eventId) && !blocked.contains($0.sender) } ?? known.first
        return item
    }
}

/// The times of the newest replies for one of the SDK's lists: from the red dots' data where they
/// know the reply, else from the server's own list, 100 threads a request (ChatThreadRoots.Page).
/// That one is asked only while somebody looks at "Threads" (ChatThreadPager.load).
@MainActor
final class ChatThreadTimes {
    private let newest: ChatThreadNewest
    private let known: (_ root: String, _ reply: String) -> Date?
    private let fetch: (_ from: String?) async -> ChatThreadRoots.Page?
    /// Whether the rows may move now; else the times wait for the next `learn`.
    private let isCalm: () -> Bool
    /// The server's list so far, where it goes on, and how many of its threads were read.
    private var listed: [String: Date] = [:]
    private var from: String?
    private var read = 0
    private var isAtEnd = false

    init(_ newest: ChatThreadNewest, known: @escaping (_ root: String, _ reply: String) -> Date?,
         fetch: @escaping (_ from: String?) async -> ChatThreadRoots.Page?, isCalm: @escaping () -> Bool = { true }) {
        self.newest = newest
        self.known = known
        self.fetch = fetch
        self.isCalm = isCalm
    }

    /// The SDK's list holds these now.
    func took(_ items: [ThreadListItem]) {
        items.forEach(newest.take)
        learn()
    }

    /// Whether it helped.
    @discardableResult
    func learn() -> Bool { newest.learn(time) }

    private func time(_ root: String, _ reply: String) -> Date? { known(root, reply) ?? listed[root] }

    /// Whether a request could help. Both lists have the same order: no thread of ours is further
    /// down than ours are many.
    func isMissing(_ items: [ThreadListItem]) -> Bool {
        guard !isAtEnd, read <= items.count else { return false }
        let roots = Set(items.map(\.rootEvent.eventId))
        return newest.undated.contains { roots.contains($0.key) && time($0.key, $0.value.reply) == nil }
    }

    /// Without an answer the next call asks again.
    func load(_ items: [ThreadListItem]) async {
        while isMissing(items), let page = await fetch(from) {
            listed.merge(page.threads.mapValues(\.last)) { _, new in new }
            read += page.threads.count
            from = page.next
            isAtEnd = page.next == nil
        }
        if isCalm() { learn() }
    }

    /// From the top again.
    func restart() {
        listed = [:]
        from = nil
        read = 0
        isAtEnd = false
    }
}
