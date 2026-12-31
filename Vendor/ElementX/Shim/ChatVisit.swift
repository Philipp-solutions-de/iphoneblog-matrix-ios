//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **One visit to a room or a thread** (ios#551): from which moment, and for which posts, being on
// screen means read. A receipt reads everything before it, so none goes out before the place the
// screen opens on is reached, and none for a post whose end nobody saw. The table only says what
// is on screen; which posts are new is ChatNews' business, sending is ReadSender's.

import Combine
import SwiftUI
import UIKit

/// The rule, apart from any view.
public nonisolated struct ChatVisitRule: Equatable, Sendable {
    /// A post's row in screen coordinates.
    public nonisolated struct Row: Equatable, Sendable {
        public let id: String
        public let bottom: CGFloat

        public init(id: String, bottom: CGFloat) {
            self.id = id
            self.bottom = bottom
        }
    }

    /// What one look at the resting list gives.
    public nonisolated struct Look: Equatable, Sendable {
        /// The posts seen, newest first: the new ones among them light up.
        public var seen: [String] = []
        /// The post to read up to.
        public var reads: String?
        /// The post to go to instead of reading: more came than fits on the screen.
        public var goesTo: String?
        /// The first new post, found only now that it is on screen.
        public var startsAt: String?

        public init(seen: [String] = [], reads: String? = nil, goesTo: String? = nil, startsAt: String? = nil) {
            self.seen = seen
            self.reads = reads
            self.goesTo = goesTo
            self.startsAt = startsAt
        }

        /// The posts to read up to: in a thread its first post too, where that is on screen. It belongs
        /// to the room, so a receipt on a reply says nothing about it (C14, ios#668).
        public func postsRead(inThread root: String?) -> [String] {
            guard let reads else { return [] }
            guard let root, root != reads, seen.contains(root) else { return [reads] }
            return [reads, root]
        }
    }

    public private(set) var arrival: ChatNews.Arrival
    /// The post the screen is on its way to. Nothing is read until it stands there.
    public private(set) var target: String?
    /// The post it reached: a list that shows it after a swap stands in its place.
    private var place: String?
    /// The timeline was swapped, or the reader asked for the end: the list has no place yet.
    private var isSwapped = false
    /// The post the reader left for the end: its landing can still be told, and counts no more.
    private var dropped: String?
    /// The reader's own way to the end. Without a known place only that reads (C23).
    private enum Way {
        case none
        /// They moved the list, and its end stayed in sight: a way only where it cannot go out of sight
        /// (`staysInSight`), which shows once the list rests.
        case dragged
        /// They had the end out of sight since. Where it is on screen again, they went there.
        case gone
        /// "Zum Ende springen" was tapped, and the list is not there yet.
        case underWay
    }

    private var way = Way.none
    /// Something else than the reader put the end out of sight, and it ends there. Bringing it back is no
    /// way to it; only going further away is.
    private var pushedTo: CGFloat?
    /// The end was read, and the list has all that came since: what else it lacks was read with it.
    public private(set) var followsEnd = false
    /// The newest post when the finger came down: one that comes in below it moves nobody.
    public private(set) var endAtTouch: String?
    private var hasLeft = false
    /// The reader moved the list since the last look.
    private var hasMoved = false
    public private(set) var isAtEnd = false
    /// The list was put at this post, and nobody moved it since. Also while its landing is not told yet:
    /// what comes in meanwhile would take the list along (ios#597).
    public func staysAt(_ post: String) -> Bool { (target == nil || target == post) && !isSwapped && !hasScrolled && !hasLeft }

    /// The reader moved the list, or asked for its end, since their way last began anew.
    public var hasScrolled: Bool { way != .none }

    /// With the newest post on screen: the reader went there. A tug at a list that stands at its end
    /// is no way to it (C23, hub#203). Only where the end cannot go out of sight (`isWhole`) is a
    /// scroll enough.
    public func wentToEnd(isWhole: Bool = false) -> Bool {
        switch way {
        case .none: false
        case .dragged: isWhole
        case .gone, .underWay: true
        }
    }

    /// The end went out of sight, and the reader moved the list.
    private mutating func leftEnd() {
        if way == .dragged { way = .gone }
    }

    /// What the reader did before says nothing about the list as it is now: a jump takes it elsewhere,
    /// missing replies are filled in, or the server has answered.
    /// - Parameter keepsButton: "Zum Ende springen" goes on.
    private mutating func startsAnew(keepsButton: Bool = false) {
        if way != .underWay || !keepsButton { way = .none }
    }

    /// Neither moved by the reader nor sent elsewhere by them, also while it still loads.
    public private(set) var isUntouched = true

    /// The newest post when the list last stood at its end and was read there: what is new since
    /// then comes after it. The marks take a moment to hear of the reading.
    public private(set) var readAtEnd: String?
    /// How far the reader has got: the newest post read here last, also while the marks have not heard, or
    /// where their own scroll on from a search result or a link rested. New posts passed after that came unseen.
    public private(set) var reached: String?
    /// The posts on screen at the last look.
    private var lastSeen: Set<String> = []

    public init(arrival: ChatNews.Arrival = .readPosition, target: String? = nil) {
        self.arrival = arrival
        self.target = target
    }

    /// The screen is asked to show this post.
    public mutating func goes(to post: String, as arrival: ChatNews.Arrival) {
        self.arrival = arrival
        target = post
        place = nil
        dropped = nil
        isUntouched = true
        startsAnew()
        isAtEnd = false
        pushedTo = nil
    }

    /// The list stands at this post.
    public mutating func landed(on post: String) {
        guard target == nil || target == post, !isSwapped || post != dropped else { return }
        target = nil
        place = post
        isSwapped = false
    }

    /// The list rests here, and nobody told of a landing. The timeline around a post becomes the live
    /// one as soon as its end is reached, and the word of the landing can get lost in that. The post
    /// in sight is the landing.
    public mutating func stands(at rows: [Row], visible: ClosedRange<CGFloat>) {
        if let target, Self.seen(rows, visible).contains(target) { landed(on: target) }
    }

    /// Whose end shows, newest first.
    private static func seen(_ rows: [Row], _ visible: ClosedRange<CGFloat>) -> [String] {
        rows.filter { visible.contains($0.bottom) }.map(\.id)
    }

    /// The post cannot be found: the list stays at the end, where the reader did not go.
    public mutating func gaveUp() {
        guard target != nil else { return }
        target = nil
        isSwapped = false
        startsAnew()
        arrival = .fallback
    }

    /// Nobody knows where the new posts begin: the list stays, and only its end reads (C23).
    public mutating func cannotTell() {
        guard target == nil else { return }
        arrival = .fallback
        followsEnd = false
        startsAnew(keepsButton: true)
    }

    /// The same while no answer comes, told at every look. Only the first one forgets the scroll: what
    /// the reader does after it is their own way, also over several rests.
    public mutating func hasNoAnswer() {
        if arrival != .fallback { cannotTell() }
    }

    /// Replies are filled in after the answer, and still nobody knows where the new ones begin: a scroll
    /// from before says nothing about them. Who asked for the end is still on the way there.
    public mutating func grewLate() {
        if arrival == .fallback { cannotTell() }
    }

    /// The answer came after all, and nothing is new: no place to look for any more.
    public mutating func hasNothingNew() {
        guard arrival == .fallback, target == nil else { return }
        arrival = .readPosition
    }

    /// Replies were filled in: a scroll from before says nothing about them, not even at the end.
    public mutating func grew() {
        followsEnd = false
        startsAnew()
    }

    /// A finger came down on the list; to be told after `scrolled`.
    /// - Parameters:
    ///   - end: the newest post there is; nil: the timeline does not reach the end.
    ///   - endBottom: where it ends now.
    public mutating func touches(end: String?, endBottom: CGFloat? = nil, visible: ClosedRange<CGFloat>? = nil) {
        endAtTouch = end
        if end == nil { leftEnd() }
        // Out of sight before the first look at it there.
        if isAtEnd, let endBottom, let visible, Self.isOutOfSight(endBottom, visible) { isPushed(to: endBottom) }
    }

    /// The finger moves the list, or it still runs from that.
    /// - Parameters:
    ///   - endBottom: where the post of `endAtTouch` ends now.
    ///   - overscroll: how far the list is pulled past its oldest post; it springs back from there.
    public mutating func moves(endBottom: CGFloat, overscroll: CGFloat, visible: ClosedRange<CGFloat>) {
        let bottom = endBottom - max(0, overscroll)
        guard hasScrolled, Self.isOutOfSight(bottom, visible) else { return }
        isAtEnd = false
        if isTheReaders(bottom) { leftEnd() }
    }

    private mutating func isPushed(to bottom: CGFloat) { pushedTo = max(pushedTo ?? bottom, bottom) }

    /// The end out of sight there is the reader's doing: a line further than something else had put it.
    private func isTheReaders(_ endBottom: CGFloat) -> Bool { pushedTo.map { endBottom > $0 + Self.line } ?? true }

    private static let line: CGFloat = 24

    /// More than a line below the edge. Less can be the list settling by itself, and a tug right after
    /// that is no way to the end.
    private static func isOutOfSight(_ bottom: CGFloat, _ visible: ClosedRange<CGFloat>) -> Bool { bottom > visible.upperBound + line }

    /// The end of a place that fits on the screen, or is less than a line taller, cannot go out of
    /// sight, however far the reader scrolls.
    /// - Parameters:
    ///   - endBottom: where the newest post ends now.
    ///   - left: how far the list can still move towards its oldest post.
    public static func staysInSight(endBottom: CGFloat, left: CGFloat, visible: ClosedRange<CGFloat>) -> Bool {
        !isOutOfSight(endBottom + max(0, left), visible)
    }

    /// The app or the network was away: posts may be missing now between the end that was read and those
    /// that come.
    /// - Parameter mayMove: what comes now may move the list, but only one that stood at its end.
    public mutating func fellBehind(mayMove: Bool = true) {
        followsEnd = false
        if mayMove { isUntouched = isAtEnd && !hasMoved }
    }

    /// The reader moved the list: where it rests now is where they look, unless it still loads
    /// towards its place.
    public mutating func scrolled() {
        switch way {
        case .none: way = .dragged
        case .underWay: way = .gone
        case .dragged, .gone: break
        }
        hasMoved = true
        isUntouched = false
        guard target == nil else { return }
        isSwapped = false
        dropped = nil
    }

    /// A finger moves the list, which showed these rows. With the post it was to go to among them it
    /// had arrived, also when nobody told of that yet.
    public mutating func scrolled(from rows: [Row], visible: ClosedRange<CGFloat>) {
        stands(at: rows, visible: visible)
        scrolled()
    }

    /// The reader asked for the end ("Zum Ende springen"): that is where the list goes now, also when
    /// nobody told of its landing yet. Nothing is read until it is there. Like a scroll, it is their
    /// own way there (C31).
    public mutating func goesToEnd() {
        dropped = target ?? place
        target = nil
        place = nil
        isSwapped = true
        isAtEnd = false
        way = .underWay
        pushedTo = nil
        isUntouched = false
        hasLeft = true
    }

    /// The list was put at the post it opens on.
    public mutating func placed() { hasLeft = false }

    /// The table put the list at its newest post when a timeline came. After the room's first posts
    /// that is the reader's doing (a message sent from a timeline around another post: `leaves`);
    /// with the room's first posts it is not, and an untouched list stays untouched (ios#587).
    public mutating func putAtNewest(hadMessages: Bool) {
        if hadMessages { leaves() } else { isPut() }
    }

    /// The table, not the reader, put the list at its end: no way of theirs there (B12), and the
    /// list has left nothing.
    public mutating func isPut() {
        if way == .gone { way = .dragged }
        pushedTo = nil
    }

    /// The list goes somewhere else because the reader asked for it, without a finger on it. Only
    /// "Zum Ende springen" makes that their way to the end; a message of their own does not.
    public mutating func leaves() {
        if way == .gone { way = .dragged }
        // Not pushed: the way back from there is the reader's.
        isAtEnd = false
        pushedTo = nil
        hasLeft = true
        isUntouched = false
    }

    /// The posts changed; to be told before the next look. After a swap (`isSwapping`), or a gap
    /// that took away everything on screen, the list has no place until it lands somewhere. Without
    /// any posts it is only being built again.
    public mutating func timeline(holds posts: Set<String>, isSwapping: Bool) {
        let isGone = !posts.isEmpty && !lastSeen.isEmpty && !isAtEnd && lastSeen.isDisjoint(with: posts)
        if isSwapping || isGone { isSwapped = true }
        // Replaced by newer ones, with who knows what in between.
        if !isSwapping, !posts.isEmpty, let readAtEnd, !posts.contains(readAtEnd) { followsEnd = false }
    }

    /// - Parameters:
    ///   - rows: the posts with a row on screen, newest first.
    ///   - visible: what the bars leave of the screen.
    ///   - newest: the newest post there is; nil while the timeline does not reach the end.
    ///   - firstNew: the oldest new post there is, on screen or above it.
    ///   - isWhole: the end `staysInSight`, and nothing is missing.
    ///   - lacksNothing: all that is new is in the list, from `firstNew` to its end.
    ///   - isWriting: the list stays where it is, and what came stays new (ios#611).
    public mutating func look(rows: [Row], visible: ClosedRange<CGFloat>, newest: String?, firstNew: String? = nil, isWhole: Bool = false,
                              lacksNothing: Bool = false, isWriting: Bool = false) -> Look {
        guard target == nil, !rows.isEmpty else { return Look() }
        let seen = Self.seen(rows, visible)
        let atEnd = newest != nil && seen.contains { $0 == newest }
        if isSwapped {
            guard atEnd || place.map(seen.contains) == true else { return Look() }
            isSwapped = false
            dropped = nil
        }
        let stood = isAtEnd, isTouched = hasMoved, isPlaceKnown = arrival != .fallback, isAskedFor = way == .underWay
        let isFirstLook = lastSeen.isEmpty
        lastSeen = Set(seen)
        isAtEnd = atEnd
        if atEnd {
            if way == .underWay { way = .gone }
            pushedTo = nil
        } else if let newest {
            // It rests with the end out of sight. By the reader's own move, or were posts that came in, or
            // the list itself, what pushed it there?
            let bottoms = [endAtTouch ?? newest, newest].map { id in rows.first { $0.id == id }?.bottom ?? .infinity }
            if isTouched, Self.isOutOfSight(bottoms[0], visible), isTheReaders(bottoms[0]) {
                leftEnd()
                pushedTo = nil
            } else if stood || pushedTo != nil {
                isPushed(to: bottoms[1])
            }
        } else if isTouched {
            leftEnd()
        }
        hasMoved = false
        // The place was not found, and here is all that is new: seen like anywhere else (C31). Or the reader
        // scrolled up to where it begins: from there on, what they see is read (hub#203, B22).
        var startsAt: String?
        if arrival == .fallback, atEnd ? !wentToEnd(isWhole: isWhole) : lacksNothing && newest != nil, let firstNew, seen.contains(firstNew) {
            arrival = .readPosition
            startsAt = firstNew
        }
        guard ChatNews.reads(after: arrival, isAtEnd: atEnd, hasScrolled: wentToEnd(isWhole: isWhole)) else {
            // Read once they are at the end (C26), which a timeline around a post does not know it has: the live
            // one takes over there (ios#569).
            if isTouched, arrival == .search { reached = seen.first ?? reached }
            return Look(seen: seen)
        }
        // The list stood at its end and followed it: what lies above the screen came unseen.
        if atEnd, stood, isPlaceKnown || !isTouched, newest != readAtEnd, let firstNew, !seen.contains(firstNew) {
            // A finger was on the list, or someone writes: it stays, and they stay new. "Zum ersten Neuen" shows
            // the way (A5).
            guard !isTouched, !isWriting else {
                cannotTell()
                return Look(seen: seen)
            }
            goes(to: firstNew, as: .readPosition)
            return Look(goesTo: firstNew)
        }
        // Nobody moved the list, and it has passed new posts: more came in below, or rows changed their height.
        // They were not on screen, so nothing is read, wherever it stands now. Nor, at the first look, by a move
        // that never took the end out of sight, unless the list had landed at its place (ios#630).
        let isUnseen = isFirstLook && place == nil && (!atEnd || !wentToEnd(isWhole: isWhole))
        if !stood || !atEnd, !isTouched || isUnseen, !isAskedFor, isPlaceKnown, let firstNew, !rows.contains(where: { $0.id == firstNew }),
           place.map(seen.contains) != true {
            guard atEnd, isUntouched, !isWriting else {
                cannotTell()
                return Look(seen: seen)
            }
            goes(to: firstNew, as: .readPosition)
            return Look(goesTo: firstNew)
        }
        reached = seen.first ?? reached
        if atEnd {
            arrival = .readPosition
            if newest != readAtEnd { followsEnd = true }
            readAtEnd = newest
            // Read, the way there is used up: what comes next needs its own.
            if way == .gone { way = .dragged }
        }
        return Look(seen: seen, reads: seen.first, startsAt: startsAt)
    }
}

