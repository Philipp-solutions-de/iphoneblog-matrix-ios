//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Threads" shows every thread of every room (Thorsten, 2026-12-24). The server gives each room's
// threads by itself, 5 at a time, newest reply first; there is no list over all rooms. This is the
// one place that asks for pages: how far each room is loaded, down to which time the rooms can be
// shown as one list, and which room to ask next. Tested in AppTests (ChatThreadPagerTests).

import Foundation
import MatrixRustSDK

/// One room's threads, a page at a time: the SDK's ThreadListService, a stand-in in the tests.
@MainActor
protocol ChatThreadPages: AnyObject {
    /// How many threads are loaded.
    var count: Int { get }
    /// The newest reply of the thread that is furthest back; nil while nothing is loaded. Threads
    /// whose time is not known yet are left out here.
    var oldest: Date? { get }
    /// The newest reply the first page named; nil while its time is not known.
    var newest: Date? { get }
    var roots: Set<String> { get }
    var isAtEnd: Bool { get }
    func next() async throws
    /// Back to nothing loaded; the next page is the newest again.
    func restart() async
    /// The list does not say when some replies were written, and `loadTimes` can ask (ChatThreadTimes).
    var needsTimes: Bool { get }
    func loadTimes() async
    /// Takes those known by now from elsewhere; whether there were any.
    func learnTimes() -> Bool
}

extension ChatThreadPages {
    var needsTimes: Bool { false }
    func loadTimes() async {}
    func learnTimes() -> Bool { false }
}

@MainActor
final class ChatThreadPager {
    /// A room that takes longer than this holds nobody up: the other rooms' threads show without
    /// it, and its own slot in when they come.
    static let patience: Duration = .seconds(5)
    /// The most pages one search or one "Mehr anzeigen" asks a room for.
    static let pageLimit = 60
    /// The rows that fill a screen, in either look: what opening the list loads for.
    static let firstScreen = 12

    private struct Room {
        let pages: ChatThreadPages
        /// Every thread with a newer reply than this is loaded.
        var downTo: Date?
        var isAtEnd = false
        /// The last page failed or is overdue.
        var isLate = false
        /// Its first page came; `top` was the newest reply then, nil without a thread.
        var hasStarted = false
        var isBeginning = false
        var top: Date?
        /// The first page had no thread.
        var wasEmpty = false
        var running: Task<Bool, Never>?

        /// How far it is loaded is not known yet.
        @MainActor var lacksTimes: Bool { hasStarted && (pages.needsTimes || downTo == nil && pages.count > 0) }
    }

    private var rooms: [String: Room] = [:]
    private let patience: Duration
    private var isInUse = false
    private var loadingTimes: Task<Void, Never>?
    private var timesWanted: [String] = []

    /// Rows older than this wait: a room that is not loaded so far down could have a thread between
    /// them. It only moves down, so a row on screen never goes away again.
    private(set) var shownDownTo = Date.distantFuture
    /// A room's page came, failed or is overdue.
    var changed: (_ roomID: String) -> Void = { _ in }
    /// Before these rooms are asked for times: the red dots' data may be about to bring them.
    var beforeTimes: (_ roomIDs: Set<String>) async -> Void = { _ in }

    /// The device itself has no network: nobody waits for an answer. The page is asked for all the
    /// same and counts when it comes.
    var isOffline = false {
        didSet {
            guard isOffline, !oldValue else { return }
            let waiting = rooms.filter { !$0.value.isLate && $0.value.running != nil }.keys
            for roomID in waiting { rooms[roomID]?.isLate = true }
            settle()
            for roomID in waiting { changed(roomID) }
        }
    }

    init(patience: Duration = ChatThreadPager.patience) { self.patience = patience }

    /// The reader is no longer in the room.
    func remove(_ roomID: String) {
        rooms[roomID] = nil
        settle()
    }

    /// All of them at once: a room that ends before the next is known would count as the whole list.
    func add(_ new: [String: ChatThreadPages]) {
        for (roomID, pages) in new where rooms[roomID] == nil { rooms[roomID] = Room(pages: pages) }
        settle()
    }

    /// No room has more.
    var isComplete: Bool { rooms.values.allSatisfy(\.isAtEnd) }
    func isAtEnd(_ roomID: String) -> Bool { rooms[roomID]?.isAtEnd ?? true }
    /// Its first page came.
    func hasStarted(_ roomID: String) -> Bool { rooms[roomID]?.hasStarted ?? false }
    /// Its first page failed or is overdue.
    func isMissing(_ roomID: String) -> Bool { rooms[roomID].map { !$0.hasStarted && $0.isLate } ?? false }
    /// Every thread with a newer reply than this is loaded; nil while that is not known.
    func downTo(_ roomID: String) -> Date? { rooms[roomID]?.downTo }
    /// The newest reply when the room's first page came: only a thread with a later one can be
    /// missing from its list.
    func top(_ roomID: String) -> Date? { rooms[roomID]?.top }

