import XCTest

/// New and read on screen (ios#551): only what the pure rule's tests (ChatNewsTests) cannot show,
/// which is that the surfaces ask the rule, and that the timelines read what was on screen and
/// nothing else. The numbers are the shared case table's.
final class RedDotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Upward and back

    /// A reply in a thread the member never wrote in marks the room and "Threads"; read in the
    /// thread, both marks go. On the iPad: the Foyer's row and the Threads tab.
    func testC02AndC11AReplyMarksRoomAndThreadsUntilItIsRead() throws {
        let rig = try RedDotsRig(self, room: "Punkte")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)

        let app = rig.launch()
        let room = rig.roomEntry(app), threads = rig.threadsEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 120), "the room is not listed")
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the thread's reply does not mark its room: \(room.label)")
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isMarked(threads) }, "nor \"Threads\"")
        attach(app, "dots-thread-news")

        room.tap()
        try openThread(app)
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the reply was on screen and is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "read, and the room keeps its mark: \(room.label)")
        XCTAssertTrue(RedDotsRig.isClear(threads), "read, and \"Threads\" keeps its mark")
    }

    /// The same thread, read from "Threads": the room's mark goes too.
    func testC14AThreadReadFromThreadsClearsItsRoom() throws {
        let rig = try RedDotsRig(self, room: "Beide")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let app = rig.launch()
        let room = rig.roomEntry(app), threads = rig.threadsEntry(app)
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) && RedDotsRig.isMarked(threads) }, "no marks to start with")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        row.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the reply was on screen and is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "read in \"Threads\", and the room keeps its mark: \(room.label)")
        XCTAssertTrue(RedDotsRig.isClear(threads), "\"Threads\" keeps its mark")
    }

    /// A new message and its first reply, both new and both on screen in the thread: with the reply the
    /// message is read too, and nothing of the two is left anywhere, on another device either (ios#668).
    func testC14ANewThreadReadFromThreadsReadsItsFirstPostToo() throws {
        let (rig, root, reply, _) = try newThread("Neuer Faden")
        var app = rig.launch(extra: ["IPHONEBLOG_EXPOSE_BADGES": "1"])
        rig.showRooms(app)
        XCTAssertTrue(waitUntil(timeout: 60) { self.catchUp(app).contains("1 Raum, 1 Thread") }, "to start with: \(catchUp(app))")
        XCTAssertTrue(waitUntil(timeout: 20) { self.badges(app) == [1, 1] }, "the message mentions the member: \(badges(app))")
        XCTAssertGreaterThan(try rig.secondDevice(self).notificationCount(in: rig.room), 0, "nothing counts to start with: this proves nothing")

        openFromThreads(rig, app)
        try assertBothRead(rig, app, root: root, reply: reply)
        XCTAssertTrue(waitUntil(timeout: 20) { self.badges(app) == [0, 0] }, "tab and icon still count the message: \(badges(app))")
        app = rig.launch()
        XCTAssertTrue(waitUntil(timeout: 60) { self.catchUp(app).contains("Nichts Neues") }, "after a restart: \(catchUp(app))")
        XCTAssertTrue(RedDotsRig.isClear(rig.roomEntry(app)), "the room's mark is back after a restart: \(rig.roomEntry(app).label)")
    }

    /// An older message nobody looked at stands in the room: the thread's first post stays new with it,
    /// for a receipt on it would read both (C13).
    func testC13AnOlderNewMessageStaysNewWhenAThreadIsReadFromThreads() throws {
        let (rig, root, reply, before) = try newThread("Aelteres", older: true)
        let older = try XCTUnwrap(before)
        let app = rig.launch(extra: ["IPHONEBLOG_EXPOSE_BADGES": "1"])
        rig.showRooms(app)
        XCTAssertTrue(waitUntil(timeout: 60) { self.catchUp(app).contains("1 Raum, 1 Thread") }, "to start with: \(catchUp(app))")
        XCTAssertTrue(waitUntil(timeout: 20) { self.badges(app) == [2, 2] }, "both messages mention the member: \(badges(app))")

        openFromThreads(rig, app)
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen("Fadenstart \(rig.stamp)", app) }, "the first post is not on screen: this proves nothing")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the reply was on screen and is not read")
        assertStays(for: 8, "the room was read up to a message nobody saw") { rig.isNew(older) && rig.isNew(root) }
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { self.catchUp(app).contains("1 Raum") && !self.catchUp(app).contains("Thread") }, "\(catchUp(app))")
        XCTAssertTrue(RedDotsRig.isMarked(rig.roomEntry(app)), "the room lost its mark")
        XCTAssertEqual(badges(app), [2, 2], "tab and icon")
        XCTAssertTrue(rig.isNew(older) && rig.isNew(root))
        let device = try rig.secondDevice(self)
        XCTAssertFalse(try device.receiptsCover(older, in: rig.room, thread: nil), "read on a second device")
    }

    /// A message without replies is on screen before the server has said what is new.
    func testC14AFirstPostSeenBeforeTheMarksAreThereIsRead() throws {
        let rig = try RedDotsRig(self, room: "Zu frueh")
        let post = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.refuse("\"conn_id\":\"news\"")
        let app = rig.launch(through: proxy, extra: ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(post)"])
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen("Fadenstart \(rig.stamp)", app) }, "the message is not on screen")
        XCTAssertTrue(waitUntil(timeout: 30) { proxy.refusals(of: "\"conn_id\":\"news\"") > 0 }, "the marks were not asked for: this proves nothing")
        assertStays(for: 5, "read though nobody knows what stands before it") { rig.isNew(post) }
        proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 90) { rig.isRead(post) }, "the marks are there, and what was seen is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isClear(rig.roomEntry(app)) }, "the room keeps its mark: \(rig.roomEntry(app).label)")
    }

    /// The same new thread, opened by a tap on the reply's notification (C27).
    func testC27ANewThreadOpenedFromItsNotificationReadsItsFirstPostToo() throws {
        let (rig, root, reply, _) = try newThread("Mitteilung")
        let app = rig.launch(extra: ["IPHONEBLOG_OPEN_PUSH": "\(rig.room)|\(reply)|\(root)"])
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 120), "the notification did not open the thread")
        try assertBothRead(rig, app, root: root, reply: reply)
    }

    /// A message by anna that mentions the member, with a reply; `older`: another one before it.
    private func newThread(_ title: String, older: Bool = false) throws -> (rig: RedDotsRig, root: String, reply: String, older: String?) {
        let rig = try RedDotsRig(self, room: title)
        let before = older ? try rig.anna.send("Davor \(rig.stamp)", in: rig.room, mention: rig.member.userID) : nil
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        return try (rig, root, rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root), before)
    }

    private func openFromThreads(_ rig: RedDotsRig, _ app: XCUIApplication) {
        rig.threadsEntry(app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        row.tap()
    }

    /// In the open thread; ends where the rooms are listed.
    private func assertBothRead(_ rig: RedDotsRig, _ app: XCUIApplication, root: String, reply: String) throws {
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen("Fadenstart \(rig.stamp)", app) }, "the first post is not on screen: this proves nothing")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the reply was on screen and is not read")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(root) }, "the first post was on screen and is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(rig.roomEntry(app)) }, "the room keeps its mark: \(rig.roomEntry(app).label)")
        XCTAssertTrue(waitUntil(timeout: 20) { self.catchUp(app).contains("Nichts Neues") }, "\(catchUp(app))")
        let device = try rig.secondDevice(self)
        XCTAssertTrue(try device.receiptsCover(root, in: rig.room, thread: "main"), "a second device shows the message as new")
        XCTAssertEqual(try device.notificationCount(in: rig.room), 0, "the server still counts it for a second device")
    }

    /// What "Aufholen" says.
    private func catchUp(_ app: XCUIApplication) -> String {
        let entry = app.descendants(matching: .any).matching(identifier: RedDotsRig.isPad ? "foyer.catchup" : "one.catchup").firstMatch
        return entry.exists ? entry.label : "not listed"
    }

    /// The tab's number and the icon's (MainView's debug.badges).
    private func badges(_ app: XCUIApplication) -> [Int] {
        let numbers = app.descendants(matching: .any)["debug.badges"]
        return numbers.exists ? numbers.label.split(separator: " ").compactMap { $0.split(separator: "=").last.flatMap { Int($0) } } : []
    }

    /// The lists read nothing: neither the rooms nor "Threads" with its previews.
    func testC33LookingAtTheListsReadsNothing() throws {
        let rig = try RedDotsRig(self, room: "Liste")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the room shows no news")
        rig.threadsEntry(app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        assertStays(for: 5, "the list read the thread") { rig.isNew(reply, root: root) && rig.isNew(root) }
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 10) { RedDotsRig.isMarked(room) }, "looking at the lists took the mark away")
    }

    /// A room read to its end: the reply nobody saw stays new, the room keeps its mark, and the
    /// button at the end leads to the thread.
    func testC12ARoomReadToItsEndLeadsToItsThreadWithNews() throws {
        let rig = try RedDotsRig(self, room: "Ende")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let last = try rig.anna.send("Letzte \(rig.stamp)", in: rig.room)

        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(last) }, "the room's end is not read")
        assertStays(for: 5, "reading the room read a reply nobody saw") { rig.isNew(reply, root: root) }
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 Thread mit Neuem'")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no way from the room's end to the thread with news")
        attach(app, "dots-room-end")
        button.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the button opened no thread")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the thread's reply is not read")
        XCTAssertTrue(waitUntil(timeout: 10) { !button.exists }, "the button stays after the thread is read")
    }

    // MARK: Opening

    /// The last read post on top, the first new one below it.
    func testC19TheLastReadPostStandsAboveTheFirstNew() throws {
        let rig = try RedDotsRig(self, room: "Anfang")
        var ids: [String] = []
        // More on the iPad: 20 new posts fit on its screen, and the room rightly stands at its end.
        for n in 1...(RedDotsRig.isPad ? 60 : 40) { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[19], in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(21, rig), app) }, "the first new post is not on screen")
        attach(app, "dots-open-first-new")
        // Where both posts stand at each look: red once in CI, a second after the room opened. A
        // room that opens elsewhere and corrects itself late is a fault, not a slow test.
        let opened = Date()
        var looks: [(at: TimeInterval, read: CGFloat?, new: CGFloat?)] = []
        while Date().timeIntervalSince(opened) < 6 {
            let at = Date().timeIntervalSince(opened)
            looks.append((at, RedDotsRig.frame(text(20, rig), app)?.minY, RedDotsRig.frame(text(21, rig), app)?.minY))
        }
        let log = looks.map { "\(String(format: "%.1f", $0.at)) s: 20 at \($0.read.map { "\(Int($0))" } ?? "-"), 21 at \($0.new.map { "\(Int($0))" } ?? "-")" }
        print("places: \(log)")
        let last = try XCTUnwrap(looks.last)
        let settled = looks.last { $0.read != last.read || $0.new != last.new }?.at ?? 0
        XCTAssertLessThan(settled, 3, "the room settles late: \(log)")
        let read = try XCTUnwrap(RedDotsRig.frame(text(20, rig), app), "the last read post is not on screen: \(log)")
        let new = try XCTUnwrap(RedDotsRig.frame(text(21, rig), app))
        XCTAssertLessThan(read.minY, new.minY)
        // Below the bar, not under it: the row alone is about 40 points high, the bar ends at 116.
        XCTAssertGreaterThan(read.minY, RedDotsRig.isPad ? 60 : 100, "the last read post hides under the bar")
        XCTAssertFalse(RedDotsRig.isOnScreen(text(18, rig), app), "more than the last read post stands above the news")
    }

    /// Each new post lights up once, when it comes into view: not one that was read before, not one
    /// nobody has reached yet, and none again when the reader scrolls back to it.
    func testC21EachNewPostLightsUpOnceOnScreen() throws {
        let rig = try RedDotsRig(self, room: "Licht")
        var ids: [String] = []
        for n in 1...40 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_EXPOSE_LIGHTS": "1", "IPHONEBLOG_READ_START_WAIT": "40"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { self.lights(app)[ids[5]] == 1 }, "the first new post did not light up: \(lights(app))")
        XCTAssertNil(lights(app)[ids[39]], "a post below the screen lit up")

        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { self.lights(app)[ids[39]] != nil }, "the newest post did not light up")
        for _ in 0..<12 where !RedDotsRig.isOnScreen(text(5, rig), app) { app.swipeDown() }
        XCTAssertTrue(RedDotsRig.isOnScreen(text(5, rig), app), "the way back to the first new post")
        sleep(3) // the list rests and is looked at again
        let lit = lights(app)
        XCTAssertEqual(lit[ids[5]], 1, "seen again, and lit up again")
        XCTAssertTrue(lit.values.allSatisfy { $0 == 1 }, "a post lit up more than once: \(lit)")
        XCTAssertTrue(ids[...4].allSatisfy { lit[$0] == nil }, "a post read before lit up: \(lit)")
    }

    /// The light comes and goes under a finger that rests on the post: its menu opens all the same.
    func testC21ALongPressDuringTheLightOpensTheMenu() throws {
        let rig = try RedDotsRig(self, room: "Druck")
        var last = ""
        for n in 1...5 { last = try rig.anna.send(text(n, rig), in: rig.room) }
        try rig.member.readReceipt(last, in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_EXPOSE_LIGHTS": "1"])
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "the room did not open")
        sleep(3)
        // The newest message sits just above the composer.
        let place = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48))
        // The light lasts two seconds; the press takes 1.2: at its start, in its middle, over its end.
        for (n, wait) in [(6, 0.0), (7, 0.5), (8, 1.0)] {
            let id = try rig.anna.send(text(n, rig), in: rig.room)
            XCTAssertTrue(waitUntil(timeout: 30) { self.lights(app)[id] == 1 }, "post \(n) did not light up: \(lights(app))")
            Thread.sleep(forTimeInterval: wait)
            place.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["Mit Zitat antworten"].waitForExistence(timeout: 10), "no menu for post \(n), pressed \(wait) s into its light")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["Mit Zitat antworten"].exists }, "the menu stays")
            XCTAssertEqual(lights(app)[id], 1, "the press lit post \(n) up again")
        }
    }

    /// More news than the first pages hold: it still opens at the first, and reads none of the rest.
    func testC22FarBackNewsOpensAtTheFirstAndReadsNothingElse() throws {
        let rig = try RedDotsRig(self, room: "Weit")
        var ids: [String] = []
        for n in 1...160 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_READ_START_WAIT": "40"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "it does not open at the first new post")
        attach(app, "dots-far-back")
        // Loaded with the first pages, a screen or two below what shows.
        XCTAssertFalse(RedDotsRig.isOnScreen(text(36, rig), app))
        assertStays(for: 5, "posts nobody saw are read") { rig.isNew(ids[35]) }
        // An open room asks for all of its new posts: the button to the end counts them.
        let button = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(waitUntil(timeout: 30) { Int((button.value as? String ?? "").prefix { $0.isNumber }) ?? 0 > 100 },
                      "the button does not count all that is new: \(button.value ?? "")")
    }

    /// A thread loads backwards from its end, so its newest replies are on screen while the first
    /// new one, several pages back, is still on its way. That reads none of them.
    func testC22AThreadsFarBackNewsIsReachedWithoutReadingItsEnd() throws {
        let rig = try RedDotsRig(self, room: "Tief")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        var ids: [String] = []
        for n in 1...160 { ids.append(try rig.anna.send(text(n, rig), in: rig.room, thread: root)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: root)

        let app = rig.launch(extra: ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"])
        if RedDotsRig.isPad {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card of the thread in the room")
            card.tap()
        }
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 120), "the thread did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "it does not reach the first new reply")
        attach(app, "dots-far-back-thread")
        assertStays(for: 5, "replies nobody saw are read") { rig.isNew(ids[159], root: root) && rig.isNew(ids[35], root: root) }
    }

    /// The read position cannot be asked for: the room opens at its end, reads nothing by itself,
    /// and offers the way to the first new post.
    func testC23WithoutTheReadPositionTheEndReadsNothing() throws {
        let rig = try RedDotsRig(self, room: "Suche")
        var ids: [String] = []
        for n in 1...40 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.refuse("/context/")

        let app = rig.launch(inRoom: true, through: proxy)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(40, rig), app) }, "it does not open at the end")
        assertStays(for: 6, "opening at the end for want of a place read what came before") { rig.isNew(ids[5]) }
        let button = app.buttons["Zum ersten Neuen"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no way to the first new post")
        attach(app, "dots-no-position")
        proxy.restore()
        button.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "the button does not lead to the first new post")
    }

    /// All that is new fits on the screen: it is read without a touch.
    func testC31WhatFitsOnTheScreenIsReadAtOnce() throws {
        let rig = try RedDotsRig(self, room: "Passt")
        var ids: [String] = []
        for n in 1...20 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[16], in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "it does not show the newest")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[19]) }, "all that is new is on screen and stays new")
        XCTAssertFalse(app.buttons["Zum ersten Neuen"].exists, "a way to news that is in sight")
        XCTAssertTrue(app.descendants(matching: .any)["timeline.readMarker"].waitForExistence(timeout: 10), "no \"Neu\" line")
    }

    /// From a link (a search hit opens the same way): the post in the middle, and nothing read,
    /// since a receipt on it would read everything before it. The end reads all.
    func testC26ALinkToAPostReadsNothingUntilTheEnd() throws {
        let rig = try RedDotsRig(self, room: "Link")
        var ids: [String] = []
        for n in 1...40 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch(extra: ["IPHONEBLOG_OPEN_URL": link(to: ids[19], rig)])
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "the link does not show its post")
        sleep(2) // the jump comes to rest
        let post = try XCTUnwrap(RedDotsRig.frame(text(20, rig), app)), window = app.windows.firstMatch.frame
        XCTAssertEqual(post.midY, window.midY, accuracy: window.height / 5, "the post is not in the middle")
        attach(app, "dots-link")
        assertStays(for: 6, "a jump to one post read the posts before it") { rig.isNew(ids[5]) }
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[39]) }, "the end does not read everything")
    }

    /// Read on by hand from a link to the end: that reads everything, and the room goes on live, with
    /// no "Zum Ende springen" (ios#569).
    func testC26ReadOnFromALinkTheRoomGoesOnLive() throws {
        let rig = try RedDotsRig(self, room: "Weiter")
        var ids: [String] = []
        for n in 1...80 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")
        let app = rig.launch(extra: ["IPHONEBLOG_OPEN_URL": link(to: ids[19], rig)])
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "the link does not show its post")
        sleep(3) // the jump comes to rest
        let place = try XCTUnwrap(RedDotsRig.frame(text(20, rig), app))
        // The end may be loaded already: who has not read on that far stays where they are.
        sleep(5)
        XCTAssertEqual(try XCTUnwrap(RedDotsRig.frame(text(20, rig), app)).minY, place.minY, accuracy: 2, "the list left its place")
        XCTAssertTrue(rig.isNew(ids[5]), "a jump to one post read the posts before it")
        try readsToTheEndAndGoesOnLive(rig, app, ids)
    }

    /// The same from the first new post, with more after it than the room loads around it.
    func testC22ReadOnFromTheFirstNewPostTheRoomGoesOnLive() throws {
        let rig = try RedDotsRig(self, room: "Ganz")
        var ids: [String] = []
        for n in 1...160 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")
        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_READ_START_WAIT": "40"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "it does not open at the first new post")
        try readsToTheEndAndGoesOnLive(rig, app, ids)
    }

    /// Scrolls to the last post; from then on nobody touches the list.
    private func readsToTheEndAndGoesOnLive(_ rig: RedDotsRig, _ app: XCUIApplication, _ ids: [String]) throws {
        let last = text(ids.count, rig)
        for _ in 0..<60 where !RedDotsRig.isOnScreen(last, app) { app.swipeUp() }
        let end = try XCTUnwrap(RedDotsRig.frame(last, app), "the end of the room does not come")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[ids.count - 1]) }, "the end is on screen and stays new")
        XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["room.jumpToEnd"].isHittable }, "at the end, and a button leads there")
        // Within the last step to the end (80 points).
        XCTAssertEqual(try XCTUnwrap(RedDotsRig.frame(last, app)).minY, end.minY, accuracy: 80, "the list jumped")
        attach(app, "dots-went-live")

        let arrived = try rig.anna.send(text(ids.count + 1, rig), in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isOnScreen(self.text(ids.count + 1, rig), app) }, "a new post does not show")
        XCTAssertTrue(RedDotsRig.isOnScreen(last, app), "the list jumped past the post before it")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(arrived) }, "seen as it arrived, and not read")
    }

    private func link(to event: String, _ rig: RedDotsRig) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~$")
        return Brand.homeserverURL.trimmingCharacters(in: ["/"]) + "/#/"
            + [rig.room, event].map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
    }

    /// From Für dich: the post it lists in the middle, read up to there; what comes after stays new.
    func testC27FuerDichOpensItsPostAndReadsUpToIt() throws {
        let rig = try RedDotsRig(self, room: "Fuer dich")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        var ids: [String] = []
        for n in 1...40 {
            ids.append(try rig.anna.send(text(n, rig), in: rig.room, mention: n == 20 ? rig.member.userID : nil, thread: root))
        }
        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "foryou"])
        let entry = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", String(rig.stamp))).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 120), "the mention is not in Für dich")
        entry.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "the thread does not open at the post Für dich lists")
        attach(app, "dots-fuer-dich")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[19], root: root) }, "not read up to the post")
        assertStays(for: 5, "the replies after it are read") { rig.isNew(ids[39], root: root) }
    }

    // MARK: Reading

    /// Left half way: what was below the screen stays new, and the next visit goes on from there.
    func testC29LeftHalfWayTheRestStaysNew() throws {
        let rig = try RedDotsRig(self, room: "Halb")
        var ids: [String] = []
        for n in 1...60 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 120), "the room is not listed")
        room.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "it does not open at the first new post")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[5]) }, "what was on screen is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(rig.isNew(ids[59]), "the posts below the screen are read")
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isMarked(room) }, "the room lost its mark with news left: \(room.label)")

        room.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { app.buttons["room.jumpToEnd"].exists }, "the second visit opens at the end")
        XCTAssertFalse(RedDotsRig.isOnScreen(text(60, rig), app), "the second visit opens at the end")
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[59]) }, "C30: the end does not read everything")
    }

    // MARK: Something arrives while I am there

    func testC34AtTheEndANewPostIsReadAtOnce() throws {
        let rig = try RedDotsRig(self, room: "Dabei")
        try rig.anna.send(text(1, rig), in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(1, rig), app) }, "the first post does not show")
        let arrived = try rig.anna.send(text(2, rig), in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isOnScreen(self.text(2, rig), app) }, "the new post does not show")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(arrived) }, "seen as it arrived, and not read")
    }

    /// The reader has a finger on the list at its end while more comes than fits. It stays where it is, and
    /// nothing of that is read; the button leads to the first of it (ios#583, A5).
    func testAFingerOnTheListWhileMoreComesThanFitsReadsNothing() throws {
        let rig = try RedDotsRig(self, room: "Finger")
        var last = ""
        for n in 1...30 { last = try rig.anna.send(text(n, rig), in: rig.room) }
        try rig.member.readReceipt(last, in: rig.room, thread: "main")
        let trace = RowTrace()
        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_ROW_TRACE": trace.path])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(30, rig), app) }, "it does not open at the end")
        sleep(5) // it stands at its end, and the end is read

        // Written by another thread: this one holds the finger. It starts once the list moves under it.
        let texts = (31...70).map { text($0, rig) }, still = trace.size, written = expectation(description: "written")
        nonisolated(unsafe) var ids: [String] = [], isWritten = Date.distantFuture, sawFinger = false
        DispatchQueue.global().async {
            for _ in 0..<300 where !sawFinger {
                usleep(50_000)
                sawFinger = trace.size > still
            }
            if sawFinger { ids = texts.compactMap { try? rig.anna.send($0, in: rig.room) } }
            isWritten = .now
            written.fulfill()
        }
        let place = app.coordinate(withNormalizedOffset: CGVector(dx: RedDotsRig.isPad ? 0.7 : 0.5, dy: 0.6))
        // On a busy Mac the 40 posts took 25 s. Against the end: the list gives way a little and stands at its end again when the finger leaves.
        place.press(forDuration: 0.05, thenDragTo: place.withOffset(CGVector(dx: 0, dy: -40)), withVelocity: .slow, thenHoldForDuration: 40)
        let released = Date()
        wait(for: [written], timeout: 60)
        XCTAssertTrue(sawFinger, "the finger did not move the list")
        XCTAssertEqual(ids.count, texts.count, "not all were written")
        XCTAssertLessThan(isWritten, released.addingTimeInterval(-5), "the finger was gone before all had come")

        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isOnScreen(self.text(70, rig), app) }, "the list did not stay at its end")
        attach(app, "dots-finger-on-the-list")
        sleep(3)
        let read = ids.filter { rig.isRead($0) }.count
        XCTContext.runActivity(named: "hub203: finger on the list: \(read) of \(ids.count) count as read") { _ in }
        assertStays(for: 6, "posts nobody saw are read") { rig.isNew(ids[0]) }
        XCTAssertTrue(RedDotsRig.isOnScreen(text(70, rig), app), "the list moved")
        let button = app.buttons["Zum ersten Neuen"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no way to the first new post")
        button.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(31, rig), app) }, "the button does not lead to the first new post")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[0]) }, "the first new post is on screen and stays new")
        XCTAssertTrue(rig.isNew(ids[39]), "posts below the screen are read")
    }

    /// Someone writes at the end of the room, the connection drops, and with it back more comes than fits:
    /// the list does not go away under the text, nothing of that is read, and the button leads to the first
    /// of it (ios#611).
    func testAReaderWhoWritesKeepsTheirPlaceWhenMoreComesThanFits() throws {
        let rig = try RedDotsRig(self, room: "Schreibt"), proxy = try CuttableProxy(to: rig.member.base)
        defer { proxy.stop() }
        var last = ""
        for n in 1...30 { last = try rig.anna.send(text(n, rig), in: rig.room) }
        try rig.member.readReceipt(last, in: rig.room, thread: "main")
        let app = rig.launch(inRoom: true, through: proxy)
        let field = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(30, rig), app) }, "it does not open at the end")
        field.tap()
        field.typeText("Noch nicht fertig")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "no keyboard")
        sleep(5) // it stands at its end, and the end is read

        proxy.cut()
        var ids: [String] = []
        for n in 31...60 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        proxy.restore()
        // Either end of what came: which one is what this measures.
        XCTAssertTrue(waitUntil(timeout: 90) { RedDotsRig.isOnScreen(self.text(60, rig), app) || RedDotsRig.isOnScreen(self.text(31, rig), app) },
                      "nothing came after the drop")
        sleep(6)
        attach(app, "dots-writing-after-a-drop")
        XCTAssertTrue(RedDotsRig.isOnScreen(text(60, rig), app), "the list went away while someone writes")
        XCTAssertEqual(field.value as? String, "Noch nicht fertig")
        assertStays(for: 6, "posts nobody saw are read") { rig.isNew(ids[0]) }
        let button = app.buttons["Zum ersten Neuen"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no way to the first new post")
        button.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(31, rig), app) }, "the button does not lead to the first new post")
        XCTAssertEqual(field.value as? String, "Noch nicht fertig")
        XCTAssertTrue(rig.isNew(ids[29]), "posts below the screen are read")
    }

    /// Scrolled up: nothing moves, and the button to the end says how many are new.
    func testC35ScrolledUpTheButtonCountsTheNews() throws {
        let rig = try RedDotsRig(self, room: "Oben")
        var last = ""
        for n in 1...40 { last = try rig.anna.send(text(n, rig), in: rig.room) }
        try rig.member.readReceipt(last, in: rig.room, thread: "main")
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(40, rig), app) }, "it does not open at the end")
        let button = app.buttons["room.jumpToEnd"]
        for _ in 0..<4 where !button.exists { app.swipeDown() }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "scrolled up, no button to the end")
        sleep(2) // the scroll comes to rest
        let shown = try XCTUnwrap((1...39).first { RedDotsRig.isOnScreen(text($0, rig), app) }, "no post on screen")
        let before = try XCTUnwrap(RedDotsRig.frame(text(shown, rig), app))

        try rig.anna.send(text(41, rig), in: rig.room)
        let newest = try rig.anna.send(text(42, rig), in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 20) { "\(button.label) \(button.value as? String ?? "")".contains("2 neue") },
                      "the button does not say how many are new: \(button.label)")
        attach(app, "dots-button-count")
        let after = try XCTUnwrap(RedDotsRig.frame(text(shown, rig), app), "the list moved away")
        XCTAssertEqual(after.minY, before.minY, accuracy: 2, "the list moved")
        XCTAssertTrue(rig.isNew(newest), "posts below the screen are read")
    }

    /// Written while the app is in the background: it stays new until the app is in front again.
    func testC36InTheBackgroundNothingIsRead() throws {
        let rig = try RedDotsRig(self, room: "Weg")
        try rig.anna.send(text(1, rig), in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(1, rig), app) }, "the room does not show its post")
        XCUIDevice.shared.press(.home)
        // At once, while iOS still lets the app run: a suspended app reads nothing anyway.
        let away = try rig.anna.send(text(2, rig), in: rig.room)
        assertStays(for: 10, "read in the background") { rig.isNew(away) }
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(away) }, "back in front, on screen, and not read")
    }

    /// The room stood at its end, and more came meanwhile than fits: back in front it goes to the
    /// first new post, and what nobody saw stays new.
    func testC36MoreThanFitsWhileAwayIsNotReadAtOnce() throws {
        let rig = try RedDotsRig(self, room: "Stapel")
        try rig.anna.send(text(1, rig), in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(1, rig), app) }, "the room does not show its post")
        sleep(3) // it stands at its end, read
        XCUIDevice.shared.press(.home)
        var ids: [String] = []
        for n in 2...41 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isOnScreen(self.text(2, rig), app) }, "it does not go to the first new post")
        XCTAssertTrue(app.descendants(matching: .any)["timeline.readMarker"].exists, "no \"Neu\" line above it")
        assertStays(for: 5, "posts nobody saw are read") { rig.isNew(ids[39]) }
        // The posts come in parts, so the first new one also shows before the last of them is here.
        attach(app, "dots-back-to-many")
        XCTAssertTrue(RedDotsRig.isOnScreen(text(2, rig), app), "it does not stay at the first new post")
        XCTAssertTrue(rig.isNew(ids[30]), "posts nobody saw are read")
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[39]) }, "at the end, and not read")
    }

    /// A longer break with the rooms on screen, and a new post without a reply meanwhile: back in front the
    /// room and "Aufholen" show it, until it was on screen (C1).
    func testC01AfterABreakANewPostShowsUntilItWasSeen() throws {
        let rig = try RedDotsRig(self, room: "Pause")
        try rig.member.readReceipt(rig.anna.send(text(1, rig), in: rig.room), in: rig.room, thread: "main")
        let app = rig.launch()
        rig.showRooms(app)
        XCTAssertTrue(waitUntil(timeout: 60) { self.catchUp(app).contains("Nichts Neues") }, "to start with: \(catchUp(app))")
        XCUIDevice.shared.press(.home)
        sleep(45)
        let post = try rig.anna.send(text(2, rig), in: rig.room)
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(rig.roomEntry(app)) && self.catchUp(app).contains("1 Raum") },
                      "the new post does not show: \(rig.roomEntry(app).label), \(catchUp(app))")
        assertStays(for: 15, "the mark goes though nobody saw the post") {
            RedDotsRig.isMarked(rig.roomEntry(app)) && self.catchUp(app).contains("1 Raum") && rig.isNew(post)
        }
        attach(app, "dots-after-a-break")
        rig.roomEntry(app).tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(2, rig), app) }, "the post does not show")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(post) }, "on screen, and not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isClear(rig.roomEntry(app)) && self.catchUp(app).contains("Nichts Neues") },
                      "seen, and it still shows: \(catchUp(app))")
    }

    /// After such a break the server does not say what is new, and more came than fits. The room opens at
    /// its end, and the reader pulls at it a little. "Nothing new" is from before the break: nothing is read
    /// that was not on screen, and the room and "Aufholen" show it (ios#630).
    func testAfterABreakWithoutAnAnswerNothingUnseenIsRead() throws {
        let rig = try RedDotsRig(self, room: "Ohne Antwort"), proxy = try CuttableProxy(to: rig.member.base)
        defer { proxy.stop() }
        try rig.member.readReceipt(rig.anna.send(text(1, rig), in: rig.room), in: rig.room, thread: "main")
        let app = rig.launch(through: proxy)
        rig.showRooms(app)
        XCTAssertTrue(waitUntil(timeout: 60) { self.catchUp(app).contains("Nichts Neues") }, "to start with: \(catchUp(app))")
        XCUIDevice.shared.press(.home)
        sleep(45)
        var ids: [String] = []
        for n in 2...41 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        let marks = "\"conn_id\":\"news\""
        proxy.refuse(marks, "/context/")
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 30) { proxy.refusals(of: marks) > 0 }, "the marks were not asked for: this proves nothing")
        rig.roomEntry(app).tap()
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isOnScreen(self.text(41, rig), app) }, "the room does not open at its end")
        XCTAssertFalse(RedDotsRig.isOnScreen(text(2, rig), app), "all of it fits: this proves nothing")
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: RedDotsRig.isPad ? 0.75 : 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 40)))
        attach(app, "dots-after-a-break-no-answer")
        assertStays(for: 12, "posts nobody saw are read") { rig.isNew(ids[0]) }
        leaveToRooms(rig, app)
        proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 90) { RedDotsRig.isMarked(rig.roomEntry(app)) && self.catchUp(app).contains("1 Raum") },
                      "posts nobody saw do not show: \(catchUp(app))")
        XCTAssertTrue(rig.isNew(ids[0]), "posts nobody saw are read")
    }

    /// Read without a network: gone here at once, and on the server once the network is back,
    /// after a restart too.
    func testC45ReadOfflineArrivesAfterARestart() throws {
        let rig = try RedDotsRig(self, room: "Funkloch")
        let (app, proxy, last) = try readOffline(rig)
        app.terminate()
        proxy.restore()
        _ = rig.launch(through: proxy)
        XCTAssertTrue(waitUntil(timeout: 60) { rig.isRead(last) }, "the receipt is lost with the restart")
    }

    /// The server alone was away, iOS had its network all the time (ios#563): the app is open and
    /// nobody touches it, the chat is quiet, and the reading goes out once the server answers.
    func testC45ReadWhileTheServerIsAwayArrivesByItself() throws {
        let rig = try RedDotsRig(self, room: "Serverpause")
        let (app, proxy, last) = try readOffline(rig)
        assertStays(for: 10, "the network was not cut") { rig.isNew(last) }
        proxy.restore()
        let back = Date()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(last) }, "read here, and the server does not know 30 s after it is back")
        print("reading: on the server \(Date().timeIntervalSince(back)) s after it was back")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// A room's news read to the end with the server cut off, and back where the rooms are listed.
    /// `last`: the newest post read.
    private func readOffline(_ rig: RedDotsRig) throws -> (app: XCUIApplication, proxy: CuttableProxy, last: String) {
        var ids: [String] = []
        for n in 1...30 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[2], in: rig.room, thread: "main")
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }

        let app = rig.launch(through: proxy)
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 60), "the room is not listed")
        room.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(4, rig), app) }, "it does not open at the first new post")
        // The page after it loads; opening the room must not read it.
        assertStays(for: 3, "opening the room read its newest post") { rig.isNew(ids[29]) }
        proxy.cut()
        for _ in 0..<10 where !RedDotsRig.isOnScreen(text(30, rig), app) { app.swipeUp() }
        XCTAssertTrue(RedDotsRig.isOnScreen(text(30, rig), app), "the last post does not show")
        sleep(3)
        XCTAssertTrue(rig.isNew(ids[29]), "the network was not cut")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "read without a network, still marked here: \(room.label)")
        return (app, proxy, ids[29])
    }

    // MARK: Marking

    /// A thread's own menu in "Threads", for a thread the member never wrote in.
    func testC37AThreadIsMarkedReadFromItsMenu() throws {
        let rig = try RedDotsRig(self, room: "Menue")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the room shows no news")
        rig.threadsEntry(app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        row.press(forDuration: 1.2)
        let action = app.buttons["Als gelesen markieren"]
        XCTAssertTrue(action.waitForExistence(timeout: 10), "a thread with news cannot be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(reply, root: root) }, "the thread is not read on the server")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "the room keeps its mark: \(room.label)")
    }

    /// Taking a thread's mark away fails: the mark is there again, here as on the server, and the
    /// next try works.
    func testC41AMarkThatCannotBeClearedComesBack() throws {
        let rig = try RedDotsRig(self, room: "Geht nicht")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        try rig.member.readReceipt(reply, in: rig.room, thread: root)
        let flags = "de.iphoneblog.marked_unread_threads"
        try rig.member.setRoomAccountData(flags, in: rig.room, ["roots": [root]])
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }

        let app = rig.launch(through: proxy)
        let room = rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(room) }, "the thread's mark does not show on its room")
        rig.threadsEntry(app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        let action = app.buttons["Als gelesen markieren"]
        proxy.refuse("account_data/" + flags)
        row.press(forDuration: 1.2)
        XCTAssertTrue(action.waitForExistence(timeout: 10), "a marked thread cannot be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { proxy.refusals > 0 }, "the app did not ask to take the mark away")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isMarked(room) }, "it failed, and the mark is gone here: \(room.label)")
        assertStays(for: 4, "the mark went after all") { RedDotsRig.isMarked(room) }
        attach(app, "dots-mark-came-back")

        proxy.restore()
        rig.threadsEntry(app).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread left \"Threads\"")
        row.press(forDuration: 1.2)
        XCTAssertTrue(action.waitForExistence(timeout: 10), "the thread no longer offers to be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { (try? rig.member.roomAccountData(flags, in: rig.room))?["roots"] as? [String] == [] },
                      "the second try did not reach the server")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "marked read, and the mark stays: \(room.label)")
    }

    /// "Alles gelesen" for the rooms, from a room's menu: every room and every thread in them.
    func testC39AllesGelesenReadsEveryRoom() throws {
        let rig = try RedDotsRig(self, room: "Raum eins")
        let two = try rig.anotherRoom(self, "Raum zwei")
        let first = try rig.anna.send("Erste \(rig.stamp)", in: rig.room)
        let second = try rig.anna.send("Zweite \(rig.stamp)", in: two.id)
        let reply = try rig.anna.send("Antwort \(rig.stamp)", in: two.id, thread: second)
        let app = rig.launch()
        let one = rig.roomEntry(app), other = rig.roomEntry(app, two.name)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(one) && RedDotsRig.isMarked(other) }, "the rooms show no news")
        one.press(forDuration: 1.2)
        let all = app.buttons["Alles gelesen"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10), "no \"Alles gelesen\" for the rooms")
        all.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isClear(one) && RedDotsRig.isClear(other) }, "a room keeps its mark")
        XCTAssertTrue(waitUntil(timeout: 30) {
            rig.isRead(first) && [second, reply].allSatisfy { (try? rig.member.receiptsCover($0, in: two.id, thread: $0 == reply ? second : nil)) == true }
        }, "a room or its thread is not read on the server")
    }

    /// A room with real news, its thread's included, is read from its tile without opening it.
    func testC38ARoomWithNewsIsMarkedReadFromTheList() throws {
        let rig = try RedDotsRig(self, room: "Lesen")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let last = try rig.anna.send("Letzte \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 120), "the room is not listed")
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the room shows no news")
        room.press(forDuration: 1.2)
        let action = app.buttons["Als gelesen markieren"]
        XCTAssertTrue(action.waitForExistence(timeout: 10), "a room with news cannot be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "marked read, and the mark stays: \(room.label)")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(last) && rig.isRead(reply, root: root) },
                      "the server does not have the room and its thread read")
    }

    /// The room was read to its end, so its own receipt stands where the one for everything goes.
    /// The server hands a client that starts later only one of the two (`isRead` is such a client).
    func testC38AThreadUnderARoomReadToItsEndIsReadForEveryClient() throws {
        let rig = try RedDotsRig(self, room: "Beides")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let last = try rig.anna.send("Letzte \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(last, in: rig.room, thread: "main")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(last) && rig.isNew(reply, root: root) }, "the start is not as meant")
        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 120), "the room is not listed")
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the thread's news does not mark the room")
        room.press(forDuration: 1.2)
        let action = app.buttons["Als gelesen markieren"]
        XCTAssertTrue(action.waitForExistence(timeout: 10), "a room with news cannot be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "marked read, and the mark stays: \(room.label)")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(reply, root: root) }, "a client that starts now has the thread as new")
        XCTAssertTrue(rig.isRead(last), "a client that starts now has the room as new")
    }

    func testC39AllesGelesenReadsEveryThread() throws {
        let rig = try RedDotsRig(self, room: "Alles")
        var replies: [(root: String, reply: String)] = []
        for n in 1...2 {
            let root = try rig.anna.send("Faden \(n) \(rig.stamp)", in: rig.room)
            replies.append((root, try rig.anna.send("Antwort \(n) \(rig.stamp)", in: rig.room, thread: root)))
        }
        let app = rig.launch()
        let threads = rig.threadsEntry(app)
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isMarked(threads) }, "\"Threads\" shows no news")
        threads.tap()
        let all = app.buttons["Alles gelesen"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 20), "\"Threads\" has no \"Alles gelesen\"")
        all.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { replies.allSatisfy { rig.isRead($0.reply, root: $0.root) } }, "a thread is not read on the server")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(threads) }, "\"Threads\" keeps its mark")
    }

    // MARK: Helpers

    /// "Punkt 007 …": three digits, so 2 is not found in 20.
    private func text(_ n: Int, _ rig: RedDotsRig) -> String { String(format: "Punkt %03d %d", n, rig.stamp) }

    /// How often each post has lit up so far, by its ID (IPHONEBLOG_EXPOSE_LIGHTS).
    private func lights(_ app: XCUIApplication) -> [String: Int] {
        let pairs = app.staticTexts["debug.lights"].label.split(separator: " ").dropFirst().compactMap { part -> (String, Int)? in
            let sides = part.split(separator: "=")
            guard sides.count == 2, let count = Int(sides[1]) else { return nil }
            return (String(sides[0]), count)
        }
        return Dictionary(pairs) { $1 }
    }

    /// The room's one thread, by its card.
    private func openThread(_ app: XCUIApplication) throws {
        let card = app.buttons["thread-row"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "no thread card in the room")
        card.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
    }

    /// Back to where the rooms are listed. The iPad shows them beside the room; from Threads, its
    /// Foyer tab.
    private func leaveToRooms(_ rig: RedDotsRig, _ app: XCUIApplication) {
        if RedDotsRig.isPad {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foyer'")).firstMatch.tap()
            return
        }
        for _ in 0..<3 where !app.buttons["one.threads"].exists && !app.descendants(matching: .any)["one.coverflow"].exists {
            app.tabBars.buttons["one"].tap()
            sleep(1)
        }
        rig.showRooms(app)
    }
}
