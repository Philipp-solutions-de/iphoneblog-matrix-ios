import XCTest

/// Für dich's list follows its tab (hub#205). The
/// server can count a conversation whose entry its list of notifications no longer holds (Synapse
/// drops one without a mention after about a day). Here the proxy refuses that list, so the server's
/// count is all the app has: the conversation still gets its row, reading it takes row, both numbers
/// and the icon down together, and it stays so after a restart. On a member of its own (RedDotsRig).
final class ForYouCountedUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private let list = "/_matrix/client/v3/notifications"

    private func launch(_ rig: RedDotsRig, _ proxy: CuttableProxy) -> XCUIApplication {
        rig.launch(through: proxy, extra: ["IPHONEBLOG_START_TAB": "mentions", "IPHONEBLOG_EXPOSE_BADGES": "1"])
    }

    private func badges(_ app: XCUIApplication) -> String {
        let label = app.staticTexts["debug.badges"]
        return label.exists ? label.label : ""
    }

    private func count(_ app: XCUIApplication) -> String {
        let label = app.staticTexts["foryou.count"]
        return label.exists ? label.label : ""
    }

    private func row(_ rig: RedDotsRig, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "foryou.room")
            .matching(NSPredicate(format: "label CONTAINS %@", rig.roomName)).firstMatch
    }

    func testARowTheServerCountsCanBeReadAndStaysRead() throws {
        let rig = try RedDotsRig(self, room: "Gezaehlt")
        try rig.member.readToNewest(in: rig.room)
        let post = try rig.anna.send("Für dich \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.refuse(list)

        var app = launch(rig, proxy)
        XCTAssertTrue(waitUntil(timeout: 120) { self.badges(app) == "foryou=1 icon=1" }, "tab and icon: \(badges(app))")
        let entry = row(rig, app)
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "no row for what the server counts")
        XCTAssertFalse(entry.label.trimmingCharacters(in: .whitespaces).isEmpty)
        XCTAssertTrue(waitUntil(timeout: 10) { self.count(app) == "1 ungelesen" }, "above the list: \(count(app))")
        XCTAssertGreaterThan(proxy.refusals, 0, "the list was not refused: the test proves nothing")
        attach(app, "foryou-counted-row")

        entry.press(forDuration: 1.0)
        let read = app.buttons["Als gelesen markieren"]
        XCTAssertTrue(read.waitForExistence(timeout: 5), "no Als gelesen markieren")
        read.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(post) }, "no receipt on the server")
        XCTAssertTrue(waitUntil(timeout: 30) { self.badges(app) == "foryou=0 icon=0" }, "tab and icon: \(badges(app))")
        XCTAssertTrue(waitUntil(timeout: 10) { self.count(app) == "Alles gelesen" }, "above the list: \(count(app))")
        XCTAssertTrue(waitUntil(timeout: 10) { !self.row(rig, app).exists || !self.row(rig, app).label.contains("ungelesen") },
                      "the row still says unread")

        app.terminate()
        app = launch(rig, proxy)
        XCTAssertTrue(app.staticTexts["debug.badges"].waitForExistence(timeout: 120), "not signed in")
        sleep(5) // the server's counts a moment after the start
        XCTAssertEqual(badges(app), "foryou=0 icon=0", "back after a restart")
        XCTAssertFalse(row(rig, app).exists && row(rig, app).label.contains("ungelesen"), "the row is back after a restart")
    }

    /// While only the list of notifications fails, and has for a while, a new post is still counted
    /// and "Als gelesen markieren" still reads it (ios#614): each failure paused all of the app's
    /// own calls for longer.
    func testAListThatKeepsFailingHoldsNothingElseBack() throws {
        let rig = try RedDotsRig(self, room: "Alleinkaputt")
        try rig.member.readToNewest(in: rig.room)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.refuse(list)

        let app = launch(rig, proxy)
        XCTAssertTrue(app.staticTexts["debug.badges"].waitForExistence(timeout: 120), "not signed in")
        XCTAssertTrue(waitUntil(timeout: 90) { proxy.refusals >= 5 }, "the list was asked only \(proxy.refusals) times")
        let post = try rig.anna.send("Trotzdem \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        XCTAssertTrue(waitUntil(timeout: 15) { self.badges(app) == "foryou=1 icon=1" }, "tab and icon: \(badges(app))")
        let entry = row(rig, app)
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "no row for what the server counts")
        entry.press(forDuration: 1.0)
        let read = app.buttons["Als gelesen markieren"]
        XCTAssertTrue(read.waitForExistence(timeout: 5), "no Als gelesen markieren")
        read.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { rig.isRead(post) }, "no receipt on the server")
        XCTAssertTrue(waitUntil(timeout: 15) { self.badges(app) == "foryou=0 icon=0" }, "tab and icon: \(badges(app))")
    }

    /// "Alle gelesen" reads the list's entries and the rows only the server counts. The list is
    /// refused after its first entry is in, so the second room's row comes from the counts alone.
    func testMarkAllReadTakesTheCountedRowsToo() throws { try markAllRead() }

    /// ios#636: the tap comes before the app's own store has heard of the new message, as it can
    /// about a second after one came in. The store's request is held back until long after the tap.
    func testMarkAllReadTakesTheCountedRowsBeforeTheStoreKnowsThem() throws { try markAllRead(holdingTheStoreFor: 40) }

    private func markAllRead(holdingTheStoreFor seconds: Double = 0) throws {
        let rig = try RedDotsRig(self, room: "Gelistet")
        let second = try rig.anotherRoom(self, "Nurgezaehlt")
        try rig.member.readToNewest(in: rig.room)
        try rig.member.readToNewest(in: second.id)
        let listed = try rig.anna.send("Gelistet \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }

        let app = launch(rig, proxy)
        XCTAssertTrue(waitUntil(timeout: 120) { self.badges(app) == "foryou=1 icon=1" }, "tab and icon: \(badges(app))")
        let entry = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Gelistet \(rig.stamp)")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "the list has no entry")
        let plain = try rig.anna.send("Danach \(rig.stamp)", in: rig.room)
        proxy.refuse(list)
        if seconds > 0 { proxy.delay("set_presence=offline", by: seconds) }
        let sent = Date()
        let counted = try rig.anna.send("Gezählt \(rig.stamp)", in: second.id, mention: rig.member.userID)
        XCTAssertTrue(waitUntil(timeout: 120) { self.badges(app) == "foryou=2 icon=2" }, "tab and icon: \(badges(app))")
        XCTAssertTrue(waitUntil(timeout: 10) { self.count(app) == "2 ungelesen" }, "above the list: \(count(app))")
        let row = app.descendants(matching: .any).matching(identifier: "foryou.room")
            .matching(NSPredicate(format: "label CONTAINS %@", second.name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no row for what only the server counts")
        XCTAssertGreaterThan(proxy.refusals, 0, "the list was not refused: the test proves nothing")
        attach(app, "foryou-counted-and-listed")

        let button = app.buttons["foryou.markAllRead"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no Alle gelesen")
        button.tap()
        if seconds > 0 { XCTAssertLessThan(Date().timeIntervalSince(sent), seconds, "the store may have known by the tap: the test proves nothing") }
        XCTAssertTrue(waitUntil(timeout: 30) { self.badges(app) == "foryou=0 icon=0" }, "tab and icon: \(badges(app))")
        XCTAssertTrue(waitUntil(timeout: 10) { self.count(app) == "Alles gelesen" }, "above the list: \(count(app))")
        XCTAssertFalse(row.exists && row.label.contains("ungelesen"), "the counted row still says unread")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(listed) }, "the list's entry has no receipt")
        XCTAssertTrue(waitUntil(timeout: 30) { (try? rig.member.receiptsCover(counted, in: second.id, thread: nil)) == true },
                      "the counted room has no receipt")
        XCTAssertTrue(rig.isNew(plain), "a plain post after the entry was read too")
        sleep(5) // the server's counts once more
        XCTAssertEqual(badges(app), "foryou=0 icon=0", "the number came back")
    }

    /// ios#571: Synapse counts the invitation to a room never read, once it has summed it (every 30 s)
    /// with a later post. The app takes it out with a receipt on the join, which reads no post.
    func testAnInvitationDoesNotCount() throws {
        let rig = try RedDotsRig(self, room: "Eingeladen")
        try rig.member.setRoomRule(rig.room, notify: true)
        // Joined while the app was not there, and summed: the server counts one too many.
        let first = try rig.anna.send("Eins \(rig.stamp)", in: rig.room)
        try rig.anna.send("Zwei \(rig.stamp)", in: rig.room)
        sleep(45)
        try rig.anna.send("Drei \(rig.stamp)", in: rig.room)
        XCTAssertEqual(try rig.member.notificationCount(in: rig.room), 4, "the server left the invitation out: the test proves nothing")

        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "mentions", "IPHONEBLOG_EXPOSE_BADGES": "1"])
        let join = try rig.member.joinEvent(in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 120) { rig.isRead(join) }, "no receipt on the join")
        XCTAssertTrue(rig.isNew(first), "the first post was read with the invitation")
        // The room stays quiet: the number is right all the same, once the server has summed again.
        XCTAssertTrue(waitUntil(timeout: 120) { (try? rig.member.notificationCount(in: rig.room)) == 3 }, "the server keeps its old count")
        XCTAssertTrue(waitUntil(timeout: 30) { self.badges(app) == "foryou=3 icon=3" }, "tab and icon: \(badges(app))")
        try rig.anna.send("Vier \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        XCTAssertEqual(try rig.member.notificationCount(in: rig.room), 4, "the server still counts the invitation")
        XCTAssertTrue(waitUntil(timeout: 60) { self.badges(app) == "foryou=4 icon=4" }, "tab and icon: \(badges(app))")
        XCTAssertTrue(row(rig, app).waitForExistence(timeout: 30), "no row for the room")
        XCTAssertTrue(waitUntil(timeout: 10) { self.count(app) == "4 ungelesen" }, "above the list: \(count(app))")
        attach(app, "foryou-invited")

        // Joined while the app runs, as a new member's rooms are: right from the first post on.
        let other = try rig.anotherRoom(self, "Dazu")
        try rig.member.setRoomRule(other.id, notify: true)
        let second = try rig.member.joinEvent(in: other.id)
        XCTAssertTrue(waitUntil(timeout: 60) { (try? rig.member.receiptsCover(second, in: other.id, thread: nil)) == true }, "no receipt on the second join")
        try rig.anna.send("Fünf \(rig.stamp)", in: other.id)
        sleep(45)
        try rig.anna.send("Sechs \(rig.stamp)", in: other.id)
        XCTAssertEqual(try rig.member.notificationCount(in: other.id), 2, "the server counts the second invitation")
        XCTAssertTrue(waitUntil(timeout: 60) { self.badges(app) == "foryou=6 icon=6" }, "tab and icon: \(badges(app))")
    }

    /// ios#556: a room the member has left has no row, and the number above the list is the tab's.
    func testALeftRoomHasNoRow() throws {
        let rig = try RedDotsRig(self, room: "Verlassen")
        let left = try rig.anotherRoom(self, "Weg")
        try rig.member.readToNewest(in: rig.room)
        try rig.member.readToNewest(in: left.id)
        try rig.anna.send("Bleibt \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        try rig.anna.send("Geht \(rig.stamp)", in: left.id, mention: rig.member.userID)
        // Out of #one first: the app joins every #one room again at its start.
        try rig.dropFromOne(self, left.id)
        try rig.member.leave(left.id)
        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "mentions", "IPHONEBLOG_EXPOSE_BADGES": "1"])
        XCTAssertTrue(waitUntil(timeout: 120) { self.badges(app) == "foryou=1 icon=1" }, "tab and icon: \(badges(app))")
        XCTAssertTrue(row(rig, app).waitForExistence(timeout: 30), "the joined room's row is missing")
        XCTAssertTrue(waitUntil(timeout: 10) { self.count(app) == "1 ungelesen" }, "above the list: \(count(app))")
        let gone = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Geht \(rig.stamp)")).firstMatch
        XCTAssertFalse(gone.exists, "a row of the room the member left")
    }
}
