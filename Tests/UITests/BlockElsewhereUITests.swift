import XCTest

/// A block or an unblock made on another device (here: the account's ignore list set from a
/// second client) reaches the app without a restart (ios#609): with the app open, in the
/// background and closed. The dots and Für dich's open card follow together, and nothing
/// counts as read because of it.
final class BlockElsewhereUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func block(_ rig: RedDotsRig, _ blocked: Bool) throws {
        try rig.member.setAccountData("m.ignored_user_list",
                                      ["ignored_users": (blocked ? [rig.anna.userID: [String: Any]()] : [:]) as [String: Any]])
    }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// A picture for the result, named for the device it was taken on.
    private func shot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = (RedDotsRig.isPad ? "ipad-" : "iphone-") + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Für dich's stack is open on a card with anna's post: a block elsewhere takes it off the
    /// card, an unblock puts it back, and the post stays unread.
    func testAnOpenCardFollowsABlockAndAnUnblockElsewhere() throws {
        let rig = try RedDotsRig(self, room: "Block offen")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        let hers = try rig.anna.send("Von Anna \(rig.stamp)", in: rig.room)
        _ = try tester.send("Sichtbar \(rig.stamp)", in: rig.room)
        let app = rig.launch()
        let tile = app.buttons[RedDotsRig.isPad ? "foyer.catchup" : "one.catchup"]
        XCTAssertTrue(waitUntil(timeout: 60) { tile.exists }, "no Aufholen tile with news")
        tile.tap()
        XCTAssertTrue(text(app, "Von Anna \(rig.stamp)").waitForExistence(timeout: 30), "the card does not show her post")

        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 20) { !self.text(app, "Von Anna").exists }, "her post stays on the open card after a block elsewhere")
        XCTAssertTrue(text(app, "Sichtbar \(rig.stamp)").exists, "the card lost the post of somebody not blocked")
        shot(app, "block-elsewhere-card-blocked")
        try block(rig, false)
        XCTAssertTrue(text(app, "Von Anna \(rig.stamp)").waitForExistence(timeout: 20), "her post does not come back after the unblock")
        XCTAssertTrue(rig.isNew(hers), "the block and unblock read her post")
    }

    /// Only anna's post is new in the room: blocked elsewhere while the app is in the background,
    /// the room's dot is gone when it comes back; unblocked, the dot is back.
    func testTheDotFollowsABlockMadeWhileInTheBackground() throws {
        let rig = try RedDotsRig(self, room: "Block weg")
        let hers = try rig.anna.send("Nur von Anna \(rig.stamp)", in: rig.room)
        let app = rig.launch()
        let entry = rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(entry) }, "no dot for her post")

        XCUIDevice.shared.press(.home)
        try block(rig, true)
        sleep(3)
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isClear(entry) }, "the dot stays after a block elsewhere")
        shot(app, "block-elsewhere-background-blocked")

        XCUIDevice.shared.press(.home)
        try block(rig, false)
        sleep(3)
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isMarked(entry) }, "no dot after the unblock elsewhere")
        XCTAssertTrue(rig.isNew(hers), "the block and unblock read her post")
    }

    /// Closed while blocked elsewhere: the next start shows no dot for her post (first the list
    /// the device kept, then the server's), and after an unblock while closed it is back.
    func testTheDotFollowsABlockMadeWhileClosed() throws {
        let rig = try RedDotsRig(self, room: "Block zu")
        let hers = try rig.anna.send("Nur von Anna \(rig.stamp)", in: rig.room)
        let app = rig.launch()
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(rig.roomEntry(app)) }, "no dot for her post")
        app.terminate()

        try block(rig, true)
        app.launch()
        rig.showRooms(app)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isClear(rig.roomEntry(app)) }, "the dot is back after a start, blocked elsewhere")
        shot(app, "block-elsewhere-closed-blocked")
        sleep(3) // the SDK keeps the list
        app.terminate()

        // The kept list counts from the first look: no dot flashes for a blocked person.
        app.launch()
        rig.showRooms(app)
        XCTAssertTrue(rig.roomEntry(app).waitForExistence(timeout: 60), "no room entry")
        XCTAssertFalse(RedDotsRig.isMarked(rig.roomEntry(app)), "a start shows the blocked person's dot until the server answers")
        app.terminate()

        try block(rig, false)
        app.launch()
        rig.showRooms(app)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(rig.roomEntry(app)) }, "no dot after an unblock while closed")
        XCTAssertTrue(rig.isNew(hers), "the block and unblock read her post")
    }

    /// The room is open, the reader a few lines up, anna's post on screen: what the SDK does with a
    /// block elsewhere (ios#609). Her post goes, comes back after the unblock, and the reader's line
    /// stays where it was. The same in an open thread.
    func testAnOpenRoomAndThreadFollowABlockElsewhereAndKeepThePlace() throws {
        let rig = try RedDotsRig(self, room: "Block Raum")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        for n in 1...30 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send("Von Anna im Raum \(rig.stamp)", in: rig.room)
        let root = try tester.send("Faden \(rig.stamp)", in: rig.room)
        for n in 1...8 { try tester.send("Antwort \(n) \(rig.stamp)", in: rig.room, thread: root) }
        try rig.anna.send("Von Anna im Faden \(rig.stamp)", in: rig.room, thread: root)
        for n in 31...34 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.member.readToNewest(in: rig.room)
        let app = rig.launch(inRoom: true)
        let hers = text(app, "Von Anna im Raum \(rig.stamp)")
        for _ in 0..<8 where !hers.isHittable { app.swipeDown(); sleep(1) }
        XCTAssertTrue(hers.isHittable, "her post is not on screen")
        let line = text(app, "Zeile 28 \(rig.stamp)")
        let before = line.frame.minY

        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 30) { !hers.exists }, "her post stays in the open room after a block elsewhere")
        shot(app, "block-elsewhere-room-blocked")
        XCTAssertTrue(line.exists, "the reader's line is gone")
        XCTAssertEqual(line.frame.minY, before, accuracy: 60, "the reader's place moved with the block")
        try block(rig, false)
        XCTAssertTrue(hers.waitForExistence(timeout: 30), "her post does not come back after the unblock")
        XCTAssertEqual(line.frame.minY, before, accuracy: 60, "the reader's place moved with the unblock")

        // The thread, open on her reply.
        let card = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row'")).firstMatch
        for _ in 0..<6 where !card.isHittable { app.swipeUp(); sleep(1) }
        card.tap()
        let reply = text(app, "Von Anna im Faden \(rig.stamp)")
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the thread did not open on her reply")
        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 30) { !reply.exists }, "her reply stays in the open thread after a block elsewhere")
        XCTAssertTrue(text(app, "Antwort 8 \(rig.stamp)").exists, "the thread lost the others' replies")
        shot(app, "block-elsewhere-thread-blocked")
        try block(rig, false)
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "her reply does not come back after the unblock")
    }
}
