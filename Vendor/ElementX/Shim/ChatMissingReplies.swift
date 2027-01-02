//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A thread's replies the SDK's own copy lacks** (hub#203, ios#337). A sync brings a room's
// newest events only. What came before them while the app was away is a hole, and a thread's copy
// on the phone does not know of it: it holds its root, counts as complete and never asks the
// server. So a thread opened without the reply "Für dich" shows, every time.
//
// The replies that must be there are known (the server's thread relations, the marks). The ones
// missing load around themselves, as a link does, and stand among the thread's own items from
// then on: they scroll, light up and are read like any other. The timeline that brought them is
// kept after the thread closes, for the threads opened last: the next opening has them at once,
// and it hears of edits, reactions and deletions meanwhile. A reply the thread's own copy gets
// after all stands in the same row.
//
// While the server refuses them the thread says so, where they are missing, with "Nochmal"
// (ChatMissingRepliesLine, ios#640).

import Combine
import Foundation
import os
import MatrixRustSDK
import SwiftUI
import UIKit

/// The rule, apart from any timeline.
public nonisolated enum ChatMissingRepliesRule {
    /// A reply that is known to exist.
    public nonisolated struct Known: Equatable, Sendable {
        public let id: String
        public let date: Date
        public let isOwn: Bool

        public init(id: String, date: Date, isOwn: Bool = false) {
            self.id = id
            self.date = date
            self.isOwn = isOwn
        }
    }

    /// A row of a timeline: an event (without an ID while it is being sent), or a line between them.
    public nonisolated enum Row: Equatable, Sendable {
        case event(id: String?, date: Date)
        case line
    }

    /// What stands at one place of the merged list.
    public nonisolated enum Pick: Equatable, Sendable {
        /// A row of the thread's own.
        case own(Int)
        /// A reply that was missing.
        case missing(Int)
        /// The date line of a missing reply.
        case dateLine(Int)
    }

    /// What a look at the thread may do while the server has not named all its replies.
    public nonisolated enum Hold: Equatable, Sendable {
        /// As always.
        case no
        /// Nothing counts as seen yet.
        case wait
        /// The answer does not come: as in C23, the end is read only by going there.
        case cannotTell
    }

    /// - Parameters:
    ///   - isIncomplete: what lies before the new replies shown is not known.
    ///   - reachedEnd: the reader went to the end themselves; that reads all (C23). Or it was read, and
    ///     nothing that came since is missing.
    public static func hold(isIncomplete: Bool, reachedEnd: Bool, hasFailed: Bool, waited: Duration) -> Hold {
        guard isIncomplete, !reachedEnd else { return .no }
        return hasFailed || waited > .seconds(20) ? .cannotTell : .wait
    }

    /// The thread's own copy has new replies only: neither one already read nor the thread's first
    /// message. After a long absence the sync brings the last ones, and replies nobody has seen may lie
    /// before them. With one of the two there it goes on without a gap.
    public static func startsAmongNew(_ own: [Row], root: String, isRead: (Date) -> Bool) -> Bool {
        var hasReply = false
        for case .event(let id, let date) in own {
            if id == root || isRead(date) { return false }
            hasReply = hasReply || id != nil
        }
        return hasReply
    }

    /// The reply the line about missing ones stands above: the first after the gap. None when nothing
    /// shown comes after it.
    /// - Parameters:
    ///   - unknownBefore: the reply before which nobody knows what is missing.
    ///   - missing: the dates of those known to be missing.
    public static func afterGap(_ rows: [Row], root: String, unknownBefore: String?, missing: [Date]) -> String? {
        let oldest = missing.min()
        for case .event(let id?, let date) in rows where id != root {
            if id == unknownBefore || oldest.map({ $0 < date }) == true { return id }
        }
        return nil
    }

    /// Whether replies are missing for certain, by the server's count of them; nil when that does not say.
    /// - Parameters:
    ///   - shown: how many replies the thread has here, and when the newest of them was written.
    ///   - hasRoot: the thread is here from its first message on: nothing comes by scrolling back.
    public static func isShort(shown: Int, newest: Date?, hasRoot: Bool, counted: ChatNews.Thread.Counted?) -> Bool? {
        guard let counted else { return nil }
        // Counted before the newest one came, it says nothing about those that came with it.
        if counted.replies <= shown, newest.map({ $0 <= counted.latest }) ?? true { return false }
        return counted.isShort || hasRoot && counted.replies > shown ? true : nil
    }

    /// The replies the thread lacks, newest first. What is older than its oldest reply comes by
    /// scrolling back; once the root is there, nothing does. An empty thread is still loading.
    public static func missing(_ known: [Known], in own: [Row], root: String) -> [Known] {
        var ids: Set<String> = [], oldest: Date?, isSending = false
        for case .event(let id, let date) in own {
            if let id { ids.insert(id) } else { isSending = true }
            oldest = min(oldest ?? date, date)
        }
        guard let oldest else { return [] }
        return known
            .filter { !ids.contains($0.id) && $0.id != root && (ids.contains(root) || $0.date >= oldest) && !(isSending && $0.isOwn) }
            .sorted { $0.date > $1.date }
    }

    /// The thread's rows with the missing replies among them by time; one from a day without a date
    /// line brings its own.
    public static func merged(own: [Row], missing: [Date], calendar: Calendar = .current) -> [Pick] {
        guard !missing.isEmpty else { return own.indices.map(Pick.own) }
        var picks: [Pick] = []
        var waiting = missing.indices.sorted { missing[$0] < missing[$1] }[...]
        var last: Date?
        func add(_ index: Int) {
            let isSameDay = last.map { calendar.isDate($0, inSameDayAs: missing[index]) } ?? false
            if !isSameDay { picks.append(.dateLine(index)) }
            picks.append(.missing(index))
            last = missing[index]
        }
        // Lines belong to the event after them.
        var lines: [Int] = []
        for (index, row) in own.enumerated() {
            guard case .event(_, let date) = row else { lines.append(index); continue }
            // Those of an earlier day stand above the next day's line, those of the same day under it.
            while let first = waiting.first, missing[first] < date, !calendar.isDate(missing[first], inSameDayAs: date) {
                add(first)
                waiting.removeFirst()
            }
            if !lines.isEmpty {
                picks += lines.map(Pick.own)
                lines = []
                if let first = waiting.first, missing[first] < date { last = date }
            }
            while let first = waiting.first, missing[first] < date {
                add(first)
                waiting.removeFirst()
            }
            picks.append(.own(index))
            last = date
        }
        while let first = waiting.popFirst() { add(first) }
        return picks + lines.map(Pick.own)
    }

    /// Where the search for the missing replies goes on, from a reply in the thread.
    public enum Direction: Equatable, Sendable { case forwards, backwards }

    public enum Found: Equatable, Sendable {
        /// Each has its row.
        case all
        /// The thread's end was reached where the others would be: they have none.
        case noRowForTheRest
        /// So many pages, and more of the thread is left.
        case notYet
        /// The server gave no answer.
        case noAnswer
    }

    /// Loads page after page until each missing reply has its row or the thread ends.
    /// - Parameters:
    ///   - left: the dates of those without a row yet.
    ///   - newest: the newest reply loaded.
    ///   - load: one page; false when the server gave no answer.
    @MainActor
    public static func search(pages: Int, left: () -> [Date], newest: () -> Date?, isAtEnd: (Direction) -> Bool,
                              load: (Direction) async -> Bool) async -> Found {
        for _ in 0..<pages {
            let left = left(), newest = newest()
            if left.isEmpty { return .all }
            let isAfter = newest.map { newest in left.contains { $0 > newest } } ?? false
            let isBefore = newest.map { newest in left.contains { $0 <= newest } } ?? true
            if isAfter, !isAtEnd(.forwards) {
                guard await load(.forwards) else { return .noAnswer }
            } else if isBefore, !isAtEnd(.backwards) {
                guard await load(.backwards) else { return .noAnswer }
            } else {
                return .noRowForTheRest
            }
        }
        return left().isEmpty ? .all : .notYet
    }
}

