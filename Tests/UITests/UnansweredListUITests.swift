import XCTest

/// A thread with many new replies whose list the server does not give, or gives late: what nobody
/// has seen stays unread (C22, C23, C31). The marks know only that the thread has more.
final class UnansweredListUITests: XCTestCase {
    /// Every request for a thread's replies: the marks' and the threads list's.
    private let list = "/m.thread?"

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

    /// The reader goes up and back to the end themselves: that reads all (C31).
    func testTheReaderAtTheEndReadsAll() throws {
        try open("at the end by hand", prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, _ in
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

    /// Up by hand, then "Zum Ende springen": the reader's own way to the end as well (C31).
    func testTheButtonToTheEndReadsAll() throws {
        try open("to the end by the button", prepare: { $0.refuse(self.list) }, shown: { _ in }, touch: { app, _ in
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

    /// `count`: 80 are more than a screen shows, and more than one page of the thread.
    private func open(_ what: String, staysOpen: Bool = false, count: Int = 80, after: Int = 30, prepare: (CuttableProxy) -> Void, shown: (CuttableProxy) -> Void,
                      touch: ((XCUIApplication, CuttableProxy) -> Void)? = nil, stays: Bool = false, readsAll: Bool = false, fromTheFirst: Bool = false) throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], !base.isEmpty, let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let proxy = try newSession(through: base)
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let label = "Liste \(Int.random(in: 10000...99999))", trace = RowTrace()
        try XCUIApplication.makeOtherThread(me, anna, in: room)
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
            sleep(1)
            touched = self.places(app, label)
            places = touched
            note("\(what): after the touch on screen \(range(touched.keys.sorted()))")
        }
        while Date().timeIntervalSince(tapped) < 25 {
            let before = places
            places = self.places(app, label)
            let now = places.keys.sorted()
            if stays, let row = touched.keys.max(), let place = places[row], place != before[row] {
                note("\(what): \(String(format: "%.1f", Date().timeIntervalSince(tapped))) s: Neu \(row) at \(place), was at \(before[row] ?? 0)")
            }
            if now != last { note("\(what): \(String(format: "%.1f", Date().timeIntervalSince(tapped))) s: on screen \(range(now))") }
            last = now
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
            // The test sees half a row more or less than the app.
            XCTAssertEqual(low, last.last ?? 0, accuracy: 1, "\(what): on screen \(range(last))")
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

private extension XCUIApplication {
    /// Moves the list; positive: towards older replies.
    func drag(by points: CGFloat) {
        let start = coordinate(withNormalizedOffset: CGVector(dx: Self.threadMinX > 0 ? 0.7 : 0.5, dy: points > 0 ? 0.35 : 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }
}
