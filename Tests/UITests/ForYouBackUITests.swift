import XCTest

/// Back returns where a place was opened. From "Für dich" everything a row opens sits on top of
/// the list, so a swipe and the back button both return to it: a thread (2026-12-06: a back
/// swipe landed in the thread's room), an article's discussion, a room at a mention and a room
/// with news (issue 214: they opened in the Blog and #one tabs). From the Threads list in #one
/// back returns to the list. Für dich has no filters since design A2.
final class ForYouBackUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        TestServer.startWithAllRead()
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
        guard let url = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch(extra)
        return app
    }

    /// A thread I started, with a reply from Anna that mentions me: the mention keeps it in
    /// "Für dich" once read, in the read part under the gap (ios#467) (a read thread without one leaves, design
    /// A2), and it is in the list.
    private func makeThread(_ label: String) throws -> String {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let text = "\(label) \(Int.random(in: 10000...99999))"
        let root = try me.send(text, in: room)
        try anna.send("Antwort von Anna", in: room, mention: me.userID, thread: root)
        return text
    }

    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func threadHeader(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["thread.header"].firstMatch
    }

    /// The row, on top or, once read, in the read part under the gap (ios#467: no fold).
    private func reveal(_ app: XCUIApplication, _ text: String) -> Bool {
        row(app, text).waitForExistence(timeout: 15)
    }

    /// "Für dich" on screen with the row, no room behind it.
    private func assertBackInForYou(_ app: XCUIApplication, _ text: String, _ how: String,
                                    gone: XCUIElement? = nil) {
        XCTAssertTrue((gone ?? threadHeader(app)).waitForNonExistence(timeout: 10), "\(how): the place is still open")
        XCTAssertTrue(app.tabBars.buttons["Für dich"].isSelected, "\(how): not in Für dich")
        XCTAssertTrue(app.staticTexts["Für dich"].waitForExistence(timeout: 10), "\(how): no Für dich title")
        XCTAssertTrue(reveal(app, text), "\(how): the row is gone")
        XCTAssertFalse(app.buttons["room-send_button"].exists, "\(how): landed in the room")
    }

    private func swipeBack(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// Opens the row, checks `opened` is on screen inside "Für dich", then goes back once by
    /// swipe and once by the back button.
    private func assertBackTwice(_ app: XCUIApplication, _ text: String, opened: XCUIElement, _ what: String) {
        let forYou = app.tabBars.buttons["Für dich"]
        for how in ["after the swipe", "after the back button"] {
            XCTAssertTrue(reveal(app, text), "\(what): the row is not in Für dich (\(how))")
            row(app, text).tap()
            XCTAssertTrue(opened.waitForExistence(timeout: 45), "\(what): Für dich opened nothing (\(how))")
            XCTAssertTrue(forYou.isSelected, "\(what) did not open in Für dich (\(how))")
            if how == "after the swipe" { swipeBack(app) } else { app.tapBack() }
            assertBackInForYou(app, text, "\(what), \(how)", gone: opened)
        }
    }

    private func openForYou(_ app: XCUIApplication) {
        let forYou = app.tabBars.buttons["Für dich"]
        XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
        forYou.tap()
    }

    /// A mention in a room's timeline, outside a thread: the room opens at it, on top of
    /// "Für dich", not in the #one tab.
    func testBackFromARoomMentionReturnsToFuerDich() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_ROOM2"].flatMap { $0.isEmpty ? nil : $0 }, "no second room")
        try anna.join(room)
        let text = "Raum zurück \(Int.random(in: 10000...99999))"
        try anna.send(text, in: room, mention: me.userID)

        let app = try launch(["IPHONEBLOG_START_TAB": "foryou"])
        openForYou(app)
        XCTAssertTrue(row(app, text).waitForExistence(timeout: 60), "the room mention is not in Für dich")
        // MentionOpenUITests checks that the room opens at the message.
        assertBackTwice(app, text, opened: app.buttons["room-send_button"], "the room mention")
    }

    func testBackFromAThreadReturnsToFuerDich() throws {
        let text = try makeThread("Zurück nach Für dich")
        let app = try launch(["IPHONEBLOG_START_TAB": "foryou"])
        let forYou = app.tabBars.buttons["Für dich"]
        XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
        forYou.tap()
        let entry = row(app, text)
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "the thread is not in Für dich")

        // A swipe from the left edge.
        entry.tap()
        XCTAssertTrue(threadHeader(app).waitForExistence(timeout: 30), "Für dich opened no thread")
        XCTAssertTrue(forYou.isSelected, "the thread did not open in Für dich")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.1)
        assertBackInForYou(app, text, "after the swipe")

        // The back button.
        row(app, text).tap()
        XCTAssertTrue(threadHeader(app).waitForExistence(timeout: 30), "Für dich opened no thread the second time")
        app.tapBack()
        assertBackInForYou(app, text, "after the back button")
    }
}