/// A thread's items with the replies its own copy lacks. The thread's timeline hands this out in
/// place of its own provider (TimelineProxy, JoinedRoomProxy.threadTimeline).
@MainActor
final class ChatMissingReplies: TimelineItemProviderProtocol {
    private struct Open { weak var replies: ChatMissingReplies? }

    /// What was loaded for a thread; it outlives the screen.
    private final class Kept {
        /// Events only, those the thread may have itself by now included.
        let loaded = CurrentValueSubject<[EventTimelineItemProxy], Never>([])
        var dateLines: [String: TimelineItemProxy] = [:]
        /// The timeline around the newest of them. Those before it stay, so their rows follow too.
        var sources: [TimelineProxyProtocol] = []
        var updates: [AnyCancellable] = []
        /// The server answered, and no row came of them (a kind of event the app does not show):
        /// never waited for again, or every opening of the thread would take longer. A request that
        /// failed or was cut off says nothing about a reply; it stays out of here.
        var withoutRow: Set<String> = []
        /// How often in a row the server gave no answer.
        var failures = 0

        /// An edit, a reaction, a deletion: the row shows the reply as its timeline has it now. One that timeline
        /// has no more is its author's, blocked since (ios#619).
        /// - Parameter before: what the timeline had until now.
        func follow(_ items: [TimelineItemProxy], before: [TimelineItemProxy]) {
            var current: [TimelineItemIdentifier: EventTimelineItemProxy] = [:]
            for case .event(let event) in items { current[event.id] = event }
            let gone = before.reduce(into: Set<TimelineItemIdentifier>()) { gone, item in
                if case .event(let event) = item, current[event.id] == nil { gone.insert(event.id) }
            }
            let rows = loaded.value
            guard rows.contains(where: { row in gone.contains(row.id) || current[row.id].map { $0 !== row } == true }) else { return }
            loaded.send(rows.compactMap { row in gone.contains(row.id) ? nil : current[row.id] ?? row })
        }
    }

