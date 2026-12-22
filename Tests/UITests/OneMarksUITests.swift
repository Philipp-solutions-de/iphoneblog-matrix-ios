import XCTest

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
        let room = try me.createRoom(name)
        try me.addChild(room, toSpace: try me.resolve("#one:localhost"), order: "z\(stamp)")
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
        // One look when the pill is on screen already: each one takes seconds.
        var swipes = 0
        while swipes < 6, !pill.isHittable { app.descendants(matching: .any)["one.roomBar"].firstMatch.swipeLeft(); swipes += 1 }
        attach(app, "thread-mention-closed-pill")
        pill.tap()
        XCTAssertTrue(app.textViews["Nachricht an #\(name)"].waitForExistence(timeout: 30), "the pill does not open its room")
        XCTAssertTrue(pill.exists && pill.isSelected, "the room's open pill shows no mention")
        attach(app, "thread-mention-open-pill")
    }
}
