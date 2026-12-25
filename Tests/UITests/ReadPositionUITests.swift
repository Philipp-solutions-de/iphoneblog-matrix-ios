import XCTest

/// The reading position is this account's read receipt (ios#416): a room and a thread open with
/// the first unread message on top, on every device, with "Zum Ende springen" to the newest;
/// with nothing unread they open at the end, without it. The receipt comes from the test
/// harness, as another device or the web chat would send it. Rooms of their own in #one, so the
/// shared channel's seeded messages stay in reach for other tests.
final class ReadPositionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testRoomOpensAtTheFirstUnreadMessage() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Lesetest \(stamp)", me: me, other: other)
        var ids: [String] = []
        for n in 1...40 { ids.append(try other.send("Lesen \(n) \(stamp)", in: room)) }
        // Read up to "Lesen 15" elsewhere.
        try me.readReceipt(ids[14], in: room, thread: nil)

        var app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitFor(30) { self.opensAt(app, "Lesen", firstNew: 16, stamp) },
                      "the room does not open at the first unread message (16), \(shown(app, "Lesen", stamp))")
        XCTAssertFalse(visible(app, "Lesen", 40, stamp), "the room opened at the end")
        let jump = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(jump.waitForExistence(timeout: 10), "no Zum Ende springen at the first unread message")
        attach(app, "readpos-first-unread")
        jump.tap()
        XCTAssertTrue(waitFor(30) { self.visible(app, "Lesen", 40, stamp) }, "Zum Ende springen did not show the newest, \(shown(app, "Lesen", stamp))")
        XCTAssertTrue(jump.waitForNonExistence(timeout: 10), "the jump button stays at the newest")
        // The receipt for the newest goes out; then nothing is unread.
        XCTAssertTrue(waitFor(30) { (try? me.receiptsCover(ids[39], in: room, thread: nil)) == true }, "no receipt for the newest message")

        app.terminate()
        app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120))
        XCTAssertTrue(waitFor(30) { self.visible(app, "Lesen", 40, stamp) }, "read to the end, it does not open there, \(shown(app, "Lesen", stamp))")
        sleep(2)
        XCTAssertFalse(app.buttons["room.jumpToEnd"].exists, "a jump button with nothing unread")
    }

    func testThreadOpensAtTheFirstUnreadReply() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Fadentest \(stamp)", me: me, other: other)
        let root = try other.send("Fadenanfang \(stamp)", in: room)
        var ids: [String] = []
        for n in 1...40 { ids.append(try other.send("Faden \(n) \(stamp)", in: room, thread: root)) }
        // Read up to "Faden 10" elsewhere, with the thread's own receipt.
        try me.readReceipt(ids[9], in: room, thread: root)

        let app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '40 Antworten'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "no thread row")
        row.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        XCTAssertTrue(waitFor(30) { self.opensAt(app, "Faden", firstNew: 11, stamp) },
                      "the thread does not open at the first unread reply (11), \(shown(app, "Faden", stamp))")
        XCTAssertFalse(visible(app, "Faden", 40, stamp), "the thread opened at the end")
        let jump = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(jump.waitForExistence(timeout: 10), "no Zum Ende springen in the thread")
        attach(app, "readpos-thread-first-unread")
        jump.tap()
        XCTAssertTrue(waitFor(30) { self.visible(app, "Faden", 40, stamp) }, "Zum Ende springen did not show the newest reply, \(shown(app, "Faden", stamp))")
    }

    /// A thread opened from "Für dich" starts at the first reply not read yet, at the top, not
    /// at the end (issue 240). My own reply after "Faden 10" reads the thread up to it.
    func testThreadFromFuerDichOpensAtTheFirstNewReply() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Neu im Faden \(stamp)", me: me, other: other)
        let start = "Mein Faden \(stamp)"
        let root = try me.send(start, in: room)
        // On Folgen: on Normal new replies are a dot and stay out of "Für dich".
        try me.followThread(root, in: room, true)
        addTeardownBlock { try? me.followThread(root, in: room, false) }
        for n in 1...10 { try other.send("Faden \(n) \(stamp)", in: room, thread: root) }
        try me.send("Gelesen bis hier \(stamp)", in: room, thread: root)
        for n in 11...40 { try other.send("Faden \(n) \(stamp)", in: room, thread: root) }

        let app = launch(room: room, tab: "foryou")
        let forYou = app.tabBars.buttons["Für dich"]
        XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
        forYou.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", start)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "the thread is not in Für dich")
        entry.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        XCTAssertTrue(waitFor(30) { self.topmost(app, "Faden", stamp).map { abs($0 - 11) <= 1 } ?? false },
                      "the thread does not open at the first new reply, \(shown(app, "Faden", stamp))")
        XCTAssertFalse(visible(app, "Faden", 40, stamp), "the thread opened at the end")
        attach(app, "first-new-reply")
    }

    /// The Neu divider follows m.fully_read, which moves with what the reader read when they
    /// leave the room (Thorsten, build 178: the jump always went to the same days-old message).
    func testFullyReadFollowsTheReader() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Markertest \(stamp)", me: me, other: other)
        let hello = try me.send("Ab hier neu \(stamp)", in: room)
        try me.setFullyRead(hello, in: room)
        var last = ""
        for n in 1...30 { last = try other.send("Marke \(n) \(stamp)", in: room) }

        var app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        // At the first of them (C19); reading goes to the end.
        XCTAssertTrue(waitFor(30) { self.visible(app, "Marke", 1, stamp) }, "the room does not open at the first new message, \(shown(app, "Marke", stamp))")
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitFor(30) { self.visible(app, "Marke", 30, stamp) }, "Zum Ende springen did not show the newest, \(shown(app, "Marke", stamp))")
        XCTAssertTrue(waitFor(30) { (try? me.receiptsCover(last, in: room, thread: nil)) == true }, "no receipt for the newest")
        // Leave: another tab; the room goes out of sight.
        let tab = app.tabBars.buttons["Für dich"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Für dich tab")
        tab.tap()
        XCTAssertTrue(waitFor(30) { (try? me.fullyRead(in: room)) == last },
                      "m.fully_read did not move to the newest read: \((try? me.fullyRead(in: room)) ?? "none") instead of \(last)")

        // New messages after that: the divider sits above the first of them, not above the old ones.
        for n in 31...33 { try other.send("Marke \(n) \(stamp)", in: room) }
        app.terminate()
        app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120))
        let marker = app.descendants(matching: .any)["timeline.readMarker"]
        XCTAssertTrue(waitFor(30) { self.visible(app, "Marke", 33, stamp) && marker.exists }, "no Neu divider for the three new messages, \(shown(app, "Marke", stamp))")
        let first = app.otherElements.matching(NSPredicate(format: "label CONTAINS %@", "Marke 31 \(stamp)")).firstMatch
        let before = app.otherElements.matching(NSPredicate(format: "label CONTAINS %@", "Marke 30 \(stamp)")).firstMatch
        XCTAssertTrue(first.exists && before.exists, "the messages around the divider are not shown")
        XCTAssertTrue(before.frame.minY < marker.frame.minY && marker.frame.minY < first.frame.minY,
                      "the divider is not between Marke 30 and Marke 31")
        attach(app, "fully-read-moved")
    }

    // MARK: - Helpers

    private func makeRoom(_ name: String, me: TestServer, other: TestServer) throws -> String {
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom(name)
        try me.addChild(room, toSpace: space, order: "z\(Int(Date().timeIntervalSince1970))")
        try me.send("Hallo", in: room)
        try other.join(room)
        return room
    }

    /// The app alone behind a slow network, the test's own requests direct: run with
    /// TEST_RUNNER_IPHONEBLOG_SLOW_HOMESERVER=http://127.0.0.1:<port> and
    /// `scripts/latency-proxy.py <port> <test server port> 400` (ios#535: the start's lookup took
    /// more than its limit, and the room opened at the end).
    private var slowHomeserver: [String: String] {
        ProcessInfo.processInfo.environment["IPHONEBLOG_SLOW_HOMESERVER"].map { ["IPHONEBLOG_HOMESERVER": $0] } ?? [:]
    }

    private func launch(room: String, tab: String = "chat") -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": tab, "IPHONEBLOG_START_ROOM": room,
            // Other tests open rooms at the end; these test the start at the first unread message.
            "IPHONEBLOG_READ_START": "1",
        ].merging(slowHomeserver) { $1 })
        return app
    }

    /// The messages "<word> N <stamp>" on screen between the header and the composer, top first,
    /// from one snapshot of the app (one query, not one per element: that took hours).
    private func onScreen(_ app: XCUIApplication, _ word: String, _ stamp: Int) -> [(number: Int, frame: CGRect)] {
        guard let root = try? app.snapshot() else { return [] }
        let window = app.windows.firstMatch.frame
        let pattern = try? NSRegularExpression(pattern: "\\b\(word) (\\d+) \(stamp)")
        var found: [Int: CGRect] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            let label = node.label
            if node.elementType == .other, label.contains(" \(stamp)"),
               let match = pattern?.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
               let range = Range(match.range(at: 1), in: label), let number = Int(label[range]),
               node.frame.minY > window.minY + 120, node.frame.maxY < window.maxY - 120 {
                if found[number].map({ node.frame.height < $0.height }) ?? true { found[number] = node.frame }
            }
            node.children.forEach(walk)
        }
        walk(root)
        return found.map { (number: $0.key, frame: $0.value) }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func topmost(_ app: XCUIApplication, _ word: String, _ stamp: Int) -> Int? {
        onScreen(app, word, stamp).first?.number
    }

    /// C19: the first new message in the upper half, the last read one above it, little before that.
    private func opensAt(_ app: XCUIApplication, _ word: String, firstNew: Int, _ stamp: Int) -> Bool {
        let rows = onScreen(app, word, stamp)
        guard let new = rows.first(where: { $0.number == firstNew }), rows.contains(where: { $0.number == firstNew - 1 }),
              let top = rows.first?.number else { return false }
        return top >= firstNew - 3 && new.frame.minY < app.windows.firstMatch.frame.midY
    }

    private func visible(_ app: XCUIApplication, _ word: String, _ number: Int, _ stamp: Int) -> Bool {
        onScreen(app, word, stamp).contains { $0.number == number }
    }

    /// What is on screen, for a failure message.
    private func shown(_ app: XCUIApplication, _ word: String, _ stamp: Int) -> String {
        "on screen: \(onScreen(app, word, stamp).map(\.number))"
    }

    /// Polls until the condition holds or the deadline passes, by the clock, not by tries.
    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 1)
        }
        return condition()
    }
}