    /// A way to load the thread from the server: around this reply.
    struct Route: Hashable {
        let eventID: String
        /// The SDK's two ways to look at a reply; each has its own cache there.
        let asThread: Bool
    }

    /// The routes that failed. The SDK never asks for such a one again: a request that breaks off
    /// leaves the state of its cache behind, and every later one ends with CacheStateAlreadyExists
    /// (matrix-rust-sdk 26.12, event_cache/caches/mod.rs, `event_focused`), until the app starts anew.
    private static var spent: Set<Route> = []

    private static let log = Logger(subsystem: "de.iphoneblog.chat", category: "missing-replies")
    private static var kept: [(place: ChatNewsStore.Place, kept: Kept)] = []
    private static let keptThreads = 10

    /// Signed out: nothing of the last account stays.
    static func reset() {
        open = [:]
        kept = []
        spent = []
        ChatMissingRepliesLines.shared.forget()
    }

    private static var open: [ChatNewsStore.Place: Open] = [:]

    /// The open thread's, if there is one.
    static func of(_ place: ChatNewsStore.Place) -> ChatMissingReplies? { open[place]?.replies }

    private let place: ChatNewsStore.Place
    private let root: String
    private let own: TimelineItemProviderProtocol
    private let focus: (Route) async -> TimelineProxyProtocol?
    private let here: Kept
    private var loaded: CurrentValueSubject<[EventTimelineItemProxy], Never> { here.loaded }
    private var cancellables = Set<AnyCancellable>()

    /// The replies the server named when the thread opened, or the app came back.
    private var log: [ChatThreadCount.Reply] = []
    private var loading: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    /// The server has named the thread's replies since the thread opened or the app came back, and the
    /// first new one is known.
    private var isAnswered = false
    /// The first new reply, once an answer names it. The reader may have the list by then, and it stays where
    /// it is; "Zum ersten Neuen" goes there (`ChatReadStart.firstNew`).
    private(set) var firstNew: String?
    /// It gave no answer at least once.
    private var hasFailed = false
    /// The replies were refused, and some are still missing: until none is, the thread says so.
    private var isRefused = false
    /// The oldest reply here, while the server refuses to say what comes before it.
    private var gap: String?
    /// The server is being asked to name them.
    private var isAsking = false { didSet { showLine() } }
    /// Since when it is asked; nil while the app is away.
    private var asked: ContinuousClock.Instant?
    /// What the open thread held when the app went away, and whether it stood at its end; nil for one
    /// that has only been opened.
    private var before: (ids: Set<String>, isAtEnd: Bool)?
    private let born = ContinuousClock.now
    private var hasOwnItems = false
    /// At its last look the thread's own copy began among new replies.
    private var beganAmongNew = false
    private var isClosed = false

    /// The sync brings a reply that comes in now by itself; only one still missing after this is.
    private static let grace = Duration.seconds(2)

