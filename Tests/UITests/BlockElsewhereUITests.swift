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
        for n in 31...34 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.member.readToNewest(in: rig.room)
        let app = rig.launch(inRoom: true)
        let hers = text(app, "Von Anna im Raum \(rig.stamp)")
        let line = text(app, "Zeile 28 \(rig.stamp)")
        XCTAssertTrue(line.waitUntilHittable(timeout: 60), "the room did not open at its end")
        // Her post shows there already. Up from the end, and not so far that it leaves the screen.
        let finger = line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        finger.press(forDuration: 0.05, thenDragTo: finger.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .slow, thenHoldForDuration: 0.3)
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

    /// The faces on a thread's card in the open room, then the open Threads list: her face and her
    /// thread go with the block and come back with the unblock, without leaving the screen.
    func testTheFacesAndTheThreadsListFollowABlockElsewhere() throws {
        let rig = try RedDotsRig(self, room: "Block Threads")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        let anna = try rig.anna.displayName() ?? rig.anna.userID, other = try tester.displayName() ?? tester.userID
        let hers = try rig.anna.send("Faden von Anna \(rig.stamp)", in: rig.room)
        try tester.send("Antwort", in: rig.room, thread: hers)
        let root = try tester.send("Faden für alle \(rig.stamp)", in: rig.room)
        try tester.send("Antwort", in: rig.room, thread: root)
        try rig.anna.send("Antwort von Anna \(rig.stamp)", in: rig.room, thread: root)
        try rig.member.readToNewest(in: rig.room)

        var app = rig.launch(inRoom: true)
        let cards = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row'"))
        func card(_ names: String) -> XCUIElement { cards.matching(NSPredicate(format: "label CONTAINS %@", names)).firstMatch }
        XCTAssertTrue(card("2 Antworten, mit \(anna) und \(other)").waitForExistence(timeout: 60), "the card does not name both")
        try block(rig, true)
        XCTAssertTrue(card("1 Antwort, mit \(other)").waitForExistence(timeout: 30), "the card does not follow a block elsewhere")
        XCTAssertFalse(cards.matching(NSPredicate(format: "label CONTAINS %@", anna)).firstMatch.exists, "a card names a blocked person")
        shot(app, "block-elsewhere-faces-blocked")
        try block(rig, false)
        XCTAssertTrue(card("2 Antworten, mit \(anna) und \(other)").waitForExistence(timeout: 30), "her face does not come back after the unblock")
        app.terminate()

        app = rig.launch()
        let entry = rig.threadsEntry(app)
        XCTAssertTrue(entry.waitUntilHittable(timeout: 60), "no way to Threads")
        entry.tap()
        func row(_ text: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "\(text) \(rig.stamp)")).firstMatch }
        let ofAll = row("Faden für alle"), ofAnna = row("Faden von Anna")
        XCTAssertTrue(ofAnna.waitForExistence(timeout: 60), "her thread is not listed")
        XCTAssertTrue(waitUntil(timeout: 30) { (ofAll.value as? String)?.contains("mit \(anna) und \(other)") == true }, "\(ofAll.value ?? "")")
        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 30) { !ofAnna.exists }, "her thread stays in the open list after a block elsewhere")
        XCTAssertTrue(waitUntil(timeout: 30) { (ofAll.value as? String)?.hasPrefix("mit \(other)") == true }, "\(ofAll.value ?? "")")
        shot(app, "block-elsewhere-threads-blocked")
        try block(rig, false)
        XCTAssertTrue(ofAnna.waitForExistence(timeout: 40), "her thread does not come back after the unblock")
        XCTAssertTrue(waitUntil(timeout: 30) { (ofAll.value as? String)?.contains("mit \(anna) und \(other)") == true }, "\(ofAll.value ?? "")")
    }

    /// The comments under an article are open: hers goes with the block and comes back.
    func testTheCommentsUnderAnArticleFollowABlockElsewhere() throws {
        let rig = try RedDotsRig(self, room: "Block Artikel")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        let blog = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        for person in [rig.anna, tester] { try? person.join(blog) }
        try rig.member.join(blog)
        let root = try tester.send("Artikel \(rig.stamp)", in: blog)
        try tester.send("Kommentar für alle \(rig.stamp)", in: blog, thread: root)
        try rig.anna.send("Kommentar von Anna \(rig.stamp)", in: blog, thread: root)
        let fixture = env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793"
        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_HUB": "", "IPHONEBLOG_START_DISCUSSION": root,
                                     "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1", "IPHONEBLOG_BLOG_API": "\(fixture)/api"])
        if RedDotsRig.isPad {
            // As in FailedSendUITests: the wide window goes to the Mediathek once after the sign-in.
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mediathek'")).firstMatch.waitForExistence(timeout: 120))
            sleep(2)
            app.buttons["Blog"].firstMatch.tap()
        }
        func comment(_ words: String) -> XCUIElement {
            app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "\(words) \(rig.stamp)")).firstMatch
        }
        let hers = comment("Kommentar von Anna"), others = comment("Kommentar für alle")
        XCTAssertTrue(hers.waitForExistence(timeout: 120), "her comment does not show")
        try block(rig, true)
        XCTAssertTrue(waitUntil(timeout: 30) { !hers.exists }, "her comment stays after a block elsewhere")
        XCTAssertTrue(others.exists, "the other's comment is gone")
        shot(app, "block-elsewhere-comments-blocked")
        try block(rig, false)
        XCTAssertTrue(hers.waitForExistence(timeout: 30), "her comment does not come back after the unblock")
    }

    // MARK: Measurement only, never merged

    func testTraceThreadAfterABlock() throws { try trace("block", blocks: true) }
    func testTraceThreadAfterABlockAndAWait() throws { try trace("block+20s", blocks: true, wait: 20) }
    func testTraceThreadWithoutABlock() throws { try trace("no block", blocks: false) }
    func testTraceReadThreadAfterABlock() throws { try trace("block, thread read", blocks: true, reads: true) }

    private func trace(_ name: String, blocks: Bool, wait: UInt32 = 0, reads: Bool = false) throws {
        let rig = try RedDotsRig(self, room: "Block Spur")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        for n in 1...30 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send("Von Anna im Raum \(rig.stamp)", in: rig.room)
        let root = try tester.send("Faden \(rig.stamp)", in: rig.room)
        for n in 1...8 { try tester.send("Antwort \(n) \(rig.stamp)", in: rig.room, thread: root) }
        let last = try rig.anna.send("Von Anna im Faden \(rig.stamp)", in: rig.room, thread: root)
        for n in 31...34 { try tester.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.member.readToNewest(in: rig.room)
        if reads { try rig.member.readReceipt(last, in: rig.room, thread: root) }
        let app = rig.launch(inRoom: true)
        let hers = text(app, "Von Anna im Raum \(rig.stamp)")
        XCTAssertTrue(hers.waitUntilHittable(timeout: 60), "her post is not on screen")
        say(app, rig, name, "room at the start")
        if blocks {
            try block(rig, true)
            XCTAssertTrue(waitUntil(timeout: 30) { !hers.exists }, "her post stays")
            sleep(2)
            say(app, rig, name, "room blocked")
            try block(rig, false)
            XCTAssertTrue(hers.waitForExistence(timeout: 30), "her post does not come back")
            sleep(wait)
        }
        for time in ["first", "again", "after a new start"] {
            let card = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row'")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 60), "no card")
            for _ in 0..<6 where !card.isHittable { app.swipeUp(); sleep(1) }
            say(app, rig, name, "\(time): room before the tap, card \(card.frame) '\(card.label)'")
            card.tap()
            for seconds in [3, 12] as [UInt32] {
                sleep(seconds)
                say(app, rig, name, "\(time): \(seconds) s more after the tap")
            }
            app.swipeUp()
            sleep(2)
            say(app, rig, name, "\(time): swiped to the end")
            if time == "first" {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
                sleep(2)
            } else {
                app.terminate()
                app.launch()
            }
        }
    }

    /// What is on screen, for the job's log, which shows only lines with "error:".
    private func say(_ app: XCUIApplication, _ rig: RedDotsRig, _ name: String, _ when: String) {
        var found: [String: CGFloat] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            for words in [node.label, node.value as? String ?? ""] where words.count < 90 {
                if words.contains("\(rig.stamp)") || words.contains("fehlen") || words.contains("Antworten…") || words == "Neu" {
                    let short = words.replacingOccurrences(of: " \(rig.stamp)", with: "")
                    found[short] = min(found[short] ?? .infinity, node.frame.minY)
                }
            }
            node.children.forEach(walk)
        }
        if let screen = try? app.snapshot() { walk(screen) }
        let rows = found.sorted { $0.value < $1.value }.map { "\(Int($0.value)):\($0.key)" }.joined(separator: " | ")
        print("error: TRACE [\(name)] \(when) :: \(rows.replacingOccurrences(of: "\n", with: " / "))")
    }
}
