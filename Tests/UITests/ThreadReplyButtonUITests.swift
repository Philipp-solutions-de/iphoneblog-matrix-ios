import XCTest

/// Replying in a thread without hunting for it: the thread button on a message's name line, next
/// to the reaction button, opens that message's thread with the cursor in the composer
/// (architecture.md, "Threads work as in Slack").
final class ThreadReplyButtonUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testThreadButtonOpensTheThreadReadyToWrite() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")

        // The buttons sit on a sender's name line. The room opens at its end, where the last
        // messages may all continue one sender, and the tree can hold a row that is not drawn
        // (frame 0), so take a name line that is on screen, scrolling up to one if needed. It stands
        // below the room bar: between the bar's buttons one of a line's two can be tapped while the
        // other is covered.
        let threads = app.buttons.matching(identifier: "row-thread")
        XCTAssertTrue(threads.firstMatch.waitForExistence(timeout: 30), "no thread button on a message")
        let bar = app.buttons["one.roomBar.back"]
        let barBottom = bar.exists ? bar.frame.maxY : 0 // the iPad has none over the messages
        func onScreen(_ query: XCUIElementQuery) -> [XCUIElement] {
            query.allElementsBoundByIndex.filter { $0.exists && $0.isHittable && $0.frame.minY >= barBottom }
        }
        var visible = onScreen(threads)
        for _ in 0..<6 where visible.isEmpty {
            app.swipeDown()
            visible = onScreen(threads)
        }
        let thread = try XCTUnwrap(visible.last, "no thread button on a message on screen")
        XCTAssertEqual(thread.label, "Im Thread antworten")
        // Same line as the reaction button, to its right, as on the web.
        let react = onScreen(app.buttons.matching(identifier: "row-react"))
            .first { abs($0.frame.midY - thread.frame.midY) <= 4 }
        XCTAssertNotNil(react, "no reaction button on the thread button's line")
        XCTAssertLessThan(react?.frame.minX ?? .infinity, thread.frame.minX, "thread button is not right of the reaction button")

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