    init(roomID: String, root: String, own: TimelineItemProviderProtocol, focus: @escaping (Route) async -> TimelineProxyProtocol?) {
        place = .init(roomID: roomID, root: root)
        self.root = root
        self.own = own
        self.focus = focus
        let place = place
        here = Self.kept.first { $0.place == place }?.kept ?? Kept()
        Self.kept = Array(([(place, here)] + Self.kept.filter { $0.place != place }).prefix(Self.keptThreads))
        Self.open = Self.open.filter { $0.value.replies != nil }
        Self.open[place] = .init(replies: self)
        own.updatePublisher
            .sink { [weak self] items, _ in
                guard let self else { return }
                ownChanged(items)
                defer { showLine() }
                guard !hasOwnItems, items.contains(where: \.isEvent) else { return }
                hasOwnItems = true
                load()
            }
            .store(in: &cancellables)
        ChatNewsStore.shared.$rooms.dropFirst().map { _ in }
            .merge(with: ChatThreadActivity.shared.$threads.dropFirst().map { _ in })
            .sink { [weak self] in self?.check() }
            .store(in: &cancellables)
        ChatNewsStore.shared.fellBehind
            .sink { [weak self] in self?.fellBehind() }
            .store(in: &cancellables)
        ask()
    }

    deinit {
        checking?.cancel()
        asking?.cancel()
    }

    // MARK: Before the server has named the replies

    private func ask() {
        asked = nil
        hasFailed = false
        askNow()
    }

    private func askNow() {
        asking?.cancel()
        firstNew = nil
        let (roomID, root) = (place.roomID, root)
        asking = Task { [weak self] in
            for round in 1... {
                // An answer from before the app was away says nothing about what came meanwhile.
                while UIApplication.shared.applicationState == .background, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { return }
                self?.asked = self?.asked ?? .now
                let signIn = ChatThreadActivity.shared.signIn
                self?.isAsking = true
                let fetched = await ChatThreadActivity.shared.fetchRepliers?(roomID, root)
                // Asked anew meanwhile: that request says when it is over.
                guard let self, !Task.isCancelled else { return }
                // An answer for the account that has signed out meanwhile is none.
                guard !isClosed, signIn == ChatThreadActivity.shared.signIn else { return }
                if let fetched {
                    await answered(fetched)
                    if !Task.isCancelled { isAsking = false }
                    return
                }
                (hasFailed, isRefused) = (true, true)
                isAsking = false
                try? await Task.sleep(for: min(Self.grace * round, .seconds(30)))
            }
        }
    }

    /// The app goes away, or the network was gone: replies may come that the open thread will lack.
    private func fellBehind() {
        guard !isClosed else { return }
        if isAnswered {
            before = (Self.ids(own.itemProxies).union(Self.ids(loaded.value.map(TimelineItemProxy.event))),
                      ChatVisits.shared.visits[place]?.rule.isAtEnd == true)
        }
        _ = ChatVisits.shared.change(place) { [isAnswered] in $0.fellBehind(mayMove: isAnswered) }
        isAnswered = false
        ask()
    }

    /// "Nochmal": asks at once, not when the next try is due; the app's own tries go on from there. What
    /// the refusals mean for reading stays as it is until the answer.
    func retry() {
        guard !isClosed, !isBusy else { return }
        if isAnswered {
            checking?.cancel()
            checking = nil
            load()
        } else {
            askNow()
        }
    }

    private var isBusy: Bool { isAsking || loading != nil }

    /// What the thread says about the replies the server refuses, and above which one.
    private func showLine() {
        // Closed, and the thread opened anew: its own replies speak for it now.
        guard Self.of(place) === self else { return }
        var line: ChatMissingRepliesLines.Line?
        if !isClosed, isRefused || here.failures > 0 {
            let missing = missing
            if isAnswered, missing.isEmpty { isRefused = false }
            line = ChatMissingRepliesRule.afterGap(itemProxies.map(Self.row), root: root, unknownBefore: firstAfterGap(), missing: missing.map(\.date))
                .map { .init(above: $0, isAsking: isBusy) }
        }
        ChatMissingRepliesLines.shared.show(line, in: place)
    }

    /// While the server has not named the replies: the oldest one here, when the thread's own copy begins
    /// among new ones; else the oldest one filled in, when more are missing for certain. It stays so when
    /// the reader reads on to the end: the replies before are still not here.
    private func firstAfterGap() -> String? {
        gap = isAnswered ? nil : findGap()
        return gap
    }

