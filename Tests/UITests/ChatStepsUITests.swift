import XCTest

/// Stumm, Normal and Folgen where the reader sets them (concept "Punkt, Zahl, Stumm", 2026-12-24):
/// a room's long press, a thread's swipe and menu, and the rooms under Ich. What the
/// account stores is the model's (ChatSteps), what the marks count the news' (ChatNews).
final class ChatStepsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        TestServer.startWithAllRead()
    }

    /// A muted room shows it on its tile and its threads leave "Threads"; the open thread says that
    /// the silence comes from the room, and another step on it lets it back in.
    func testAMutedRoomMutesItsThreadUntilTheThreadIsLetBackIn() throws {
        let (app, room) = try hub()
        let me = try TestServer.signIn(1)
        addTeardownBlock {
            me.deleteRule("room", room.id)
            if (try? me.accountData("de.iphoneblog.steps")) != nil { try? me.setAccountData("de.iphoneblog.steps", ["v": 1]) }
            me.signOut()
        }
        let threads = app.buttons["one.threads"]
        threads.tap()
        let row = row(room.thread, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed before the room is muted")
        app.tabBars.buttons["one"].tap()
        let tile = app.buttons["one.room.\(room.name)"]
        XCTAssertTrue(waitUntil { tile.isHittable }, "not back on the hub")
        choose("Stumm", in: app) { tile.press(forDuration: 1.0) }
        XCTAssertTrue(waitUntil { tile.value as? String == "Stumm" }, "the tile does not say Stumm: \(String(describing: tile.value))")
        let undo = app.buttons["step.notice.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "no Rückgängig after muting a room")
        keep(app, "room-muted")
        undo.tap()
        XCTAssertTrue(waitUntil { (tile.value as? String ?? "").isEmpty }, "Rückgängig left the room muted")
        choose("Stumm", in: app) { tile.press(forDuration: 1.0) }
        XCTAssertTrue(waitUntil { tile.value as? String == "Stumm" })
        threads.tap()
        XCTAssertTrue(app.descendants(matching: .any)["threads.section.recent"].waitForExistence(timeout: 30)
                      || !row.exists, "Threads did not open")
        XCTAssertTrue(waitUntil { !row.exists }, "a muted room's thread is still listed")
        // As the account stores it: the silent rule Element knows, and the room in our own entry.
        XCTAssertTrue(waitUntil { (try? me.pushRules("room")[room.id]?["actions"] as? [Any])?.isEmpty == true }, "Stumm wrote no silent rule")
        XCTAssertTrue(waitUntil { ((try? me.accountData("de.iphoneblog.steps"))?["rooms"] as? [String: String])?[room.id] == "stumm" },
                      "Stumm is not in the account's steps")
        app.terminate()

        let thread = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room.id)|\(room.root)"], fresh: true)
        let header = thread.buttons["thread.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 120), "the thread did not open")
        XCTAssertTrue(waitUntil(30) { header.label.contains("Stumm durch den Raum") }, "the header does not say where the silence comes from: \(header.label)")
        thread.buttons["thread.menu"].tap()
        XCTAssertTrue(thread.buttons["Stumm"].waitForExistence(timeout: 10), "no steps in the menu")
        XCTAssertTrue(thread.buttons["Stumm"].isSelected)
        XCTAssertTrue(thread.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", "Stumm durch den Raum")).firstMatch.exists, "the menu does not say where the silence comes from")
        keep(thread, "thread-muted-through-room")
        thread.buttons["Folgen"].tap()
        XCTAssertTrue(waitUntil { header.value as? String == "Du folgst" }, "the thread is not back")
    }

    /// Muted by mistake and undone (C61, ios#673): the marks and "Aufholen" are back, and the server has
    /// no receipt for what nobody saw. For a room with its thread, then for the thread alone.
    func testC61UndoneRightAwayNothingIsRead() throws {
        let rig = try RedDotsRig(self, room: "Versehen")
        let title = "Fadenstart \(rig.stamp)"
        let root = try rig.anna.send(title, in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let post = try rig.anna.send("Neu im Raum \(rig.stamp)", in: rig.room)

        let app = rig.launch()
        let room = rig.roomEntry(app), threads = rig.threadsEntry(app), undo = app.buttons["step.notice.undo"]
        let catchUp = app.buttons[RedDotsRig.isPad ? "foyer.catchup" : "one.catchup"]
        XCTAssertTrue(waitUntil(60) { RedDotsRig.isMarked(room) && RedDotsRig.isMarked(threads) && catchUp.exists }, "no marks to start with")

        choose("Stumm", in: app) { room.press(forDuration: 1.0) }
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "no Rückgängig after muting the room")
        undo.tap()
        XCTAssertTrue(waitUntil(20) { RedDotsRig.isMarked(room) && RedDotsRig.isMarked(threads) }, "undone, and the marks are gone: \(room.label), \(threads.label)")
        XCTAssertTrue(waitUntil(20) { catchUp.exists }, "undone, and Aufholen has nothing new")
        XCTAssertTrue(waitUntil(20) { (try? rig.member.pushRules("room"))?.keys.contains(rig.room) == false }, "the server still has the room on Stumm")
        keep(app, "room-undone")

        threads.tap()
        let row = row(title, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not listed")
        XCTAssertTrue(waitUntil(20) { row.label.contains(", 1 neu") }, "the thread is not new to start with: \(row.label)")
        choose("Stumm", in: app) { row.press(forDuration: 1.2) }
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "no Rückgängig after muting the thread")
        undo.tap()
        XCTAssertTrue(waitUntil(20) { row.exists }, "undone, and the thread is not listed")
        XCTAssertTrue(waitUntil(20) { row.label.contains(", 1 neu") }, "undone, and the thread is not new: \(row.label)")
        keep(app, "thread-undone")

        // A receipt the app sent would be there by now; the account's own receipts, as a fresh sync has them.
        sleep(3)
        XCTAssertTrue(waitUntil(5) { rig.isNew(post) }, "the room's post is read on the server")
        XCTAssertTrue(waitUntil(5) { rig.isNew(reply, root: root) }, "the thread's reply is read on the server")
    }

    /// Ich › Mitteilungen: one switch for what the reader follows, one step per room, nothing of
    /// the old modes.
    func testTheSettingsPage() throws {
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.notifications"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Mitteilungen page on Ich")
        page.tap()
        let step = app.descendants(matching: .any).matching(identifier: "me.roomStep.Raum 2").firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 60), "no step for Raum 2")
        XCTAssertTrue(waitUntil(30) { step.isEnabled }, "the step stays greyed out")
        XCTAssertTrue(app.switches["Gefolgtes melden"].exists, "no switch for what the reader follows")
        XCTAssertTrue(app.switches["Erwähnungen und Antworten"].exists, "no switch for mentions")
        defer { choose("Normal", in: app) { step.tap() } }
        choose("Folgen", in: app) { step.tap() }
        XCTAssertTrue(waitUntil { step.label.contains("Folgen") }, "the row does not read Folgen: \(step.label)")
        keep(app, "settings")
    }

    // MARK: Helpers

    private func hub(arguments: [String] = TestApp.german) throws -> (XCUIApplication, (id: String, name: String, root: String, thread: String)) {
        // The iPad has the Foyer's rows instead (MediathekUITests/testTheFoyerRowsSwipeSetsTheRoomsStep).
        try XCTSkipIf(RedDotsRig.isPad, "the hub's tiles are the iPhone's")
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let id = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let thread = "Stufen \(Int(Date().timeIntervalSince1970))"
        let root = try me.send(thread, in: id)
        try me.send("Antwort", in: id, thread: root)
        addTeardownBlock { try? me.followThread(root, in: id, false) }
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"], arguments: arguments, fresh: true)
        let tile = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 120), "no room tiles")
        return (app, (id, String(tile.identifier.dropFirst("one.room.".count)), root, thread))
    }

    private func row(_ thread: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", thread)).firstMatch
    }

    private func choose(_ step: String, in app: XCUIApplication, open: () -> Void) {
        open()
        // Not the settings row, whose button reads its step too.
        let choice = app.buttons.matching(NSPredicate(format: "label == %@ AND NOT identifier BEGINSWITH 'me.'", step)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10), "no \(step) in the menu")
        choice.tap()
    }

    private func waitUntil(_ seconds: Int = 15, _ check: () -> Bool) -> Bool {
        for _ in 0..<seconds {
            if check() { return true }
            sleep(1)
        }
        return check()
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
