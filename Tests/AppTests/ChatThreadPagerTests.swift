import XCTest
@testable import IBChatKit

/// "Threads" over all rooms from lists that each hold one room (hub#214): what may show, whom to ask
/// next, and how often.
@MainActor
final class ChatThreadPagerTests: XCTestCase {
    /// A room's threads as the server has them, by the minute of their newest reply.
    private final class Pages: ChatThreadPages {
        var threads: [Int]
        var loaded: [Int] = []
        var isAtEnd = false
        var asked = 0, restarts = 0
        var fails = false
        /// The server can answer with nothing and still have more.
        var isEmptyPage = false
        var delay: Duration?
        let size: Int

        init(_ threads: [Int], size: Int = 5) { self.threads = threads.sorted(by: >); self.size = size }

        var count: Int { loaded.count }
        var oldest: Date? { loaded.min().map(ChatThreadPagerTests.at) }
        var newest: Date? { loaded.max().map(ChatThreadPagerTests.at) }
        var roots: Set<String> { Set(loaded.map { "$\($0)" }) }

        func next() async throws {
            asked += 1
            if let delay { try? await Task.sleep(for: delay) }
            await Task.yield()
            if fails { throw URLError(.notConnectedToInternet) }
            if isEmptyPage { return }
            loaded += threads.dropFirst(loaded.count).prefix(size)
            isAtEnd = loaded.count >= threads.count
        }

        func restart() async { restarts += 1; loaded = []; isAtEnd = false }
    }

