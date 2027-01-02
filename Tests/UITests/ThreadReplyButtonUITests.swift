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
        // messages may all continue one sender, so it scrolls up to a name line if needed.
        XCTAssertTrue(app.buttons["row-thread"].firstMatch.waitForExistence(timeout: 30), "no thread button on a message")
        var line = restingNameLine(app)
        for _ in 0..<6 where line == nil {
            app.swipeDown()
            line = restingNameLine(app)
        }
        guard let line else {
            return XCTFail("no name line with a thread button rests on screen; \(ScreenReport.make(app, "no-name-line"))")
        }
        XCTAssertEqual(line.thread.label, "Im Thread antworten")
        // Same line as the reaction button, to its right, as on the web.
        guard let react = line.react else {
            return XCTFail("no reaction button on the thread button's line; \(ScreenReport.make(app, "no-reaction-button"))")
        }
        XCTAssertLessThan(react.frame.minX, line.thread.frame.minX, "thread button is not right of the reaction button")

        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: line.thread.frame.midX, dy: line.thread.frame.midY)).tap()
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

    private typealias NameLine = (thread: XCUIElementSnapshot, react: XCUIElementSnapshot?)

    /// The lowest name line on screen with a thread button, once the list rests: the same in two
    /// looks. **Both buttons come from one look.** Asked one after the other, each by its index, they
    /// came from two states of a list that still moved, and one line had a thread button and no
    /// reaction button, which the app never draws (#638).
    private func restingNameLine(_ app: XCUIApplication) -> NameLine? {
        var last: NameLine?
        for _ in 0..<10 {
            let now = nameLine(app)
            if let now, let last, now.thread.frame == last.thread.frame, now.react?.frame == last.react?.frame { return now }
            last = now
            usleep(300_000)
        }
        return nil
    }

    private func nameLine(_ app: XCUIApplication) -> NameLine? {
        guard let root = try? app.snapshot() else { return nil }
        var threads: [XCUIElementSnapshot] = [], reacts: [XCUIElementSnapshot] = []
        var top: CGFloat = 0, bottom = root.frame.maxY, toEnd = CGRect.null
        func walk(_ node: XCUIElementSnapshot) {
            switch node.identifier {
            case "row-thread" where node.elementType == .button: threads.append(node)
            case "row-react" where node.elementType == .button: reacts.append(node)
            // Below the room bar (the iPad has none over the messages) and above the composer.
            case "one.roomBar.back": top = max(top, node.frame.maxY)
            case "room-send_button": bottom = min(bottom, node.frame.minY)
            default: if node.elementType == .button, node.label.hasPrefix("Zum Ende springen") { toEnd = node.frame }
            }
            node.children.forEach(walk)
        }
        walk(root)
        // A row that is not drawn has a frame of 0.
        let free = threads.filter {
            $0.frame.height > 0 && $0.frame.minY >= top && $0.frame.maxY <= bottom && !$0.frame.intersects(toEnd)
        }
        guard let thread = free.max(by: { $0.frame.minY < $1.frame.minY }) else { return nil }
        return (thread, reacts.first { $0.frame.height > 0 && abs($0.frame.midY - thread.frame.midY) <= 4 })
    }
}
