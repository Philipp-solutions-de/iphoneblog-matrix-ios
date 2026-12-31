import XCTest

/// ios#337: a thread stayed "1 neu" in Für dich for good. Its newest reply came in while the app
/// was away, the reader opened the thread, and the thread view ended one reply early: the reply
/// never showed, so no receipt reached it. The view must show the thread's newest reply after a
/// gap in the sync, and reading it must reach the server.
final class ThreadGapUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testAReplyFromWhileAwayShowsInTheThreadAndGetsRead() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        try me.putOnNormal(room)
        let label = "Lücke \(Int.random(in: 10000...99999))"
        try XCUIApplication.makeOtherThread(me, anna, in: room)
        let root = try me.send(label, in: room)
        try anna.send("Erste Antwort", in: room, mention: me.userID, thread: root)

        let launch = { (fresh: Bool) in
            // The opening rule members have; a test launch by itself opens threads at the end.
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_READ_START": "1"], fresh: fresh)
            let forYou = app.tab("Für dich")
            XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
            forYou.tap()
            return (app, forYou, app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", label)).firstMatch)
        }
        var (app, forYou, row) = launch(false)
        // ios#561: after a fresh sign-in (the test before used another account) the threads list can
        // start before the rooms are there; the card then lacks the thread's first message until the
        // next launch. Only then a second launch, and the run says so. To go with ios#561's fix.
        if !row.waitForExistence(timeout: 30) {
            let bare = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thread in ' AND label CONTAINS 'Erste Antwort'")).firstMatch
            XCTAssertTrue(bare.exists, "the thread is not in Für dich, and not for ios#561: no card without its first message either")
            XCTContext.runActivity(named: "ios#561: the card lacks the thread's first message (\(bare.label)); launching again") { _ in }
            (app, forYou, row) = launch(true)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich (after a second launch: not ios#561)")

        // Read once, so the app holds the thread as it was.
        row.tap()
        let header = app.threadHeader
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread")
        XCTAssertTrue(text(app, "Erste Antwort").waitForExistence(timeout: 20), "the first reply is not in the thread")
        sleep(3)
        app.closeThread()

        // Away; the room moves on by more than a sync's worth, the newest reply in the middle.
        XCUIDevice.shared.press(.home)
        sleep(20)
        for n in 1...25 { try anna.send("Raum \(label) \(n)", in: room) }
        let marker = "Neueste Antwort \(Int.random(in: 10000...99999))"
        // It names the tester: Für dich lists notifications only (ios#413).
        let newest = try anna.send(marker, in: room, mention: me.userID, thread: root)
        for n in 26...35 { try anna.send("Raum \(label) \(n)", in: room) }
        sleep(2)
        app.activate()

        XCTAssertTrue(forYou.waitForExistence(timeout: 30), "no tab bar after coming back")
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread left Für dich")
        row.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread after coming back")
        let reply = text(app, marker)
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the thread view lacks its newest reply (ios#337)")
        // The thread, not the room around it: none of the room's messages in the view.
        XCTAssertFalse(text(app, "Raum \(label) 35").exists, "the thread view shows the room's messages")
        XCTAssertTrue(header.exists, "the thread view went away")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "thread-after-gap"
        shot.lifetime = .keepAlways
        add(shot)
        // Shown at the end, so read: the receipt reaches the server.
        var covered = false
        for _ in 0..<15 where !covered {
            covered = (try? me.receiptsCover(newest, in: room, thread: root)) ?? false
            if !covered { sleep(2) }
        }
        XCTAssertTrue(covered, "the newest reply was shown but not marked read")
    }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.threadScope.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }
}
