import XCTest

/// Back returns where a place was opened. From "Für dich" everything a row opens sits on top of
/// the list, so a swipe and the back button both return to it: a thread (2026-12-06: a back
/// swipe landed in the thread's room), an article's discussion, a room at a mention and a room
/// with news (issue 214: they opened in the Blog and #one tabs). From the Threads list in #one
/// back returns to the list. Für dich has no filters since design A2.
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

    /// A reply in an article's discussion that mentions me: the discussion opens on top of
    /// "Für dich", not in the Blog tab.
    func testBackFromADiscussionReturnsToFuerDich() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        try anna.join(room) // the Blog room is public; the second person is not in it yet
        let text = "Diskussion zurück \(Int.random(in: 10000...99999))"
        try anna.send(text, in: room, mention: me.userID, thread: root)

        let app = try launch(["IPHONEBLOG_START_TAB": "foryou"])
        openForYou(app)
        XCTAssertTrue(row(app, text).waitForExistence(timeout: 60), "the discussion reply is not in Für dich")
        assertBackTwice(app, text, opened: app.staticTexts["DISKUSSION"], "the discussion")
        XCTAssertFalse(app.tabBars.buttons["Blog"].isSelected, "the discussion switched to the Blog tab")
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

    /// A room on "Alle" with news and no mention: the room opens on top of "Für dich". A new #one
    /// room, so no older notification of it is in the list. Without "Alle" its messages are Neu,
    /// not notifications, and stay out of Für dich (ios#413).
    func testBackFromARoomWithNewsReturnsToFuerDich() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let stamp = Int.random(in: 10000...99999)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Neuigkeiten \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        try me.setRoomRule(room, notify: true)
        addTeardownBlock { try? me.setRoomRule(room, notify: nil) }
        try me.send("Hallo", in: room)
        try anna.join(room)
        try anna.send("Neu im Raum \(stamp)", in: room)

        let app = try launch(["IPHONEBLOG_START_TAB": "foryou"])
        openForYou(app)
        let forYou = app.tabBars.buttons["Für dich"], send = app.buttons["room-send_button"]
        // Read, the room leaves the list (design A2): each round brings news of its own.
        for (n, how) in ["after the swipe", "after the back button"].enumerated() {
            let text = "Neu im Raum \(stamp)" + (n == 0 ? "" : " nochmal")
            if n > 0 { try anna.send(text, in: room) }
            let entry = row(app, text)
            XCTAssertTrue(entry.waitForExistence(timeout: 60), "the room's news are not in Für dich (\(how))")
            entry.tap()
            XCTAssertTrue(send.waitForExistence(timeout: 45), "Für dich opened no room (\(how))")
            XCTAssertTrue(forYou.isSelected, "the room did not open in Für dich (\(how))")
            if n == 0 { swipeBack(app) } else { app.tapBack() }
            XCTAssertTrue(send.waitForNonExistence(timeout: 10), "\(how): the room is still open")
            XCTAssertTrue(forYou.isSelected, "\(how): not in Für dich")
            XCTAssertTrue(app.staticTexts["Für dich"].waitForExistence(timeout: 10), "\(how): no Für dich title")
        }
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
        app.tapBack()
        XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "back does not return to the list")
        XCTAssertFalse(app.buttons["room-send_button"].exists, "back landed in the room")
    }
}
