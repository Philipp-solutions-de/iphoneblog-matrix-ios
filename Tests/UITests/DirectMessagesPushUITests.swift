import XCTest

/// A tap on a notification of direct messages (ios#659), on iPhone and iPad, against
/// `DirectMessagesStub`: it opens what it was for, or says that it cannot. Never another room: a
/// reader who writes there writes to everyone.
final class DirectMessagesPushUITests: DirectMessagesTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
    }

    private let text = "Magst du mir von deinem Garten erzählen?"
    private var rig: RedDotsRig!
    private var stub: DirectMessagesStub!
    private var proxy: CuttableProxy!

    private func stage(enabled: Bool = true) throws {
        rig = try RedDotsRig(self, room: "Direkt")
        try rig.member.readToNewest(in: rig.room)
        proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { [proxy] in proxy?.stop() }
        stub = DirectMessagesStub(rig, enabled: enabled)
        stub.attach(to: proxy)
    }

    /// The app, started by a tap on a push for `room`, or with the push tapped `after` seconds.
    private func launch(tapping room: String, isRequest: Bool, after seconds: Int? = nil) throws -> XCUIApplication {
        var push: [String: Any] = ["room_id": room, "event_id": "$event"]
        if isRequest { push["request"] = true }
        var place = ["IPHONEBLOG_EXPOSE_BADGES": "1"]
        place["IPHONEBLOG_TAP_PUSH"] = String(data: try JSONSerialization.data(withJSONObject: push), encoding: .utf8)
        place["IPHONEBLOG_TAP_PUSH_AFTER"] = seconds.map(String.init)
        return rig.launch(through: proxy, extra: place)
    }

    /// The composer of the room the app stands in; on the iPad a room is always open in the Foyer.
    private func composer(_ app: XCUIApplication) -> XCUIElement { app.textViews["room-message_composer"].firstMatch }

    private func expectNotice(_ words: String, _ app: XCUIApplication) {
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 120), "no word that it cannot be opened")
    }

    func testAPushForARequestOpensTheRequest() throws {
        try stage()
        let app = try launch(tapping: try stub.ask(text), isRequest: true)
        let request = app.staticTexts["request.text"]
        XCTAssertTrue(request.waitForExistence(timeout: 120), "the request does not open")
        XCTAssertEqual(request.label, text)
        XCTAssertFalse(composer(app).exists, "a room to write in is open")
        attach(app, "dm-push-request")
        expectBadges(app, "foryou=0 icon=0", "seen")
        backToList(app)
        XCTAssertTrue(find(app, "conversations.requests").waitForExistence(timeout: 20), "it does not lie over \"Direkt\"")
    }

    /// Turned on while the app was running (ios#656): the last it heard was off.
    func testAPushForARequestAsksAgainWhetherTheyAreOn() throws {
        try stage(enabled: false)
        let room = try stub.ask(text)
        let app = try launch(tapping: room, isRequest: true, after: 60)
        XCTAssertTrue(waitUntil(timeout: 50) { !self.stub.asked.isEmpty }, "the app did not ask before the tap: the test proves nothing")
        stub.word = .on
        XCTAssertTrue(app.staticTexts["request.text"].waitForExistence(timeout: 120), "the request does not open")
    }

    func testAPushForARequestThatIsGoneSaysSo() throws {
        try stage()
        let room = try stub.ask(text)
        try stub.dropRequests()
        let app = try launch(tapping: room, isRequest: true)
        expectNotice("nicht mehr offen", app)
        XCTAssertFalse(composer(app).exists, "a room to write in is open")
        attach(app, "dm-push-gone")
    }

    /// Accepted on another device, and this one has not looked since.
    func testAPushForAConversationOpensItAndNoRoom() throws {
        try stage()
        let room = try stub.haveConversation(text)
        try rig.anna.send("Schau mal", in: room)
        let app = try launch(tapping: room, isRequest: false)
        let title = find(app, "conversation.title")
        XCTAssertTrue(title.waitForExistence(timeout: 120), "the conversation does not open")
        XCTAssertTrue(title.label.contains(try XCTUnwrap(rig.anna.displayName())), title.label)
        attach(app, "dm-push-conversation")
    }

    /// A room this account is not in, or no longer.
    func testAPushForARoomThatCannotBeOpenedOpensNoOther() throws {
        try stage()
        let app = try launch(tapping: "!nowhere:localhost", isRequest: false)
        expectNotice("Diesen Raum kannst du nicht öffnen", app)
        if !isWide(app) { XCTAssertFalse(composer(app).exists, "another room is open") }
        attach(app, "push-no-room")
    }
}
