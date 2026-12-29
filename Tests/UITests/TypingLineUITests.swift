import XCTest

/// The "schreibt…" line shows everyone who types, by the name their messages show.
final class TypingLineUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func line(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'schreibt…'")).firstMatch
    }

    private func start(_ room: String) -> [String: String] { ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room] }

    /// Someone types already when the app starts, and when a room is opened for the first time.
    func testWhoTypedBeforeTheRoomOpenedShows() throws {
        let anna = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        defer { try? anna.setTyping(false, in: room); anna.signOut() }

        try anna.setTyping(true, in: room)
        let app = TestApp.launch(start(room), fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(line(app).waitForExistence(timeout: 15), "no line for someone who typed before the app started")
        attach(app, "Vor-dem-Start")
        try anna.setTyping(false, in: room)
        XCTAssertTrue(line(app).waitForNonExistence(timeout: 15), "the line stays after the typing ended")

        let again = TestApp.launch(["IPHONEBLOG_START_TAB": "me"], fresh: true)
        XCTAssertTrue(again.tabBars.firstMatch.waitForExistence(timeout: 60))
        sleep(8) // the sync runs, so the typing comes while no room listens
        try anna.setTyping(true, in: room)
        sleep(3)
        SharedApp.open(again, start: start(room))
        XCTAssertTrue(again.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 60), "the room did not open")
        XCTAssertTrue(line(again).waitForExistence(timeout: 15), "no line for someone who typed before the room opened")
        attach(again, "Vor-dem-Oeffnen")
    }

    /// A new name while the room is open: the line has it as soon as the messages have it.
    func testTheLineTakesANewNameInTheOpenRoom() throws {
        let anna = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let old = try anna.displayName() ?? ""
        defer { try? anna.setTyping(false, in: room); try? anna.setDisplayName(old); anna.signOut() }
        let app = TestApp.launch(start(room), fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "the room did not open")
        try anna.setTyping(true, in: room)
        XCTAssertTrue(line(app).waitForExistence(timeout: 30), "no typing line")
        try anna.setTyping(false, in: room)
        XCTAssertTrue(line(app).waitForNonExistence(timeout: 15))

        let new = "Neu \(Int(Date().timeIntervalSince1970))"
        try anna.setDisplayName(new, andWaitIn: room)
        _ = try anna.send("Mit neuem Namen", in: room)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", new)).firstMatch.waitForExistence(timeout: 30),
                      "the message does not show the new name")
        try anna.setTyping(true, in: room)
        XCTAssertTrue(line(app).waitForExistence(timeout: 30), "no typing line")
        attach(app, "Neuer-Name")
        XCTAssertEqual(line(app).label, "\(new) schreibt…")
    }
}
