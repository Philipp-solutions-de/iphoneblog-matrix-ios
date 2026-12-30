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
        XCTAssertFalse(visible(app, "Lesen", 40, stamp, strict: true), "the room opened at the end")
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

    /// A large iPad shows more than the newest 20 messages, which is all the live timeline holds after a start.
    /// It takes over at the end of the timeline the room opened on (ios#569), and no frame lacks a message that
    /// was on screen (ios#612). That it has taken over shows a message that comes in afterwards.
    func testTheLiveTimelineTakesOverWithoutAGap() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "20 short messages fill an iPhone's screen")
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Wechsel \(stamp)", me: me, other: other)
        var ids: [String] = []
        for n in 1...40 { ids.append(try other.send("Lesen \(n) \(stamp)", in: room)) }
        try me.readReceipt(ids[14], in: room, thread: nil)

        let trace = RowTrace()
        addTeardownBlock {
            let rows = XCTAttachment(string: (try? String(contentsOfFile: trace.path, encoding: .utf8)) ?? "no trace")
            (rows.name, rows.lifetime) = ("takeover-rows", .keepAlways)
            self.add(rows)
        }
        let app = launch(room: room, more: ["IPHONEBLOG_ROW_TRACE": trace.path])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitFor(30) { self.visible(app, "Lesen", 16, stamp) && self.visible(app, "Lesen", 40, stamp) },
                      "the first unread message and the newest are not both on screen: \(shown(app, "Lesen", stamp))")
        let first = try XCTUnwrap(topmost(app, "Lesen", stamp, strict: true))
        XCTAssertLessThan(first, 20, "setup: the newest 20 fill this screen")
        attach(app, "takeover-before")
        sleep(12) // the takeover, and the older messages after it
        let end = Int(Date().timeIntervalSince1970 * 1000)
        let new = try other.send("Danach \(stamp)", in: room)
        XCTAssertTrue(waitFor(30) { trace.place(of: new) != nil }, "the live timeline has not taken over: a new message does not come in")
        attach(app, "takeover-after")

        let unrest = try XCTUnwrap(trace.unrest(of: Array(ids[(first - 1)...]), until: end), "the messages never came to rest together: \(trace.lists())")
        XCTAssertEqual(unrest, [], "messages on screen went away or moved")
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
        XCTAssertFalse(visible(app, "Faden", 40, stamp, strict: true), "the thread opened at the end")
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
        let forYou = app.tab("Für dich")
        XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
        forYou.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", start)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "the thread is not in Für dich")
        entry.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        XCTAssertTrue(waitFor(30) { self.topmost(app, "Faden", stamp).map { abs($0 - 11) <= 1 } ?? false },
                      "the thread does not open at the first new reply, \(shown(app, "Faden", stamp))")
        XCTAssertFalse(visible(app, "Faden", 40, stamp, strict: true), "the thread opened at the end")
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
        let tab = app.tab("Für dich")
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

    /// ios#571: a room joined by invitation gets a receipt on the join, one joined without does not.
    /// With the same posts both look and open the same: marks, first new message, "Neu" line, threads.
    func testAReceiptOnTheJoinChangesNothingOnScreen() throws {
        let rig = try RedDotsRig(self, room: "Vergleich")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        let space = try tester.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        func make(_ word: String, invited: Bool) throws -> (id: String, word: String, first: String) {
            let room = try tester.createRoom("\(word) \(rig.stamp)")
            try tester.addChild(room, toSpace: space, order: "c\(rig.stamp)\(word)")
            addTeardownBlock { try? tester.removeChild(room, fromSpace: space) }
            try rig.anna.join(room)
            func post(_ numbers: ClosedRange<Int>) throws -> [String] { try numbers.map { try rig.anna.send("\(word) \($0) \(rig.stamp)", in: room) } }
            // Before the join, with a thread; then after it, with another.
            let old = try post(1...12)
            for n in 1...2 { try rig.anna.send("Alt \(n)", in: room, thread: old[11]) }
            if invited { try tester.invite(rig.member.userID, to: room) }
            try rig.member.join(room)
            let new = try post(13...40)
            for n in 1...3 { try rig.anna.send("Frisch \(n)", in: room, thread: new[1]) }
            return (room, word, new[0])
        }
        let with = try make("Mit", invited: true), without = try make("Ohne", invited: false)
        let join = try rig.member.joinEvent(in: with.id), id = String(join.dropFirst())
        func covers(_ event: String, _ room: String) -> Bool? { try? rig.member.receiptsCover(event, in: room, thread: nil) }

        // The first start: what was before the join, as it is older than the posts loaded first; a
        // receipt for the room, and as it has posts, a second one after the server's next summing.
        // The next start: no more than any room with a receipt costs, whose event's time ReadState
        // asks for when it looks before the marks are here.
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.count(id)
        var app = rig.launch(through: proxy)
        XCTAssertTrue(waitFor(120) { covers(join, with.id) == true }, "no receipt on the join")
        XCTAssertEqual(covers(with.first, with.id), false, "the receipt reads a post")
        XCTAssertEqual(covers(try rig.member.joinEvent(in: without.id), without.id), false, "a receipt without an invitation: nothing to compare")
        func spoken(_ word: String) -> String {
            let entry = rig.roomEntry(app, "\(word) \(rig.stamp)")
            return entry.exists ? (entry.label + "|" + (entry.value as? String ?? "")).replacingOccurrences(of: word, with: "Raum") : "not there"
        }
        func marksAreTheSame(_ start: String) {
            XCTAssertTrue(waitFor(60) { RedDotsRig.isMarked(rig.roomEntry(app, "Mit \(rig.stamp)")) && spoken("Mit") == spoken("Ohne") },
                          "\(start): \(spoken("Mit")) and \(spoken("Ohne"))")
            XCTAssertTrue(waitFor(30) { RedDotsRig.isMarked(rig.threadsEntry(app)) }, "\(start): no mark on Threads")
        }
        marksAreTheSame("first start")
        _ = waitFor(90) { proxy.counts(of: id) >= 3 }
        sleep(10)
        XCTAssertEqual(proxy.counts(of: id), 3, "requests about the join, first start")
        app.terminate()
        proxy.count(id)
        app = rig.launch(through: proxy)
        marksAreTheSame("second start")
        sleep(10)
        XCTAssertLessThanOrEqual(proxy.counts(of: id), 1, "requests about the join, second start")
        app.terminate()

        func opened(_ room: (id: String, word: String, first: String)) -> String {
            app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_START_ROOM": room.id])
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "\(room.word): the room did not open")
            XCTAssertTrue(waitFor(30) { self.opensAt(app, room.word, firstNew: 13, rig.stamp) },
                          "\(room.word): not at the first message after the join (13), \(shown(app, room.word, rig.stamp))")
            // Settled: the thread cards and the line are there, and nothing moves any more.
            let cards = { app.buttons.matching(identifier: "thread-row").allElementsBoundByIndex.map(\.label) }
            _ = waitFor(20) { cards().count == 2 && cards().contains { $0.contains(", neu") } }
            sleep(3)
            attach(app, "join-\(room.word)")
            let rows = onScreen(app, room.word, rig.stamp), marker = app.descendants(matching: .any)["timeline.readMarker"]
            let line = marker.exists ? "above \(rows.first { $0.frame.minY > marker.frame.minY }?.number ?? 0)" : "none"
            let threads = cards().map { "\($0.contains("2 Antworten") ? "old" : $0.contains("3 Antworten") ? "new" : $0): \($0.contains(", neu") ? "neu" : "-")" }
            let result = "messages \(rows.map(\.number)), Neu line \(line), threads \(threads), to the end \(app.buttons["room.jumpToEnd"].exists)"
            print("JOIN-COMPARE \(room.word): \(result)")
            app.terminate()
            return result
        }
        XCTAssertEqual(opened(with), opened(without))
    }

    /// ios#599: a new name writes a member event as the join did. With more posts after it than the app
    /// loads first, the server tells of it that something was before it, not what: it is not the join,
    /// and what came before it stays new.
    func testANewNameReadsNothingFromBefore() throws {
        let rig = try RedDotsRig(self, room: "Umbenannt")
        let word = "Name"
        func post(_ numbers: ClosedRange<Int>) throws -> [String] { try numbers.map { try rig.anna.send("\(word) \($0) \(rig.stamp)", in: rig.room) } }
        let old = try post(1...3)
        try rig.member.readReceipt(old[2], in: rig.room, thread: nil)
        _ = try post(4...12)
        try rig.anna.send("Antwort \(rig.stamp)", in: rig.room, thread: old[1])
        let join = try rig.member.joinEvent(in: rig.room)
        try rig.member.setDisplayName("Punkte Neu")
        // The server writes the new name to the rooms one after the other.
        XCTAssertTrue(waitFor(30) { (try? rig.member.joinEvent(in: rig.room)).map { $0 != join } ?? false }, "no new member event")
        let renamed = String(try rig.member.joinEvent(in: rig.room).dropFirst())
        _ = try post(13...40)

        // The reply before the new name is the only thing new in a thread.
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.count(renamed)
        var app = rig.launch(through: proxy)
        XCTAssertTrue(waitFor(90) { RedDotsRig.isMarked(rig.threadsEntry(app)) }, "the reply from before the new name counts as read")
        XCTAssertTrue(RedDotsRig.isMarked(rig.roomEntry(app)), "no mark on the room")
        XCTAssertEqual(proxy.counts(of: renamed), 1, "requests about the new name, first start")
        app.terminate()
        proxy.count(renamed)
        app = rig.launch(through: proxy)
        XCTAssertTrue(waitFor(90) { RedDotsRig.isMarked(rig.threadsEntry(app)) }, "second start: the reply counts as read")
        sleep(10)
        XCTAssertEqual(proxy.counts(of: renamed), 0, "requests about the new name, second start")
        app.terminate()

        app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitFor(30) { self.opensAt(app, word, firstNew: 4, rig.stamp) },
                      "not at the first unread message (4), \(shown(app, word, rig.stamp))")
        attach(app, "new-name-first-unread")
    }

    // MARK: A late answer (ios#587)

    /// The server answers the read position after the room's patience (5 s): the room opens at its
    /// end with "Zum ersten Neuen", reading nothing, and the untouched list goes to the first unread
    /// message once the answer comes. Then only what stands on screen is read.
    func testALateAnswerMovesTheUntouchedRoom() throws {
        let late = try lateRoom("Spätstart")
        let app = late.app, stamp = late.stamp
        XCTAssertTrue(app.buttons["room.firstNew"].waitForExistence(timeout: 30),
                      "the room did not open at its end with Zum ersten Neuen, \(shown(app, "Spät", stamp))")
        XCTAssertFalse(try late.me.receiptsCover(late.ids[15], in: late.room, thread: nil), "read at the end before the answer came")
        XCTAssertTrue(waitFor(45) { self.opensAt(app, "Spät", firstNew: 16, stamp) },
                      "the late answer did not move the room to the first unread message (16), \(shown(app, "Spät", stamp))")
        XCTAssertTrue(app.buttons["room.firstNew"].waitForNonExistence(timeout: 10), "Zum ersten Neuen stays after the move")
        attach(app, "readpos-late-answer-moved")
        sleep(4)
        let bottom = try XCTUnwrap(onScreen(app, "Spät", stamp, strict: true).last?.number,
                                   "no message of the room on screen after the move")
        XCTAssertLessThan(bottom, Self.lateCount, "the newest stands on screen after the move to 16")
        if bottom < Self.lateCount {
            XCTAssertFalse(try late.me.receiptsCover(late.ids[bottom], in: late.room, thread: nil),
                           "read below the screen after the move (on screen up to \(bottom))")
        }
    }

    /// The reader moved the list before the answer came: it stays where they keep it.
    func testALateAnswerLeavesAScrolledRoom() throws {
        let late = try lateRoom("Spätgerollt")
        let app = late.app, stamp = late.stamp
        XCTAssertTrue(app.buttons["room.firstNew"].waitForExistence(timeout: 30), "no Zum ersten Neuen, \(shown(app, "Spät", stamp))")
        // A slow drag that holds at its end: a quick one flings the list on, at times as far as
        // the first new message, and then the button rightly goes.
        let list = app.windows.firstMatch
        list.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.4)).press(forDuration: 0.05,
            thenDragTo: list.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.55)),
            withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(2)
        let top = topmost(app, "Spät", stamp, strict: true)
        XCTAssertNotNil(top, "no message of the room on screen after the scroll")
        sleep(20)
        XCTAssertEqual(topmost(app, "Spät", stamp, strict: true), top, "the late answer moved a list the reader had scrolled, \(shown(app, "Spät", stamp))")
        XCTAssertTrue(app.buttons["room.firstNew"].exists, "Zum ersten Neuen went away without the reader")
    }

    /// The reader began to write before the answer came: the list stays.
    func testALateAnswerLeavesARoomWhereSomeoneWrites() throws {
        let late = try lateRoom("Spätschreiben")
        let app = late.app, stamp = late.stamp
        XCTAssertTrue(app.buttons["room.firstNew"].waitForExistence(timeout: 30), "no Zum ersten Neuen, \(shown(app, "Spät", stamp))")
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no composer")
        field.tap()
        field.typeText("Moment")
        sleep(20)
        XCTAssertFalse(opensAt(app, "Spät", firstNew: 16, stamp, strict: true), "the late answer moved the list while the reader wrote")
        XCTAssertTrue(visible(app, "Spät", Self.lateCount, stamp, strict: true), "the list left its end while the reader wrote, \(shown(app, "Spät", stamp))")
    }

    /// Everything was read elsewhere: the late answer says so, and the button goes.
    func testALateAnswerWithNothingNewTakesTheButtonAway() throws {
        let late = try lateRoom("Spätgelesen", readUpTo: Self.lateCount)
        let app = late.app, stamp = late.stamp
        XCTAssertTrue(waitFor(45) { !app.buttons["room.firstNew"].exists && self.visible(app, "Spät", Self.lateCount, stamp) },
                      "Zum ersten Neuen stays with nothing new, \(shown(app, "Spät", stamp))")
        sleep(3)
        XCTAssertFalse(app.buttons["room.firstNew"].exists, "Zum ersten Neuen came back with nothing new")
    }

    /// The first unread message already stands whole on screen at the end: the late answer moves
    /// nothing, the button goes, and what shows is read (C31).
    func testALateAnswerWithTheFirstNewInSightOnlyReads() throws {
        let late = try lateRoom("Spätsichtbar", readUpTo: Self.lateCount - 2)
        let app = late.app, stamp = late.stamp
        XCTAssertTrue(waitFor(30) { self.visible(app, "Spät", Self.lateCount, stamp) }, "the room did not open at its end, \(shown(app, "Spät", stamp))")
        let top = topmost(app, "Spät", stamp, strict: true)
        XCTAssertNotNil(top, "no message of the room on screen")
        XCTAssertTrue(waitFor(45) { !app.buttons["room.firstNew"].exists }, "Zum ersten Neuen stays with the first new message in sight")
        XCTAssertEqual(topmost(app, "Spät", stamp, strict: true), top, "the list moved although the first new message was in sight")
        XCTAssertTrue(waitFor(30) { (try? late.me.receiptsCover(late.ids[Self.lateCount - 1], in: late.room, thread: nil)) == true },
                      "what stood on screen was not read")
    }

    // MARK: - Helpers

    /// A late room's messages: so many that the first new one (16) stands out of sight when the
    /// room opens at its end, 40 on an iPhone and 70 on the taller iPad.
    private static var lateCount: Int { UIDevice.current.userInterfaceIdiom == .pad ? 70 : 40 }

    /// `lateCount` messages, read up to `readUpTo` elsewhere; the app alone behind a proxy that holds the
    /// lookup of the read position (/context) longer than the room waits for it.
    private func lateRoom(_ word: String, readUpTo: Int = 15) throws
        -> (app: XCUIApplication, me: TestServer, room: String, ids: [String], stamp: Int) {
        guard let base = ProcessInfo.processInfo.environment["IPHONEBLOG_TEST_HOMESERVER"] else { throw XCTSkip("no server") }
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("\(word) \(stamp)", me: me, other: other)
        var ids: [String] = []
        for n in 1...Self.lateCount { ids.append(try other.send("Spät \(n) \(stamp)", in: room)) }
        try me.readReceipt(ids[readUpTo - 1], in: room, thread: nil)
        let proxy = try CuttableProxy(to: base)
        // A kept session keeps the server it signed in with: the app signs out first and in again
        // through this proxy, and at the end signs out while the proxy still answers, then in
        // again without it, so the next test inherits no session on a proxy that is gone.
        signOut()
        addTeardownBlock { @MainActor in
            self.signOut()
            proxy.stop()
            let again = TestApp.launch(["IPHONEBLOG_START_TAB": "chat"], fresh: true)
            XCTAssertTrue(again.buttons["room-send_button"].waitForExistence(timeout: 120) || again.tabBars.firstMatch.exists, "not signed in again")
            again.terminate()
        }
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_HOMESERVER": proxy.url],
                                 fresh: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "not signed in through the proxy")
        // The sign-in at launch forgets a start room given at launch, and #one opens its first
        // room: this room opens by the start link once the app is signed in, with the lookup held.
        proxy.delay("/context/", by: 9)
        SharedApp.open(app, start: ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        if UIDevice.current.userInterfaceIdiom == .pad, !waitFor(20, { !self.onScreen(app, "Spät", stamp).isEmpty }) {
            openInFoyer(app, "\(word) \(stamp)")
        }
        XCTAssertTrue(waitFor(60) { !self.onScreen(app, "Spät", stamp).isEmpty },
                      "the room \(word) did not open with its messages")
        return (app, me, room, ids, stamp)
    }

    /// The app without a session, as LateRoomsUITests leaves it before its proxy stops.
    private func signOut() {
        let out = TestApp.launch(["IPHONEBLOG_SIGNED_OUT": "1"], member: false, fresh: true)
        // The iPad's signed-out layout has no tab bar: only that the app runs counts here.
        XCTAssertTrue(out.wait(for: .runningForeground, timeout: 30), "the signed-out app did not start")
        sleep(2)
    }

    /// The iPad's Foyer keeps the room it shows: the test's room is tapped in its column,
    /// scrolled to first (a list gives no element for rows out of sight).
    private func openInFoyer(_ app: XCUIApplication, _ name: String) {
        let entry = app.descendants(matching: .any)["foyer.room.\(name)"].firstMatch
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'foyer.room.'")).firstMatch
        guard first.waitForExistence(timeout: 30) else { return }
        for _ in 0..<12 where !entry.exists {
            let x = first.frame.midX / app.frame.width
            app.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.35)))
        }
        if entry.exists { entry.tap() }
    }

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

    private func launch(room: String, tab: String = "chat", more: [String: String] = [:]) -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": tab, "IPHONEBLOG_START_ROOM": room,
            // Other tests open rooms at the end; these test the start at the first unread message.
            "IPHONEBLOG_READ_START": "1",
        ].merging(slowHomeserver) { $1 }.merging(more) { $1 })
        return app
    }

    /// The messages "<word> N <stamp>" on screen between the header and the composer, top first,
    /// from one snapshot of the app (one query, not one per element: that took hours). The bottom
    /// edge is the composer's top, read from the same snapshot: it grows as one writes and the
    /// keyboard moves it, and on the iPad no tab bar lies below it (a fixed margin dropped the
    /// newest row there).
    private func onScreen(_ app: XCUIApplication, _ word: String, _ stamp: Int, strict: Bool = false) -> [(number: Int, frame: CGRect)] {
        guard let root = try? app.snapshot() else { return [] }
        let window = app.windows.firstMatch.frame
        let pattern = try? NSRegularExpression(pattern: "\\b\(word) (\\d+) \(stamp)")
        var rows: [Int: CGRect] = [:]
        var composer: CGRect?
        func walk(_ node: XCUIElementSnapshot) {
            let label = node.label
            // The composer itself, by its identifier (a room's and a thread's alike), not any text
            // view: the timeline runs on behind the glass composer.
            if node.elementType == .textView, node.identifier == "room-message_composer", window.intersects(node.frame),
               node.frame.minY > (composer?.minY ?? -.infinity) {
                composer = node.frame
            }
            if node.elementType == .other, label.contains(" \(stamp)"),
               let match = pattern?.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
               let range = Range(match.range(at: 1), in: label), let number = Int(label[range]),
               node.frame.minY > window.minY + 120 {
                if rows[number].map({ node.frame.height < $0.height }) ?? true { rows[number] = node.frame }
            }
            node.children.forEach(walk)
        }
        walk(root)
        // While a test still waits for its room nothing counts; a check that does not wait fails.
        guard let bottom = composer?.minY else {
            if strict { XCTFail("no composer on screen to tell where the list ends") }
            return []
        }
        // By its middle: a row's frame reaches a little below its text, into the composer's margin.
        return rows.filter { $0.value.midY < bottom }
            .map { (number: $0.key, frame: $0.value) }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func topmost(_ app: XCUIApplication, _ word: String, _ stamp: Int, strict: Bool = false) -> Int? {
        onScreen(app, word, stamp, strict: strict).first?.number
    }

    /// C19: the first new message in the upper half, the last read one above it, little before that.
    private func opensAt(_ app: XCUIApplication, _ word: String, firstNew: Int, _ stamp: Int, strict: Bool = false) -> Bool {
        let rows = onScreen(app, word, stamp, strict: strict)
        guard let new = rows.first(where: { $0.number == firstNew }), rows.contains(where: { $0.number == firstNew - 1 }),
              let top = rows.first?.number else { return false }
        return top >= firstNew - 3 && new.frame.minY < app.windows.firstMatch.frame.midY
    }

    private func visible(_ app: XCUIApplication, _ word: String, _ number: Int, _ stamp: Int, strict: Bool = false) -> Bool {
        onScreen(app, word, stamp, strict: strict).contains { $0.number == number }
    }

    /// What is on screen, for a failure message.
    private func shown(_ app: XCUIApplication, _ word: String, _ stamp: Int) -> String {
        app.textViews.firstMatch.exists ? "on screen: \(onScreen(app, word, stamp).map(\.number))" : "no composer on screen"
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
