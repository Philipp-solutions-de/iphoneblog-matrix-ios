import XCTest

/// A thread with many new replies whose list the server does not give, or gives late: what nobody
/// has seen stays unread (C22, C23, C31). The marks know only that the thread has more.
final class UnansweredListUITests: XCTestCase {
    /// Every request for a thread's replies: the marks' and the threads list's.
    private let list = "/m.thread?"
    /// Only what the open thread and the threads list ask, not the marks.
    private let readersList = "/m.thread?limit=100"

    override func setUp() {
        continueAfterFailure = true
    }

    func testNeverAnswered() throws {
        try open("never answered", prepare: { $0.refuse(self.list) }, shown: { _ in })
    }

    func testRefusedThenAnswered() throws {
        try open("refused, answered once the thread shows", prepare: { $0.refuse(self.list) }, shown: { $0.restore() })
    }

    func testAnsweredAfterFourSeconds() throws {
        try open("answered after 4 s", prepare: { $0.delay(self.list, by: 4) }, shown: { _ in })
    }

    /// A finger on the list in the gap reads nothing, and the late answer does not move the list.
    func testASmallScrollReadsNothingAndNothingJumps() throws {
        try open("touched, then answered", prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, proxy in
            app.drag(by: 150)
            sleep(1)
            proxy.restore()
        }, stays: true)
    }

    /// The list was refused and the thread has stopped waiting: a tug at its end is no way there (C23).
    func testATugAfterTheListWasRefusedReadsNothing() throws {
        try open("refused, then a tug", prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, _ in
            sleep(10)
            app.drag(by: 40)
            sleep(5)
        })
    }

    /// The same before any of the new replies is known: they come in under the reader.
    func testAScrollBeforeTheRepliesCameReadsNothing() throws {
        try open("touched before they came", prepare: { $0.delay(self.list, by: 8) }, shown: { _ in }, touch: { app, _ in app.drag(by: 150) })
    }

    /// The same, and the marks hear of the replies only long after the list has filled them in: until then they
    /// say that nothing is new, which is no answer (ios#628).
    func testAScrollWhileTheMarksAreLateReadsNothing() throws {
        try open("touched before they came, the marks after them", prepare: { $0.delay(self.readersList, by: 8) }, shown: { _ in },
                 touch: { app, _ in app.drag(by: 150) }, marks: HeldPage(isLate: true))
    }

    /// The marks hear of them after the finger, but before the list fills them in.
    func testAScrollWhileTheMarksAreInTimeReadsNothing() throws {
        try open("touched before they came, the marks before them", prepare: { $0.delay(self.readersList, by: 8) }, shown: { _ in },
                 touch: { app, _ in app.drag(by: 150) }, marks: HeldPage(isLate: false))
    }

    /// The reader goes up and back to the end themselves: that reads all (C31).
    func testTheReaderAtTheEndReadsAll() throws {
        try open("at the end by hand", unreadElsewhere: true, prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, _ in
            app.drag(by: 250)
            for _ in 1...3 { app.drag(by: -400) }
        }, readsAll: true)
    }

    /// Refused, a tug, then answered: the list stays, and "Zum ersten Neuen" shows. The reader scrolls up to
    /// the first new reply by hand instead: from there on what shows is read, the rest stays new (hub#203, B22).
    func testScrolledUpToTheFirstNewReplyWhatShowsIsRead() throws {
        try open("up to the first by hand", count: 40, prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, proxy in
            sleep(10)
            app.drag(by: 40)
            proxy.restore()
            sleep(12)
            // The missing ones may still be filled in above.
            for _ in 1...15 where self.places(app, "Liste")[1] == nil { app.drag(by: 400) }
        }, fromTheFirst: true)
    }

    /// Refused, a tug, still refused: a tap on "Zum ersten Neuen" asks at once, however long the app's own
    /// next try is away, and leads to the first new reply when the server answers again (ios#626).
    func testATapAsksAgainAfterTheListWasRefused() throws {
        // The room's history too: it names the thread's replies as well.
        let marks = ["/m.thread?dir=b&limit=50", "/messages?dir=b&limit=50"]
        try open("refused, then asked by a tap", count: 40, prepare: { $0.refuse(marks + [self.list]) }, shown: { _ in }, touch: { app, proxy in
            sleep(10)
            app.drag(by: 40)
            do {
                try FirstNewAgain(app: app, proxy: proxy, parts: marks, others: [self.list]).check { self.places(app, "Liste")[1] != nil }
            } catch { XCTFail("\(error)") }
            sleep(5) // what it shows is read by then
        })
    }

    /// Up by hand, then "Zum Ende springen": the reader's own way to the end as well (C31).
    func testTheButtonToTheEndReadsAll() throws {
        try open("to the end by the button", unreadElsewhere: true, prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, _ in
            app.drag(by: 250)
            sleep(3)
            let button = app.buttons["Zum Ende springen"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "no way to the end")
            button.tap()
        }, readsAll: true)
    }

    /// The thread is open while the replies come and the app is away.
    func testOpenAllAlongAndNeverAnswered() throws {
        try open("open all along, never answered", staysOpen: true, prepare: { $0.refuse(self.list) }, shown: { _ in })
    }

    func testOpenAllAlongAndAnsweredLate() throws {
        try open("open all along, answered after 6 s", staysOpen: true, prepare: { $0.delay(self.list, by: 6) }, shown: { _ in })
    }

    /// No other post after the replies: the sync itself brings the last of them, those before are missing.
    func testTheSyncBringsTheLastRepliesAndNoAnswer() throws {
        try open("last ones by the sync, never answered", after: 0, prepare: { $0.refuse(self.list) }, shown: { _ in })
    }

    /// The answer comes while the reader looks at the end, untouched: to the first new reply.
    func testTheSyncBringsTheLastRepliesAndTheAnswerComesLater() throws {
        try open("last ones by the sync, answered once the thread shows", after: 0, prepare: { $0.refuse(self.list) }, shown: { proxy in
            sleep(3)
            proxy.restore()
        })
    }

    func testOpenAllAlongTheSyncBringsTheLastRepliesAndNoAnswer() throws {
        try open("open all along, last ones by the sync, never answered", staysOpen: true, after: 0, prepare: { $0.refuse(self.list) }, shown: { _ in })
    }

    /// The reader's own way to the end reads all here too (C31).
    func testTheSyncBringsTheLastRepliesAndTheButtonToTheEndReadsAll() throws {
        try open("last ones by the sync, to the end by the button", after: 0, prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, _ in
            app.drag(by: 250)
            sleep(3)
            let button = app.buttons["Zum Ende springen"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "no way to the end")
            button.tap()
        }, readsAll: true)
    }

    /// A few replies and no gap: seen is read, also when the server names no replies.
    func testAFewNewRepliesAreReadWithoutAnAnswer() throws {
        try open("three by the sync, never answered", count: 3, after: 0, prepare: { $0.refuse(self.list) }, shown: { _ in }, readsAll: true)
    }

    // MARK: The line that says so (ios#640)

    private let missing = "Ältere Antworten fehlen noch"

    /// Refused, the thread says at the gap that replies are missing. "Nochmal" asks at once and waits for its
    /// answer; with the replies the line goes by itself. Nothing is read meanwhile.
    func testALineSaysThatRepliesAreMissingAndNochmalAsksAtOnce() throws {
        let (app, proxy, me, room, root, replies, label) = try openRefused()
        let line = app.staticTexts[missing], again = app.buttons["thread.missing.retry"]
        XCTAssertTrue(line.waitForExistence(timeout: 15), "nothing says that replies are missing")
        XCTAssertEqual(again.label, "Nochmal")
        guard again.exists else { return }
        sleep(1)
        attach(app, "missing replies")
        // Above the first reply after the gap.
        let first = try XCTUnwrap(places(app, label).min { $0.key < $1.key }, "no new reply on screen")
        XCTAssertGreaterThan(first.key, 1, "nothing is missing: the test says nothing")
        XCTAssertLessThanOrEqual(line.frame.maxY, first.value + 1, "the line is not above Neu \(first.key)")
        XCTAssertGreaterThan(line.frame.maxY, first.value - 120, "the line is not at the gap before Neu \(first.key)")

        // The app's own tries go on, further and further apart: 2, 4, 6, 8 s. After four quiet seconds none is due at once.
        var asked = proxy.refusals(of: readersList), since = Date()
        XCTAssertTrue(waitUntil(timeout: 60) {
            let now = proxy.refusals(of: self.readersList)
            if now != asked { (asked, since) = (now, Date()) }
            return asked > 2 && Date().timeIntervalSince(since) > 4
        }, "the app does not go on asking by itself: \(asked)")
        XCTAssertTrue(line.exists && again.isEnabled, "the line went, or \"Nochmal\" is off while nothing is asked")
        XCTAssertFalse(try me.receiptsCover(replies[0], in: room, thread: root), "read without the replies before")

        proxy.restore()
        proxy.delay(readersList, by: 5)
        proxy.count(readersList)
        again.tap()
        XCTAssertTrue(waitUntil(timeout: 2) { !again.isEnabled }, "\"Nochmal\" can be tapped while the server is asked")
        attach(app, "asking again")
        XCTAssertTrue(line.waitForNonExistence(timeout: 25), "the replies are there, and the line still says that they are missing")
        XCTAssertFalse(again.exists)
        XCTAssertGreaterThan(proxy.counts(of: readersList), 0, "the server was not asked")
        XCTAssertTrue(waitUntil(timeout: 15) { self.places(app, label)[1] != nil }, "not at the first new reply: \(range(places(app, label).keys.sorted()))")
        attach(app, "all replies")
    }

    /// Slow is not refused: no line comes and goes with every load.
    func testNoLineWhileTheRepliesAreOnTheirWay() throws {
        let (app, _, _, _, _, _, label) = try openRefused(prepare: { $0.delay(self.list, by: 5) })
        let end = Date().addingTimeInterval(14)
        while Date() < end { XCTAssertFalse(app.staticTexts[missing].exists, "the line shows while the list loads") }
        XCTAssertNotNil(places(app, label)[1], "the replies did not come: the test says nothing")
    }

    /// The largest text, dark: all of it is there, and "Nochmal" is large enough to hit.
    func testTheLineAtTheLargestTextInTheDark() throws {
        let (app, _, _, _, _, _, _) = try openRefused(["IPHONEBLOG_APPEARANCE": "dark"], arguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let line = app.staticTexts[missing], again = app.buttons["thread.missing.retry"]
        XCTAssertTrue(line.waitForExistence(timeout: 15), "nothing says that replies are missing")
        guard line.exists else { return }
        sleep(1)
        // A row as tall as the text makes it: its newest reply fills the screen, the line may lie above.
        for _ in 1...4 where again.frame.isEmpty || !again.isHittable { app.drag(by: 200) }
        sleep(1)
        attach(app, "missing replies, largest text, dark")
        XCTAssertTrue(again.isHittable, "\"Nochmal\" cannot be reached")
        XCTAssertGreaterThanOrEqual(again.frame.height, 44)
        XCTAssertGreaterThanOrEqual(again.frame.width, 44)
        for element in [line, again] {
            XCTAssertGreaterThanOrEqual(element.frame.minX, XCUIApplication.threadMinX)
            XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX)
        }
        // They touch, and a frame is rounded: less than a point is no overlap.
        let shared = line.frame.intersection(again.frame)
        XCTAssertTrue(shared.isNull || min(shared.width, shared.height) < 1, "the text \(line.frame) and the button \(again.frame) lie over each other")
        try app.performAccessibilityAudit(for: [.textClipped, .hitRegion, .contrast, .sufficientElementDescription]) { issue in
            // Only this line: the rest of the screen is not what the test is about.
            ![self.missing, "Nochmal"].contains(issue.element?.label ?? "")
        }
    }

    /// The thread, read once, with 80 new replies of which the server gives only the newest.
    private func openRefused(_ environment: [String: String] = [:], arguments: [String] = [], prepare: ((CuttableProxy) -> Void)? = nil) throws
        -> (app: XCUIApplication, proxy: CuttableProxy, me: TestServer, room: String, root: String, replies: [String], label: String) {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty, let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        // A thread left unread by another test makes the app ask for the room's history, and that brings half of
        // the replies refused here: the line would stand far above.
        TestServer.startWithAllRead()
        let proxy = try newSession(through: base)
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let label = "Liste \(Int.random(in: 10000...99999))"
        try XCUIApplication.makeOtherThread(me, anna, in: room)
        let root = try me.send(label, in: room)
        _ = try anna.send("Erste Antwort", in: room, mention: me.userID, thread: root)
        let launch = {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_HOMESERVER": proxy.url]
                .merging(environment) { $1 }, arguments: TestApp.german + arguments, fresh: true)
            let forYou = app.tab("Für dich")
            XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
            forYou.tap()
            return (app, app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch)
        }
        var (app, row) = launch()
        // ios#561: after a fresh sign-in the card can stay without the thread's first message.
        if !row.waitForExistence(timeout: 30) { (app, row) = launch() }
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich")
        row.tap()
        XCTAssertTrue(app.threadHeader.waitForExistence(timeout: 30), "Für dich opened no thread")
        sleep(3)
        XCTAssertFalse(app.staticTexts[missing].exists, "the line stands in a thread that lacks nothing")
        app.closeThread()
        XCUIDevice.shared.press(.home)
        sleep(20)
        let replies = try (1...80).map { try anna.send("Neu \($0) \(label)", in: room, thread: root) }
        for n in 0..<30 { _ = try anna.send("Danach \(label) \(n)", in: room) }
        if let prepare { prepare(proxy) } else { proxy.refuse(readersList, list) }
        app.activate()
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread left Für dich")
        sleep(8)
        row.tap()
        XCTAssertTrue(app.threadHeader.waitForExistence(timeout: 30), "Für dich opened no thread")
        return (app, proxy, me, room, root, replies, label)
    }

    /// `count`: 80 are more than a screen shows, and more than one page of the thread.
    /// `unreadElsewhere`: another thread has a reply the reader never saw. For its mark the app asks for the
    /// room's history, and that fills this thread though its own list is refused. With all read elsewhere the
    /// thread shows one reply and is too short to scroll (ios#640).
    /// `marks`: the second page of what the marks ask for, without which they know none of the replies.
    private func open(_ what: String, staysOpen: Bool = false, count: Int = 80, after: Int = 30, unreadElsewhere: Bool = false, prepare: (CuttableProxy) -> Void, shown: (CuttableProxy) -> Void,
                      touch: ((XCUIApplication, CuttableProxy) -> Void)? = nil, stays: Bool = false, readsAll: Bool = false, fromTheFirst: Bool = false, marks: HeldPage? = nil) throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty, let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let proxy = try newSession(through: base)
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let label = "Liste \(Int.random(in: 10000...99999))", trace = RowTrace()
        try XCUIApplication.makeOtherThread(me, anna, in: room)
        if unreadElsewhere {
            _ = try anna.send("Ungelesen \(label)", in: room, thread: try me.send("Ungelesener Thread", in: room))
        }
        let root = try me.send(label, in: room)
        // Für dich keeps a thread that mentioned the reader, also once it is read. None of the new replies does.
        _ = try anna.send("Erste Antwort", in: room, mention: me.userID, thread: root)

        // Read once, so the phone holds the thread as it is.
        let launch = {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_HOMESERVER": proxy.url,
                                      "IPHONEBLOG_ROW_TRACE": trace.path], fresh: true)
            let forYou = app.tab("Für dich")
            XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
            forYou.tap()
            return (app, app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch)
        }
        var (app, row) = launch()
        // ios#561: after a fresh sign-in the card can stay without the thread's first message.
        if !row.waitForExistence(timeout: 30) { (app, row) = launch() }
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich")
        let header = app.threadHeader
        row.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread")
        sleep(3)
        if !staysOpen {
            app.closeThread()
        }

        XCUIDevice.shared.press(.home)
        sleep(20)
        var replies: [String] = []
        for n in 1...count { replies.append(try anna.send("Neu \(n) \(label)", in: room, thread: root)) }
        for n in 0..<after { _ = try anna.send("Danach \(label) \(n)", in: room) }
        prepare(proxy)
        if let marks {
            addTeardownBlock { marks.letGo() }
            marks.hold(on: proxy, server: me, room: room, root: root)
        }
        app.activate()
        if !staysOpen {
            XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread left Für dich")
            // The sync and what the marks ask for after it.
            sleep(8)
            note("\(what): the row says: \(row.label)")
            XCTAssertFalse(try me.receiptsCover(replies[0], in: room, thread: root), "read before the thread was opened")
            row.tap()
        }
        let tapped = Date()
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread")
        shown(proxy)
        var last: [Int] = [], touched: [Int: CGFloat] = [:], places: [Int: CGFloat] = [:]
        if let touch {
            sleep(3)
            touch(app, proxy)
            if let marks, !marks.isLate { marks.letGo() }
            sleep(1)
            touched = self.places(app, label)
            places = touched
            note("\(what): after the touch on screen \(range(touched.keys.sorted()))")
        }
        var filledIn: Date?
        while Date().timeIntervalSince(tapped) < (marks?.isLate == true ? 35 : 25) {
            let before = places
            places = self.places(app, label)
            let now = places.keys.sorted()
            if stays, let row = touched.keys.max(), let place = places[row], place != before[row] {
                note("\(what): \(String(format: "%.1f", Date().timeIntervalSince(tapped))) s: Neu \(row) at \(place), was at \(before[row] ?? 0)")
            }
            if now != last { note("\(what): \(String(format: "%.1f", Date().timeIntervalSince(tapped))) s: on screen \(range(now))") }
            last = now
            if now.contains(count) { filledIn = filledIn ?? Date() }
            // The open thread gives its own question 2 s and waits at most 10 s for the marks: the first look is over by then.
            if let marks, marks.isLate, let filledIn, Date().timeIntervalSince(filledIn) > 8, Date().timeIntervalSince(tapped) > 17 { marks.letGo() }
        }
        if fromTheFirst {
            // Not what lies behind the reply field and the tab bar.
            let field = app.textViews["Antworten…"].firstMatch.frame
            last = self.places(app, label).filter { $0.value + 10 < field.minY }.keys.sorted()
            XCTAssertEqual(last.first, 1, "\(what): the first new reply is not on screen: \(range(last))")
            // The marks ask again ever later after the refusals: 5, 10, 20 s.
            XCTAssertTrue(waitUntil(timeout: 60) { (try? me.receiptsCover(replies[0], in: room, thread: root)) == true },
                          "\(what): the first new reply is on screen and stays new")
            sleep(6) // without a question to the app: the trace shows whether the list moves by itself
        }
        if let marks { checkHeld(marks, what, tapped: tapped, filledIn: filledIn) }
        attach(app, "after 25 s")
        let button = app.buttons["Zum ersten Neuen"].exists
        note("\(what): Zum ersten Neuen \(button ? "is there" : "is not there")")
        // Others may fill in above; what the reader had on screen stays where it was.
        if stays {
            XCTAssertFalse(touched.isEmpty, "\(what): nothing on screen after the touch")
            // Never by a line. Not the rows at the edges: half covered, their place says little.
            let rows = touched.keys.sorted()
            if !rows.isEmpty, let place = touched[rows[rows.count / 2]] {
                XCTAssertEqual(places[rows[rows.count / 2]] ?? -1, place, accuracy: 19, "\(what): the list jumped, Neu \(rows[rows.count / 2])")
            }
            // Less than a line happens (ios#581).
            let known = XCTExpectedFailure.Options()
            known.isStrict = false
            XCTExpectFailure("ios#581: the list moves by a third of a line", options: known) {
                for (row, place) in touched.sorted(by: { $0.key < $1.key }) {
                    XCTAssertEqual(places[row] ?? -1, place, accuracy: 0.5, "\(what): the list moved by itself, Neu \(row)")
                }
            }
        }

        // The newest reply the account's receipts cover: everything before it counts as read.
        var low = 0, high = count
        while low < high {
            let middle = (low + high + 1) / 2
            if try me.receiptsCover(replies[middle - 1], in: room, thread: root) { low = middle } else { high = middle - 1 }
        }
        // Every frame since the start, not this test's looks: a reply can stand there between two of them.
        let field = app.textViews["Antworten…"].firstMatch.frame
        XCTAssertGreaterThan(field.minY, 200, "\(what): no field under the list")
        let rests = trace.longestRest(from: app.frame.minY + 100, to: field.minY)
        XCTAssertFalse(rests.isEmpty, "\(what): the app traced no rows")
        let rest = { (number: Int) in rests[replies[number - 1]] ?? 0 }
        let named = { (numbers: [Int]) in numbers.map { "Neu \($0): \(rest($0)) ms" }.joined(separator: ", ") }
        note("\(what): rested on screen for less than a second: \(named((1...count).filter { 1..<1000 ~= rest($0) }))")
        // The app reads where the list has rested for 200 ms (`ChatOpeningWait.pause`); the trace can miss one frame of it.
        let unseen = low == 0 ? [] : (1...low).filter { rest($0) < 200 - 17 }
        note("\(what): read up to \(low) of \(count), of these without 200 ms of rest on screen: \(unseen.count); at the end on screen: \(range(last)); refused \(proxy.refusals)")
        if readsAll { return XCTAssertEqual(low, count, "\(what): the end did not read") }
        if low == 0 { XCTAssertTrue(button, "\(what): no way to the first new reply") }
        if fromTheFirst {
            XCTAssertFalse(button, "\(what): a way to a reply that is on screen")
            XCTAssertLessThan(low, count, "\(what): replies below the screen are read")
            // Not what is on screen at the end: once the app has read, the line "Neu" comes in above the first new
            // reply and moves the others down. The test sees half a row more or less than the app.
            let furthest = trace.furthestRest(of: replies, from: app.frame.minY + 100, to: field.minY)
            note("\(what): the list rested down to Neu \(furthest) with the first new reply in view")
            XCTAssertEqual(low, furthest, accuracy: 1, "\(what): rested down to Neu \(furthest), at the end on screen \(range(last))")
        }
        XCTAssertTrue(unseen.isEmpty, "\(what): read up to Neu \(low), of these on screen for less than 200 ms of rest: \(named(unseen))")
        if fromTheFirst, low < count {
            app.closeThread()
            sleep(3)
            return XCTAssertFalse(try me.receiptsCover(replies[low], in: room, thread: root), "\(what): leaving read more")
        }
        if low > 0 { return }
        app.closeThread()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        sleep(2)
        note("\(what): closed again, the row says: \(row.label)")
    }

    /// The order these tests are about came about. "setup": it did not, and the rest says nothing.
    private func checkHeld(_ marks: HeldPage, _ what: String, tapped: Date, filledIn: Date?) {
        func after(_ date: Date?) -> Double? { date?.timeIntervalSince(tapped) }
        func text(_ time: Double?) -> String { time.map { String(format: "%.1f s", $0) } ?? "never" }
        let asked = marks.asked.map { $0.timeIntervalSince(tapped) }, went = after(marks.went), came = after(filledIn)
        note("\(what): from the tap on: the marks' second page asked for at \(asked.map { text($0) }.joined(separator: ", ")), let go at \(text(went)); the replies on screen at \(text(came))")
        guard let first = asked.first, let went, let came else {
            return XCTFail("\(what): setup: page asked for \(asked.count) times, let go at \(text(went)), the replies on screen at \(text(came))")
        }
        XCTAssertLessThan(first, 0, "\(what): setup: the marks' second page was not on its way at the tap")
        XCTAssertEqual(asked.filter { $0 < went }.count, 1, "\(what): setup: the marks asked again while the page was held")
        XCTAssertTrue(marks.isUnchanged, "\(what): setup: the page did not come from the server")
        if marks.isLate {
            XCTAssertGreaterThan(went, came + 8, "\(what): setup: the marks were not late")
        } else {
            // The list comes 8 s after the tap.
            XCTAssertLessThan(went, 7.5, "\(what): setup: the marks were not in time")
        }
    }

    private func note(_ text: String) {
        XCTContext.runActivity(named: "list: \(text)") { _ in }
    }

    private func range(_ numbers: [Int]) -> String {
        guard let first = numbers.min(), let last = numbers.max() else { return "none of the new ones" }
        return "\(first)–\(last)"
    }

    /// Where the new replies between the bars stand, from one snapshot.
    private func places(_ app: XCUIApplication, _ label: String) -> [Int: CGFloat] {
        guard let root = try? app.snapshot() else { return [:] }
        var found: [Int: CGRect] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            if node.frame.minX >= XCUIApplication.threadMinX, node.frame.height > 0, node.frame.height < 160, node.frame.midY > root.frame.minY + 100, node.frame.midY < root.frame.maxY - 80 {
                for text in [node.label, node.value as? String ?? ""] {
                    // The text itself, not the stand-in that begins with the sender's name (`RowsOnScreen`).
                    if let match = text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: #/Neu (\d+) Liste \d+/#),
                       text.contains(label), let number = Int(match.1) { found[number] = node.frame }
                }
            }
            node.children.forEach(walk)
        }
        walk(root)
        return found.mapValues(\.minY)
    }

    /// The app goes through a proxy only when it signs in through it, and the next test must not
    /// inherit that session.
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
}