    /// Of the threads known otherwise, by their newest reply, those started since the room was loaded.
    func startedSince(_ roomID: String, known: [String: Date]) -> Set<String> {
        guard let room = rooms[roomID], room.hasStarted, let top = room.top ?? (room.wasEmpty ? .distantPast : nil) else { return [] }
        return Set(known.filter { $0.value > top }.keys)
    }

    /// The room's first page, asked for again after a failure: cards elsewhere need it too, not only
    /// the open list. After the last pause it is left to the next `start` or the opened list.
    func begin(_ roomID: String, pauses: [Duration] = [.seconds(2), .seconds(5), .seconds(10), .seconds(20), .seconds(30)]) async {
        guard rooms[roomID]?.isBeginning == false else { return }
        rooms[roomID]?.isBeginning = true
        for pause in pauses.map(Optional.some) + [nil] {
            guard rooms[roomID]?.hasStarted == false else { break }
            await pageInTime(roomID)
            guard rooms[roomID]?.hasStarted == false, let pause else { break }
            try? await Task.sleep(for: pause)
        }
        rooms[roomID]?.isBeginning = false
    }

    /// The room's next page; false when it failed. One at a time: who asks meanwhile waits for the
    /// same page.
    @discardableResult
    func page(_ roomID: String) async -> Bool {
        guard let room = rooms[roomID] else { return false }
        if let running = room.running { return await running.value }
        guard !room.isAtEnd else { return true }
        return await run(roomID) { pages in
            do { try await pages.next() } catch { return false }
            return true
        }
    }

    /// The same, for a list somebody looks at: false too when it takes longer than `patience`. The
    /// page still counts when it comes.
    @discardableResult
    func pageInTime(_ roomID: String) async -> Bool {
        if isOffline {
            Task { await page(roomID) }
        } else if let answer = await ChatOpeningWait.answer(within: patience, { await self.page(roomID) }) {
            return answer
        }
        rooms[roomID]?.isLate = true
        settle()
        changed(roomID)
        return false
    }

    @discardableResult
    private func run(_ roomID: String, _ work: @escaping @MainActor (ChatThreadPages) async -> Bool) async -> Bool {
        guard let pages = rooms[roomID]?.pages else { return false }
        let task = Task { @MainActor [weak self] in
            let isDone = await work(pages)
            self?.finish(roomID, isDone: isDone)
            return isDone
        }
        rooms[roomID]?.running = task
        return await task.value
    }

    private func finish(_ roomID: String, isDone: Bool) {
        guard var room = rooms[roomID] else { return }
        room.running = nil
        room.isLate = !isDone
        room.isAtEnd = room.pages.isAtEnd
        if isDone, !room.hasStarted {
            room.hasStarted = true
            room.top = room.pages.newest
            room.wasEmpty = room.pages.count == 0
        }
        // A new reply lifts the oldest thread, and the room is still loaded as far as before.
        room.downTo = [room.downTo, room.pages.oldest].compactMap { $0 }.min()
        rooms[roomID] = room
        settle()
        changed(roomID)
    }

    func learnTimes(_ roomID: String) -> Bool {
        guard rooms[roomID]?.pages.learnTimes() == true else { return false }
        timesCame(roomID)
        return true
    }

    /// Times the room's list had left out are known now.
    private func timesCame(_ roomID: String) {
        guard var room = rooms[roomID], room.hasStarted else { return }
        room.top = room.top ?? room.pages.newest
        room.downTo = [room.downTo, room.pages.oldest].compactMap { $0 }.min()
        rooms[roomID] = room
        settle()
    }

    /// Asks for them, for a list somebody looks at: two rooms at a time, and it shows meanwhile.
    private func loadTimes() async {
        while let loadingTimes { await loadingTimes.value }
        func wanted() -> [String] { rooms.filter { $0.value.pages.needsTimes }.keys.sorted() }
        guard !wanted().isEmpty else { return }
        let task = Task { @MainActor in
            await beforeTimes(Set(wanted()))
            timesWanted = wanted()
            async let one: Void = workOnTimes()
            async let two: Void = workOnTimes()
            _ = await (one, two)
        }
        loadingTimes = task
        await task.value
        loadingTimes = nil
    }

