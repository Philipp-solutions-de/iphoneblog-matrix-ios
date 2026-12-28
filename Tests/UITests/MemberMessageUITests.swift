import XCTest

/// Writing to a member from the sheet that a tap on their name opens (hub#241), on iPhone and iPad,
/// against `DirectMessagesStub`. The sheet is for those who may remove someone; everyone else gets the
/// profile at once (DirectMessagesUITests).
final class MemberMessageUITests: DirectMessagesTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
    }

    private let text = "Magst du mir von deinem Garten erzählen?"
    private var rig: RedDotsRig!
    private var stub: DirectMessagesStub!

    /// The app in a room the member moderates, with one message of the other one.
    private func launch(enabled: Bool = true) throws -> XCUIApplication {
        rig = try RedDotsRig(self, room: "Direkt")
        let owner = try TestServer.signIn(1)
        addTeardownBlock { owner.signOut() }
        try owner.makeModerator(rig.member.userID, in: rig.room)
        try rig.anna.send("Moin zusammen", in: rig.room)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        stub = DirectMessagesStub(rig, enabled: enabled)
        stub.attach(to: proxy)
        let app = rig.launch(inRoom: true, through: proxy, extra: ["IPHONEBLOG_EXPOSE_BADGES": "1"])
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "the room does not open")
        XCTAssertTrue(waitUntil(timeout: 60) { !self.stub.asked.isEmpty }, "the app did not ask whether they are on")
        return app
    }

    private func openSheet(_ app: XCUIApplication) {
        let name = find(app, "row.senderName")
        XCTAssertTrue(name.waitForExistence(timeout: 60), "no message of the other one")
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Profil ansehen"].waitForExistence(timeout: 20), "no member sheet")
    }

    private func message(_ app: XCUIApplication) -> XCUIElement { app.buttons["member.message"] }

    func testTheSheetOfAMemberLeadsToTheRequestAndThenToTheConversation() throws {
        let app = try launch(), field = find(app, "request.field")
        openSheet(app)
        XCTAssertTrue(message(app).waitForExistence(timeout: 20), "the sheet offers no message")
        XCTAssertEqual(message(app).label, "Kontaktanfrage senden…")
        attach(app, "member-sheet-ask")
        message(app).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the request does not open")
        attach(app, "member-sheet-request")
        // Back out of it: in the room, not on the profile.
        app.buttons["request.cancel"].tap()
        XCTAssertTrue(waitUntil(timeout: 10) { !field.exists && !app.buttons["profile.block"].exists }, "a sheet is still open")

        openSheet(app)
        XCTAssertTrue(message(app).waitForExistence(timeout: 20))
        message(app).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(text)
        app.buttons["request.send"].tap()
        XCTAssertTrue(waitUntil(timeout: 20) { !field.exists }, "the sheet stays open")
        XCTAssertEqual(stub.texts, [text])

        _ = try stub.otherAccepts()
        // The sheet asks once as it opens; the yes needs a moment to get here.
        XCTAssertTrue(waitUntil(timeout: 60) {
            self.openSheet(app)
            if self.message(app).waitForExistence(timeout: 10), self.message(app).label == "Direktnachricht senden…" { return true }
            app.swipeDown(velocity: .fast)
            _ = self.waitUntil(timeout: 5) { !app.buttons["Profil ansehen"].exists }
            return false
        }, "the sheet does not know the conversation")
        attach(app, "member-sheet-message")
        message(app).tap()
        let title = find(app, "conversation.title")
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the conversation does not open")
        XCTAssertTrue(title.label.contains(try XCTUnwrap(rig.anna.displayName())), title.label)
        XCTAssertFalse(app.buttons["Profil ansehen"].exists, "the sheet is still open")
    }

    func testWhoTakesNoRequestsIsNotOffered() throws {
        let app = try launch()
        stub.refuse(403, "DE.IPHONEBLOG.DM_OFF")
        openSheet(app)
        XCTAssertTrue(waitUntil(timeout: 20) { self.stub.asked.contains { $0["to"] != nil } }, "nobody asked the server")
        XCTAssertFalse(message(app).waitForExistence(timeout: 5), "offered to someone who takes no requests")
        XCTAssertTrue(app.buttons["Profil ansehen"].exists)
    }

    func testNothingWhileDirectMessagesAreOff() throws {
        let app = try launch(enabled: false)
        openSheet(app)
        XCTAssertFalse(message(app).waitForExistence(timeout: 5), "offered although they are off")
        XCTAssertFalse(stub.asked.contains { $0["to"] != nil }, "asked for a person although they are off")
    }
}
