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
    /// The newest reply of the thread that is furthest back; nil while nothing is loaded.
    var oldest: Date? { get }
    var newest: Date? { get }
    var roots: Set<String> { get }
    var isAtEnd: Bool { get }
    func next() async throws
    /// Back to nothing loaded; the next page is the newest again.
    func restart() async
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
        var running: Task<Bool, Never>?
    }

    private var rooms: [String: Room] = [:]
    private let patience: Duration
    private var isInUse = false

    /// Rows older than this wait: a room that is not loaded so far down could have a thread between
    /// them. It only moves down, so a row on screen never goes away again.
    private(set) var shownDownTo = Date.distantFuture
    /// A room's page came, failed or is overdue.
    var changed: (_ roomID: String) -> Void = { _ in }

    init(patience: Duration = ChatThreadPager.patience) { self.patience = patience }

    /// All of them at once: a room that ends before the next is known would count as the whole list.
    func add(_ new: [String: ChatThreadPages]) {
        for (roomID, pages) in new where rooms[roomID] == nil { rooms[roomID] = Room(pages: pages) }
        // Nobody has looked yet: the new rooms count from the start.
        if !isInUse { shownDownTo = .distantFuture }
        settle()
    }

    /// No room has more.
    var isComplete: Bool { rooms.values.allSatisfy(\.isAtEnd) }
    func isAtEnd(_ roomID: String) -> Bool { rooms[roomID]?.isAtEnd ?? true }
    /// The newest reply when the room's first page came: only a thread with a later one can be
    /// missing from its list.
    func top(_ roomID: String) -> Date? { rooms[roomID]?.top }

    /// Of the threads known otherwise, by their newest reply, those started since the room was loaded.
    func startedSince(_ roomID: String, known: [String: Date]) -> Set<String> {
        guard let room = rooms[roomID], room.hasStarted else { return [] }
        return Set(known.filter { $0.value > room.top ?? .distantPast }.keys)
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
        if let answer = await ChatOpeningWait.answer(within: patience, { await self.page(roomID) }) { return answer }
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
        }
        // A new reply lifts the oldest thread, and the room is still loaded as far as before.
        room.downTo = [room.downTo, room.pages.oldest].compactMap { $0 }.min()
        rooms[roomID] = room
        settle()
        changed(roomID)
    }

    private func settle() {
        guard !rooms.isEmpty else { return }
        let waiting = rooms.values.filter { !$0.isAtEnd && !$0.isLate }.map { $0.downTo ?? .distantFuture }
        shownDownTo = min(shownDownTo, waiting.max() ?? .distantPast)
    }

    /// Asks for pages until `rows` rows can show, and only the rooms that keep one of them back.
    /// `times`: the newest reply of every row loaded so far, newest first; a row that shows
    /// whatever its age (pinned, or with a mark) counts as `.distantFuture`.
    func load(rows: Int, times: () -> [Date]) async {
        isInUse = true
        var failed = Set<String>()
        for _ in 0..<Self.pageLimit {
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
            guard let last, let downTo = room.downTo else { return true }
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
    func load(_ roots: Set<String>, top: Date?) async -> Bool {
        while let running { _ = await running.value }
        let pages = pages
        isWhole = false
        let task = Task { @MainActor in
            await pages.restart()
            for _ in 0..<ChatThreadPager.pageLimit {
                do { try await pages.next() } catch { return false }
                if pages.isAtEnd || roots.isSubset(of: pages.roots) { break }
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
    init(_ service: ThreadListService) { self.service = service }

    var count: Int { service.items().count }
    var oldest: Date? { dates.min() }
    var newest: Date? { dates.max() }
    var roots: Set<String> { Set(service.items().map(\.rootEvent.eventId)) }
    private var dates: [Date] {
        service.items().map { Date(timeIntervalSince1970: TimeInterval(($0.latestEvent ?? $0.rootEvent).timestamp) / 1000) }
    }
    var isAtEnd: Bool { service.paginationState() == .idle(endReached: true) }
    func next() async throws { try await service.paginate() }
    func restart() async { await service.reset() }
}
