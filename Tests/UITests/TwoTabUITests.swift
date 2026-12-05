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
        let app = try launch(["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? ""])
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
        let started = Date()
        app.buttons["two.send"].tap()

        let text = timeline.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "the message did not show at once")
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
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

    /// A message in "two" gets a reaction from its menu and an answer that quotes it.
    func testReactAndReplyInTwo() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "two", "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? ""])
        let composer = app.descendants(matching: .any)["two.composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "no room in two")
        let timeline = app.collectionViews["two.timeline"]
        XCTAssertTrue(timeline.descendants(matching: .any)["two.message"].firstMatch.waitForExistence(timeout: 60), "no history")

        // Send a message and wait until it is sent: only a sent message can be answered.
        let marker = "rx\(Int.random(in: 10000...99999))"
        composer.tap()
        composer.typeText("Frage \(marker)")
        app.buttons["two.send"].tap()
        let text = timeline.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Frage \(marker)")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the message did not show")
        let sending = timeline.descendants(matching: .any)["two.message.sending"]
        let deadline = Date().addingTimeInterval(30)
        while sending.exists, Date() < deadline { usleep(300_000) }

        // A long press: the menu. Its first quick reaction goes on the message.
        text.press(forDuration: 0.8)
        let react = app.buttons.matching(identifier: "two.menu.react").firstMatch
        XCTAssertTrue(react.waitForExistence(timeout: 10), "no menu after the long press")
        react.tap()
        let chip = timeline.buttons.matching(NSPredicate(format: "identifier == 'two.reaction' AND label BEGINSWITH '👍'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "no reaction under the message")

        // Antworten: the bar above the composer, then the answer quotes the message.
        text.press(forDuration: 0.8)
        let reply = app.buttons["two.menu.reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 10), "no Antworten in the menu")
        reply.tap()
        XCTAssertTrue(app.descendants(matching: .any)["two.intent"].waitForExistence(timeout: 5), "no reply bar")
        composer.tap()
        composer.typeText("Antwort \(marker)")
        app.buttons["two.send"].tap()
        let answer = timeline.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Antwort \(marker)")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 10), "the answer did not show")
        let quote = timeline.buttons.matching(NSPredicate(format: "identifier == 'two.message.reply' AND label CONTAINS %@", "Frage \(marker)")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 20), "the answer does not quote the message")
        XCTAssertFalse(app.descendants(matching: .any)["two.intent"].exists, "the reply bar stayed")
        attach(app, "two-react-reply")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
