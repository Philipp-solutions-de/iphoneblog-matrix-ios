import XCTest

/// Back from a thread returns where it was opened (Thorsten, 2026-12-06: from "Für dich" a back
/// swipe landed in the thread's room). From "Für dich" the thread sits on top of the list, so a
/// swipe and the back button both return to it; from the Threads list in #one back returns to
/// the list. Für dich has no filters since design A2.
final class ForYouBackUITests: XCTestCase {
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

    /// A thread I started, with a reply from Anna that mentions me: the mention keeps it in
    /// "Für dich" once read, folded under "Gelesen" (a read thread without one leaves, design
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

    /// The row, on top or, once read, under the "Gelesen" fold (design A2).
    private func reveal(_ app: XCUIApplication, _ text: String) -> Bool {
        if row(app, text).waitForExistence(timeout: 5) { return true }
        let fold = app.buttons["foryou.readToggle"]
        if fold.waitForExistence(timeout: 10) { fold.tap() }
        return row(app, text).waitForExistence(timeout: 10)
    }

    /// "Für dich" on screen with the thread's row, no room behind it.
    private func assertBackInForYou(_ app: XCUIApplication, _ text: String, _ how: String) {
        XCTAssertTrue(threadHeader(app).waitForNonExistence(timeout: 10), "\(how): the thread is still open")
        XCTAssertTrue(app.tabBars.buttons["Für dich"].isSelected, "\(how): not in Für dich")
        XCTAssertTrue(app.staticTexts["Für dich"].waitForExistence(timeout: 10), "\(how): no Für dich title")
        XCTAssertTrue(reveal(app, text), "\(how): the thread's row is gone")
        XCTAssertFalse(app.buttons["room-send_button"].exists, "\(how): landed in the room")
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
        app.navigationBars.buttons.firstMatch.tap()
        assertBackInForYou(app, text, "after the back button")
    }

    func testBackFromAThreadReturnsToTheThreadsList() throws {
        let text = try makeThread("Zurück zur Liste")
        let app = try launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"])
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row on the hub")
        threads.tap()
        XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "the Threads row does not open the list")
        let entry = row(app, text)
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "the thread is not in the list")
        entry.tap()
        XCTAssertTrue(threadHeader(app).waitForExistence(timeout: 30), "the list opened no thread")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "back does not return to the list")
        XCTAssertFalse(app.buttons["room-send_button"].exists, "back landed in the room")
    }
}
