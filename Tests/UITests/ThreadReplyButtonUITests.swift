import XCTest

/// Replying in a thread without hunting for it: the thread button on a message's name line, next
/// to the reaction button, opens that message's thread with the cursor in the composer
/// (architecture.md, "Threads work as in Slack").
final class ThreadReplyButtonUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    func testThreadButtonOpensTheThreadReadyToWrite() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")

        let thread = app.buttons.matching(identifier: "row-thread").firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 30), "no thread button on a message")
        XCTAssertEqual(thread.label, "Im Thread antworten")
        // Same line as the reaction button, to its right, as on the web.
        let react = app.buttons.matching(identifier: "row-react").firstMatch
        XCTAssertTrue(react.exists, "no reaction button beside the thread button")
        XCTAssertEqual(react.frame.midY, thread.frame.midY, accuracy: 4, "not on the same line")
        XCTAssertLessThan(react.frame.minX, thread.frame.minX, "thread button is not right of the reaction button")

        thread.tap()
        let composer = app.textViews["Antworten…"]
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "the thread did not open")
        let focused = NSPredicate { element, _ in
            ((element as? XCUIElement)?.value(forKey: "hasKeyboardFocus") as? Bool) == true
        }
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: focused, evaluatedWith: composer)], timeout: 10), .completed,
                       "the composer has no focus")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "thread-ready-to-write"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