/// How long a screen waits before it opens.
public enum ChatOpeningWait {
    /// Where it opens: what is known after a short look at the receipts, else what the server says.
    /// Nil: no answer in time.
    public static func start<Start: Sendable>(quick: Duration = .seconds(1), limit: Duration = .seconds(5),
                                              refresh: @escaping @MainActor () async -> Void, known: @MainActor () -> Start?,
                                              ask: @escaping @MainActor () async -> Start) async -> Start? {
        // The marks can know a first new post that another device has read meanwhile.
        _ = await answer(within: quick, refresh)
        if let known = known() { return known }
        return await answer(within: limit - quick, ask)
    }

    /// The answer, or nil when it takes longer, whether or not the work notices that it is cancelled.
    public static func answer<Answer: Sendable>(within limit: Duration, _ work: @escaping @MainActor () async -> Answer) async -> Answer? {
        let first = First<Answer>()
        return await withCheckedContinuation { continuation in
            first.continuation = continuation
            let working = Task { first.resume(await work()) }
            Task {
                try? await Task.sleep(for: limit)
                working.cancel()
                first.resume(nil)
            }
        }
    }

    /// The first of the two to come.
    private final class First<Answer: Sendable> {
        var continuation: CheckedContinuation<Answer?, Never>?

        func resume(_ answer: Answer?) {
            continuation?.resume(returning: answer)
            continuation = nil
        }
    }

