import XCTest
@testable import iphoneblog

/// ios#606: sending goes on after a network failure, without hammering a server that is down.
@MainActor
final class SendQueueKeeperTests: XCTestCase {
    private var enabled = 0
    private var reachable = true
    private var pauses: [Duration] = []
    private var ends: [CheckedContinuation<Void, Never>] = []
    private lazy var keeper = SendQueueKeeper(enable: { [weak self] in self?.enabled += 1 },
                                              canReach: { [weak self] in self?.reachable ?? false },
                                              wait: { [weak self] pause in await self?.waits(pause) })

    private func waits(_ pause: Duration) async {
        pauses.append(pause)
        await withCheckedContinuation { ends.append($0) }
    }

    /// Lets what was started run.
    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    private func endPause() async {
        guard !ends.isEmpty else { return XCTFail("no pause runs") }
        ends.removeFirst().resume()
        await settle()
    }

    override func tearDown() async throws { ends.forEach { $0.resume() }; ends = [] }

    private func fails() async { keeper.heard(.failed(isRecoverable: true)); await settle() }

    func testAFailureIsFollowedByAnotherTryAfterAPause() async {
        await fails()
        XCTAssertEqual(enabled, 0, "tried again at once")
        await endPause()
        XCTAssertEqual(enabled, 1, "sending stays off")
    }

    func testThePausesGrowToAMinuteAndASentMessageShortensThem() async {
        for _ in 0..<7 { await fails(); await endPause() }
        XCTAssertEqual(pauses, [2, 4, 8, 16, 32, 60, 60].map { .seconds($0) })
        keeper.heard(.sent)
        await fails()
        XCTAssertEqual(pauses.last, .seconds(2))
    }

    func testSeveralRoomsFailingShareOnePause() async {
        for _ in 0..<5 { await fails() }
        XCTAssertEqual(pauses.count, 1)
        await endPause()
        XCTAssertEqual(enabled, 1)
    }

    /// The network, the sync or the app is back, or the app has just started.
    func testBackMeansAtOnce() async {
        for _ in 0..<3 { await fails(); await endPause() }
        await fails()
        keeper.resume(); await settle()
        XCTAssertEqual(enabled, 4)
        await endPause() // the pause that was given up
        XCTAssertEqual(enabled, 4, "a pause that was given up still tried")
        await fails()
        XCTAssertEqual(pauses.last, .seconds(2), "the pause does not start small again")
    }

    /// A server that answers but cannot sync: "running" and "offline" follow each other quickly.
    func testASyncThatKeepsStoppingStartsNothing() async {
        await fails()
        for _ in 0..<5 {
            keeper.syncChanged(isRunning: true); await settle()
            keeper.syncChanged(isRunning: false); await settle()
        }
        ends.dropFirst().forEach { $0.resume() } // their two seconds, all given up
        ends = Array(ends.prefix(1))
        await settle()
        XCTAssertEqual(enabled, 0, "each start of the sync tried again")
        keeper.syncChanged(isRunning: true); await settle()
        ends.removeLast().resume(); await settle()
        XCTAssertEqual(enabled, 1, "a sync that runs on does not switch sending on")
    }

    func testANewMessageDoesNotWaitForThePause() async {
        keeper.heard(.written); await settle()
        XCTAssertEqual(enabled, 0, "nothing had failed")
        await fails()
        keeper.heard(.written); await settle()
        XCTAssertEqual(enabled, 1)
    }

    func testARefusedMessageIsNotTriedAgain() async {
        keeper.heard(.failed(isRecoverable: false)); await settle()
        XCTAssertEqual(pauses, [])
        XCTAssertEqual(enabled, 0)
    }

    func testNothingRunsInTheBackgroundOrWithoutANetwork() async {
        await fails()
        keeper.pause()
        await endPause()
        await fails()
        keeper.heard(.written); await settle()
        XCTAssertEqual(enabled, 0, "tried in the background")
        reachable = false
        keeper.resume(); await settle()
        XCTAssertEqual(enabled, 0, "tried without a network")
        reachable = true
        keeper.resume(); await settle()
        XCTAssertEqual(enabled, 1)
    }
}