/// The second page of a thread's replies as the marks ask for it, held until the test lets it go; then the
/// server's own answer to the same request and account.
private final class HeldPage: @unchecked Sendable {
    let isLate: Bool
    private let lock = NSLock(), gate = DispatchSemaphore(value: 0)
    private var askedAt: [Date] = [], wentAt: Date?, failures = 0

    init(isLate: Bool) { self.isLate = isLate }

    /// Every time it was asked for, each one held, and when it was let go.
    var asked: [Date] { lock.withLock { askedAt } }
    var went: Date? { lock.withLock { wentAt } }
    var isUnchanged: Bool { lock.withLock { failures == 0 } }

    func hold(on proxy: CuttableProxy, server: TestServer, room: String, root: String) {
        func segment(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: .init(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? text
        }
        proxy.answer("/_matrix/client/v1/rooms/\(segment(room))/relations/\(segment(root))/m.thread?dir=b&limit=50&from=") { [self] request in
            lock.withLock { askedAt.append(Date()) }
            gate.wait()
            gate.signal() // for the next one
            if let json = Self.ask(server, request.path) { return .init(json: json) }
            lock.withLock { failures += 1 }
            return .init(status: 500)
        }
    }

    func letGo() {
        lock.withLock {
            guard wentAt == nil else { return }
            wentAt = Date()
            gate.signal()
        }
    }

    private static func ask(_ server: TestServer, _ path: String) -> [String: Any]? {
        guard let url = URL(string: server.base + path) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(server.token)", forHTTPHeaderField: "Authorization")
        let done = DispatchSemaphore(value: 0)
        var json: [String: Any]?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 { json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
            done.signal()
        }.resume()
        return done.wait(timeout: .now() + 20) == .success ? json : nil
    }
}

private extension XCUIApplication {
    /// Moves the list; positive: towards older replies.
    func drag(by points: CGFloat) {
        let start = coordinate(withNormalizedOffset: CGVector(dx: Self.threadMinX > 0 ? 0.7 : 0.5, dy: points > 0 ? 0.35 : 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }
}
