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

    /// A new message with a reaction, an edit or a thread reply after it marks its room; a room
    /// read up to a thread reply stays unmarked; read on another device, the mark goes.
    func testAMessageBehindALaterEventMarksItsRoom() throws {
        TestApp.app().terminate()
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
            tiles.allElementsBoundByIndex.filter { $0.label.hasSuffix(", neu") }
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
