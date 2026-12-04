import XCTest

/// Thread names (Thorsten, 2026-12-02 22:24): the name is the thread's title; the newest name of
/// the creator or a moderator counts; the creator names a thread from the thread menu.
final class ThreadNameUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    private func launch(thread root: String, in room: String) -> XCUIApplication {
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
        return app
    }

    /// The alert's text field: iOS 27 shows the alert's field without the identifier the app
    /// sets on it, so it is found inside the alert.
    private func renameField(_ app: XCUIApplication) -> XCUIElement {
        app.alerts.textFields.firstMatch
    }

    private func waitForHeader(_ app: XCUIApplication, containing text: String, timeout: TimeInterval) -> Bool {
        let header = app.buttons["thread.header"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if header.exists, header.label.contains(text) { return true }
            sleep(1)
        }
        return false
    }

    /// A member's later name does not replace the creator's.
    func testTheCreatorsNameIsTheTitleAndAMembersIsIgnored() throws {
        let creator = try TestServer.signIn(2), member = try TestServer.signIn(3)
        defer { creator.signOut(); member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try creator.send("Start \(stamp)", in: room)
        try creator.send("Antwort \(stamp)", in: room, thread: root)
        try creator.nameThread(root, "Richtig \(stamp)", in: room)
        try member.nameThread(root, "Falsch \(stamp)", in: room)

        let app = launch(thread: root, in: room)
        // The header is one element (children combined): its label starts with the name.
        XCTAssertTrue(waitForHeader(app, containing: "Richtig \(stamp)", timeout: 120), "the thread shows no name")
        XCTAssertFalse(app.buttons["thread.header"].label.contains("Falsch"), "a member's name became the title")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)
    }

    /// The creator names the thread in the app; the event is the one the web reads.
    func testTheCreatorNamesTheThreadFromTheMenu() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Mein Start \(stamp)", in: room)
        try me.send("Meine Antwort \(stamp)", in: room, thread: root)

        let app = launch(thread: root, in: room)
        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 120), "the creator has no thread menu")
        menu.tap()
        app.buttons["thread.rename"].tap()
        let field = renameField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("Benannt \(stamp)")
        app.alerts.buttons["Sichern"].firstMatch.tap()

        XCTAssertTrue(waitForHeader(app, containing: "Benannt \(stamp)", timeout: 20), "the name does not show")

        let events = try me.threadNameEvents(root, in: room)
        let newest = try XCTUnwrap(events.first, "no de.iphoneblog.thread.name event")
        XCTAssertEqual(newest.sender, me.userID)
        XCTAssertEqual(newest.content["name"] as? String, "Benannt \(stamp)")
        let relation = newest.content["m.relates_to"] as? [String: Any]
        XCTAssertEqual(relation?["rel_type"] as? String, "m.reference")
        XCTAssertEqual(relation?["event_id"] as? String, root)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)
    }

    /// A tap on the title opens the same rename sheet as the menu (Thorsten, 2026-12-04).
    func testTheCreatorRenamesTheThreadByTappingTheTitle() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Titel Start \(stamp)", in: room)
        try me.send("Titel Antwort \(stamp)", in: room, thread: root)

        let app = launch(thread: root, in: room)
        // The menu shows once the right to rename is known; the title takes the tap from then on.
        XCTAssertTrue(app.buttons["thread.menu"].waitForExistence(timeout: 120), "the creator has no thread menu")
        let header = app.buttons["thread.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        // The title line: right of the 28 pt picture, in the upper half.
        header.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.25)).withOffset(CGVector(dx: 50, dy: 0)).tap()
        let field = renameField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "a tap on the title opened no rename sheet")
        field.typeText("Per Titel \(stamp)")
        app.alerts.buttons["Sichern"].firstMatch.tap()

        XCTAssertTrue(waitForHeader(app, containing: "Per Titel \(stamp)", timeout: 20), "the name does not show")
        XCTAssertTrue(header.exists, "the tap left the thread")
        let events = try me.threadNameEvents(root, in: room)
        XCTAssertEqual(events.first?.content["name"] as? String, "Per Titel \(stamp)")
    }
}
