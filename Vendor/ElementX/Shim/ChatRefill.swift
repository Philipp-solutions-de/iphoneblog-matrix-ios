//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A timeline the SDK empties and fills anew** (ios#616, ios#619, ios#627). When the account's block list
// changes, here or on another device, the SDK forgets every room's events and starts each open timeline from
// nothing. The posts come back a page at a time, each under a new row ID. For the list that was another
// timeline: empty for a second or two, then its newest page, the reader's place gone, and whatever hangs on a
// row gone with it.
//
// So the list is not told. The rows it has stay until as many are loaded again as it had, and a post keeps the
// row it had. Then the new list takes over, and only what is really gone goes: the blocked person's posts,
// which leave as soon as the app knows whom they are from.
//
// Only while somebody watches the timeline. One nobody has open is empty until it is opened, as before.

import Foundation
import MatrixRustSDK

@MainActor
final class ChatRefill {
    /// The rows the list had, while they stand in for those not loaded again yet. No post still being sent:
    /// those the SDK keeps.
    private var held: [TimelineItemProxy] = []
    /// What a post's row was called before the timeline was emptied.
    private var rowIDs: [String: TimelineItemIdentifier.UniqueID] = [:]
    /// What the timeline itself has.
    private(set) var loaded: [TimelineItemProxy] = []
    /// What the list shows.
    private(set) var shown: [TimelineItemProxy] = []

    private var isAroundAPost = false
    /// The timeline has nothing from before, or from after, what is loaded.
    private var hasStart = false, hasEnd = false

    /// Whose posts go at once. The app can hear of a block before the timeline has its posts again.
    var isBlocked: @MainActor (String) -> Bool = { ChatNewsStore.shared.ignored.contains($0) }

    /// The timeline has changed.
    /// - Parameters:
    ///   - wasEmptied: all it had went, also when others came in the same step.
    ///   - isWatched: somebody has the timeline open.
    ///   - isAroundAPost: a timeline around one post comes back as it began, which can be less than it had. In
    ///     the others, posts that come in the same step are a gap's other side, and the list has to show it.
    /// - Returns: whether posts have to be loaded again.
    func changed(to items: [TimelineItemProxy], wasEmptied: Bool, isWatched: Bool, isAroundAPost: Bool) -> Bool {
        loaded = items
        var asks = false
        if wasEmptied, shown.contains(where: { $0.postID != nil }) {
            rowIDs = Dictionary(shown.compactMap { item in item.postID.flatMap { id in item.rowID.map { (id, $0) } } }, uniquingKeysWith: { a, _ in a })
            if isWatched, isAroundAPost || !items.contains(where: { $0.postID != nil }) {
                held = shown.filter { !$0.isBeingSent }
                (hasStart, hasEnd) = (false, false)
                self.isAroundAPost = isAroundAPost
                asks = true
            }
        }
        if isHolding, !lacksOlder, !lacksNewer { held = [] }
        shown = isHolding ? standIn() : named(items)
        return asks
    }

    /// Old rows still stand in for posts that are not loaded again.
    var isHolding: Bool { !held.isEmpty }

    /// How many posts are to come.
    var count: Int { held.count { $0.postID != nil } }

    /// Whether posts from before those loaded so far are still missing. The oldest one may be the blocked
    /// person's and never come: then one from before it says that the way there is loaded. A list that showed the
    /// room's beginning waits for that too: without it the list ends lower for a moment, and slides there.
    var lacksOlder: Bool {
        guard !hasStart, let oldest = held.first(where: { $0.postID != nil }) else { return false }
        if held.contains(where: \.isBeginning), !loaded.contains(where: \.isBeginning) { return true }
        return !loaded.contains { $0.postID == oldest.postID || $0.postID != nil && $0.sent < oldest.sent }
    }

    /// The same for those after them. Only around a post: all other timelines come back from their end on.
    var lacksNewer: Bool {
        guard isAroundAPost, !hasEnd, let newest = held.last(where: { $0.postID != nil }) else { return false }
        return !loaded.contains { $0.postID == newest.postID || $0.postID != nil && $0.sent > newest.sent }
    }

    var hasPosts: Bool { loaded.contains { $0.postID != nil } }

    /// There is no more to come in this direction.
    func reached(start: Bool) {
        if start { hasStart = true } else { hasEnd = true }
        if !lacksOlder, !lacksNewer { finish() }
    }

    /// The list shows what is loaded.
    func finish() {
        held = []
        shown = named(loaded)
    }

    /// Each post in the row it had.
    private func named(_ items: [TimelineItemProxy]) -> [TimelineItemProxy] {
        guard !rowIDs.isEmpty else { return items }
        return items.map { item in
            guard case .event(let event) = item, let id = item.postID, let rowID = rowIDs[id], rowID != event.id.uniqueID else { return item }
            return .event(EventTimelineItemProxy(item: event.item, uniqueID: rowID))
        }
    }

    /// The old rows, each as it is now if it is loaded again, and below them what is new or on its way.
    private func standIn() -> [TimelineItemProxy] {
        let items = named(loaded)
        let current = Dictionary(items.compactMap { item in item.postID.map { ($0, item) } }, uniquingKeysWith: { _, b in b })
        let known = Set(held.compactMap(\.postID)), newest = held.last { $0.postID != nil }?.sent ?? 0
        let stays = held.filter { item in
            guard case .event(let event) = item, !event.item.isOwn else { return true }
            return !isBlocked(event.item.sender)
        }
        return stays.map { item in item.postID.flatMap { current[$0] } ?? item }
            + items.filter { item in item.isBeingSent || item.postID.map { !known.contains($0) && item.sent >= newest } == true }
    }
}

private extension TimelineItemProxy {
    /// A post the server has.
    var postID: String? {
        if case .event(let event) = self { event.id.eventID } else { nil }
    }

    var isBeingSent: Bool {
        if case .event(let event) = self { event.id.eventID == nil } else { false }
    }

    /// "Dies ist der Anfang von …"
    var isBeginning: Bool {
        if case .virtual(.timelineStart, _) = self { true } else { false }
    }

    var rowID: TimelineItemIdentifier.UniqueID? {
        if case .event(let event) = self { event.id.uniqueID } else { nil }
    }

    /// To the millisecond.
    var sent: UInt64 {
        if case .event(let event) = self { event.item.timestamp } else { 0 }
    }
}
