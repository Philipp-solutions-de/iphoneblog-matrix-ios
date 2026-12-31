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
    /// stays where it was. (At its end the room stays at the newest message, and the lines above a post
    /// that goes come down: BlockPlaceUITests.) An open thread follows too.
    func testAnOpenRoomAndThreadFollowABlockElsewhereAndKeepThePlace() throws {
        let rig = try RedDotsRig(self, room: "Block Raum")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        for n in 1...30 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send("Von Anna im Raum \(rig.stamp)", in: rig.room)
        let root = try tester.send("Faden \(rig.stamp)", in: rig.room)
        for n in 1...8 { try tester.send("Antwort \(n) \(rig.stamp)", in: rig.room, thread: root) }
        try rig.anna.send("Von Anna im Faden \(rig.stamp)", in: rig.room, thread: root)
        for n in 31...35 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.member.readToNewest(in: rig.room)
        let app = rig.launch(inRoom: true)
        let hers = text(app, "Von Anna im Raum \(rig.stamp)")
        let line = text(app, "Zeile 28 \(rig.stamp)")
        XCTAssertTrue(line.waitUntilHittable(timeout: 60), "the room did not open at its end")
        // Her post shows there already. Up from the end, and not so far that it leaves the screen. Without it the
        // room is some 100 points shorter, and within 80 of its end it stays at the newest message.
        let finger = line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        finger.press(forDuration: 0.05, thenDragTo: finger.withOffset(CGVector(dx: 0, dy: 240)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["room.jumpToEnd"].waitForExistence(timeout: 10), "the reader is still at the end")
        sleep(1)
        XCTAssertTrue(hers.isHittable, "her post is not on screen")
        let before = line.frame.minY

        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 30) { !hers.exists }, "her post stays in the open room after a block elsewhere")
        shot(app, "block-elsewhere-room-blocked")
        XCTAssertTrue(line.exists, "the reader's line is gone")
        XCTAssertEqual(line.frame.minY, before, accuracy: 4, "the reader's place moved with the block")
        try block(rig, false)
        XCTAssertTrue(hers.waitForExistence(timeout: 30), "her post does not come back after the unblock")
        XCTAssertEqual(line.frame.minY, before, accuracy: 4, "the reader's place moved with the unblock")

        // The thread, open on her reply. Back at the end first: 240 points further down the thread's card
        // lies at the composer, where it counts as hittable while the tap lands on the field.
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["room.jumpToEnd"].exists }, "the room did not go back to its end")
        sleep(1)
        app.buttons.matching(identifier: "thread-row").firstMatch.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the tap did not open the thread")
        let reply = text(app, "Von Anna im Faden \(rig.stamp)")
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "her reply is not in the thread after the block and the unblock")
        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 30) { !reply.exists }, "her reply stays in the open thread after a block elsewhere")
        XCTAssertTrue(text(app, "Antwort 8 \(rig.stamp)").exists, "the thread lost the others' replies")
        shot(app, "block-elsewhere-thread-blocked")
        try block(rig, false)
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "her reply does not come back after the unblock")
    }
}