    private func workOnTimes() async {
        while let roomID = timesWanted.popLast() {
            guard let pages = rooms[roomID]?.pages, pages.needsTimes else { continue }
            _ = await ChatOpeningWait.answer(within: patience) { @MainActor in
                await pages.loadTimes()
                self.timesCame(roomID)
                self.changed(roomID)
                return true
            }
        }
    }

    private func settle() {
        guard !rooms.isEmpty else { return }
        let waiting = rooms.values.filter { !$0.isAtEnd && !$0.isLate && !$0.lacksTimes }.map { $0.downTo ?? .distantFuture }
        let line = waiting.max() ?? .distantPast
        // Nobody has looked yet: no row to keep.
        shownDownTo = isInUse ? min(shownDownTo, line) : line
    }

    /// Asks for pages until `rows` rows can show, and only the rooms that keep one of them back.
    /// `times`: the newest reply of every row loaded so far, newest first; a row that shows
    /// whatever its age (pinned, or with a mark) counts as `.distantFuture`.
    func load(rows: Int, times: () -> [Date]) async {
        isInUse = true
        var failed = Set<String>()
        for _ in 0..<Self.pageLimit {
            await loadTimes()
            let due = due(rows: rows, times: times()).subtracting(failed)
            guard !due.isEmpty else { return }
            await withTaskGroup(of: String?.self) { group in
                for roomID in due {
                    group.addTask { await self.pageInTime(roomID) ? nil : roomID }
                }
                for await roomID in group { if let roomID { failed.insert(roomID) } }
            }
        }
    }

    /// The rooms that could still have a thread among the first `rows`.
    private func due(rows: Int, times: [Date]) -> Set<String> {
        let last = times.count >= rows && rows > 0 ? times[rows - 1] : nil
        return Set(rooms.filter { _, room in
            guard !room.isAtEnd else { return false }
            // The times could not be had: more pages would not say more.
            guard let downTo = room.downTo else { return !room.lacksTimes }
            guard let last else { return true }
            return downTo > last
        }.keys)
    }
}

/// A room's threads started after its list was loaded. The SDK's list does not take them in; loading
/// it again would ask for every page once more, and leave nothing when that fails. So a second list
/// of the same room is loaded from the top, only as far as they lie.
@MainActor
final class ChatThreadNewer {
    private let pages: ChatThreadPages
    private var running: Task<Bool, Never>?
    /// It holds what the last `load` was for. False while loading and after a failure: what was
    /// shown before stays.
    private(set) var isWhole = false

    init(_ pages: ChatThreadPages) { self.pages = pages }

    /// Until all of `roots` are found, or nothing newer than `top` is left; false when a page failed.
    /// Without `roots` everything down to `top`.
    func load(_ roots: Set<String>?, top: Date?) async -> Bool {
        while let running { _ = await running.value }
        let pages = pages
        isWhole = false
        let task = Task { @MainActor in
            await pages.restart()
            for _ in 0..<ChatThreadPager.pageLimit {
                do { try await pages.next() } catch { return false }
                if pages.isAtEnd || roots?.isSubset(of: pages.roots) != false { break }
                if let top, let oldest = pages.oldest, oldest <= top { break }
            }
            return true
        }
        running = task
        isWhole = await task.value
        running = nil
        return isWhole
    }
}

/// The SDK's thread list of one room.
@MainActor
final class ChatThreadServicePages: ChatThreadPages {
    let service: ThreadListService
    private let newestReplies: ChatThreadNewest
    private let times: ChatThreadTimes
    /// The first page's replies as they came: a later one says nothing about what is missing.
    private var first: [(root: String, reply: String)]?

    init(_ service: ThreadListService, newest: ChatThreadNewest, times: ChatThreadTimes) {
        self.service = service
        self.times = times
        newestReplies = newest
    }

    var count: Int { service.items().count }
    var oldest: Date? { service.items().compactMap { newestReplies.date($0) }.min() }
    var newest: Date? {
        let dates = (first ?? []).map { newestReplies.date($0.reply, root: $0.root) }
        return dates.contains(nil) ? nil : dates.compactMap(\.self).max()
    }
    var roots: Set<String> { Set(service.items().map(\.rootEvent.eventId)) }
    var isAtEnd: Bool { service.paginationState() == .idle(endReached: true) }
    var needsTimes: Bool { times.isMissing(service.items()) }
    func next() async throws {
        try await service.paginate()
        let items = service.items()
        times.took(items)
        if first == nil { first = items.compactMap { item in item.latestEvent.map { (item.rootEvent.eventId, $0.eventId) } } }
    }
    func loadTimes() async { await times.load(service.items()) }
    func learnTimes() -> Bool { times.learn() }
    func restart() async {
        times.restart()
        first = nil
        await service.reset()
    }
}
