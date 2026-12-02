import XCTest

/// After one's own reply in a thread, the reply is in sight: in a long thread read from the
/// middle, with the keyboard open (Thorsten, 2026-12-02: "Klar").
final class ThreadSendUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    func testOwnReplyInALongThreadIsInSight() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try other.send("Langer Thread \(stamp)", in: room)
        for n in 1...40 { _ = try other.send("Antwort \(n) von \(stamp)", in: room, thread: root) }

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        let newest = app.staticTexts["Antwort 40 von \(stamp)"]
        XCTAssertTrue(newest.waitForExistence(timeout: 120), "the thread did not open")

        // Read up the thread, away from the newest reply.
        for _ in 0..<6 { app.swipeDown(velocity: .fast) }
        XCTAssertFalse(newest.isHittable, "still at the newest reply")

        let composer = app.textViews.firstMatch
        composer.tap()
        let text = "Meine Antwort \(stamp)"
        composer.typeText(text)
        app.buttons["room-send_button"].tap()

        let mine = app.staticTexts[text]
        XCTAssertTrue(mine.waitForExistence(timeout: 30), "the reply does not show")
        sleep(2)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)
        XCTAssertTrue(mine.isHittable, "the own reply is out of sight after sending")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard closed")
    }
}