    private func findGap() -> String? {
        let items = own.itemProxies, ownIDs = Self.ids(items)
        let shown = itemProxies.compactMap { item -> (id: String, date: Date)? in
            guard case .event(let event) = item, let id = event.id.eventID, id != root else { return nil }
            return (id, Self.date(event))
        }
        let counted = ChatNewsStore.shared.rooms[place.roomID]?.threads.first { $0.root == root }?.counted
        let isShort = ChatMissingRepliesRule.isShort(shown: shown.count + here.withoutRow.count, newest: shown.map(\.date).max(),
                                                     hasRoot: ownIDs.contains(root), counted: counted)
        guard isShort != false else { return nil }
        if !ownIDs.contains(root), let first = shown.first?.id, beginsAmongNew(items) || gap == first { return first }
        // The marks knew it, not what lies before it.
        let filled = shown.first { !ownIDs.contains($0.id) && before?.ids.contains($0.id) != true }?.id
        return isShort == true || gap == filled ? filled : nil
    }

    /// The sync brought the last of many replies: a scroll from before says nothing about them.
    private func ownChanged(_ items: [TimelineItemProxy]) {
        let beginsAmongNew = beginsAmongNew(items)
        if beginsAmongNew, !beganAmongNew, !isAnswered { _ = ChatVisits.shared.change(place) { $0.grew() } }
        beganAmongNew = beginsAmongNew
    }

    private func beginsAmongNew(_ items: [TimelineItemProxy]) -> Bool {
        ChatMissingRepliesRule.startsAmongNew(items.map(Self.row), root: root) {
            !ChatReads.isUnread(roomID: place.roomID, root: root, date: $0)
        }
    }

    /// New replies show, filled in or by the sync, and nobody knows yet what lies before them: the
    /// marks may know the newest replies only, and reading the last one would read them all.
    private var isIncomplete: Bool {
        guard !isAnswered else { return false }
        if beginsAmongNew(own.itemProxies) { return true }
        let own = Self.ids(own.itemProxies)
        return loaded.value.contains { item in item.id.eventID.map { !own.contains($0) && before?.ids.contains($0) != true } == true }
    }

    /// Whether the thread is known to lack replies, or may.
    static func lacks(_ place: ChatNewsStore.Place) -> Bool {
        of(place).map { $0.isIncomplete || !$0.missing.isEmpty } ?? false
    }

    /// Whether the open thread may count what it shows as seen (ChatVisit).
    /// - Parameter reachedEnd: the reader went to the end, and the newest reply is on screen; or the end was
    ///   read, and the list has all that came since.
    static func hold(_ place: ChatNewsStore.Place, reachedEnd: Bool) -> ChatMissingRepliesRule.Hold {
        guard let replies = of(place) else { return .no }
        return ChatMissingRepliesRule.hold(isIncomplete: replies.isIncomplete, reachedEnd: reachedEnd, hasFailed: replies.hasFailed,
                                           waited: replies.asked?.duration(to: .now) ?? .zero)
    }

    /// The server has named them. Until the first new one is known too, the thread goes on waiting.
    private func answered(_ fetched: ChatThreadActivity.Fetched) async {
        let wasIncomplete = isIncomplete
        log = fetched.log
        // Or nobody knew where the new ones begin when it opened (ios#564).
        let hasGap = wasIncomplete || !missing.isEmpty || ChatVisits.shared.visits[place]?.rule.arrival == .fallback
        if hasOwnItems { load() }
        if hasGap { await findFirstNew(in: fetched) }
        guard !Task.isCancelled else { return }
        isAnswered = true
    }

    /// To the first new reply, as when more comes than fits (ChatVisit.go). Not when the reader has
    /// touched the list, also not while this was asked, and not away from a reply a link named: there
    /// "Zum ersten Neuen" shows the way (C23). With nothing new that goes away.
    private func findFirstNew(in fetched: ChatThreadActivity.Fetched) async {
        let start = await ChatThreadActivity.shared.start(roomID: place.roomID, rootEventID: root, answer: fetched)
        guard !isClosed, !Task.isCancelled, ChatVisits.shared.visits[place] != nil else { return }
        firstNew = start.eventID
        if start == .end {
            _ = ChatVisits.shared.change(place) { $0.hasNothingNew() }
            return
        }
        // A reader further up in the open thread goes on reading there.
        guard before?.isAtEnd != false else { return }
        guard case .at(let eventID) = start else {
            _ = ChatVisits.shared.change(place) { $0.cannotTell() }
            return
        }
        guard !isReadOnTo(eventID) else { return }
        if !ChatVisits.shared.goesLate(place, to: eventID, from: [.readPosition, .fallback]) {
            _ = ChatVisits.shared.change(place) { $0.cannotTell() }
        }
    }