    /// Until the next try to look at a list that is not in sight: nil once its screen is gone, whose
    /// return starts a new look.
    public nonisolated static func pause(round: Int, isInWindow: Bool) -> Duration? {
        if round < 150 { return .milliseconds(200) }
        return isInWindow ? .seconds(1) : nil
    }
}

/// Back in front, or the network back: what came meanwhile arrives in small parts, and each part
/// would fit on the screen. Nothing counts as seen until all of it is here.
public nonisolated struct ChatCatchUp: Equatable, Sendable {
    private var since: ContinuousClock.Instant?
    /// The app or the network was away, and nothing was looked at since. The marks can have their answer
    /// before the first look, and the list still has only a part (ios#597).
    private var wasAway: Bool
    /// It took too long; no more waiting until the next time.
    private var isOver = false

    public init(wasAway: Bool = false) { self.wasAway = wasAway }

    /// - Parameters:
    ///   - isBehind: the marks have not been asked since.
    ///   - holdsNewest: the list has the newest post the marks know.
    public mutating func isWaiting(isBehind: Bool, holdsNewest: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        if !isBehind, since == nil { isOver = false }
        guard isBehind || wasAway || since != nil, !isOver else { return false }
        wasAway = false
        let start = since ?? now
        since = start
        if isBehind || !holdsNewest, start.duration(to: now) < .seconds(10) { return true }
        isOver = isBehind
        since = nil
        return false
    }
}

// MARK: - The table

/// The open rooms' and threads' visits: how each was opened, and its "Neu" line.
@MainActor
public final class ChatVisits: ObservableObject {
    public static let shared = ChatVisits()

    public struct Visit: Equatable {
        public var rule: ChatVisitRule
        /// The first new post when the screen opened: the "Neu" line stands above it for the whole visit.
        public var firstNew: String?
        /// The post that could not be shown: the table no longer waits for it.
        var lost: String?
        /// The post the reader left for the end while it still loaded: it no longer moves the list.
        var late: String?
        var asked = ContinuousClock.now
        /// The post the room went to by itself (a late answer, ios#587); nil once the reader sends it
        /// somewhere. A failure of that move says nothing: the reader asked for nothing.
        var wentByItself: String?
        /// The post that a move by itself could not load: it does not try that one again. Another one it
        /// does: an open thread goes to the first new reply each time the app comes back (ios#564).
        var failedByItself: String?
    }

    /// The table changes these while SwiftUI updates it, so the views hear of it a turn later.
    public private(set) var visits: [ChatNewsStore.Place: Visit] = [:] {
        didSet {
            guard !isTelling, visits != oldValue else { return }
            isTelling = true
            DispatchQueue.main.async { [self] in
                isTelling = false
                objectWillChange.send()
            }
        }
    }

