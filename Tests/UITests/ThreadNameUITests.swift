import XCTest

/// Thread names (Thorsten, 2026-12-02 22:24; the rule of 2026-12-04, shared with the web): the name
/// is the thread's title. An admin may always rename, the owner unless an admin named it; nobody
/// else, not even while the thread has no title (#256, Thorsten 2026-12-09).
final class ThreadNameUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// `as user`: "" for the tester, "3" for a plain member.
    private func launch(thread root: String, in room: String, as user: String = "") -> XCUIApplication {
        let app = TestApp.app([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER\(user)"] ?? "",
            "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD\(user)"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
            "IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? "",
        ], arguments: env["IPHONEBLOG_TEXT_SIZE"].map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        SharedApp.quiet(app)
        app.launch()
        return app
    }

    /// The menu's alert field: iOS 27 shows the alert's field without the identifier the app
    /// sets on it, so it is found inside the alert.
    private func alertField(_ app: XCUIApplication) -> XCUIElement {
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
        // A system alert with a field (phlp, 2026-12-05), not the title quietly taking the focus.
        let field = alertField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Thread benennen opened no alert")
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

    /// A thread shows its start post above the replies (phlp, #bugs 2026-12-04: "In threads ist
    /// der original Post nicht mehr sichtbar"; #147 had hidden it in every thread, not only in an
    /// article's discussion).
    func testTheStartPostShowsInTheThread() throws {
        let creator = try TestServer.signIn(2)
        defer { creator.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try creator.send("Startpost \(stamp)", in: room)
        try creator.send("Antwort \(stamp)", in: room, thread: root)
        try creator.nameThread(root, "Mit Startpost \(stamp)", in: room)

        let app = launch(thread: root, in: room)
        XCTAssertTrue(waitForHeader(app, containing: "Mit Startpost \(stamp)", timeout: 120), "the thread did not open")
        let reply = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Antwort \(stamp)")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the reply is missing")
        let shown = XCTAttachment(screenshot: app.screenshot()); shown.name = "thread-opened"; shown.lifetime = .keepAlways; add(shown)
        let start = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Startpost \(stamp)")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the thread does not show its start post")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "start-post"; shot.lifetime = .keepAlways; add(shot)
    }
}