    nonisolated private static func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: Double(minute) * 60) }

    private func pager(_ rooms: [String: Pages], patience: Duration = .seconds(5)) async -> ChatThreadPager {
        let pager = ChatThreadPager(patience: patience)
        pager.add(rooms)
        for id in rooms.keys.sorted() { await pager.pageInTime(id) }
        return pager
    }

    private func times(_ rooms: [String: Pages]) -> [Date] { rooms.values.flatMap(\.loaded).sorted(by: >).map(Self.at) }
    /// What the list shows, newest first.
    private func shown(_ rooms: [String: Pages], _ pager: ChatThreadPager) -> [Int] {
        rooms.values.flatMap(\.loaded).sorted(by: >).filter { Self.at($0) >= pager.shownDownTo }
    }

    /// A quiet room's old threads wait until the busy one is loaded down to them.
    func testARowShowsOnceNoRoomCanHaveOneAboveIt() async {
        let rooms = ["busy": Pages(Array(100...120)), "quiet": Pages([1, 2, 3, 110])]
        let pager = await pager(rooms)
        XCTAssertEqual(shown(rooms, pager), [120, 119, 118, 117, 116], "110 may still have a neighbour above it")
        await pager.load(rows: 12) { self.times(rooms) }
        XCTAssertEqual(shown(rooms, pager).prefix(12), [120, 119, 118, 117, 116, 115, 114, 113, 112, 111, 110, 110])
        XCTAssertFalse(pager.isComplete)
    }

    /// Only rooms that could have one of the wanted rows are asked, and none twice for nothing.
    func testOnlyTheRoomsThatKeepARowBackAreAsked() async {
        let rooms = ["busy": Pages(Array(100...140)), "quiet": Pages(Array(1...20)), "small": Pages([130, 129])]
        let pager = await pager(rooms)
        XCTAssertEqual(rooms.values.map(\.asked), [1, 1, 1], "one page each at the start")
        await pager.load(rows: 12) { self.times(rooms) }
        XCTAssertEqual(rooms["busy"]?.asked, 3)
        XCTAssertEqual(rooms["quiet"]?.asked, 1)
        XCTAssertEqual(rooms["small"]?.asked, 1, "a room at its end is not asked again")
        await pager.load(rows: 12) { self.times(rooms) }
        XCTAssertEqual(rooms["busy"]?.asked, 3, "opening the list again asks for nothing")
    }

    /// C71: going on shows every thread, each once, and only then is the list complete.
    func testGoingOnReachesEveryThread() async {
        let rooms = ["a": Pages(Array(stride(from: 1, through: 99, by: 2))), "b": Pages(Array(stride(from: 2, through: 40, by: 2))), "none": Pages([])]
        let pager = await pager(rooms)
        var last: [Int] = []
        for rows in stride(from: 12, through: 100, by: 25) {
            await pager.load(rows: rows) { self.times(rooms) }
            let now = shown(rooms, pager)
            XCTAssertEqual(Array(now.prefix(last.count)), last, "rows already there stay where they are")
            last = now
        }
        XCTAssertTrue(pager.isComplete)
        XCTAssertEqual(last, (Array(stride(from: 1, through: 99, by: 2)) + Array(stride(from: 2, through: 40, by: 2))).sorted(by: >))
    }

    /// Rows that are not listed (a muted room's) do not count as a screen filled.
    func testItLoadsForRowsThatShow() async {
        let rooms = ["muted": Pages(Array(100...110)), "open": Pages(Array(1...30))]
        let pager = await pager(rooms)
        await pager.load(rows: 12) { (rooms["open"]?.loaded ?? []).map(Self.at) }
        XCTAssertGreaterThanOrEqual(shown(rooms, pager).filter { $0 <= 30 }.count, 12)
    }

    /// Rows that show at any age fill the screen without a page.
    func testPinnedAndMarkedRowsNeedNoPage() async {
        let rooms = ["busy": Pages(Array(100...140))]
        let pager = await pager(rooms)
        await pager.load(rows: 12) { Array(repeating: .distantFuture, count: 12) + self.times(rooms) }
        XCTAssertEqual(rooms["busy"]?.asked, 1)
    }

    /// A room without an answer holds nobody up; asked again later, its threads slot in and nothing
    /// that showed goes away.
    func testAFailingRoomDropsOutAndComesBack() async {
        let rooms = ["down": Pages(Array(50...60)), "up": Pages(Array(1...8))]
        rooms["down"]?.fails = true
        let pager = await pager(rooms)
        await pager.load(rows: 12) { self.times(rooms) }
        XCTAssertEqual(shown(rooms, pager), [8, 7, 6, 5, 4, 3, 2, 1])
        XCTAssertEqual(rooms["down"]?.asked, 2, "asked once more for the list, then left")
        XCTAssertFalse(pager.isComplete, "the list does not say it has everything")
        rooms["down"]?.fails = false
        await pager.load(rows: 25) { self.times(rooms) }
        XCTAssertEqual(shown(rooms, pager), (Array(50...60) + Array(1...8)).sorted(by: >))
        XCTAssertTrue(pager.isComplete)
    }

    func testASlowRoomDropsOutAndItsPageStillCounts() async throws {
        let rooms = ["slow": Pages(Array(50...53)), "fast": Pages(Array(1...3))]
        rooms["slow"]?.delay = .milliseconds(400)
        let pager = await pager(rooms, patience: .milliseconds(50))
        XCTAssertEqual(shown(rooms, pager), [3, 2, 1])
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(shown(rooms, pager), [53, 52, 51, 50, 3, 2, 1])
        XCTAssertEqual(rooms["slow"]?.asked, 1)
    }

    /// Two who ask at once get the same page.
    func testOnePageAtATime() async {
        let rooms = ["a": Pages(Array(1...20))]
        // Long enough that the second asks while the first page is on its way: after it, the next
        // page would be right (red once in CI).
        rooms["a"]?.delay = .milliseconds(300)
        let pager = ChatThreadPager()
        pager.add(rooms)
        async let first = pager.page("a")
        async let second = pager.page("a")
        _ = await (first, second)
        XCTAssertEqual(rooms["a"]?.asked, 1)
    }

    /// ios#568: a first page that failed is asked for again without anybody opening the list.
    func testAFailedFirstPageIsAskedForAgain() async throws {
        let room = Pages(Array(1...8))
        room.fails = true
        let pager = ChatThreadPager()
        pager.add(["a": room])
        let begin = Task { await pager.begin("a", pauses: [.milliseconds(100), .milliseconds(100), .milliseconds(100)]) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(room.asked, 1)
        await pager.begin("a")
        XCTAssertEqual(room.asked, 1, "one at a time")
        room.fails = false
        await begin.value
        XCTAssertEqual(room.asked, 2)
        XCTAssertEqual(room.count, 5)
        await pager.begin("a")
        XCTAssertEqual(room.asked, 2, "a room that has its first page is not asked")
    }

    func testWithoutAnAnswerItStopsAsking() async {
        let room = Pages([1])
        room.fails = true
        let pager = ChatThreadPager()
        pager.add(["a": room])
        await pager.begin("a", pauses: [.milliseconds(10), .milliseconds(10)])
        XCTAssertEqual(room.asked, 3)
        room.fails = false
        await pager.begin("a", pauses: [])
        XCTAssertEqual(room.count, 1, "the next start asks again")
    }

    // MARK: Threads started since

    /// One request, however far the list is loaded; nothing of it is asked for again.
    func testAThreadStartedSinceCostsOnePage() async {
        for depth in [5, 50, 300] {
            let main = Pages(Array(1...400)), newer = Pages(Array(1...401))
            let rooms = ["a": main]
            let pager = await pager(rooms)
            await pager.load(rows: depth) { self.times(rooms) }
            let asked = main.asked
            XCTAssertEqual(pager.startedSince("a", known: ["$401": Self.at(401), "$400": Self.at(400), "$3": Self.at(3)]), ["$401"])
            let isDone = await ChatThreadNewer(newer).load(["$401"], top: pager.top("a"))
            XCTAssertTrue(isDone)
            XCTAssertEqual(newer.asked, 1, "\(depth) loaded")
            XCTAssertEqual(main.asked, asked)
            XCTAssertEqual(main.restarts, 0)
        }
    }

    /// Without the network the rows there stay, and it can be asked again.
    func testAFailureTakesNothingAwayAndCanBeTriedAgain() async {
        let pages = Pages(Array(1...12)), newer = ChatThreadNewer(pages)
        pages.fails = true
        let first = await newer.load(["$12"], top: Self.at(8))
        XCTAssertFalse(first)
        XCTAssertFalse(newer.isWhole, "the list must not take over what is there now: nothing")
        pages.fails = false
        let second = await newer.load(["$12"], top: Self.at(8))
        XCTAssertTrue(second)
        XCTAssertTrue(newer.isWhole)
        XCTAssertTrue(pages.roots.contains("$12"))
    }

    /// The first thread of a room that had none.
    func testTheFirstThreadOfAnEmptyRoomIsFound() async {
        let pager = await pager(["a": Pages([])])
        XCTAssertTrue(pager.isAtEnd("a"))
        XCTAssertNil(pager.top("a"))
        XCTAssertEqual(pager.startedSince("a", known: ["$1": Self.at(1)]), ["$1"])
        let isDone = await ChatThreadNewer(Pages([1])).load(["$1"], top: nil)
        XCTAssertTrue(isDone)
    }

    /// Before the first page nobody can say what was started since.
    func testNothingIsNewBeforeTheFirstPage() async {
        let failing = Pages([1])
        failing.fails = true
        let pager = await pager(["a": failing])
        XCTAssertEqual(pager.startedSince("a", known: ["$1": Self.at(1)]), [])
    }

    /// One that cannot be found ends the search where the old threads begin.
    func testTheSearchEndsAtWhatWasThereBefore() async {
        let pages = Pages(Array(1...300))
        _ = await ChatThreadNewer(pages).load(["$gone"], top: Self.at(292))
        XCTAssertEqual(pages.asked, 2)
    }

    /// A reply lifts the thread furthest down; the rows below the next one stay.
    func testANewReplyDoesNotTakeRowsAway() async {
        let rooms = ["a": Pages(Array(10...30)), "b": Pages([26])]
        let pager = await pager(rooms)
        let before = pager.shownDownTo
        rooms["a"]?.loaded = [40, 30, 29, 28, 27]
        rooms["a"]?.isEmptyPage = true
        await pager.page("a")
        XCTAssertEqual(rooms["a"]?.asked, 2)
        XCTAssertEqual(pager.shownDownTo, before)
    }

    /// A room that is known a moment later (ios#561) still counts for a list nobody has opened.
    func testRoomsThatComeLateCount() async {
        let late = Pages(Array(50...60))
        let rooms = ["a": Pages([1, 2])]
        let pager = await pager(rooms)
        XCTAssertEqual(pager.shownDownTo, .distantPast)
        pager.add(["late": late])
        XCTAssertEqual(pager.shownDownTo, .distantFuture)
        await pager.pageInTime("late")
        XCTAssertEqual(pager.shownDownTo, Self.at(56))
    }
}