    private var isTelling = false
    /// The "Neu" line belongs somewhere else now, or a message was deleted (`ChatDeletedReplies`): the
    /// timeline builds its rows again.
    let lineMoved = PassthroughSubject<ChatNewsStore.Place, Never>()
    /// How an open screen goes to one of its posts.
    var ways: [ChatNewsStore.Place: @MainActor (String) -> Void] = [:]
    /// Whether someone writes there: the list does not go away by itself then (ios#611).
    var writes: [ChatNewsStore.Place: @MainActor () -> Bool] = [:]
    /// Whether a post stands whole on the place's screen (ios#587: a late answer then moves nothing).
    var shows: [ChatNewsStore.Place: @MainActor (String) -> Bool?] = [:]

    /// The number and the first new post need all that is new, so it is asked for.
    /// - Parameter request: the post a search hit, a link or a notification is about to show.
    func open(_ place: ChatNewsStore.Place, start: ChatReadStart.Start, request: ChatFocusRequests.Request? = nil) {
        var rule = switch start {
        case .at(let eventID): ChatVisitRule(target: eventID)
        case .end: ChatVisitRule()
        case .notFound: ChatVisitRule(arrival: .fallback)
        }
        if let request { rule = ChatVisitRule(arrival: request.arrival, target: request.eventID) }
        visits[place] = Visit(rule: rule, firstNew: start.eventID)
        ChatNewsStore.shared.complete(place)
    }

    func close(_ place: ChatNewsStore.Place) {
        visits[place] = nil
        ways[place] = nil
        writes[place] = nil
        shows[place] = nil
    }

    func goes(_ place: ChatNewsStore.Place, to eventID: String, as arrival: ChatNews.Arrival) {
        guard var visit = visits[place] else { return }
        visit.rule.goes(to: eventID, as: arrival)
        visit.lost = nil
        visit.wentByItself = nil
        visit.late = nil
        visit.asked = .now
        let isMoving = arrival == .readPosition && visit.firstNew != eventID
        if isMoving { visit.firstNew = eventID }
        visits[place] = visit
        if isMoving { DispatchQueue.main.async { [self] in lineMoved.send(place) } }
    }

    /// A late answer names the first new post (ios#564, ios#587): the list goes there once, the way
    /// "Zum ersten Neuen" does, while the reader has not touched it. Asked when it moves, not when
    /// the lookup began: a tap on the button meanwhile has already taken it there.
    /// - Parameter arrivals: how the list must have come where it stands for this to move it.
    /// - Returns: false when the reader has the list or writes; then it stays where they keep it.
    func goesLate(_ place: ChatNewsStore.Place, to eventID: String, from arrivals: [ChatNews.Arrival]) -> Bool {
        guard let visit = visits[place] else { return true }
        if visit.firstNew == eventID, visit.rule.arrival != .fallback { return true }
        guard visit.rule.isUntouched, arrivals.contains(visit.rule.arrival), visit.failedByItself != eventID,
              writes[place]?() != true else { return false }
        _ = ChatReadStart.shared.start(eventID)
        goes(place, to: eventID, as: .readPosition)
        visits[place]?.wentByItself = eventID
        ways[place]?(eventID)
        return true
    }

    /// The timeline could not load around the post a room went to (the network, or the post is gone):
    /// the place is unknown again, so the room gives the post up at once. It stays at its end, only
    /// the end reads, and "Zum ersten Neuen" is back (C23). Before, nobody gave up until the
    /// patience ran out, 20 s, and the button was gone meanwhile (ios#587).
    /// - Returns: whether to say it failed: yes when the reader asked for the move (the button, a
    ///   link), no when the room went by itself.
    @discardableResult
    func failedToGo(roomID: String, to eventID: String) -> Bool {
        let places = visits.filter { $0.key.roomID == roomID && $0.value.rule.target == eventID }.map(\.key)
        var bySelf = false
        for place in places {
            if visits[place]?.wentByItself == eventID {
                bySelf = true
                visits[place]?.failedByItself = eventID
            }
            visits[place]?.wentByItself = nil
            gaveUp(place, on: eventID)
        }
        return !bySelf
    }

    /// "Zum Ende springen".
    func goesToEnd(_ place: ChatNewsStore.Place, isLoaded: (String) -> Bool) {
        guard var visit = visits[place] else { return }
        if let target = visit.rule.target, !isLoaded(target) { visit.late = target }
        visit.rule.goesToEnd()
        visits[place] = visit
    }

    /// The first new post was found after the room had opened without it: the "Neu" line goes there.
    func starts(_ place: ChatNewsStore.Place, at eventID: String) {
        guard visits[place] != nil, visits[place]?.firstNew != eventID else { return }
        visits[place]?.firstNew = eventID
        DispatchQueue.main.async { [self] in lineMoved.send(place) }
    }

    /// Still loading towards it: it is not lost yet.
    func isLoading(_ place: ChatNewsStore.Place) { visits[place]?.asked = .now }

    func cameLate(_ place: ChatNewsStore.Place, _ eventID: String) {
        if visits[place]?.late == eventID { visits[place]?.late = nil }
    }

    func gaveUp(_ place: ChatNewsStore.Place, on eventID: String) {
        guard var visit = visits[place], visit.rule.target == eventID else { return }
        visit.rule.gaveUp()
        visit.lost = eventID
        visits[place] = visit
    }

    /// Changes the rule.
    func change<T>(_ place: ChatNewsStore.Place, _ change: (inout ChatVisitRule) -> T) -> T? {
        guard var rule = visits[place]?.rule else { return nil }
        let old = rule, result = change(&rule)
        if rule != old { visits[place]?.rule = rule }
        return result
    }

    /// The post the "Neu" line stands above; nil: none. `visits[place] == nil`: nobody decided.
    func line(in place: ChatNewsStore.Place) -> String? {
        // Out of sight, news belongs to the next look at it.
        if ChatKitReads.isOnScreen?(place.roomID, place.root) == false,
           case .firstNew(let eventID) = ChatNewsStore.shared.opening(roomID: place.roomID, root: place.root) {
            visits[place]?.firstNew = eventID
        }
        return visits[place]?.firstNew
    }
}

extension ChatReadStart.Start {
    var eventID: String? {
        if case .at(let eventID) = self { eventID } else { nil }
    }
}

/// The table's side of a visit: looks once the list rests, lights up what is new, and says what
/// to read.
@MainActor
final class ChatVisit {
    private weak var tableView: UITableView?
    private weak var controller: TimelineTableViewController?
    private let coordinator: TimelineViewRepresentable.Coordinator
    private let item: @MainActor (IndexPath) -> RoomTimelineItemViewState?
    private let bars: @MainActor () -> (top: CGFloat, bottom: CGFloat)

