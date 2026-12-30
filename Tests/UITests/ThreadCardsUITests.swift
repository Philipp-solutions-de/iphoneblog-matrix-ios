import XCTest

/// A message with a thread keeps its card in the channel after the app was closed (hub#198): the
/// SDK stores messages without the server's note about their thread, so from the second launch on
/// most cards were missing. A channel of its own, so no other test's threads are in it.
final class ThreadCardsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The cards' labels, all or only those whose top edge lies in `area`: the table also names
    /// cards that are far off the screen.
    private func cards(_ app: XCUIApplication, in area: ClosedRange<CGFloat>? = nil) -> [String] {
        // From one look at the screen: a query's elements can be gone before they are read.
        var found: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.identifier == "thread-row", area?.contains(node.frame.minY) ?? true { found.append(node.label) }
            node.children.forEach(walk)
        }
        if let screen = try? app.snapshot() { walk(screen) }
        return found
    }

    private func card(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS %@", text)).firstMatch
    }

    /// Every text on screen, for a failed test's message.
    private func onScreen(_ app: XCUIApplication) -> [String] {
        guard let screen = try? app.snapshot() else { return ["no snapshot"] }
        var found: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.children.isEmpty, !node.label.isEmpty { found.append(String(node.label.prefix(40))) }
            node.children.forEach(walk)
        }
        walk(screen)
        return found
    }

    /// Each "Zeile n" in the tree and its top edge, from one look at the screen.
    private func lines(_ app: XCUIApplication, _ stamp: Int) throws -> [String: CGFloat] {
        var found: [String: CGRect] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            let text = node.label + " " + (node.value as? String ?? "")
            // The smallest element that names it: the text, not the row or the list around it.
            if text.components(separatedBy: "Zeile ").count == 2, node.frame.height > 0,
               let range = text.range(of: "Zeile [0-9]+ \(stamp)", options: .regularExpression),
               node.frame.height < found[String(text[range])]?.height ?? .infinity {
                found[String(text[range])] = node.frame
            }
            node.children.forEach(walk)
        }
        walk(try app.snapshot())
        return found.mapValues(\.minY)
    }

    func testThreadCardsStayWhenTheAppIsOpenedAgain() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let stamp = Int.random(in: 10000...99999)
        let room = try me.createRoom("Karten \(stamp)")
        try me.addChild(room, toSpace: space, order: "zz\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try anna.join(room)
        func post(_ text: String, replies: Int) throws -> String {
            let root = try anna.send(text, in: room)
            for n in 0..<replies { try (n.isMultiple(of: 2) ? me : anna).send("Antwort \(n)", in: room, thread: root) }
            return root
        }
        // The old one lies a few screens up. A deleted first message keeps its card for the
        // replies left; a thread whose replies are all deleted and the last message have none.
        _ = try post("Alt \(stamp)", replies: 5)
        for n in 1...30 { try anna.send("Dazwischen \(n)", in: room) }
        let deleted = try post("Gelöscht \(stamp)", replies: 2)
        _ = try anna.redact(deleted, in: room)
        let emptied = try anna.send("Leer \(stamp)", in: room)
        _ = try me.redact(me.send("Antwort weg", in: room, thread: emptied), in: room)
        let root = try post("Neu \(stamp)", replies: 3)
        try anna.send("Ohne Thread \(stamp)", in: room)

        func open() -> XCUIApplication {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room], fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            return app
        }
        var app = open()
        XCTAssertTrue(card(app, "3 Antworten").waitForExistence(timeout: 60), "no card at the first opening")
        XCTAssertTrue(card(app, "2 Antworten").waitForExistence(timeout: 10), "no card under the deleted message at the first opening")
        attach(app, "thread-cards-first")
        // To the old message and back, so the device holds the whole channel.
        for _ in 0..<12 where !card(app, "5 Antworten").exists { app.swipeDown(); sleep(1) }
        XCTAssertTrue(card(app, "5 Antworten").exists, "no card on the old message at the first opening")
        sleep(3) // the SDK writes its store
        app.terminate()

        app = open()
        XCTAssertTrue(card(app, "3 Antworten").waitForExistence(timeout: 30), "the card is gone after the app was closed: \(cards(app))")
        XCTAssertTrue(card(app, "2 Antworten").waitForExistence(timeout: 10), "the deleted message lost its card: \(cards(app))")
        // The SDK now and then still reports the thread whose only reply was deleted. Its card says
        // "1 Antwort" until the server has answered, then "Noch keine Antworten", as before this
        // list. The list itself gives it no card.
        func counting() -> [String] { cards(app).filter { !$0.contains("5 Antworten") && !$0.contains("Noch keine Antworten") } }
        for _ in 0..<15 where counting().count != 2 { sleep(1) }
        XCTAssertEqual(counting().count, 2, "a card counts deleted replies: \(cards(app))")
        attach(app, "thread-cards-again")

        // A new reply: the card counts it.
        try anna.send("Noch eine", in: room, thread: root)
        XCTAssertTrue(card(app, "4 Antworten").waitForExistence(timeout: 30), "the card does not count a new reply: \(cards(app))")

        for _ in 0..<12 where !card(app, "5 Antworten").exists { app.swipeDown(); sleep(1) }
        XCTAssertTrue(card(app, "5 Antworten").waitForExistence(timeout: 15), "no card on the old message after the app was closed: \(cards(app))")
        attach(app, "thread-cards-old")
    }

    /// The first start after an update: the device has the messages, the list of threads comes
    /// later. The reader, a few screens up, keeps their place while the cards appear. Their message gets a
    /// card itself, or it does not: the test brings about the one or the other.
    func testLateCardsDoNotMoveTheReader() throws { try lateCardsReadEverySecond(own: true) }
    func testLateCardsDoNotMoveAReaderWithoutACard() throws { try lateCardsReadEverySecond(own: false) }

    /// The same, but nothing reads the screen from before the cards come until the end (ios#566): every
    /// slip came shortly after the test had read it. One reading before the list of threads comes, one at
    /// the end; the recording shows when.
    func testLateCardsDoNotMoveTheReaderWhileNobodyLooks() throws { try lateCardsReadOnlyAtTheEnds(own: true, readingInTheMiddle: false) }
    func testLateCardsDoNotMoveAReaderWithoutACardWhileNobodyLooks() throws { try lateCardsReadOnlyAtTheEnds(own: false, readingInTheMiddle: false) }

    /// The same with one reading in the middle, 2.5 s after the cards came: if only this
    /// one slips, reading the screen is what moves the list (ios#566, ios#555).
    func testLateCardsDoNotMoveTheReaderWithOneLookInTheMiddle() throws { try lateCardsReadOnlyAtTheEnds(own: true, readingInTheMiddle: true) }
    func testLateCardsDoNotMoveAReaderWithoutACardWithOneLookInTheMiddle() throws { try lateCardsReadOnlyAtTheEnds(own: false, readingInTheMiddle: true) }

    private func lateCardsReadEverySecond(own: Bool) throws {
        let (app, stamp, list, _, reader, what) = try openWithLateCards(own: own)
        XCTAssertEqual(cards(app, in: 180...650), [], "\(Self.void)the cards came before the test looked for them")
        attach(app, "late-cards-before")
        list.give()
        XCTAssertTrue(waitUntil(timeout: 40) { self.cards(app, in: 180...650).count > 1 }, "\(Self.void)the late cards did not come")
        let came = Date()
        print("late cards: came at \(Int(came.timeIntervalSince1970 * 1000))")
        sleep(2)
        attach(app, "late-cards-after")
        // One reading a second, also after a good one: the list can slip seconds later (#566).
        var readings: [String] = [], moves = 0, unread = 0
        for number in 1...8 {
            let begun = Date()
            let time = String(format: "%.1f s", begun.timeIntervalSince(came))
            do {
                let move = try rows(app, stamp).move(of: reader)
                readings.append("\(number) at \(time): \(move ?? "in place")")
                if move != nil {
                    moves += 1
                    if moves == 1 { attach(app, "late-cards-moved") }
                }
            } catch {
                unread += 1
                readings.append("\(number) at \(time): not read, \(error.localizedDescription)")
            }
            Thread.sleep(forTimeInterval: max(0, 1 - Date().timeIntervalSince(begun)))
        }
        let report = "\(what); seconds after the cards came: " + readings.joined(separator: "; ")
        print("late cards: \(report)")
        XCTAssertEqual(moves, 0, "the reader's message moved; \(report)")
        XCTAssertLessThan(unread, 8, "the screen could not be read; \(report)")
    }

    private func lateCardsReadOnlyAtTheEnds(own: Bool, readingInTheMiddle: Bool) throws {
        let (app, stamp, list, trace, reader, what) = try openWithLateCards(own: own)
        // The cards make rows taller, so they come when the app draws the resting list anew. The trace says
        // that without a look at the screen.
        let before = trace.size, released = Date()
        list.give()
        XCTAssertTrue(waitUntil(timeout: 40) { trace.size > before }, "\(Self.void)the late cards did not come")
        let came = Date()
        // The slips came up to 3.5 s after the cards.
        if readingInTheMiddle {
            Thread.sleep(forTimeInterval: 2.5)
            _ = try? rows(app, stamp)
        }
        Thread.sleep(forTimeInterval: max(0, 15 - Date().timeIntervalSince(came)))
        let place = try rows(app, stamp), move = place.move(of: reader)
        attach(app, readingInTheMiddle ? "late-cards-one-look" : "late-cards-nobody-looked")
        let report = String(format: "the cards came %.1f s after the test let them, read %.1f s after that, ", came.timeIntervalSince(released), Date().timeIntervalSince(came)) + (move ?? "in place")
        print("late cards, \(readingInTheMiddle ? "one look in the middle" : "nobody looking"): \(what); \(report)")
        XCTAssertNil(move, "the reader's message moved; \(what); \(report)")
        XCTAssertFalse(place.cards.isEmpty || cards(app, in: 180...650).isEmpty, "\(Self.void)the late cards did not come")
    }

    /// Moves the list and lets go at rest; positive: towards older messages.
    private func drag(_ app: XCUIApplication, by points: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: RedDotsRig.isPad ? 0.7 : 0.5, dy: points > 0 ? 0.35 : 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Begins the message of a try whose set-up was not met: it says nothing about the list.
    private static let void = "void: "

    /// Three messages in a row get a card, the next three none, and so on.
    private static func getsCard(_ line: Int) -> Bool { ((line - 1) / 3).isMultiple(of: 2) }

    private func rows(_ app: XCUIApplication, _ stamp: Int) throws -> RowsOnScreen {
        RowsOnScreen(try app.snapshot(), "Zeile", stamp)
    }

    /// The rows once two looks in a row say the same: the list rests, and the cells are where they are drawn.
    private func restingRows(_ app: XCUIApplication, _ stamp: Int) throws -> RowsOnScreen {
        var last = try rows(app, stamp)
        for _ in 0..<5 {
            let now = try rows(app, stamp)
            if now.isSame(as: last) { return now }
            last = now
        }
        XCTFail("\(Self.void)the list does not come to rest")
        return last
    }

    /// A room of 60 messages, half of them with a thread, scrolled up until the reader's message is one
    /// that gets a card (`own`) or one that does not, and the app started again without its list of
    /// threads.
    /// `list`: brings the list of threads, once the test has looked. `trace`: grows when a row moves.
    /// `reader`: the message the app has to keep in its place.
    private func openWithLateCards(own: Bool) throws -> (app: XCUIApplication, stamp: Int, list: TestSignal, trace: RowTrace, reader: RowsOnScreen.Row, what: String) {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let stamp = Int.random(in: 10000...99999), count = 60
        let room = try me.createRoom("Karten spät \(stamp)")
        try me.addChild(room, toSpace: space, order: "zz\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try anna.join(room)
        var lines: [String] = []
        for n in 1...count {
            let root = try anna.send("Zeile \(n) \(stamp)", in: room)
            lines.append("\(n)=\(root)")
            if Self.getsCard(n) { try me.send("Antwort", in: room, thread: root) }
        }
        print("late cards: rows \(lines.joined(separator: " "))")
        func open(_ more: [String: String] = [:]) -> XCUIApplication {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room].merging(more) { $1 }, fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            return app
        }
        var app = open()
        XCTAssertTrue(card(app, "1 Antwort").waitForExistence(timeout: 60), "no card at the first opening")
        for _ in 0..<6 { app.swipeDown(); sleep(1) }
        sleep(3) // the SDK writes its store
        app.terminate()

        // Where the app drew each row, at every frame that moved one (ChatRowTrace): kept with the
        // result, beside the times the test saw, all in milliseconds since 1970.
        let trace = RowTrace()
        addTeardownBlock {
            let text = (try? String(contentsOfFile: trace.path, encoding: .utf8)) ?? "no trace"
            let attachment = XCTAttachment(string: text)
            attachment.name = "late-cards-rows"
            attachment.lifetime = .keepAlways
            self.add(attachment)
        }
        let list = TestSignal(), launched = Date()
        print("late cards: launched at \(Int(launched.timeIntervalSince1970 * 1000))")
        app = open(["IPHONEBLOG_THREAD_LIST_LATE": list.path, "IPHONEBLOG_ROW_TRACE": trace.path])
        app.swipeDown(velocity: .slow)
        sleep(1)
        // Now by hand, without a fling, to the nearest message of the wanted kind, the middle one of its
        // three. Its top goes a third of a row below the line, so there is no doubt which one the app keeps.
        // Not to the first messages: the room's start would stop the list short of it.
        var place = try restingRows(app, stamp), reader = try XCTUnwrap(place.reader, "no message at the top of the screen")
        for _ in 0..<2 {
            let height = reader.bottom - reader.top, below = reader.top - place.line
            if Self.getsCard(reader.number) == own, below > 4, below < height - 4 { break }
            let goal = try XCTUnwrap((7...count).filter { Self.getsCard($0) == own && ($0 - 1) % 3 == 1 }.min { abs($0 - reader.number) < abs($1 - reader.number) })
            let way = CGFloat(reader.number - goal) * height + height / 3 - below
            drag(app, by: way + (way > 0 ? 10 : -10)) // the list follows a finger only after 10 points
            sleep(1)
            place = try restingRows(app, stamp)
            reader = try XCTUnwrap(place.reader, "no message at the top of the screen")
        }
        let what = "the reader at Zeile \(reader.number), \(Self.getsCard(reader.number) ? "with a card of its own" : "without a card"), "
            + "\(Int((reader.top - place.line).rounded())) pt below the line at \(Int(place.line.rounded())) pt"
        print("late cards: \(what)")
        XCTAssertEqual(Self.getsCard(reader.number), own, "\(Self.void)not where the test wants to read: \(what)")
        // The look that says where the reader's message is has to be from before the cards. What it shows says
        // that, not the clock: no card on it, though messages on it get one later.
        let later = place.rows.drop { $0.number < reader.number }.prefix(6).map(\.number).filter(Self.getsCard)
        print("late cards: at the first look cards on \(place.cards), later also on \(later)")
        XCTAssertFalse(later.isEmpty, "\(Self.void)no message on screen gets a card later: \(what)")
        XCTAssertEqual(place.cards, [], "\(Self.void)the cards came before the first look: \(what)")
        print(String(format: "late cards: looked %.1f s after the launch began", Date().timeIntervalSince(launched)))
        return (app, stamp, list, trace, reader, what)
    }

    /// Card and dot belong together (hub#198, ios#551, C2): after a restart both are there, though
    /// nobody has opened the thread, and reading the room does not take the dot away (C12).
    func testC2AfterARestartTheCardHasItsDot() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let stamp = Int.random(in: 10000...99999)
        let room = try me.createRoom("Karten neu \(stamp)")
        try me.addChild(room, toSpace: space, order: "zz\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try anna.join(room)
        let root = try anna.send("Frage \(stamp)", in: room)
        for n in 1...3 { try anna.send("Antwort \(n)", in: room, thread: root) }
        try anna.send("Danach \(stamp)", in: room)

        for time in ["first", "again"] {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room], fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            let new = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '3 Antworten' AND label CONTAINS ', neu'")).firstMatch
            XCTAssertTrue(new.waitForExistence(timeout: 60), "\(time): no card with a dot: \(cards(app))")
            attach(app, "thread-card-dot-\(time)")
            sleep(3) // the SDK writes its store
            app.terminate()
        }
    }

    /// Late cards make the rows taller while the room stands at its first new message (C19): that
    /// one stays on screen, with many new messages below it and with few, where the list is at
    /// its end and every card pushes it up. The iPad shows more rows at once: more read messages stand
    /// above, so the list is longer than its screen too, and the space ends at the input field.
    func testC19LateCardsLeaveTheFirstNewMessageInPlace() throws {
        let isPad = RedDotsRig.isPad, old = isPad ? 40 : 10
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        // On the iPhone 12 new ones just fit before their cards come, and no longer with them (#632).
        for news in isPad ? [8, 18] : [8, 18, 12] {
            let stamp = Int.random(in: 10000...99999)
            let room = try me.createRoom("Karten Anfang \(stamp)")
            try me.addChild(room, toSpace: space, order: "zz\(stamp)")
            // Left again: its new threads would stand above every read one in Für dich, in the tests after this.
            addTeardownBlock { try? me.removeChild(room, fromSpace: space); try? me.leave(room) }
            try anna.join(room)
            var read = ""
            for n in 1...old { read = try anna.send("Zeile \(n) \(stamp)", in: room) }
            var threads: [(root: String, reply: String)] = []
            for n in (old + 1)...(old + news) {
                let root = try anna.send("Zeile \(n) \(stamp)", in: room)
                threads.append((root, try anna.send("Antwort", in: room, thread: root)))
            }
            try me.readReceipt(read, in: room, thread: nil)

            // The device gets the messages, and nobody opens the room.
            var app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou"], fresh: true)
            XCTAssertTrue(app.tab("Für dich").waitForExistence(timeout: 120), "not signed in")
            sleep(10)
            app.terminate()

            let list = TestSignal()
            app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room, "IPHONEBLOG_READ_START": "1",
                                  "IPHONEBLOG_READ_START_WAIT": "40", "IPHONEBLOG_THREAD_LIST_LATE": list.path], fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            let first = "Zeile \(old + 1) \(stamp)"
            let field = app.buttons["room-send_button"].frame.minY
            let lowest: CGFloat = isPad ? field : 600, area: ClosedRange<CGFloat> = 100...(isPad ? field : 700)
            var before: CGFloat?
            XCTAssertTrue(waitUntil(timeout: 40) {
                let last = before
                before = try? self.lines(app, stamp)[first]
                // The iPad: twice at the same place, so it is not on its way there any more.
                return before.map { $0 > 100 && $0 < lowest && (!isPad || $0 == last) } ?? false
            }, "\(news) new: the room does not open at the first one: \((try? lines(app, stamp)) ?? [:])")
            XCTAssertEqual(cards(app, in: area), [], "\(news) new: the list came before the test looked")
            attach(app, "late-cards-start-\(news)-before")
            list.give()
            XCTAssertTrue(waitUntil(timeout: 40) { self.cards(app, in: area).count > 1 }, "the late cards did not come")
            sleep(2)
            attach(app, "late-cards-start-\(news)-after")
            // Nobody opened a thread: every one is still new, also where the cards moved the list (#632).
            let shown = cards(app)
            XCTAssertFalse(shown.isEmpty, "\(news) new: no cards on screen")
            XCTAssertEqual(shown.filter { !$0.contains(", neu,") }, [], "\(news) new: not all threads are still new")
            for (n, thread) in threads.enumerated() {
                XCTAssertFalse(try me.receiptsCover(thread.reply, in: room, thread: thread.root),
                               "\(news) new: the reply to line \(old + 1 + n) counts as read, nobody opened it")
            }
            let after = try XCTUnwrap(try lines(app, stamp)[first], "\(news) new: the first new message has left the screen")
            // The iPad's room begins at 110; its first new message stands lower, and cards only push it up.
            let inPlace = isPad ? after > 110 && after < field && after <= (before ?? 0) + 1 : after > 90 && after < 300
            XCTAssertTrue(inPlace, "\(news) new: the first new message went from \(before ?? 0) to \(after)")
            app.terminate()
        }
    }
}
