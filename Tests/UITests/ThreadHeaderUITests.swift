import XCTest

/// The header of a #one thread (Philip, 2026-11-18, option 2): the starter's picture,
/// "Thread von <Name>", "#<Raum>"; a tap opens the room at the thread's root.
final class ThreadHeaderUITests: XCTestCase {
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testHeaderNamesStarterAndRoomAndOpensTheRoom() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Kopfzeile Wurzel \(stamp)", in: room)
        _ = try other.send("Kopfzeile Antwort \(stamp)", in: room, thread: root)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        let header = app.descendants(matching: .any)["thread.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 120), "no thread header")
        let named = NSPredicate(format: "label CONTAINS 'Thread von Anna K.' AND label CONTAINS '#Allgemein'")
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: named, evaluatedWith: header)], timeout: 20) == .completed,
                      "header reads \"\(header.label)\"")
        sleep(2) // the starter's picture loads
        save(app, "thread-header")

        // On the picture; a tap on the title line opens the room too (ThreadNameUITests, #392).
        header.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 14, dy: 0)).tap()
        XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 30), "the tap did not open the room")
        XCTAssertFalse(app.descendants(matching: .any)["thread.header"].exists, "still in the thread")
    }

    /// A back swipe started and cancelled leaves the header between the back button and the
    /// screen's edge (Philip, 2026-11-18: after a cancelled swipe the title ran under the buttons).
    func testHeaderStaysInPlaceAfterACancelledBackSwipe() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Zurückwisch Wurzel mit einem recht langen Text, der den Kopf füllt \(stamp)", in: room)
        _ = try other.send("Zurückwisch Antwort \(stamp)", in: room, thread: root)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        let header = app.descendants(matching: .any)["thread.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 120), "thread did not open")
        sleep(2)
        // Over the room, the back arrow and the menu are part of the thread's page, not of a
        // navigation bar, so the back swipe moves them with the page (#330).
        let back = app.buttons["thread.back"]
        XCTAssertTrue(back.exists, "no back button in the thread's page")
        XCTAssertEqual(app.navigationBars.count, 0, "a navigation bar over the thread: its items move on their own")
        let resting = (back: back.frame, header: header.frame)
        // From the screen's edge a fifth of the way, slowly, hold still, and let go: the pop
        // cancels. A third of the way with a short hold completed the pop on CI's slower runner.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 1.0)
        // The page springs back: wait until the back button is where it rested.
        waitUntil(timeout: 5) { abs(back.frame.minX - resting.back.minX) <= 1 }
        XCTAssertTrue(header.exists, "the swipe left the thread instead of cancelling")
        save(app, "cancelled-swipe")
        XCTAssertEqual(back.frame.minX, resting.back.minX, accuracy: 1, "the back button did not come back with the page")
        XCTAssertEqual(header.frame.minX, resting.header.minX, accuracy: 1, "the header did not come back with the page")
        XCTAssertGreaterThanOrEqual(header.frame.minX, back.frame.maxX - 1,
                                    "the header runs under the back button: \(header.frame) vs \(back.frame)")
        XCTAssertLessThanOrEqual(header.frame.maxX, app.frame.width - 8, "the header runs off the screen: \(header.frame)")
    }

    /// A double tap on a message selects nothing and brings up no Writing Tools; "Text auswählen"
    /// in the long-press menu still selects (Philip, 2026-11-18; Alex wanted the menu item).
    func testDoubleTapSelectsNothingButTheMenuStillSelects() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        _ = try other.send("Doppeltipp \(stamp) mit ein paar Wörtern", in: room)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        let message = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Doppeltipp \(stamp)")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 120), "message not shown")
        sleep(1)
        // Message text reports no reliable frame to XCUITest; the newest message sits just above
        // the composer (as MessageMenuUITests aims).
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "no composer")
        let target = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48))
        target.doubleTap()
        sleep(1)
        save(app, "double-tap")
        // The simulator has no Apple Intelligence, so it never shows the Writing Tools button
        // Philip saw; this checks that nothing at all appears. The button itself is off by
        // MessageTextView.writingToolsBehavior = .none.
        for label in ["Copy", "Kopieren", "Writing Tools", "Schreibtools", "Look Up", "Nachschlagen"] {
            XCTAssertFalse(app.menuItems[label].exists || app.buttons[label].exists, "\(label) appeared after a double tap")
        }
        // A single tap opens a message's thread; the double tap's first tap may do so. Back to
        // the room for the long press.
        if app.descendants(matching: .any)["thread.header"].exists {
            app.tapBack()
            XCTAssertTrue(composer.waitUntilHittable(timeout: 10), "not back in the room")
        }

        // The menu's way still works: a long press on the row, as MessageMenuUITests does it.
        target.press(forDuration: 1.2)
        let select = app.buttons["Text auswählen"]
        XCTAssertTrue(select.waitForExistence(timeout: 10), "no \"Text auswählen\" in the menu")
        select.tap()
        XCTAssertTrue(app.textViews["text-selection.text"].waitForExistence(timeout: 10), "the selection sheet did not open")
        save(app, "select-text")
    }

    private func launch(_ extra: [String: String], arguments: [String] = []) -> XCUIApplication {
        let app = TestApp.launch(extra, arguments: TestApp.german + arguments)
        return app
    }

    /// With TEST_RUNNER_IPHONEBLOG_SHOTS=1, a PNG in the runner's tmp folder iphoneblog-shots/,
    /// named after the simulator's appearance.
    private func save(_ app: XCUIApplication, _ name: String) {
        guard env["IPHONEBLOG_SHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphoneblog-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let style = env["IPHONEBLOG_SHOT_STYLE"] ?? "light"
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name)-\(style).png"))
    }
}