    private var looking: Task<Void, Never>?
    private var again = false
    private var flash = ChatNewsFlash()
    /// The message the last timeline had been put at: no landing in the next one.
    private var oldFocus: String?
    private var growth: AnyCancellable?
    /// The first new message the list was put at.
    private var start: String?
    /// The same, until the reader moves the list or sends it elsewhere. Another timeline of the room that takes
    /// over by itself changes nothing about it (`ChatPlace.start`).
    private(set) var standsAt: String?
    private var catchUp = ChatCatchUp()
    private var leaving: AnyCancellable?
    private var moving: AnyCancellable?
    private var uncovered: AnyCancellable?
    /// Says so when the room shows no message (hub#251).
    let emptyRoom: ChatEmptyRoomWatch

    /// Without a sign of loading, a post asked for is lost after this.
    private static let patience = Duration.seconds(20)

    init(tableView: UITableView, controller: TimelineTableViewController, coordinator: TimelineViewRepresentable.Coordinator,
         item: @escaping @MainActor (IndexPath) -> RoomTimelineItemViewState?,
         bars: @escaping @MainActor () -> (top: CGFloat, bottom: CGFloat)) {
        self.tableView = tableView
        self.controller = controller
        self.coordinator = coordinator
        self.item = item
        self.bars = bars
        emptyRoom = ChatEmptyRoomWatch(tableView: tableView, controller: controller, coordinator: coordinator, item: item, bars: bars)
        if let place { ChatVisits.shared.shows[place] = { [weak self] in self?.shows($0) } }
        // Told before the rows follow: a thread's card that appears now makes its row taller.
        growth = ChatNewsStore.shared.objectWillChange.sink { [weak self] in
            self?.holdStart()
            self?.lookForStart()
        }
        leaving = ChatNewsStore.shared.fellBehind.sink { [weak self] in self?.catchUp = ChatCatchUp(wasAway: true) }
        // While it moves, not only where it rests: a quick flick up and back is a way to the end too.
        moving = tableView.publisher(for: \.contentOffset).sink { [weak self] _ in
            guard let self, let tableView = self.tableView, tableView.isTracking || tableView.isDecelerating else { return }
            moves()
        }
        // The banner above the input field goes, or the keyboard: what it covered is on screen now, though the
        // list has not moved (ios#610). The table is upside down: its top inset is what is covered below.
        uncovered = tableView.publisher(for: \.contentInset).map(\.top).removeDuplicates()
            .scan((old: CGFloat(0), new: CGFloat(0))) { ($0.new, $1) }
            .filter { $0.new < $0.old }
            .receive(on: DispatchQueue.main) // the inset is set while SwiftUI updates
            .sink { [weak self] _ in self?.look() }
        #if DEBUG
        ChatRowTrace.start(table: { [weak self] in self?.tableView }) { [weak self] in
            guard let self, let tableView = self.tableView else { return nil }
            return tableView.visibleCells.compactMap { cell in
                tableView.indexPath(for: cell).flatMap { self.item($0)?.identifier.eventID }.map { ($0, cell) }
            }
        }
        #endif
    }

    /// The list was put at the first new message.
    func starts(at eventID: String) {
        (start, standsAt) = (eventID, eventID)
        guard let place else { return }
        _ = ChatVisits.shared.change(place) { $0.placed() }
    }

    /// The list goes elsewhere, as the reader asked: nothing takes it back.
    func leaves() {
        standsAt = nil
        guard let place else { return }
        _ = ChatVisits.shared.change(place) { $0.leaves() }
    }

    /// The table put the list at its newest post when a timeline came (`ChatVisitRule.putAtNewest`).
    func putAtNewest(hadMessages: Bool) {
        guard let place else { return }
        _ = ChatVisits.shared.change(place) { $0.putAtNewest(hadMessages: hadMessages) }
    }

