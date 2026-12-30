import XCTest

/// The "schreibt…" line shows everyone who types, by the name their messages show.
final class TypingLineUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    /// With a name: once the line has shown, it keeps its place with an invisible "schreibt…".
    private func line(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES '.*\\\\S +schreibt…'")).firstMatch
    }

    /// The line stands below the newest message, and a room with news opens above that.
    private func toEnd(_ app: XCUIApplication) {
        let jump = app.buttons["room.jumpToEnd"]
        guard jump.waitForExistence(timeout: 5) else { return }
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 10), "the room is not at its end")
    }

    private func start(_ room: String) -> [String: String] { ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room] }

    /// By a tap on the room's button, on the iPad in the Foyer's column: a start link starts the app anew.
    private func open(_ name: String, _ app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "(identifier == 'one-room' AND label BEGINSWITH %@) OR identifier == %@", name, "foyer.room.\(name)")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 60), "no button for \(name)")
        button.tap()
        XCTAssertTrue(app.textViews["Nachricht an #\(name)"].waitForExistence(timeout: 60), "\(name) did not open")
        toEnd(app)
    }

    /// Someone types already when the app starts.
    func testWhoTypedBeforeTheAppStartedShows() throws {
        let anna = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        defer { try? anna.setTyping(false, in: room); anna.signOut() }
        try anna.setTyping(true, in: room)
        let app = TestApp.launch(start(room), fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "the room did not open")
        toEnd(app)
        XCTAssertTrue(line(app).waitForExistence(timeout: 15), "no line for someone who typed before the app started")
        attach(app, "Vor-dem-Start")
        try anna.setTyping(false, in: room)
        XCTAssertTrue(line(app).waitForNonExistence(timeout: 15), "the line stays after the typing ended")
    }

    /// Someone types already when a room opens in the running app: for the first time, and again.
    func testWhoTypedBeforeTheRoomOpenedShows() throws {
        let anna = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let other = try XCTUnwrap(env["IPHONEBLOG_TEST_ROOM2"].flatMap { $0.isEmpty ? nil : $0 }, "no second room")
        defer { try? anna.setTyping(false, in: room); anna.signOut() }
        let app = TestApp.launch(start(other), fresh: true)
        XCTAssertTrue(app.textViews["Nachricht an #Raum 2"].waitForExistence(timeout: 120), "Raum 2 did not open")
        sleep(8) // the sync runs, so the typing comes while nobody listens to the room
        for time in ["first", "second"] {
            try anna.setTyping(true, in: room)
            sleep(3)
            open("Allgemein", app)
            XCTAssertTrue(line(app).waitForExistence(timeout: 15), "no line for someone who typed before the room opened the \(time) time")
            attach(app, "Vor-dem-Oeffnen-\(time)")
            try anna.setTyping(false, in: room)
            XCTAssertTrue(line(app).waitForNonExistence(timeout: 15), "the line stays after the typing ended")
            open("Raum 2", app)
        }
    }

    /// A new name while the room is open: the line has it as soon as the messages have it.
    func testTheLineTakesANewNameInTheOpenRoom() throws {
        let anna = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let old = try anna.displayName() ?? ""
        defer { try? anna.setTyping(false, in: room); try? anna.setDisplayName(old); anna.signOut() }
        let app = TestApp.launch(start(room), fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "the room did not open")
        toEnd(app)
        try anna.setTyping(true, in: room)
        XCTAssertTrue(line(app).waitForExistence(timeout: 30), "no typing line")
        try anna.setTyping(false, in: room)
        XCTAssertTrue(line(app).waitForNonExistence(timeout: 15), "the line stays after the typing ended")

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
