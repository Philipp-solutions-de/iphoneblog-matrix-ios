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

    /// The thread menu is there for the notification switch, without "Thread benennen"; closed again.
    private func assertMenuWithoutNaming(_ app: XCUIApplication, _ context: String) {
        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "no thread menu \(context)")
        menu.tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread.notify"].waitForExistence(timeout: 5), "no notification switch \(context)")
        XCTAssertFalse(app.buttons["thread.rename"].exists, "a member may name the thread \(context)")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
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

    /// The alert is the one way to rename a thread (#392): it shows the current name, "Abbrechen"
    /// and an unchanged "Sichern" send nothing, a new name replaces the title, and "Namen
    /// entfernen" in the same menu takes it away.
    func testTheAlertChangesKeepsAndRemovesTheName() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Alert Start \(stamp)", in: room)
        try me.send("Alert Antwort \(stamp)", in: room, thread: root)
        try me.nameThread(root, "Alt \(stamp)", in: room)

        let app = launch(thread: root, in: room)
        XCTAssertTrue(waitForHeader(app, containing: "Alt \(stamp)", timeout: 120), "the thread did not open with its name")
        let menu = app.buttons["thread.menu"]
        func openAlert() -> XCUIElement {
            menu.tap()
            let rename = app.buttons["thread.rename"]
            XCTAssertTrue(rename.waitForExistence(timeout: 10), "no naming in the thread menu")
            XCTAssertEqual(rename.label, "Namen ändern")
            rename.tap()
            let field = alertField(app)
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Namen ändern opened no alert")
            XCTAssertTrue(app.alerts["Namen ändern"].exists, "the alert is not titled Namen ändern")
            XCTAssertEqual(field.value as? String, "Alt \(stamp)", "the alert does not show the current name")
            return field
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the creator has no thread menu")

        _ = openAlert()
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rename-alert"; shot.lifetime = .keepAlways; add(shot)
        app.alerts.buttons["Abbrechen"].firstMatch.tap()
        _ = openAlert()
        app.alerts.buttons["Sichern"].firstMatch.tap()
        sleep(3)
        XCTAssertEqual(try me.threadNameEvents(root, in: room).count, 1, "Abbrechen or an unchanged name sent a name")

        let field = openAlert()
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Alt \(stamp)".count + 2) + "Neu \(stamp)")
        app.alerts.buttons["Sichern"].firstMatch.tap()
        XCTAssertTrue(waitForHeader(app, containing: "Neu \(stamp)", timeout: 20), "the new name does not show")
        XCTAssertEqual(try me.threadNameEvents(root, in: room).first?.content["name"] as? String, "Neu \(stamp)")

        menu.tap()
        let remove = app.buttons["thread.rename.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "no Namen entfernen in the thread menu")
        remove.tap()
        XCTAssertTrue(waitForHeader(app, containing: "Thread von", timeout: 20), "the name was not taken away")
        XCTAssertEqual(try me.threadNameEvents(root, in: room).first?.content["name"] as? String, "")
    }

    /// The alert is the one way to rename (#392): a tap on the title, by one who may rename,
    /// opens the room at the thread's start as for everyone; no field, no alert.
    func testATapOnTheTitleOpensTheRoomEvenForTheCreator() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Titel Start \(stamp)", in: room)
        try me.send("Titel Antwort \(stamp)", in: room, thread: root)
        try me.nameThread(root, "Titel \(stamp)", in: room)

        let app = launch(thread: root, in: room)
        XCTAssertTrue(waitForHeader(app, containing: "Titel \(stamp)", timeout: 120), "the thread did not open with its name")
        // The menu shows once the right to rename is known: the old title tap would edit from then on.
        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the creator has no thread menu")
        menu.tap()
        XCTAssertTrue(app.buttons["thread.rename"].waitForExistence(timeout: 10), "the creator may not rename")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let header = app.buttons["thread.header"]
        // The title line: right of the 28 pt picture, in the upper half.
        header.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.25)).withOffset(CGVector(dx: 50, dy: 0)).tap()
        XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 30), "a tap on the title did not open the room")
        XCTAssertFalse(app.alerts.firstMatch.exists, "a tap on the title opened an alert")
        XCTAssertFalse(app.textFields["thread.title.field"].exists, "a tap on the title made it editable")
        XCTAssertEqual(try me.threadNameEvents(root, in: room).count, 1, "the tap sent a name")
    }

    /// A member may not rename a thread that has a title: the thread menu holds only the
    /// notification switch (ios#418), no naming.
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
        assertMenuWithoutNaming(app, "on a named thread")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "member-thread"; shot.lifetime = .keepAlways; add(shot)
    }

    /// A member who did not start the thread may not name it, not even while it has no title
    /// (#256): the thread menu holds no naming.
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
        assertMenuWithoutNaming(app, "on someone else's untitled thread")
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

    /// A rename leaves a line in the thread, between the messages it happened between (hub#143).
    /// The title the thread started with leaves none, a member's name that does not count neither,
    /// and one's own rename shows at the end at once. Pictures in dark and with
    /// large text: TEST_RUNNER_IPHONEBLOG_APPEARANCE=dark, TEST_RUNNER_IPHONEBLOG_TEXT_SIZE=UICTContentSizeCategoryAccessibilityL.
    func testARenameLeavesALineInTheThread() throws {
        let me = try TestServer.signIn(1), member = try TestServer.signIn(3)
        defer { me.signOut(); member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Linie Start \(stamp)", in: room)
        try me.nameThread(root, "Anfang \(stamp)", in: room)
        try me.send("Davor \(stamp)", in: room, thread: root)
        try me.nameThread(root, "Neu \(stamp)", in: room)
        try member.nameThread(root, "Falsch \(stamp)", in: room)
        sleep(1) // the timeline knows a message's time only to the second
        try me.send("Danach \(stamp)", in: room, thread: root)

        let app = launch(thread: root, in: room)
        // The iPad's thread cards have no header, and so no menu to rename in.
        let onPad = UIDevice.current.userInterfaceIdiom == .pad
        if onPad {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label BEGINSWITH %@", "Neu \(stamp)")).firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card with the thread's name in the room")
            card.tap()
        } else {
            XCTAssertTrue(waitForHeader(app, containing: "Neu \(stamp)", timeout: 120), "the thread did not open with its name")
        }
        let lines = app.staticTexts.matching(identifier: "timeline.threadRenamed")
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 20), "no line for the new name")
        XCTAssertEqual(lines.count, 1, "a line for the first title or for a name that does not count")
        XCTAssertTrue(lines.firstMatch.label.hasSuffix(" hat den Thread umbenannt in „Neu \(stamp)“"), lines.firstMatch.label)
        func message(_ text: String) -> XCUIElement {
            app.otherElements.matching(NSPredicate(format: "label == %@", "\(text) \(stamp)")).firstMatch
        }
        XCTAssertTrue(message("Danach").waitForExistence(timeout: 10), "the reply after it is missing")
        XCTAssertGreaterThan(lines.firstMatch.frame.minY, message("Davor").frame.minY, "the line stands above the reply before it")
        XCTAssertLessThan(lines.firstMatch.frame.minY, message("Danach").frame.minY, "the line stands below the reply after it")

        let first = XCTAttachment(screenshot: app.screenshot()); first.name = "rename-line"; first.lifetime = .keepAlways; add(first)
        guard !onPad else { return }

        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "the creator has no thread menu")
        menu.tap()
        let remove = app.buttons["thread.rename.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "no Namen entfernen in the thread menu")
        remove.tap()
        let removed = lines.matching(NSPredicate(format: "label ENDSWITH 'hat den Namen des Threads entfernt'")).firstMatch
        XCTAssertTrue(removed.waitForExistence(timeout: 20), "no line for my own change")
        XCTAssertGreaterThan(removed.frame.minY, message("Danach").frame.minY, "my change does not stand at the end")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rename-lines"; shot.lifetime = .keepAlways; add(shot)
    }
}
