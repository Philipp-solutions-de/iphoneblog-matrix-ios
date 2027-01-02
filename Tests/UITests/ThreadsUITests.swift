import XCTest

/// Threads in #one-Chat, Slack's way: the row under a message with replies, a tap on a message
/// opens its thread, and "Threads" at the top lists yours. The tests write their own threads
/// just before, so the messages other tests add never bury them.
final class ThreadsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        TestServer.startWithAllRead()
    }

    /// `hub`: start on #one's hub (its Threads row); otherwise a run in #one lands in Chat.
    private func openChannel(inRoom: Bool = true, hub: Bool = false) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": inRoom ? env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" : "",
            "IPHONEBLOG_START_HUB": hub ? "1" : "",
            "IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? "",
        ])
        if inRoom {
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        }
        return app
    }

    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Scrolls until the element, one of the newest messages, stands between the header and the
    /// composer, where a tap reaches it; whether it does. First it waits for the message: the room
    /// opens before its newest messages are there, and a swipe then leaves the room's end, where they
    /// come in unseen. One above needs a swipe down; one below, a swipe up. A row that is not drawn has
    /// an empty frame, which does not say where it is: after a swipe it went past, and the swipe back
    /// brings it; before any swipe it ends here, as the newest messages must show by themselves.
    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        let composer = app.textViews["room-message_composer"].firstMatch
        guard target.waitForExistence(timeout: 30) else { return false }
        var last = 0
        func place() -> Int? {
            guard target.exists else { return last == 0 ? nil : -last }
            var frame = target.frame
            for _ in 0..<(last == 0 ? 10 : 2) where frame.isEmpty {
                sleep(1)
                frame = target.exists ? target.frame : .zero
            }
            if frame.isEmpty { return last == 0 ? nil : -last }
            let window = app.windows.firstMatch.frame
            if frame.minY <= window.minY + 160 { return -1 }
            // 24: the composer's field has a frame of its own around it.
            if frame.maxY >= (composer.exists ? composer.frame.minY - 24 : window.maxY - 180) { return 1 }
            return 0
        }
        for _ in 0..<20 {
            guard let way = place() else { return false }
            switch way {
            case 0: return true
            case 1: app.swipeUp(velocity: .slow)
            default: app.swipeDown(velocity: .slow)
            }
            last = way
            sleep(1) // older messages page in
        }
        return place() == 0
    }

    func testThreadRowShowsCountAndOpensTheThread() throws {
        let (root, stamp) = try makeBusyThread()
        _ = root
        let app = try openChannel()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '6 Antworten'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "no thread row with 6 Antworten")
        sleep(2) // repliers load
        attach(app, "channel-thread-row")
        row.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "thread did not open")
        XCTAssertTrue(element(app, containing: "Viel los \(stamp)").waitForExistence(timeout: 15), "the root is not on top")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '6 Antworten'")).firstMatch.exists,
                      "no count under the root")
        attach(app, "thread-view")
    }

    /// Six replies from three people, the tester's among them, under a root by Anna.
    private func makeBusyThread() throws -> (String, Int) {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        let third = try TestServer.signIn(3)
        defer { me.signOut(); other.signOut(); third.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Viel los \(stamp)", in: room)
        for (n, writer) in [third, me, other, third, me, other].enumerated() {
            // The last one names the tester: Für dich lists notifications only (ios#413).
            try writer.send("Antwort \(n + 1)", in: room, mention: n == 5 ? me.userID : nil, thread: root)
        }
        return (root, stamp)
    }

    /// Sends its own message first: other tests write into the channel, and the seeded ones
    /// scroll out of reach.
    func testTapOnMessageOpensItsThread() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let text = "Tipptest \(Int(Date().timeIntervalSince1970))"
        try other.send(text, in: room)
        // Two more below it, so it sits clear of the composer: the newest row's lower half is
        // where a tap lands on the composer.
        try other.send("Tipptest danach 1", in: room)
        try other.send("Tipptest danach 2", in: room)
        let app = try openChannel()
        let message = app.otherElements.matching(NSPredicate(format: "label == %@", text)).firstMatch
        // Without this the test tapped wherever the message was, and said "a tap did not open the
        // thread" (2026-12-28, after 20 swipes).
        guard scrollTo(message, in: app) else {
            let why = !message.exists ? "it is not there" : message.frame.isEmpty
                ? "it is in the list but not on the screen, though only two newer ones follow: the room does not stand at its end"
                : "it is at \(message.frame)"
            return XCTFail("the message does not come between header and composer: \(why); \(ScreenReport.make(app, "message-not-reached"))")
        }
        message.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "a tap did not open the thread")
        sleep(2)
        attach(app, "thread-new")
        add(XCTAttachment(string: app.debugDescription))
        XCTAssertTrue(element(app, containing: "Noch keine Antworten").waitForExistence(timeout: 30),
                      "a new thread should say it has no replies")
    }

    /// A thread row's swipe (ThreadRowSwipe): a swipe reveals the button, a tap on it acts. An
    /// XCUITest swipe may go past half the row and act at once; then there is no button to tap.
    private func swipeAction(_ row: XCUIElement, right: Bool, in app: XCUIApplication) {
        right ? row.swipeRight() : row.swipeLeft()
        let button = app.buttons[right ? "threads.swipe.leading" : "threads.swipe.trailing"]
        if button.waitForExistence(timeout: 2) { button.tap() }
    }

    /// A row says who wrote in its thread, then "angepinnt" (ios#608).
    private static let pinned = NSPredicate(format: "value == %@ OR value ENDSWITH %@", "angepinnt", ", angepinnt")

    /// A swipe to the right pins a thread: it moves to the top, says "angepinnt", and the pin is
    /// in the account data the web reads (asked for on 2026-12-05).
    func testASwipePinsAThreadOnTop() throws {
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let older = try me.send("Pinnen alt \(stamp)", in: room)
        try me.send("Antwort", in: room, thread: older)
        let newer = try me.send("Pinnen neu \(stamp)", in: room)
        try me.send("Antwort", in: room, thread: newer)

        let app = try openChannel(inRoom: false, hub: true)
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pinnen alt \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed")
        swipeAction(row, right: true, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: Self.pinned, object: row)], timeout: 15), .completed,
                       "the swipe did not pin the thread")
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pinnen")).firstMatch
        XCTAssertTrue(first.label.contains("Pinnen alt \(stamp)"), "the pinned thread is not on top: \(first.label)")
        let data = try XCTUnwrap(me.accountData("de.iphoneblog.pinned_threads"), "no pins in the account data")
        let pins = data["pins"] as? [[String: Any]] ?? []
        XCTAssertTrue(pins.contains { $0["event_id"] as? String == older && $0["room_id"] as? String == room }, "\(data)")
        attach(app, "thread-pinned")

        XCTAssertTrue(app.descendants(matching: .any)["threads.section.pinned"].exists, "no section Angeheftet over the pinned thread")
        // "Neueste" has its header, beside Angeheftet as when alone (Kyrios, 2026-12-07).
        XCTAssertTrue(app.descendants(matching: .any)["threads.section.recent"].exists, "no header Neueste beside Angeheftet")

        swipeAction(row, right: true, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSCompoundPredicate(notPredicateWithSubpredicate: Self.pinned), object: row)], timeout: 15),
                       .completed, "the second swipe did not unpin it")

        // The same from a long press.
        row.press(forDuration: 1.0)
        let pin = app.buttons["Anpinnen"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "no Anpinnen in the long press menu")
        pin.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: Self.pinned, object: row)], timeout: 15), .completed,
                       "the long press menu did not pin it")
        // The pinned thread went to the top; in a list longer than the screen that is above what shows.
        for _ in 0..<5 where !row.isHittable { app.swipeDown() }
        XCTAssertTrue(row.isHittable, "the pinned thread is not at the top of the list")
        swipeAction(row, right: true, in: app)
    }

    /// Pins live on the account (ios#461): a pin the web wrote shows here, also for a thread of
    /// others older than a room's first page of threads (Synapse answers 5 a page), and a pin the
    /// web writes while the list is open shows without leaving it. Unpinning here keeps the web's
    /// pins and the content's other keys.
    func testPinsFromTheWebShowHere() throws {
        let me = try TestServer.signIn(1)
        let anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        // Unnamed threads of someone else: only a pin brings them into my Threads list.
        let old = try anna.send("Web-Pin alt \(stamp)", in: room)
        try anna.send("Antwort", in: room, thread: old)
        let live = try anna.send("Web-Pin live \(stamp)", in: room)
        try anna.send("Antwort", in: room, thread: live)
        // Six newer threads push both off the room's first page.
        for i in 0..<6 {
            let newer = try anna.send("Darüber \(stamp) \(i)", in: room)
            try anna.send("Antwort", in: room, thread: newer)
        }
        // A thread of my own, so the hub has its Threads tile (it shows once you have threads).
        let mine = try me.send("Mein Thread \(stamp)", in: room)
        try anna.send("Antwort", in: room, thread: mine)
        let type = "de.iphoneblog.pinned_threads"
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func pin(_ root: String, _ ts: Int64) -> [String: Any] { ["room_id": room, "event_id": root, "pinned_ts": ts] }
        try me.setAccountData(type, ["pins": [pin(old, now)], "web_only": "bleibt"])

        let app = try openChannel(inRoom: false, hub: true)
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let oldRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Web-Pin alt \(stamp)")).firstMatch
        XCTAssertTrue(oldRow.waitForExistence(timeout: 60), "the web's pin of an older thread does not show")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: Self.pinned, object: oldRow)], timeout: 15), .completed,
                       "the web's pin does not show as angepinnt")

        // The web pins another while the list is open.
        try me.setAccountData(type, ["pins": [pin(old, now), pin(live, now + 1000)], "web_only": "bleibt"])
        let liveRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Web-Pin live \(stamp)")).firstMatch
        XCTAssertTrue(liveRow.waitForExistence(timeout: 45), "a pin from the web does not show while the list is open")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: Self.pinned, object: liveRow)], timeout: 15), .completed,
                       "the live pin does not show as angepinnt")
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Web-Pin")).firstMatch
        XCTAssertTrue(first.label.contains("Web-Pin live \(stamp)"), "the newest pin is not on top: \(first.label)")
        attach(app, "threads-web-pins")

        // Unpinned here: the web's other pin and keys stay.
        swipeAction(liveRow, right: true, in: app)
        waitUntil(timeout: 15) { ((try? me.accountData(type))?["pins"] as? [[String: Any]])?.count == 1 }
        let data = try XCTUnwrap(me.accountData(type), "no pins in the account data")
        let pins = data["pins"] as? [[String: Any]] ?? []
        XCTAssertEqual(pins.compactMap { $0["event_id"] as? String }, [old], "\(data)")
        XCTAssertEqual(data["web_only"] as? String, "bleibt", "the unpin dropped the content's other keys: \(data)")
        try me.setAccountData(type, ["pins": []])
    }

    /// #one-Chat lists the #one rooms in order; a tap opens one.
    func testRoomListOpensARoom() throws {
        let app = try openChannel(inRoom: false)
        let rooms = app.buttons.matching(identifier: "one-room")
        XCTAssertTrue(rooms.element(boundBy: 1).waitForExistence(timeout: 120), "fewer than two rooms")
        XCTAssertTrue(rooms.element(boundBy: 0).label.contains("Allgemein"), rooms.element(boundBy: 0).label)
        XCTAssertTrue(rooms.element(boundBy: 1).label.contains("Raum 2"), rooms.element(boundBy: 1).label)
        attach(app, "room-list")
        rooms.element(boundBy: 1).tap()
        XCTAssertTrue(app.textViews["Nachricht an #Raum 2"].waitForExistence(timeout: 60), "Raum 2 did not open")
        attach(app, "room-raum-2")
    }
}
