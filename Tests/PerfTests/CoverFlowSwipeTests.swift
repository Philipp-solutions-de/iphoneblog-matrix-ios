import XCTest

/// The cover flow's first swipe after a launch against a later one, on a device (Apple's hitch
/// metric exists only there; docs/performance.md, "The first swipe"). The first cover that
/// crossed the centre built the click's audio engine and started it on the main thread, and
/// the first swipe hitched where the later ones did not (Thorsten, 2026-12-06).
///
/// Signs in to the perf test homeserver when the runner names one (`TEST_RUNNER_IPHONEBLOG_TEST_*`,
/// as `scripts/perf.sh` sets them, over `scripts/lan-forward.py`), else uses the session stored
/// on the device. Not through `scripts/perf.sh device`, whose `testLaunch` signs out first:
///
///     xcodebuild test-without-building … -only-testing PerfTests/CoverFlowSwipeTests
final class CoverFlowSwipeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var options: XCTMeasureOptions {
        let o = XCTMeasureOptions()
        o.iterationCount = 5
        return o
    }

    private func app() throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        throw XCTSkip("Apple's hitch metric reports on a device only")
        #else
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
        ]
        // The perf test homeserver when the runner names one (scripts/perf.sh, lan-forward.py);
        // without it, the session stored on the device.
        let env = ProcessInfo.processInfo.environment
        if let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty {
            app.launchEnvironment.merge([
                "IPHONEBLOG_HOMESERVER": server,
                "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "",
                "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
                "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
                "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
                "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            ]) { _, new in new }
        }
        return app
        #endif
    }

    /// Launched, the posters in, and the row still: what Thorsten does before the first swipe.
    private func coverFlow(_ app: XCUIApplication) throws -> XCUIElement {
        let flow = app.descendants(matching: .any)["one.coverflow"]
        guard flow.waitForExistence(timeout: 30) else { throw XCTSkip("no cover flow: is a member signed in on the device?") }
        Thread.sleep(forTimeInterval: 3)
        return flow
    }

    /// One swipe a launch: each measured swipe is the first.
    func testFirstSwipe() throws {
        let app = try app()
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.launch()
            guard let flow = try? coverFlow(app) else { return XCTFail("no cover flow") }
            flow.swipeLeft(velocity: .slow)
            Thread.sleep(forTimeInterval: 2)
        }
    }

    /// The same swipe after one that is not measured.
    func testLaterSwipe() throws {
        let app = try app()
        app.launch()
        let flow = try coverFlow(app)
        flow.swipeLeft(velocity: .slow)
        Thread.sleep(forTimeInterval: 2)
        flow.swipeRight(velocity: .slow)
        Thread.sleep(forTimeInterval: 2)
        var left = true
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            if left { flow.swipeLeft(velocity: .slow) } else { flow.swipeRight(velocity: .slow) }
            left.toggle()
            Thread.sleep(forTimeInterval: 2)
        }
    }
}
