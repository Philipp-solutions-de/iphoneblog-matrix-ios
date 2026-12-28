import XCTest

/// hub#203: a thread opened from Für dich without the reply Für dich shows, and got it seconds
/// later, on every opening. The reply came while the app was away and the room moved on by more
/// than a sync brings, so the thread kept on the phone has a hole (Shim/ChatMissingReplies). The
/// reply must be there with the thread's other replies, and the list must not move when it comes.
final class LateReplyUITests: XCTestCase {
    /// How much later than the thread's other replies the newest one may come.
    private let atOnce: TimeInterval = 1

    /// A thread in Für dich whose newest reply is `newest`.
    private struct Late {
        let app: XCUIApplication
        let room: String
        let anna: TestServer
        let me: TestServer
        let label: String
        let root: String
        let row: XCUIElement
    }

    private struct NeverCame: Error { let text: String }

    override func setUp() {
        continueAfterFailure = true
        // Für dich: the thread is opened again once it is read, and then stands below everything unread.
        TestServer.startWithAllRead()
    }

    /// The reply is among the room's last 20 events: opening the room's sync again brings it.
    func testAReplyAmongTheRoomsLastMessagesIsThereWhenTheThreadOpens() throws {
        try openThreeTimes(messagesAfterReply: 5)
    }

    /// The reply is further back, as in a busy room.
    func testAReplyFurtherBackInTheRoomIsThereWhenTheThreadOpens() throws {
        try openThreeTimes(messagesAfterReply: 30)
    }

    private func openThreeTimes(messagesAfterReply: Int) throws {
        let late = try openedOnce()
        // Nothing is missing yet: how long the thread takes by itself.
        for opening in 1...2 {
            let times = try open(late, newest: "Erste Antwort")
            XCTContext.runActivity(named: "hub203: nothing missing, opening \(opening): thread \(seconds(times.thread)) s after the tap") { _ in }
            sleep(1)
            try close(late.app)
        }
        let (marker, _) = try missAReply(late, messagesAfterReply: messagesAfterReply)
        for opening in 1...3 {
            let times = try open(late, newest: marker)
            XCTContext.runActivity(named: "hub203: \(messagesAfterReply) after, opening \(opening): thread \(seconds(times.thread)) s, newest reply \(seconds(times.newest)) s after the tap") { _ in }
            XCTAssertLessThan(times.newest - times.thread, atOnce, "opening \(opening): the newest reply came late")
            attach(late.app, "opening-\(opening)")
            assertStandsStill(marker, late.app, "opening \(opening)")
            try close(late.app)
        }
    }