    /// The thread stands at the first new reply it opened at, untouched, and this one comes later: those
    /// between were read here while the server was asked. The list stays; going on would take them off the
    /// screen (ios#618). An earlier one the thread did not know of is still gone to.
    private func isReadOnTo(_ eventID: String) -> Bool {
        guard before == nil, let visit = ChatVisits.shared.visits[place], visit.rule.arrival == .readPosition,
              visit.rule.isUntouched, let opened = visit.firstNew else { return false }
        let dates = [opened, eventID].map { id in log.first { $0.eventID == id }?.date }
        // The server names the newest replies only; one it does not name lies before those.
        guard let first = dates[0] else { return true }
        return dates[1].map { $0 >= first } ?? false
    }

    // MARK: The thread's items

    var kind: TimelineKind { own.kind }
    var paginationState: TimelinePaginationState { own.paginationState }
    var membershipChangePublisher: AnyPublisher<Void, Never> { own.membershipChangePublisher }
    var itemProxies: [TimelineItemProxy] { merged(own.itemProxies, loaded.value) }

    var updatePublisher: AnyPublisher<([TimelineItemProxy], TimelinePaginationState), Never> {
        own.updatePublisher.combineLatest(loaded)
            .map { [weak self] own, loaded in (self?.merged(own.0, loaded) ?? own.0, own.1) }
            .eraseToAnyPublisher()
    }

    /// The timeline that holds this reply, when the thread's own does not: it takes a reaction, an
    /// edit and a deletion only for what it holds.
    func timeline(holding item: TimelineItemIdentifier.EventOrTransactionID) -> TimelineProxyProtocol? {
        guard case .eventID(let id) = item, !Self.ids(own.itemProxies).contains(id),
              loaded.value.contains(where: { $0.id.eventID == id }) else { return nil }
        return here.sources.last { Self.ids($0.timelineItemProvider.itemProxies).contains(id) }
    }

    private func merged(_ own: [TimelineItemProxy], _ loaded: [EventTimelineItemProxy]) -> [TimelineItemProxy] {
        guard !loaded.isEmpty else { return own }
        let ids = Self.ids(own)
        // One the sync brought after all keeps its row: the list neither moves nor blinks.
        let rowIDs = Dictionary(loaded.compactMap { item in item.id.eventID.map { ($0, item.id.uniqueID) } }, uniquingKeysWith: { a, _ in a })
        let own = own.map { item in
            guard case .event(let event) = item, let id = event.id.eventID, let rowID = rowIDs[id] else { return item }
            return .event(EventTimelineItemProxy(item: event.item, uniqueID: rowID))
        }
        let rows = own.map(Self.row)
        // Not before the thread has something itself, and nothing above its oldest reply.
        let events: [Date] = rows.compactMap { if case .event(_, let date) = $0 { date } else { nil } }
        guard let oldest = events.min() else { return own }
        let extra = loaded.filter { item in
            guard let id = item.id.eventID, !ids.contains(id) else { return false }
            return ids.contains(root) || Self.date(item) >= oldest
        }
        return ChatMissingRepliesRule.merged(own: rows, missing: extra.map(Self.date)).compactMap { pick in
            switch pick {
            case .own(let index): own[index]
            case .missing(let index): .event(extra[index])
            case .dateLine(let index): extra[index].id.eventID.flatMap { here.dateLines[$0] }
            }
        }
    }

    // MARK: Which are missing

    /// Whether the reply is known and on its way (ChatThreadPlace waits for it): a request runs,
    /// or none has failed yet. Between two tries the reader is not kept waiting. Filled in, it is still on
    /// its way: the list builds its rows a moment later. Asked just then, the thread gave its place up
    /// and stayed at the end, with all the replies there (ios#640).
    func isLoading(_ eventID: String) -> Bool {
        Self.ids(itemProxies).contains(eventID) || (loading != nil || here.failures == 0) && missing.contains { $0.id == eventID }
    }