    /// The first new message stays where the room opened on it until the reader moves the list. The
    /// last read message above it can come later than it: then there was no room left for that one.
    private func holdStart() {
        guard let place, let first = ChatVisits.shared.visits[place]?.firstNew, isAtStart(first, place) else { return }
        Task { [weak self] in
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, isAtStart(first, place) else { return }
                controller?.settleStart(eventID: first)
            }
        }
    }

    /// The room opened without its place: the marks can learn the first new post while the list rests.
    private func lookForStart() {
        guard let place, ChatVisits.shared.visits[place]?.rule.arrival == .fallback else { return }
        look()
    }

    private func isAtStart(_ first: String, _ place: ChatNewsStore.Place) -> Bool {
        start == first && ChatVisits.shared.visits[place]?.rule.staysAt(first) == true && tableView?.isTracking == false
    }

    /// Media and pinned timelines are no visit: they read nothing.
    private var place: ChatNewsStore.Place? {
        let state = coordinator.context.viewState
        return switch state.timelineKind {
        case .live, .detached: .init(roomID: state.roomID, root: nil)
        case .thread(let root): .init(roomID: state.roomID, root: root)
        default: nil
        }
    }

    // MARK: What the table tells

    /// Whether the finger took the end out of sight; looks only until it did.
    private func moves() {
        guard let tableView, let controller, let place, let rule = ChatVisits.shared.visits[place]?.rule,
              rule.hasScrolled, !rule.wentToEnd(), let end = rule.endAtTouch, let bottom = bottom(of: end, tableView, controller) else { return }
        let overscroll = tableView.contentOffset.y - oldest(tableView)
        let visible = visible(controller)
        _ = ChatVisits.shared.change(place) {
            $0.moves(endBottom: bottom, overscroll: overscroll, visible: visible)
        }
    }

    /// Where a post ends, on screen or not.
    private func bottom(of eventID: String, _ tableView: UITableView, _ controller: TimelineTableViewController) -> CGFloat? {
        let paths = (0..<tableView.numberOfSections).lazy.flatMap { section in
            (0..<tableView.numberOfRows(inSection: section)).lazy.map { IndexPath(row: $0, section: section) }
        }
        guard let path = paths.first(where: { self.item($0)?.identifier.eventID == eventID }) else { return nil }
        return tableView.convert(tableView.rectForRow(at: path), to: controller.view).maxY
    }

    /// All there is stands on the screen, or all but less than a line, and nothing is missing.
    /// - Parameter endBottom: where the newest post ends; nil: not on screen.
    private func isWhole(_ tableView: UITableView, _ controller: TimelineTableViewController, _ place: ChatNewsStore.Place,
                         endBottom: CGFloat?, visible: ClosedRange<CGFloat>) -> Bool {
        guard let endBottom, controller.isLive, controller.paginationState.backward == .endReached, !ChatMissingReplies.lacks(place) else { return false }
        return ChatVisitRule.staysInSight(endBottom: endBottom, left: oldest(tableView) - tableView.contentOffset.y, visible: visible)
    }

    /// The offset at which the list stands at its oldest post.
    private func oldest(_ tableView: UITableView) -> CGFloat {
        let inset = tableView.adjustedContentInset
        return max(-inset.top, tableView.contentSize.height - tableView.bounds.height + inset.bottom)
    }

    func scrolled() {
        standsAt = nil
        guard let place, let tableView, let controller, let rule = ChatVisits.shared.visits[place]?.rule else { return }
        let (rows, visible) = onScreen(tableView, controller)
        _ = ChatVisits.shared.change(place) { $0.scrolled(from: rows.map(\.row), visible: visible) }
        touches(controller, place)
        if let target = rule.target, ChatVisits.shared.visits[place]?.rule.target == nil { arrived(at: target, as: rule.arrival) }
    }

    /// The timeline around a post the reader has left for the end came only now: to the end again.
    func isLate(_ eventID: String) -> Bool {
        guard let place, ChatVisits.shared.visits[place]?.late == eventID else { return false }
        coordinator.send(viewAction: .scrolledToFocussedItem)
        coordinator.send(viewAction: .scrollToBottom)
        // The table may have asked twice in this turn.
        DispatchQueue.main.async { ChatVisits.shared.cameLate(place, eventID) }
        return true
    }

    private func touches(_ controller: TimelineTableViewController, _ place: ChatNewsStore.Place) {
        let end = newest(controller)
        guard end != nil || !controller.isLive else { return } // nothing there yet
        let bottom = tableView.flatMap { table in end.flatMap { bottom(of: $0, table, controller) } }, visible = visible(controller)
        _ = ChatVisits.shared.change(place) { $0.touches(end: end, endBottom: bottom, visible: visible) }
        moves()
    }

    /// Something moved. A timeline just swapped loses its place here, at once; the look comes later.
    func look() {
        emptyRoom.wake()
        guard let place, let controller else { return }
        let posts = Set(controller.timelineItemsDictionary.values.compactMap(\.identifier.eventID))
        if controller.isSwitchingTimelines {
            oldFocus = controller.focussedEvent.flatMap { $0.appearance == .hasAppeared ? $0.eventID : nil }
        }
        _ = ChatVisits.shared.change(place) { $0.timeline(holds: posts, isSwapping: controller.isSwitchingTimelines) }
        holdStart()
        again = true
        guard looking == nil else { return }
        looking = Task { [weak self] in
            while let self, again {
                again = false
                await waitAndLook()
            }
            self?.looking = nil
        }
    }

    private func waitAndLook() async {
        // The screen may still slide in, and a place may still load.
        for round in 0... {
            guard let before = tableView?.contentOffset.y,
                  let pause = ChatOpeningWait.pause(round: round, isInWindow: tableView?.window != nil) else { return }
            try? await Task.sleep(for: pause)
            guard let tableView, let controller, let place, let visit = ChatVisits.shared.visits[place] else { return }
            guard tableView.contentOffset.y == before, !tableView.isTracking, !tableView.isDecelerating else { continue }
            guard UIApplication.shared.applicationState == .active else { return } // looked at again when it is
            guard ChatKitReads.isOnScreen?(place.roomID, place.root) ?? true, tableView.window != nil else { continue }

            if let focus = controller.focussedEvent, focus.eventID != visit.lost {
                guard focus.appearance == .hasAppeared else { giveUpIfLost(place, visit); continue }
                if focus.eventID != oldFocus || visit.rule.target == focus.eventID { land(on: focus.eventID, place: place) }
            }
            // Back on the live timeline the focus is gone; the post can stand in plain sight.
            if controller.focussedEvent == nil, controller.isLive, let target = visit.rule.target {
                let (rows, visible) = onScreen(tableView, controller)
                var rule = visit.rule
                rule.stands(at: rows.map(\.row), visible: visible)
                if rule.target == nil { land(on: target, place: place) } // which also counts its light
            }
            guard ChatVisits.shared.visits[place]?.rule.target == nil else { giveUpIfLost(place, visit); continue }
            guard !catchUp.isWaiting(isBehind: ChatNewsStore.shared.isBehind, holdsNewest: holdsNewest(controller, place)) else { continue }
            switch ChatMissingReplies.hold(place, reachedEnd: reachedEnd(tableView, controller, place)) {
            case .no: break
            case .wait: continue
            case .cannotTell: _ = ChatVisits.shared.change(place) { $0.hasNoAnswer() }
            }
            return look(at: tableView, controller, place)
        }
    }

    /// The reader went to the end, and the newest post is on screen; or they had read it, and the list has
    /// all that came since.
    private func reachedEnd(_ tableView: UITableView, _ controller: TimelineTableViewController, _ place: ChatNewsStore.Place) -> Bool {
        guard let rule = ChatVisits.shared.visits[place]?.rule else { return false }
        if rule.followsEnd { return true }
        guard rule.wentToEnd(), let newest = newest(controller) else { return false }
        let (rows, visible) = onScreen(tableView, controller)
        return rows.contains { $0.row.id == newest && visible.contains($0.row.bottom) }
    }

    /// The newest post there is; nil while the timeline does not reach the end.
    private func newest(_ controller: TimelineTableViewController) -> String? {
        controller.isLive ? controller.timelineItemsDictionary.values.last { $0.identifier.eventID != nil }?.identifier.eventID : nil
    }

    /// The list has the newest post the marks know.
    private func holdsNewest(_ controller: TimelineTableViewController, _ place: ChatNewsStore.Place) -> Bool {
        guard controller.isLive, let newest = ChatNewsStore.shared.newestPost(in: place) else { return true }
        return controller.timelineItemsDictionary.values.contains { $0.identifier.eventID == newest }
    }

    private func giveUpIfLost(_ place: ChatNewsStore.Place, _ visit: ChatVisits.Visit) {
        guard let target = visit.rule.target, visit.asked.duration(to: .now) > Self.patience else { return }
        ChatVisits.shared.gaveUp(place, on: target)
    }

    private func land(on eventID: String, place: ChatNewsStore.Place) {
        guard let visit = ChatVisits.shared.visits[place] else { return }
        if visit.rule.target == eventID { arrived(at: eventID, as: visit.rule.arrival) }
        oldFocus = eventID
        _ = ChatVisits.shared.change(place) { $0.landed(on: eventID) }
        holdStart()
    }

    private func arrived(at eventID: String, as arrival: ChatNews.Arrival) {
        // A jump lights its message up itself (ChatJump).
        if arrival != .readPosition { _ = flash.lights(seen: [eventID], new: [eventID]) }
        oldFocus = eventID
    }

    /// The posts with a row on screen, newest first, and what the bars leave of it.
    private func onScreen(_ tableView: UITableView, _ controller: TimelineTableViewController)
        -> (rows: [(item: RoomTimelineItemViewState, row: ChatVisitRule.Row)], visible: ClosedRange<CGFloat>) {
        let rows = (tableView.indexPathsForVisibleRows ?? []).sorted().compactMap { path -> (item: RoomTimelineItemViewState, row: ChatVisitRule.Row)? in
            guard let item = item(path), let id = item.identifier.eventID else { return nil }
            return (item, .init(id: id, bottom: tableView.convert(tableView.rectForRow(at: path), to: controller.view).maxY))
        }
        return (rows, visible(controller))
    }

    /// What the bars leave of the screen.
    private func visible(_ controller: TimelineTableViewController) -> ClosedRange<CGFloat> {
        let covered = bars()
        // A row ends a few points under its text.
        return covered.top...max(covered.top, controller.view.bounds.height - covered.bottom + 6)
    }

    /// Whether the post stands whole on screen, its top as well as its end (ios#587). Nil: the list
    /// is gone, which says nothing about it.
    private func shows(_ eventID: String) -> Bool? {
        guard let tableView, let controller else { return nil }
        let space = visible(controller)
        return (tableView.indexPathsForVisibleRows ?? []).contains { path in
            guard item(path)?.identifier.eventID == eventID else { return false }
            let frame = tableView.convert(tableView.rectForRow(at: path), to: controller.view)
            return frame.minY >= space.lowerBound && frame.maxY <= space.upperBound
        }
    }

    private func look(at tableView: UITableView, _ controller: TimelineTableViewController, _ place: ChatNewsStore.Place) {
        let (shown, visible) = onScreen(tableView, controller)
        let newest = newest(controller)
        let rule = ChatVisits.shared.visits[place]?.rule
        let firstNew = if rule?.arrival == .fallback {
            knownFirstNew(place)
        } else if rule?.isAtEnd == true || !Self.scrollsWithoutAFinger {
            firstNew(controller, place, above: shown.first?.row.id)
        } else {
            String?.none
        }
        let isWhole = isWhole(tableView, controller, place, endBottom: shown.first { $0.row.id == newest }?.row.bottom, visible: visible)
        guard let look = ChatVisits.shared.change(place, {
            $0.look(rows: shown.map(\.row), visible: visible, newest: newest, firstNew: firstNew, isWhole: isWhole,
                    lacksNothing: !ChatMissingReplies.lacks(place), isWriting: ChatVisits.shared.writes[place]?() == true)
        }) else { return }
        if let first = look.goesTo { return go(to: first, place) }
        if let first = look.startsAt { ChatVisits.shared.starts(place, at: first) }

        let new = Set(shown.filter { look.seen.contains($0.row.id) && isNew($0.item, place) }.map(\.row.id))
        for eventID in flash.lights(seen: look.seen, new: new) { ChatJumpLight.shared.land(on: eventID) }
        for eventID in look.postsRead(inThread: place.root) {
            guard let row = shown.first(where: { $0.row.id == eventID }) else { continue }
            coordinator.send(viewAction: .sendReadReceiptIfNeeded(row.item.identifier))
        }
    }

    /// The first new post, on screen or not. The marks can be a moment behind the list, and the list
    /// can have a gap: a post of the reader's own, and the one last read at the end, stand after
    /// everything read. With neither loaded the marks know better than the posts that are.
    /// - Parameter lowest: the newest post on screen; nil when the first new one is below it.
    private func firstNew(_ controller: TimelineTableViewController, _ place: ChatNewsStore.Place, above lowest: String?) -> String? {
        let items = Array(controller.timelineItemsDictionary.values)
        guard let end = items.lastIndex(where: { $0.identifier.eventID == lowest }) else { return nil }
        let rule = ChatVisits.shared.visits[place]?.rule, known = [rule?.readAtEnd, rule?.reached]
        let read = items.lastIndex { item in
            item.identifier.eventID.map { known.contains($0) || item.type.post?.isOutgoing == true } == true
        }
        if read == nil, let eventID = knownFirstNew(place) {
            // Not loaded, in a list that reaches the newest post: it is older than all that is here.
            let index = items.firstIndex { $0.identifier.eventID == eventID }
            return index.map { $0 <= end } ?? controller.isLive ? eventID : nil
        }
        let start = read.map { $0 + 1 } ?? 0
        return start > end ? nil : items[start...end].first { isNew($0, place) }?.identifier.eventID
    }

    /// The list moves on the reader's word there without a finger on it, and nothing tells of it.
    private static var scrollsWithoutAFinger: Bool { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning }

    /// The first new post as the marks know it for certain; nil also while they do not.
    private func knownFirstNew(_ place: ChatNewsStore.Place) -> String? {
        if case .firstNew(let eventID) = ChatNewsStore.shared.opening(roomID: place.roomID, root: place.root) { eventID } else { nil }
    }

    /// More came than fits while the list stood at its end: to the first of it.
    private func go(to first: String, _ place: ChatNewsStore.Place) {
        ChatVisits.shared.isLoading(place)
        Task {
            var eventID = first
            // Behind a gap the first new post may not be loaded; where the marks do not know it
            // yet, the server is asked. Nothing is read meanwhile.
            if ChatNewsStore.shared.opening(roomID: place.roomID, root: place.root) != .firstNew(first),
               case .at(let asked) = await ChatKitAccount.session?.start(of: place) { eventID = asked }
            guard ChatVisits.shared.visits[place]?.rule.target == first else { return } // the reader went elsewhere
            _ = ChatReadStart.shared.start(eventID)
            ChatVisits.shared.goes(place, to: eventID, as: .readPosition)
            ChatVisits.shared.ways[place]?(eventID)
            // Back to the same post, the "Neu" line does not move, and no changed list would make it look (ios#597).
            look()
        }
    }

    private func isNew(_ item: RoomTimelineItemViewState, _ place: ChatNewsStore.Place) -> Bool {
        guard let id = item.identifier.eventID, let post = item.type.post else { return false }
        let known = ChatNews.Post(id: id, sender: post.sender.id, date: post.timestamp, root: place.root,
                                  isImported: ChatImported.origin(eventID: id) != nil)
        return ChatNewsStore.shared.isNew(known, roomID: place.roomID)
            ?? (!post.isOutgoing && ChatReads.isUnread(roomID: place.roomID, root: place.root, date: post.timestamp))
    }

    // MARK: Where the first new message stands

    /// How far below the top the first new message goes: the last read one stands above it (C19),
    /// or its end when it is tall.
    func lead(above path: IndexPath) -> CGFloat {
        guard let tableView, let controller, path.section < tableView.numberOfSections else { return 0 }
        var height: CGFloat = 0
        for row in (path.row + 1)..<max(path.row + 1, tableView.numberOfRows(inSection: path.section)) {
            let above = IndexPath(row: row, section: path.section)
            height += tableView.rectForRow(at: above).height
            guard item(above)?.identifier.eventID != nil else { continue }
            let covered = bars()
            return min(height, (controller.view.bounds.height - covered.top - covered.bottom) / 3)
        }
        return 0
    }
}

