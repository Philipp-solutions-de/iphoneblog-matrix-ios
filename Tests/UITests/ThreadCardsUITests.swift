import XCTest

/// A message with a thread keeps its card in the channel after the app was closed (hub#198): the
/// SDK stores messages without the server's note about their thread, so from the second launch on
/// most cards were missing. A channel of its own, so no other test's threads are in it.
final class ThreadCardsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func cards(_ app: XCUIApplication) -> [String] {
        app.buttons.matching(identifier: "thread-row").allElementsBoundByIndex.map(\.label)
    }

    private func card(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS %@", text)).firstMatch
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
        // The old one lies a few screens up; the deleted one and the last message have no card.
        _ = try post("Alt \(stamp)", replies: 5)
        for n in 1...30 { try anna.send("Dazwischen \(n)", in: room) }
        let deleted = try post("Gelöscht \(stamp)", replies: 4)
        _ = try anna.redact(deleted, in: room)
        let root = try post("Neu \(stamp)", replies: 3)
        try anna.send("Ohne Thread \(stamp)", in: room)

        func open() -> XCUIApplication {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room], fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            return app
        }
        var app = open()
        XCTAssertTrue(card(app, "3 Antworten").waitForExistence(timeout: 60), "no card at the first opening")
        // To the old message and back, so the device holds the whole channel.
        for _ in 0..<12 where !card(app, "5 Antworten").exists { app.swipeDown(); sleep(1) }
        XCTAssertTrue(card(app, "5 Antworten").exists, "no card on the old message at the first opening")
        sleep(3) // the SDK writes its store
        app.terminate()

        app = open()
        XCTAssertTrue(card(app, "3 Antworten").waitForExistence(timeout: 30), "the card is gone after the app was closed: \(cards(app))")
        XCTAssertFalse(card(app, "4 Antworten").exists, "a card under a deleted message")
        XCTAssertEqual(cards(app).filter { !$0.contains("5 Antworten") }.count, 1, "cards: \(cards(app))")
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
        for n in 1...30 {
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
        for _ in 0..<4 { app.swipeDown(); sleep(1) }
        sleep(3) // the SDK writes its store
        app.terminate()

        app = open(["IPHONEBLOG_THREAD_LIST_LATE": "1"])
        for _ in 0..<2 { app.swipeDown(velocity: .slow); sleep(1) }
        let middle = app.windows.firstMatch.frame.height
        let lines = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'Zeile ' AND label ENDSWITH %@", "\(stamp)"))
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 10), "no message on screen")
        // The top line on screen, by its text: the rows are not in reading order in the tree.
        let shown = lines.allElementsBoundByIndex.map { (text: $0.label, y: $0.frame.minY) }
            .filter { $0.y > 180 && $0.y < middle - 200 }.sorted { $0.y < $1.y }
        let top = try XCTUnwrap(shown.first, "no message on screen"), before = cards(app).count
        attach(app, "late-cards-before")
        let line = app.otherElements.matching(NSPredicate(format: "label == %@", top.text)).firstMatch
        XCTAssertTrue(waitUntil(timeout: 40) { self.cards(app).count > before + 1 }, "the late cards did not come")
        sleep(2)
        attach(app, "late-cards-after")
        XCTAssertEqual(line.frame.minY, top.y, accuracy: 3, "the reader's message moved")
    }
}
