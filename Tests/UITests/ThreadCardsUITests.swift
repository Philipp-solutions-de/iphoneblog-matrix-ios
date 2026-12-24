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
    /// later. The reader, a few screens up, keeps their place while the cards appear.
    func testLateCardsDoNotMoveTheReader() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let stamp = Int.random(in: 10000...99999)
        let room = try me.createRoom("Karten spät \(stamp)")
        try me.addChild(room, toSpace: space, order: "zz\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try anna.join(room)
        for n in 1...44 {
            let root = try anna.send("Zeile \(n) \(stamp)", in: room)
            if n.isMultiple(of: 2) { try me.send("Antwort", in: room, thread: root) }
        }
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

        app = open(["IPHONEBLOG_THREAD_LIST_LATE": "1"])
        for _ in 0..<2 { app.swipeDown(velocity: .slow); sleep(1) }
        // The app holds the first message below the bar; which of the top three that is depends on
        // where the scrolling stopped. All that grew below them pushes them off without the hold.
        let top = try lines(app, stamp).filter { $0.value > 100 && $0.value < 210 }
        XCTAssertFalse(top.isEmpty, "no message at the top of the screen")
        XCTAssertEqual(cards(app, in: 180...650), [], "the list came before the test looked")
        attach(app, "late-cards-before")
        XCTAssertTrue(waitUntil(timeout: 40) { self.cards(app, in: 180...650).count > 1 }, "the late cards did not come")
        sleep(2)
        attach(app, "late-cards-after")
        var after: [String: CGFloat] = [:], unread: Error?
        let stayed = waitUntil(timeout: 5) {
            do { after = try self.lines(app, stamp); unread = nil } catch { unread = error }
            return top.contains { name, y in after[name].map { abs($0 - y) < 3 } ?? false }
        }
        // Not to be told as a move: the screen could not be read.
        if let unread { XCTFail("the screen could not be read: \(unread)") }
        XCTAssertTrue(stayed, "the reader's messages moved: \(top) are now at \(after); cards: \(cards(app)); on screen: \(onScreen(app))")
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
    /// its end and every card pushes it up.
    func testC19LateCardsLeaveTheFirstNewMessageInPlace() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        for news in [8, 18] {
            let stamp = Int.random(in: 10000...99999)
            let room = try me.createRoom("Karten Anfang \(stamp)")
            try me.addChild(room, toSpace: space, order: "zz\(stamp)")
            addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
            try anna.join(room)
            var read = ""
            for n in 1...10 { read = try anna.send("Zeile \(n) \(stamp)", in: room) }
            for n in 11...(10 + news) {
                let root = try anna.send("Zeile \(n) \(stamp)", in: room)
                try anna.send("Antwort", in: room, thread: root)
            }
            try me.readReceipt(read, in: room, thread: nil)

            // The device gets the messages, and nobody opens the room.
            var app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou"], fresh: true)
            XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in")
            sleep(10)
            app.terminate()

            app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room, "IPHONEBLOG_READ_START": "1",
                                  "IPHONEBLOG_READ_START_WAIT": "40", "IPHONEBLOG_THREAD_LIST_LATE": "1"], fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            let first = "Zeile 11 \(stamp)"
            var before: CGFloat?
            XCTAssertTrue(waitUntil(timeout: 40) { before = try? self.lines(app, stamp)[first]; return before.map { $0 > 100 && $0 < 600 } ?? false },
                          "\(news) new: the room does not open at the first one: \((try? lines(app, stamp)) ?? [:])")
            XCTAssertEqual(cards(app, in: 100...700), [], "\(news) new: the list came before the test looked")
            attach(app, "late-cards-start-\(news)-before")
            XCTAssertTrue(waitUntil(timeout: 40) { self.cards(app, in: 100...700).count > 1 }, "the late cards did not come")
            sleep(2)
            attach(app, "late-cards-start-\(news)-after")
            let after = try XCTUnwrap(try lines(app, stamp)[first], "\(news) new: the first new message has left the screen")
            XCTAssertTrue(after > 90 && after < 300, "\(news) new: the first new message went from \(before ?? 0) to \(after)")
            app.terminate()
        }
    }
}