extension RoomTimelineItemType {
    /// The message this row shows; nil for lines, markers and state.
    var post: (any EventBasedTimelineItemProtocol)? {
        switch self {
        case .text(let item): item
        case .image(let item): item
        case .video(let item): item
        case .audio(let item): item
        case .file(let item): item
        case .gallery(let item): item
        case .emote(let item): item
        case .notice(let item): item
        case .encrypted(let item): item
        case .sticker(let item): item
        case .location(let item): item
        case .poll(let item): item
        case .voice(let item): item
        default: nil
        }
    }
}

/// A thread's timeline loads backwards from its end; its first new reply can lie further back
/// than the first page. Nothing is read on the way (C22).
@MainActor
enum ChatThreadPlace {
    static func load(_ eventID: String, of place: ChatNewsStore.Place, in controller: TimelineControllerProtocol,
                     then: (@MainActor () -> Void)? = nil) {
        load(eventID, of: place, isThere: { controller.timelineItems.contains { $0.id.eventID == eventID } },
             isComplete: { !controller.timelineItems.isEmpty && controller.paginationState.backward == .endReached },
             older: { if case .success = await controller.paginateBackwards(requestSize: 50) { true } else { false } }, then: then)
    }

    /// - Parameters:
    ///   - isThere: the list has the reply's row.
    ///   - isComplete: the thread's own copy has nothing older.
    static func load(_ eventID: String, of place: ChatNewsStore.Place, isThere: @escaping @MainActor () -> Bool,
                     isComplete: @escaping @MainActor () -> Bool, older: @escaping @MainActor () async -> Bool, then: (@MainActor () -> Void)? = nil) {
        Task {
            for _ in 0..<80 {
                guard ChatVisits.shared.visits[place]?.rule.target == eventID else { return }
                if isThere() { then?(); return }
                // Not on the phone, but on its way (hub#203).
                if ChatMissingReplies.of(place)?.isLoading(eventID) == true {
                    ChatVisits.shared.isLoading(place)
                } else if isComplete() {
                    break
                }
                if await older() { ChatVisits.shared.isLoading(place) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            ChatVisits.shared.gaveUp(place, on: eventID)
        }
    }
}

// MARK: - The buttons over the composer

/// "Zum Ende springen" with the number of new posts; "Zum ersten Neuen" where the first new post
/// could not be found (C23); at the room's end the way to its threads with news (C12). These two
/// stand at the top: at the end, the newest message is right above the composer.
/// Where things stand at the timeline's top. The floating date stands below a bar floating over
/// the timeline (ios#457), and "Zum ersten Neuen" or "Threads mit Neuem" below the date. With
/// the bar left out, the buttons lay about 7 pt under the #one room bar (hub#221). The line in the
/// corner of a thread's iPad card counts as such a bar: it grows with the text size and the room's
/// name, and covered the date at every size (ios#676).
private struct ChatTimelineTop: ViewModifier {
    @Environment(\.chatTimelineTopInset) private var bar
    @Environment(\.chatTimelineCorner) private var corner

    func body(content: Content) -> some View {
        let covered = max(bar, corner)
        content.padding(.top, covered > 0 ? covered + 8 : 13)
    }
}

extension View {
    /// The floating date in its place, on one line at every text size.
    func chatFloatingDatePlace() -> some View {
        lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 16).modifier(ChatTimelineTop())
    }
}

struct ChatTimelineButtons: View {
    @ObservedObject var context: TimelineViewModel.Context
    @ObservedObject private var visits = ChatVisits.shared
    @ObservedObject private var news = ChatNewsStore.shared
    @State private var isSearching = false

