import XCTest

/// The hint at the ＠ list in a room with imported Slack authors sits above it and covers no real person
/// (ios#353, a tester on 2026-12-11: "Hinweis für slack user überdeckt Auswahl der echten User").
/// The test server's Allgemein has one imported author (scripts/test-homeserver.sh).
final class MentionHintUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheHintSitsUnderThePeopleItDoesNotCover() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        sleep(3)

        let composer = app.textViews["room-message_composer"].firstMatch
        composer.tap()
        composer.typeText("@")
        let hint = app.descendants(matching: .any).matching(identifier: "imported-authors-mention-hint").firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 20), "no hint under the ＠ list")
        let people = ["Anna K.", "ben", "writer"].map { name in
            app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
        }
        for person in people { XCTAssertTrue(person.waitForExistence(timeout: 10), "\(person) missing from the ＠ list") }
        sleep(1)
        save(app, "mention-hint")
        // Above the list, not under its cut-off last row (the list shows four and a half rows).
        let hintFrame = hint.frame
        for person in people {
            let row = person.frame
            XCTAssertFalse(row.intersects(hintFrame.insetBy(dx: 0, dy: 0.5)),
                           "the hint \(hintFrame.integral) covers \(person.label) \(row.integral)")
            XCTAssertLessThanOrEqual(hintFrame.maxY, row.minY + 0.5,
                                     "the hint \(hintFrame.integral) is not above \(person.label) \(row.integral)")
        }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "slack_")).firstMatch.exists,
                       "an imported author is in the ＠ list")
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
