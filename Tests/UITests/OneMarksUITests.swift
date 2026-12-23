import XCTest

/// The marks of rooms whose newest event is no room message (hub#148).
///
/// A mention in a thread, where the room itself has nothing unread (hub#148): the red bubble on
/// the room's tile on the #one hub, and the mark on the room's pill, closed and open. That the
/// bubble stays over the launches is `testRowsTakeTheServersNewestMentionCounts` (unit test).
final class OneMarksUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testAThreadMentionShowsOnTheTileAndInTheRoomBar() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { [me, anna].forEach { $0.signOut() } }
        let stamp = Int(Date().timeIntervalSince1970)
        let name = "Fadenmarke \(stamp)"
        let room = try me.createRoom(name), space = try me.resolve("#one:localhost")
        // "c": right after Allgemein and Raum 2. Behind the rooms other tests leave ("z0" to "z7"),
        // the tile stood below the screen, where the hub's lazy grid does not build it.
        try me.addChild(room, toSpace: space, order: "c\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try anna.join(room)
        let root = try anna.send("Fadenstart", in: room)
        try me.readReceipt(root, in: room, thread: "main")
        try anna.send("Schau mal hier", in: room, mention: me.userID, thread: root)

        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"], fresh: true)
        let bubble = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS '1 Erwähnung'", "one.room.\(name)")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 60), "no bubble on the room's tile")

        // Another room first: the mark on the closed pill. Then the room itself: the open pill.
        app.buttons["one.room.Allgemein"].firstMatch.tap()
        let pill = app.buttons.matching(NSPredicate(format: "identifier == 'one-room' AND label == %@", name + ", Erwähnung")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 30), "the room's closed pill shows no mention")
        // Rooms other tests left behind can push the pill off the screen. Its frame says so;
        // `isHittable` fails the test there instead of answering false (DiscussionUITests, onScreen).
        let bar = app.descendants(matching: .any)["one.roomBar"].firstMatch
        // By the distance that is missing and held at the end: a flick goes past the pill.
        var drags = 0
        while drags < 6, !bar.frame.contains(pill.frame) {
            let way = max(-220, min(220, bar.frame.midX - pill.frame.midX))
            let start = bar.coordinate(withNormalizedOffset: CGVector(dx: way < 0 ? 0.8 : 0.3, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: way, dy: 0)),
                        withVelocity: .default, thenHoldForDuration: 0.2)
            drags += 1
        }
        XCTAssertTrue(bar.frame.contains(pill.frame), "the room bar does not scroll to the pill")
        attach(app, "thread-mention-closed-pill")
        pill.tap()
        XCTAssertTrue(app.textViews["Nachricht an #\(name)"].waitForExistence(timeout: 30), "the pill does not open its room")
        XCTAssertTrue(pill.exists && pill.isSelected, "the room's open pill shows no mention")
        attach(app, "thread-mention-open-pill")
    }

    /// A new message with a reaction, an edit or a thread reply after it marks its room; a room
    /// read up to a thread reply stays unmarked; read on another device, the mark goes.
    func testAMessageBehindALaterEventMarksItsRoom() throws {
        TestApp.app().terminate()
        try checkHiddenMessages()
    }

    /// The same when the app was open and saw every message arrive: then the SDK has counts of
    /// its own for these rooms, and its count for the room read up to a thread reply is wrong.
    func testTheSameMarksWhenTheAppSawTheMessagesArrive() throws {
        let app = TestApp.launch(Self.hub, fresh: true)
        XCTAssertTrue(app.buttons["one.room.Allgemein"].firstMatch.waitForExistence(timeout: 60), "no hub")
        try checkHiddenMessages()
    }

    private static let hub = ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"]

    private func checkHiddenMessages() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { [me, anna].forEach { $0.signOut() } }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve("#one:localhost")
        var news: [String: String] = [:]
        var rooms: [String: String] = [:]
        for kind in ["Reaktion", "Bearbeitet", "Antwort", "Gelesen"] {
            let room = try me.createRoom("\(kind) \(stamp)")
            try me.addChild(room, toSpace: space, order: "z\(stamp)")
            // Rooms left behind push the next try's tiles below the screen, where none is found.
            addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
            try anna.join(room)
            try me.readReceipt(try anna.send("Alt", in: room), in: room, thread: "main")
            let new = try anna.send("Neu", in: room)
            switch kind {
            case "Reaktion": _ = try anna.react("👍", to: new, in: room)
            case "Bearbeitet": _ = try anna.edit(new, in: room, to: "Neuer")
            case "Antwort": try anna.send("Eine Antwort", in: room, thread: new)
            default: try me.readReceipt(try anna.send("Eine Antwort", in: room, thread: new), in: room, thread: nil)
            }
            (rooms[kind], news[kind]) = (room, new)
        }

        let app = TestApp.launch(Self.hub, fresh: true)
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.' AND identifier ENDSWITH %@", " \(stamp)"))
        /// The kinds with a mark. One query for all rooms: each look at the hub takes seconds.
        func marked() -> [String] {
            tiles.allElementsBoundByIndex.filter { $0.label.contains(" ungelesen") }
                .map { $0.identifier.dropFirst("one.room.".count).split(separator: " ").first.map(String.init) ?? "" }.sorted()
        }
        var seen: [String] = []
        XCTAssertTrue(waitUntil(timeout: 40) { seen = marked(); return seen == ["Antwort", "Bearbeitet", "Reaktion"] },
                      "marked: \(seen)")
        attach(app, "hidden-messages")

        try me.readReceipt(XCTUnwrap(news["Reaktion"]), in: XCTUnwrap(rooms["Reaktion"]), thread: "main")
        XCTAssertTrue(waitUntil(timeout: 20) { seen = marked(); return seen == ["Antwort", "Bearbeitet"] },
                      "read on another device, marked: \(seen)")
    }
}
