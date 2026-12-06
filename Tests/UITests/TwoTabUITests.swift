import XCTest

/// Tab "two": #one's rooms on our own conversation views (docs/architecture.md, "#two: our own
/// chat views"). Opens a room there, sends a message and sees it at the end at once (the local
/// echo), then sent.
final class TwoTabUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
        guard let url = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": url,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// The tab bar's "two" opens the room bar and a room on our views; a message sent there
    /// shows at the end at once and turns sent.
    func testSendInTwoShowsAtTheEnd() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
                              "IPHONEBLOG_EXPOSE_ECHO": "1"])
        let tab = app.tabBars.buttons["two"]
        XCTAssertTrue(tab.waitForExistence(timeout: 120), "no tab two")
        tab.tap()
        let composer = app.descendants(matching: .any)["two.composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "no room in two")
        XCTAssertTrue(app.buttons["one-room"].firstMatch.waitForExistence(timeout: 30), "no room bar in two")
        let timeline = app.collectionViews["two.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 10), "no timeline")
        XCTAssertTrue(timeline.descendants(matching: .any)["two.message"].firstMatch.waitForExistence(timeout: 60), "no history")

        composer.tap()
        let marker = "two\(Int.random(in: 10000...99999))"
        composer.typeText("Hallo aus two \(marker)")
        app.buttons["two.send"].tap()

        // "At once" is measured in the app, from the send to its local echo on screen: one query
        // of the timeline takes 4 to 6 s on the CI Macs (runs 47502478899, 47504297564), so a
        // stopwatch here timed the runner, not the app.
        let echo = app.descendants(matching: .any)["two.debug.echo"]
        XCTAssertTrue(echo.waitForExistence(timeout: 30), "the local echo never showed")
        let millis = Int(echo.label.replacingOccurrences(of: "echo=", with: "")) ?? .max
        XCTAssertLessThan(millis, 2000, "the message took \(millis) ms to show")
        let text = timeline.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), "the message is not in the timeline")
        // At the end: the lowest message on screen, just above the composer.
        XCTAssertTrue(text.isHittable, "the new message is not in view")
        XCTAssertGreaterThan(text.frame.maxY, composer.frame.minY - 200, "the new message is not at the end")
        // Sent: no "Wird gesendet" left.
        let sending = timeline.descendants(matching: .any)["two.message.sending"]
        let deadline = Date().addingTimeInterval(30)
        while sending.exists, Date() < deadline { usleep(300_000) }
        XCTAssertFalse(sending.exists, "the message stayed sending")
        attach(app, "two-room-sent")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