    var body: some View {
        if let place {
            let isAtEnd = !context.viewState.shouldShowScrollToBottomButton
            let count = news.newCount(roomID: place.roomID, root: place.root)
            VStack {
                // While it looks or loads, also once the place is known: the reader sees that it works on it (ios#626).
                if isSearching || visits.visits[place]?.rule.arrival == .fallback
                    && news.sureOpening(roomID: place.roomID, root: place.root) != .end {
                    belowDate { pill("Zum ersten Neuen", icon: "arrow.up", id: "room.firstNew", isBusy: isSearching) { goToFirstNew(place) } }
                        .disabled(isSearching)
                } else if isAtEnd, place.root == nil, count == 0, case let threads = news.threadsWithNews(roomID: place.roomID),
                          let first = threads.first {
                    belowDate {
                        pill(threads.count == 1 ? "1 Thread mit Neuem" : "\(threads.count) Threads mit Neuem", icon: "bubble.left.and.bubble.right",
                             id: "room.threadsWithNews") {
                            ChatKitAccount.host?.openThread(roomID: place.roomID, rootEventID: first)
                        }
                    }
                }
                Spacer(minLength: 0)
                ChatJumpToEndButton(isHidden: isAtEnd, newCount: count ?? 0) {
                    visits.goesToEnd(place) { context.viewState.timelineState.hasLoadedItem(with: $0) }
                    context.send(viewAction: .scrollToBottom)
                }
            }
            .padding(.bottom, 12)
        }
    }

    private var place: ChatNewsStore.Place? {
        switch context.viewState.timelineKind {
        case .live, .detached: .init(roomID: context.viewState.roomID, root: nil)
        case .thread(let root): .init(roomID: context.viewState.roomID, root: root)
        default: nil
        }
    }

    /// - Parameter isBusy: a spinner stands in the icon's place.
    private func pill(_ title: String, icon: String, id: String, isBusy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: {
                Image(systemName: icon)
                    .opacity(isBusy ? 0 : 1)
                    .overlay { if isBusy { ProgressView().controlSize(.small) } }
            }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ChatKitStyle.current.colors.news)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .modifier(PillGlass())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isBusy ? "Lädt" : "")
        .accessibilityIdentifier(id)
    }

    /// Under the floating date, whether it shows or not: a hidden one keeps its height, which grows with
    /// the text size (32 at the normal one).
    private func belowDate(@ViewBuilder _ button: () -> some View) -> some View {
        VStack(spacing: 7) {
            FloatingDateBadge(dateText: "Heute")
                .frame(minHeight: 32)
                .hidden().allowsHitTesting(false).accessibilityHidden(true)
            button()
        }
        .modifier(ChatTimelineTop())
        .transition(.opacity)
    }

    /// So long at least a tap that finds nothing holds the button: tapping fast is no flood of requests.
    private static let pause: Duration = .seconds(2)

    private func goToFirstNew(_ place: ChatNewsStore.Place) {
        guard !isSearching else { return }
        isSearching = true
        Task {
            defer { isSearching = false }
            // What is missing is asked for at once, not only when the next try is due (ios#626).
            let asked = Task { await news.askAgain(place) }
            // The thread asks for its replies by itself. While it has none, it does not know where the new
            // ones begin, and the button came back at the first new reply.
            ChatMissingReplies.of(place)?.retry()
            let pause = Task { try? await Task.sleep(for: Self.pause) }
            guard var start = await ChatKitAccount.session?.start(of: place) else { return }
            if start == .notFound {
                // The request may take longer than a room waits to open; the button shows it until then.
                if let eventID = await ChatReadStart.firstNew(in: place, while: asked) { start = .at(eventID) } else { _ = await pause.value }
            }
            // Found otherwise, or left, meanwhile.
            guard visits.visits[place]?.rule.arrival == .fallback else { return }
            switch start {
            case .at(let eventID):
                _ = ChatReadStart.shared.start(eventID)
                ChatVisits.shared.goes(place, to: eventID, as: .readPosition)
                visits.ways[place]?(eventID)
                // There, given up, or left. The room gives up after 20 s by itself (`gaveUp`).
                for _ in 1...250 where visits.visits[place]?.rule.target == eventID { try? await Task.sleep(for: .milliseconds(100)) }
                if visits.visits[place]?.rule.arrival == .fallback || ChatMissingReplies.lacks(place) { _ = await pause.value }
            case .end: context.send(viewAction: .scrollToBottom)
            case .notFound: break // the button stays
            }
        }
    }

    private struct PillGlass: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26, *) {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.background(.regularMaterial, in: Capsule())
            }
        }
    }
}