    /// The sync brings the reply after all: one row, and it does not move.
    func testTheSyncBringingTheReplyLaterChangesNothing() throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let proxy = try newSession(through: base)
        let late = try openedOnce(through: proxy)
        // The sync alone is held up. The request already waiting at the server ends with a message
        // of its own; only once the next one is refused can no sync bring the reply.
        proxy.refuse("simplified_msc3575/sync")
        _ = try late.anna.send("Raum \(late.label)", in: late.room)
        XCTAssertTrue(waitUntil(timeout: 60) { proxy.refusals > 0 }, "the sync was never held up")
        let marker = "Neueste \(Int.random(in: 10000...99999))"
        _ = try late.anna.send(marker, in: late.room, mention: late.me.userID, thread: late.root)
        _ = try open(late, newest: marker)
        sleep(2)
        let before = try XCTUnwrap(frame(marker, late.app), "the reply is not on screen")
        proxy.restore()
        var seen: Sight?
        assertStays(for: 15, "the sync brought the reply again, or moved it: \(before) before, now \(String(describing: seen))") {
            seen = self.sight(of: marker, late.app)
            return seen.map { $0.frame == before && $0.rows == 1 } ?? true
        }
        // The sync is back, and the next reply goes under this one.
        let next = "Danach \(Int.random(in: 10000...99999))"
        _ = try late.anna.send(next, in: late.room, thread: late.root)
        XCTAssertTrue(waitUntil(timeout: 60) { self.isOnScreen(next, late.app) }, "the sync did not come back")
        let first = try XCTUnwrap(frame(marker, late.app)), second = try XCTUnwrap(frame(next, late.app))
        XCTAssertLessThan(first.minY, second.minY, "the replies are in the wrong order")
        XCTAssertEqual(rows(marker, late.app), 1, "the reply stands there twice")
        attach(late.app, "after-sync")
    }

    /// A request that fails says nothing about the reply: it comes once the network is back, in the
    /// open thread and at the next opening.
    func testAFailedRequestIsMadeAgain() throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let proxy = try newSession(through: base)
        let late = try openedOnce(through: proxy)
        let (marker, _) = try missAReply(late, messagesAfterReply: 30)
        proxy.refuse("/context/")
        _ = try open(late, newest: "Erste Antwort")
        // Three times: the last way left is around the reply the thread has, and on from there.
        XCTAssertTrue(waitUntil(timeout: 40) { proxy.refusals >= 3 }, "asked \(proxy.refusals) times, then no more")
        XCTAssertEqual(rows(marker, late.app), 0, "the reply came some other way")
        proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 45) { self.isOnScreen(marker, late.app) }, "the reply stays away though the network is back")
        try close(late.app)
        let times = try open(late, newest: marker)
        XCTAssertLessThan(times.newest - times.thread, atOnce, "the next opening: the reply came late")
    }

    /// The request for the reply fails, then the network is away altogether, and comes back: the
    /// ways left to ask are not used up meanwhile.
    func testTheReplyComesOnceTheNetworkIsBack() throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let proxy = try newSession(through: base)
        let late = try openedOnce(through: proxy)
        let (marker, _) = try missAReply(late, messagesAfterReply: 30)
        proxy.refuse("/context/")
        _ = try open(late, newest: "Erste Antwort")
        XCTAssertTrue(waitUntil(timeout: 10) { proxy.refusals >= 1 }, "the reply was never asked for")
        proxy.cut()
        sleep(20)
        XCTAssertEqual(rows(marker, late.app), 0, "the reply came without a network")
        proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 45) { self.isOnScreen(marker, late.app) }, "the reply stays away though the network is back")
        XCTAssertEqual(rows(marker, late.app), 1, "the reply stands there twice")
    }

    /// The first new reply cannot be loaded: the reader is told soon, and is not kept waiting for a
    /// request that has already failed (C23).
    func testAFirstNewReplyThatCannotBeLoadedDoesNotKeepTheReaderWaiting() throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let proxy = try newSession(through: base)
        let late = try openedOnce(through: proxy)
        var shown = Date()
        // Now and then the sync still brings the reply while the app is away: then nothing is
        // missing, and there is nothing to test.
        for attempt in 1...3 {
            let (marker, _) = try missAReply(late, messagesAfterReply: 30)
            proxy.refuse("/context/")
            _ = try open(late, newest: "Erste Antwort")
            shown = Date()
            if waitUntil(timeout: 10, { proxy.refusals > 0 || self.rows(marker, late.app) > 0 }), proxy.refusals > 0 { break }
            XCTContext.runActivity(named: "hub203: attempt \(attempt): the reply was not missing") { _ in }
            proxy.restore()
            try close(late.app)
        }
        let button = late.app.buttons["Zum ersten Neuen"]
        XCTAssertTrue(button.waitForExistence(timeout: 40), "the way to the first new reply never came")
        let waited = Date().timeIntervalSince(shown)
        XCTContext.runActivity(named: "hub203: the first new reply cannot be loaded: told after \(seconds(waited)) s, \(proxy.refusals) requests refused") { _ in }
        XCTAssertGreaterThanOrEqual(proxy.refusals, 1, "the reply was never asked for")
        XCTAssertLessThan(waited, 8, "the thread waited for a request that had failed")
        attach(late.app, "cannot-be-loaded")
    }

    /// Opened at its first new reply, the thread still lacks one further down. The server names the thread's
    /// replies only once those on screen are read, and the first new one is then a screen further down: the
    /// list stays where the reader is (ios#618).
    func testTheListStaysAtTheFirstNewReplyWhileItsRepliesAreRead() throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let proxy = try newSession(through: base)
        let late = try openedOnce(through: proxy)
        let stamp = Int.random(in: 10000...99999)
        // More than fits on an iPad. The sync brings them one by one, the phone has them all.
        let lines = (1...40).map { String(format: "Zeile %02d \(stamp)", $0) }
        let events = try lines.map { try late.anna.send($0, in: late.room, thread: late.root) }
        // No mention: Für dich would open the thread there, not at the first new reply.
        let (_, missing) = try missAReply(late, messagesAfterReply: 30, mention: false)
        let list = "/m.thread?limit=100", answer: TimeInterval = 5
        proxy.count(list)
        proxy.delay(list, by: answer)
        // The missing reply itself comes later still: filled in, it would hold back the reading.
        proxy.delay("/context/\(missing)", by: 25)
        late.row.tap()
        XCTAssertTrue(waitUntil(timeout: 15) { self.isOnScreen(lines[0], late.app) }, "the thread did not open at its first new reply")
        let opened = Date()
        attach(late.app, "opened")
        XCTAssertTrue(waitUntil(timeout: 15) { (try? late.me.receiptsCover(events[2], in: late.room, thread: late.root)) == true },
                      "what is on screen does not count as read")
        XCTContext.runActivity(named: "ios618: read \(seconds(Date().timeIntervalSince(opened))) s after the thread stood there") { _ in }
        // Well past the answer. Nobody touches the list.
        assertStays(for: answer + 10, "the list went on by itself") {
            // A screen that could not be read says nothing.
            guard let seen = self.sight(of: lines[0], late.app) else { return true }
            return seen.frame != nil
        }
        attach(late.app, "after-the-answer")
        XCTAssertGreaterThanOrEqual(proxy.counts(of: list), 1, "the server was never asked for the thread's replies")
        XCTAssertFalse(try late.me.receiptsCover(events[39], in: late.room, thread: late.root), "the last new reply counts as read, and nobody went there")
    }

    /// The server names something in the thread the app has no row for: no opening waits for it.
    func testAnEventWithoutARowDoesNotHoldUpTheThread() throws {
        let late = try openedOnce()
        let before = try open(late, newest: "Erste Antwort").thread
        try close(late.app)
        XCUIDevice.shared.press(.home)
        sleep(20)
        for n in 1...25 { _ = try late.anna.send("Raum \(late.label) \(n)", in: late.room) }
        try late.anna.sendUnshown(in: late.room, thread: late.root)
        for n in 1...30 { _ = try late.anna.send("Danach \(late.label) \(n)", in: late.room) }
        late.app.activate()
        sleep(5)
        for opening in 1...2 {
            let time = try open(late, newest: "Erste Antwort").thread
            XCTContext.runActivity(named: "hub203: an event without a row, opening \(opening): thread \(seconds(time)) s, without it \(seconds(before)) s after the tap") { _ in }
            if opening == 2 { XCTAssertLessThan(time, before + 1, "the thread waits for something it cannot show") }
            sleep(1)
            try close(late.app)
        }
    }

    /// Such a reply takes a reaction, and follows its writer's edit and deletion, also one that
    /// comes while the thread is closed.
    func testAMissingReplyFollowsReactionsEditsAndItsDeletion() throws {
        let late = try openedOnce()
        let (marker, reply) = try missAReply(late, messagesAfterReply: 30)
        _ = try open(late, newest: marker)
        sleep(2)

        let react = late.app.threadScope.cells.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", marker, marker))
            .firstMatch.buttons["row-react"].firstMatch
        XCTAssertTrue(react.waitForExistence(timeout: 10), "no react button")
        react.tap()
        let quick = late.app.buttons.matching(identifier: "quick-reaction").firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 10), "no quick reactions")
        quick.tap()
        sleep(1)
        attach(late.app, "reacted")
        XCTAssertTrue(waitUntil(timeout: 20) { (try? late.me.reactions(to: reply, in: late.room)) == 1 }, "the reaction did not arrive")

        let edited = "Geändert \(Int.random(in: 10000...99999))"
        _ = try late.anna.edit(reply, in: late.room, to: edited)
        XCTAssertTrue(waitUntil(timeout: 20) { self.isOnScreen(edited, late.app) }, "the edit does not show")
        XCTAssertEqual(rows(marker, late.app), 0, "the old text is still there")
        attach(late.app, "edited")

        try close(late.app)
        let again = "Wieder geändert \(Int.random(in: 10000...99999))"
        _ = try late.anna.edit(reply, in: late.room, to: again)
        sleep(3)
        _ = try open(late, newest: again)

        _ = try late.anna.redact(reply, in: late.room)
        XCTAssertTrue(waitUntil(timeout: 20) { self.rows(again, late.app) == 0 }, "the deleted reply is still there")
        attach(late.app, "deleted")
        try close(late.app)
        XCTAssertTrue(waitUntil(timeout: 30) { !late.row.label.contains(again) && !late.row.label.contains("neu") },
                      "the deleted reply still counts: \(late.row.label)")
    }

    // MARK: - The thread

    /// The app goes through a proxy only when it signs in through it: a session an earlier test
    /// left behind knows its own server. And the next test must not inherit the proxy's, nor the
    /// first launch after a sign-in, whose cards can stay without the threads' first messages.
    private func newSession(through base: String) throws -> CuttableProxy {
        let signOut = {
            let app = TestApp.launch(["IPHONEBLOG_SIGNED_OUT": "1"], member: false, fresh: true)
            XCTAssertTrue(app.tab("Blog").waitForExistence(timeout: 30), "the signed-out app did not start")
        }
        signOut()
        let proxy = try CuttableProxy(to: base)
        addTeardownBlock { @MainActor in
            signOut()
            proxy.stop()
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou"], fresh: true)
            XCTAssertTrue(app.tab("Für dich").waitForExistence(timeout: 120), "not signed in again")
            sleep(3)
            app.terminate()
        }
        return proxy
    }

    /// A thread that mentions the tester, read once, so the phone holds it as it is.
    private func openedOnce(through proxy: CuttableProxy? = nil) throws -> Late {
        guard env["IPHONEBLOG_TEST_HOMESERVER"] != nil, let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        // Someone else writes the first reply: two in a row by one person share a header, and with
        // it the button to react.
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2), first = try TestServer.signIn(3)
        addTeardownBlock { me.signOut(); anna.signOut(); first.signOut() }
        let label = "Nachzügler \(Int.random(in: 10000...99999))"
        try XCUIApplication.makeOtherThread(me, anna, in: room)
        let root = try me.send(label, in: room)
        _ = try first.send("Erste Antwort", in: room, mention: me.userID, thread: root)

        // Threads open where they do for members, at the first new reply; a test launch by itself
        // opens them at the end.
        var start = ["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_READ_START": "1"]
        // A slow connection for the app alone (scripts/latency-proxy.py).
        if let slow = env["IPHONEBLOG_SLOW_HOMESERVER"], !slow.isEmpty { start["IPHONEBLOG_HOMESERVER"] = slow }
        if let proxy { start["IPHONEBLOG_HOMESERVER"] = proxy.url }
        let launch = {
            let app = TestApp.launch(start, fresh: true)
            let forYou = app.tab("Für dich")
            XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
            forYou.tap()
            return (app, app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch)
        }
        var (app, row) = launch()
        // Now and then a fresh sign-in never loads the threads' first messages, and the card has no
        // title until the next launch: a fault of its own, not this test's.
        if !row.waitForExistence(timeout: 30) { (app, row) = launch() }
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich")
        let late = Late(app: app, room: room, anna: anna, me: me, label: label, root: root, row: row)
        _ = try open(late, newest: "Erste Antwort")
        sleep(2)
        try close(app)
        return late
    }

    /// A reply comes while the app is away, with more around it in the room than a sync brings.
    private func missAReply(_ late: Late, messagesAfterReply: Int, mention: Bool = true) throws -> (text: String, event: String) {
        XCUIDevice.shared.press(.home)
        sleep(20)
        for n in 1...25 { _ = try late.anna.send("Raum \(late.label) \(n)", in: late.room) }
        let marker = "Neueste \(Int.random(in: 10000...99999))"
        let reply = try late.anna.send(marker, in: late.room, mention: mention ? late.me.userID : nil, thread: late.root)
        for n in 1...messagesAfterReply { _ = try late.anna.send("Danach \(late.label) \(n)", in: late.room) }
        late.app.activate()
        guard mention else {
            // The card does not show it: time for the sync, and for what the marks ask for after it.
            sleep(8)
            return (marker, reply)
        }
        let news = late.app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", late.label, marker)).firstMatch
        XCTAssertTrue(news.waitForExistence(timeout: 60), "Für dich does not show the new reply")
        return (marker, reply)
    }

    /// Taps the row; the seconds from the tap to the thread's first reply and to `newest`.
    private func open(_ late: Late, newest: String) throws -> (thread: TimeInterval, newest: TimeInterval) {
        late.row.tap()
        let tapped = Date()
        let header = late.app.threadHeader
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread")
        let first = text(late.app, "Erste Antwort"), last = text(late.app, newest)
        var shown: TimeInterval?
        while Date().timeIntervalSince(tapped) < 30 {
            if last.exists {
                let now = Date().timeIntervalSince(tapped)
                return (shown ?? now, now)
            }
            if shown == nil, first.exists { shown = Date().timeIntervalSince(tapped) }
        }
        attach(late.app, "missing")
        throw NeverCame(text: newest)
    }

    private func close(_ app: XCUIApplication) throws {
        app.closeThread()
    }

    /// The reply is there to stay, in its place.
    private func assertStandsStill(_ marker: String, _ app: XCUIApplication, _ what: String) {
        // The screen slides in first.
        sleep(1)
        guard let frame = self.frame(marker, app) else { return XCTFail("\(what): the reply went away again") }
        var seen: Sight?
        assertStays(for: 6, "\(what): the list moved: \(frame) before, now \(String(describing: seen))") {
            seen = self.sight(of: marker, app)
            return seen.map { $0.frame == frame } ?? true
        }
    }

    /// Where a text stands and in how many rows.
    private struct Sight {
        var frame: CGRect?
        var rows = 0
    }

    /// From one snapshot, so both are of one moment. Nil when the screen could not be read, as
    /// happens on a busy Mac: that is no row that went away.
    private func sight(of marker: String, _ app: XCUIApplication) -> Sight? {
        guard let root = try? app.snapshot() else { return nil }
        var sight = Sight()
        func walk(_ node: XCUIElementSnapshot) -> Bool {
            // Parents first, as RedDotsRig.frame looks: of two equally tall ones both take the same.
            if node.elementType == .other, node.label.contains(marker), node.frame.minX >= XCUIApplication.threadMinX,
               node.frame.minY > root.frame.minY + 100, node.frame.maxY < root.frame.maxY - 80,
               sight.frame.map({ node.frame.height < $0.height }) ?? true { sight.frame = node.frame }
            let below = node.children.map(walk).contains(true)
            let holds = below || node.label.contains(marker) || (node.value as? String)?.contains(marker) == true
            if holds, node.elementType == .cell, node.frame.minX >= XCUIApplication.threadMinX { sight.rows += 1 }
            return holds
        }
        _ = walk(root)
        return sight
    }

    /// How many rows show this text.
    private func rows(_ marker: String, _ app: XCUIApplication) -> Int {
        app.threadScope.cells.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", marker, marker)).count
    }

    private func frame(_ marker: String, _ app: XCUIApplication) -> CGRect? {
        RedDotsRig.frame(marker, app, from: XCUIApplication.threadMinX)
    }

    private func isOnScreen(_ marker: String, _ app: XCUIApplication) -> Bool { frame(marker, app) != nil }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.threadScope.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    private func seconds(_ time: TimeInterval) -> String { String(format: "%.1f", time) }
}
