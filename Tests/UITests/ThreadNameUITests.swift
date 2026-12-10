import XCTest

/// Thread names (Thorsten, 2026-12-02 22:24; the rule of 2026-12-04, shared with the web): the name
/// is the thread's title. An admin may always rename, the owner unless an admin named it; nobody
/// else, not even while the thread has no title (#256, Thorsten 2026-12-09).
final class ThreadNameUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    /// `as user`: "" for the tester, "3" for a plain member.
    private func launch(thread root: String, in room: String, as user: String = "") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER\(user)"] ?? "",
            "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD\(user)"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.quiet(app)
        app.launch()
        return app
    }

    /// The title, editable in place in the thread's header (no sheet, no alert).
    private func renameField(_ app: XCUIApplication) -> XCUIElement {
        app.textFields["thread.title.field"]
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

    /// A tap on the title makes it editable in place, like a document's name in a Mac app
    /// (Thorsten, 2026-12-04); Return saves.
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
        XCTAssertTrue(field.waitForExistence(timeout: 10), "a tap on the title did not make it editable")
        // The field takes the focus a moment after it shows: the keyboard says it did.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the title field got no keyboard")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the tap opened an alert instead of editing in place")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "title-editing"; shot.lifetime = .keepAlways; add(shot)
        field.typeText("Per Titel \(stamp)\n")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "Return left the title editable")

        XCTAssertTrue(waitForHeader(app, containing: "Per Titel \(stamp)", timeout: 20), "the name does not show")
        XCTAssertTrue(header.exists, "the tap left the thread")
        let events = try me.threadNameEvents(root, in: room)
        XCTAssertEqual(events.first?.content["name"] as? String, "Per Titel \(stamp)")
    }

    /// A member may not rename a thread that has a title: no thread menu, and no empty button
    /// where it would be (phlp, #bugs 2026-12-04: an empty glass circle top right).
    func testAMemberGetsNoThreadMenuOnANamedThread() throws {
        let creator = try TestServer.signIn(2), member = try TestServer.signIn(3)
        defer { creator.signOut(); member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try creator.send("Fremder Start \(stamp)", in: room)
        try creator.send("Fremde Antwort \(stamp)", in: room, thread: root)
        try creator.nameThread(root, "Schon benannt \(stamp)", in: room)
        _ = member // a member of the room, not its owner or an admin

        let app = launch(thread: root, in: room, as: "3")
        XCTAssertTrue(waitForHeader(app, containing: "Schon benannt \(stamp)", timeout: 120), "the thread did not open with its name")
        sleep(5) // the right to rename is known by now
        XCTAssertFalse(app.buttons["thread.menu"].exists, "a member got the thread menu on a named thread")
        // Only the back button is left in the thread's header (in its page over the room, #330):
        // no item on the right at all.
        let header = app.buttons["thread.header"]
        let bar = app.descendants(matching: .any)["thread.pageHeader"]
        let buttons = bar.exists ? bar.buttons : app.navigationBars.buttons
        let right = buttons.allElementsBoundByIndex.filter { $0.frame.minX > header.frame.maxX - 1 }
        XCTAssertTrue(right.isEmpty, "something sits right of the header: \(right.map(\.debugDescription))")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "member-thread"; shot.lifetime = .keepAlways; add(shot)
    }

    /// A member who did not start the thread may not name it, not even while it has no title
    /// (#256): no thread menu, and a tap on the title does not make it editable.
    func testAMemberGetsNoThreadMenuOnAThreadWithoutATitle() throws {
        let creator = try TestServer.signIn(2), member = try TestServer.signIn(3)
        defer { creator.signOut(); member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try creator.send("Ohne Titel \(stamp)", in: room)
        try creator.send("Antwort \(stamp)", in: room, thread: root)
        _ = member // a member of the room, not its owner or an admin

        let app = launch(thread: root, in: room, as: "3")
        let header = app.buttons["thread.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 120), "the thread did not open")
        sleep(5) // the right to rename is known by now
        XCTAssertFalse(app.buttons["thread.menu"].exists, "a member got the thread menu on someone else's untitled thread")
        // The title line: right of the 28 pt picture, in the upper half.
        header.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.25)).withOffset(CGVector(dx: 50, dy: 0)).tap()
        XCTAssertFalse(renameField(app).waitForExistence(timeout: 3), "a tap on the title made it editable for a member")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "member-untitled"; shot.lifetime = .keepAlways; add(shot)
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