    /// The thread shows once the replies known to be missing are here, so the list does not move
    /// when they come. The time counts from when the thread began to open: this waits beside the
    /// question for its first new reply, not after it, and not at all when nothing is missing.
    func settle(within limit: Duration = .seconds(2)) async {
        // The thread's copy on the phone is there in a moment; one never opened has none.
        while !hasOwnItems, born.duration(to: .now) < .milliseconds(300) { try? await Task.sleep(for: .milliseconds(20)) }
        while hasOwnItems, loading != nil, !missing.isEmpty, born.duration(to: .now) < limit, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private var known: [ChatMissingRepliesRule.Known] {
        let activity = ChatThreadActivity.shared
        var known: [String: ChatMissingRepliesRule.Known] = [:]
        for reply in log + (activity.threads[ChatThreadActivity.key(place.roomID, root)]?.replyLog ?? []) {
            guard let id = reply.eventID else { continue }
            known[id] = .init(id: id, date: reply.date, isOwn: reply.senderID == activity.ownUserID)
        }
        for post in ChatNewsStore.shared.rooms[place.roomID]?.threads.first(where: { $0.root == root })?.replies ?? [] {
            known[post.id] = post.kind == .message && !post.isDeleted
                ? .init(id: post.id, date: post.date, isOwn: post.sender == activity.ownUserID) : nil
        }
        return Array(known.values)
    }

    private var missing: [ChatMissingRepliesRule.Known] {
        let loadedIDs = Self.ids(loaded.value.map(TimelineItemProxy.event))
        return ChatMissingRepliesRule.missing(known, in: own.itemProxies.map(Self.row), root: root)
            .filter { !loadedIDs.contains($0.id) && !here.withoutRow.contains($0.id) }
    }

    /// The thread is closed: what is loading may still arrive, for its next opening.
    func close() {
        isClosed = true
        showLine()
        checking?.cancel()
        asking?.cancel()
    }

    private func check(after delay: Duration = grace) {
        guard hasOwnItems, !isClosed, checking == nil else { return }
        checking = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            checking = nil
            load()
        }
    }

    private func load() {
        guard loading == nil, !isClosed, !missing.isEmpty else { return }
        Self.log.notice("\(self.missing.count) replies not in the thread's own copy, loading them")
        defer { showLine() }
        loading = Task { [weak self] in
            let found = await self?.loadMissing() ?? .noAnswer
            guard let self else { return }
            loading = nil
            here.failures = found == .noAnswer ? here.failures + 1 : 0
            defer { showLine() }
            Self.log.notice("loaded: \(String(describing: found)), still missing: \(self.missing.count), without an answer: \(self.here.failures)")
            // Without an answer again a moment later, then less and less often; on through a long
            // thread a moment later too; a new hole at once.
            guard !missing.isEmpty else { return }
            switch found {
            case .noAnswer: check(after: min(Self.grace * here.failures, .seconds(30)))
            case .notYet: check()
            case .all, .noRowForTheRest: load()
            }
        }
    }

    /// Around the newest missing reply; when that way is spent, around another one, at last around
    /// one the thread has, and on from there.
    private var route: Route? {
        let own = own.itemProxies.reversed().lazy.compactMap { item in
            if case .event(let event) = item, let id = event.id.eventID, id != self.root { id } else { nil }
        }
        return (missing.map(\.id) + own.prefix(20))
            .flatMap { [Route(eventID: $0, asThread: true), Route(eventID: $0, asThread: false)] }
            .first { !Self.spent.contains($0) }
    }

    /// Loads the thread around one reply, then on to the others missing.
    private func loadMissing() async -> ChatMissingRepliesRule.Found {
        // A route may fail only once: after a failure the server has to answer something else first.
        if here.failures > 0 {
            guard let fetched = await ChatThreadActivity.shared.fetchRepliers?(place.roomID, root) else { return .noAnswer }
            log = fetched.log
        }
        let wanted = Set(missing.map(\.id))
        guard !wanted.isEmpty else { return .all }
        guard let route else { return .noAnswer }
        guard let timeline = await focus(route) else {
            Self.spent.insert(route)
            return .noAnswer
        }
        await timeline.subscribeForUpdates()
        let provider = timeline.timelineItemProvider
        // The answer is here; its rows are in a moment.
        await wait { !Self.ids(provider.itemProxies).isEmpty }
        here.sources.append(timeline)
        here.updates.append(provider.updatePublisher.map(\.0).scan((before: [TimelineItemProxy](), now: [TimelineItemProxy]())) { ($0.now, $1) }
            .sink { [weak here] in here?.follow($0.now, before: $0.before) })
        take(provider.itemProxies)
        // The answer holds this one for certain: when others have a row and it has none, it never will.
        let rows = Self.ids(provider.itemProxies)
        if !rows.isEmpty, !rows.contains(route.eventID) { here.withoutRow.insert(route.eventID) }
        let found = await ChatMissingRepliesRule.search(pages: 20) {
            missing.filter { wanted.contains($0.id) }.map(\.date)
        } newest: {
            provider.itemProxies.compactMap { if case .event(let event) = $0 { Self.date(event) } else { nil } }.max()
        } isAtEnd: { direction in
            (direction == .forwards ? provider.paginationState.forward : provider.paginationState.backward) == .endReached
        } load: { direction in
            let count = provider.itemProxies.count
            let page = direction == .forwards ? await timeline.paginateForwards(requestSize: 50) : await timeline.paginateBackwards(requestSize: 50)
            guard case .success = page else { return false }
            await wait { provider.itemProxies.count != count }
            take(provider.itemProxies)
            return true
        }
        guard found == .noRowForTheRest else { return found }
        // Without a single row the list has not been built yet; that says nothing either.
        guard !Self.ids(provider.itemProxies).isEmpty else { return .noAnswer }
        here.withoutRow.formUnion(missing.map(\.id).filter(wanted.contains))
        return found
    }

