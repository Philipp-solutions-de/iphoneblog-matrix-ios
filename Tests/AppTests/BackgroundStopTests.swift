@testable import iphoneblog
import XCTest

/// Going to the background: iOS ends an app that is suspended while it writes to the chat's
/// database (0xdead10cc, hub#209). So the time is asked for before the sync stops and given back
/// only after the last write.
@MainActor
final class BackgroundStopTests: XCTestCase {
    private var steps: [String] = []
    private var expire: (@MainActor () -> Void)?

    private func time(granted: Bool = true) -> BackgroundStop.Time {
        .init(ask: { expired in
            self.steps.append("ask")
            self.expire = expired
            return granted ? UIBackgroundTaskIdentifier(rawValue: 7) : .invalid
        }, giveBack: { id in
            self.steps.append("give back \(id.rawValue)")
        }, wait: { _ in
            self.steps.append("wait")
        })
    }

    func testTimeIsAskedForFirstAndGivenBackLast() async {
        await BackgroundStop.run(time: time()) {
            self.steps.append("stop begins")
            await Task.yield()
            self.steps.append("stop ends")
        }
        XCTAssertEqual(steps, ["ask", "stop begins", "stop ends", "wait", "give back 7"])
    }

    /// A stop that hangs must not keep the time past iOS' limit: that ends the app as well.
    func testTheTimeGoesBackOnceWhenItRunsOut() async {
        await BackgroundStop.run(time: time()) {
            self.expire?()
            self.steps.append("stop ends")
        }
        XCTAssertEqual(steps, ["ask", "give back 7", "stop ends", "wait"])
    }

    func testWithoutTimeTheSyncStopsAllTheSame() async {
        await BackgroundStop.run(time: time(granted: false)) { self.steps.append("stop") }
        XCTAssertEqual(steps, ["ask", "stop", "wait"])
    }

    /// Back in front before the stop is through: the sync must run afterwards.
    func testAQuickReturnStartsTheSyncAgainAfterTheStop() async {
        var isRunning = true
        var isInFront = false
        await BackgroundStop.run(time: time(), stop: {
            isInFront = true
            isRunning = true // enterForeground()'s start, ahead of the stop
            await Task.yield()
            isRunning = false
        }, isInFront: { isInFront }, restart: { isRunning = true })
        XCTAssertTrue(isRunning)
        XCTAssertEqual(steps, ["ask", "give back 7"])
    }

    func testInTheBackgroundTheSyncStaysStopped() async {
        await BackgroundStop.run(time: time(), stop: { self.steps.append("stop") }, isInFront: { false },
                                 restart: { self.steps.append("restart") })
        XCTAssertEqual(steps, ["ask", "stop", "wait", "give back 7"])
    }
}
