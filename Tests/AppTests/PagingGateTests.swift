@testable import IBChatKit
import XCTest

/// A room or thread asks for older messages one page at a time, and a request that came while
/// the previous page was still ending is not lost (hub#142).
@MainActor
final class PagingGateTests: XCTestCase {
    /// A page that is steered by the test: it starts, then waits until the test lets it end.
    @MainActor
    private final class Pages {
        private(set) var started = 0
        private var ends: [CheckedContinuation<Bool, Never>] = []
        private var startWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

        func page() async -> Bool {
            started += 1
            for (count, waiter) in startWaiters where count == started { waiter.resume() }
            startWaiters.removeAll { $0.0 == started }
            return await withCheckedContinuation { ends.append($0) }
        }

        /// Waits until page number `count` has started.
        func waitForStart(_ count: Int) async {
            if started >= count { return }
            await withCheckedContinuation { startWaiters.append((count, $0)) }
        }

        /// Ends the running page; `true` when more may be loaded after it.
        func end(_ more: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
            guard !ends.isEmpty else { return XCTFail("no page is running", file: file, line: line) }
            ends.removeFirst().resume(returning: more)
        }
    }

    /// Lets the gate's own task run to its next wait.
    private func settle(_ gate: PagingGate) async {
        for _ in 0..<20 { await Task.yield() }
    }

    /// The empty room: the table asks again while the first page is still ending. That request
    /// is made up once the first page has ended.
    func testARequestDuringAPageIsMadeUpAfterIt() async {
        let gate = PagingGate()
        let pages = Pages()
        gate.request(pages.page)
        await pages.waitForStart(1)

        gate.request(pages.page)
        gate.request(pages.page)
        XCTAssertEqual(pages.started, 1, "only one page at a time")

        pages.end()
        await settle(gate)
        XCTAssertEqual(pages.started, 2, "the request that came during the first page was dropped")

        pages.end()
        await settle(gate)
        XCTAssertEqual(pages.started, 2, "two requests during one page make up one page, not two")
        XCTAssertFalse(gate.isRunning)
    }

    /// The start of the room: the page says nothing more is there. A request that came during it
    /// is not made up, and nothing runs on its own.
    func testAtTheStartNothingIsMadeUp() async {
        let gate = PagingGate()
        let pages = Pages()
        gate.request(pages.page)
        await pages.waitForStart(1)
        gate.request(pages.page)

        pages.end(false)
        await settle(gate)
        XCTAssertEqual(pages.started, 1)
        XCTAssertFalse(gate.isRunning)
    }

    /// No network: every page fails at once. A request during a failed page is not repeated, so
    /// the gate never runs on its own; the next request starts the next page as before.
    func testWithoutNetworkNothingRunsOnItsOwn() async {
        let gate = PagingGate()
        var calls = 0
        let failing: @MainActor () async -> Bool = { calls += 1; await Task.yield(); return false }
        gate.request(failing)
        gate.request(failing)
        gate.request(failing)
        await settle(gate)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(gate.isRunning)

        gate.request(failing)
        await settle(gate)
        XCTAssertEqual(calls, 2, "a new request after the failure starts a page")
        XCTAssertFalse(gate.isRunning)
    }

    /// Room and thread timelines both ask through the gate.
    func testTheTimelineAsksThroughTheGate() throws {
        let root = ProcessInfo.processInfo.environment["IPHONEBLOG_SOURCE_ROOT"]
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().path
        let source = try String(contentsOfFile: root + "/Vendor/ElementX/ElementX/Sources/Screens/Timeline/TimelineViewModel.swift",
                                encoding: .utf8)
        XCTAssertTrue(source.contains("backPaging.request"), "TimelineViewModel.paginateBackwards uses PagingGate")
        XCTAssertFalse(source.contains("paginateBackwardsTask"), "no second one-at-a-time rule beside the gate")
    }
}