    private func wait(_ isThere: () -> Bool) async {
        for _ in 0..<50 where !isThere() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// The timeline around the missing reply holds others too; only replies known go in.
    private func take(_ items: [TimelineItemProxy]) {
        let wanted = Set(known.map(\.id))
        var replies = loaded.value
        let taken = Self.ids(replies.map(TimelineItemProxy.event))
        var line: TimelineItemProxy?
        for item in items {
            switch item {
            case .event(let event):
                guard let id = event.id.eventID, wanted.contains(id), !taken.contains(id) else { continue }
                replies.append(event)
                here.dateLines[id] = line
            case .virtual(.dateDivider, _): line = item
            default: break
            }
        }
        guard replies.count > taken.count else { return }
        _ = ChatVisits.shared.change(place) { [isAnswered] in isAnswered ? $0.grewLate() : $0.grew() }
        loaded.send(replies.sorted { Self.date($0) < Self.date($1) })
        showLine()
    }

    // MARK: Helpers

    /// To the millisecond; the proxy's own `timestamp` is cut to the second.
    private static func date(_ item: EventTimelineItemProxy) -> Date {
        Date(timeIntervalSince1970: TimeInterval(item.item.timestamp) / 1000)
    }

    private static func ids(_ items: [TimelineItemProxy]) -> Set<String> {
        Set(items.compactMap { if case .event(let event) = $0 { event.id.eventID } else { nil } })
    }

    private static func row(_ item: TimelineItemProxy) -> ChatMissingRepliesRule.Row {
        if case .event(let event) = item { .event(id: event.id.eventID, date: date(event)) } else { .line }
    }
}

// MARK: - What the thread says

/// Which open threads lack replies the server refuses, and at which reply it shows.
@MainActor
final class ChatMissingRepliesLines: ObservableObject {
    struct Line: Equatable {
        /// The first reply after the gap.
        let above: String
        /// The server is being asked: "Nochmal" waits.
        let isAsking: Bool
    }

    static let shared = ChatMissingRepliesLines()
    @Published private(set) var lines: [ChatNewsStore.Place: Line] = [:]

    func show(_ line: Line?, in place: ChatNewsStore.Place) {
        if lines[place] != line { lines[place] = line }
    }

    func forget() {
        if !lines.isEmpty { lines = [:] }
    }
}

/// "Ältere Antworten fehlen noch" and "Nochmal" above the first reply after the gap (ios#640, asked for
/// in #bugs on 2026-12-28). Its own view: only it follows the lines, no row is built for them.
struct ChatMissingRepliesLine: View {
    let place: ChatNewsStore.Place
    let eventID: String?
    @ObservedObject private var lines = ChatMissingRepliesLines.shared
    @Environment(\.dynamicTypeSize) private var textSize
    private var style: ChatKitStyle { ChatKitStyle.current }

    var body: some View {
        if let eventID, let line = lines.lines[place], line.above == eventID {
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text(ChatKitStrings.repliesMissing)
                    .foregroundStyle(style.colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Button { ChatMissingReplies.of(place)?.retry() } label: {
                    Text(ChatKitStrings.tryAgain)
                        .fontWeight(.semibold)
                        .foregroundStyle(line.isAsking ? style.colors.ink3 : style.colors.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(line.isAsking)
                .accessibilityHint(ChatKitStrings.tryAgainHint)
                .accessibilityIdentifier("thread.missing.retry")
            }
            .font(style.fonts.hint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, style.metrics.page)
            .padding(.top, 8)
        }
    }
}
