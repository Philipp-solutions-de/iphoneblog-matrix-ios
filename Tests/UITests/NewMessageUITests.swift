import XCTest

/// "Neue Nachricht" under "Direkt" (hub#241), on iPhone and iPad, against `DirectMessagesStub`: someone
/// found by name, then the request, or the conversation there is.
final class NewMessageUITests: DirectMessagesTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
    }

    private let text = "Magst du mir von deinem Garten erzählen?"
    private var rig: RedDotsRig!
    private var stub: DirectMessagesStub!
    private var search: MemberSearchStub!
    private var person = ""

    private func stage(_ word: MemberSearchStub.Word = .on) throws -> CuttableProxy {
        rig = try RedDotsRig(self, room: "Direkt")
        try rig.member.readToNewest(in: rig.room)
        person = try XCTUnwrap(rig.anna.displayName())
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        stub = DirectMessagesStub(rig)
        stub.attach(to: proxy)
        search = MemberSearchStub(rig.member, word)
        search.attach(to: proxy)
        return proxy
    }

    /// The sheet with the other one found by the first three letters of the name.
    private func find(from button: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons[button].tap()
        XCTAssertTrue(app.staticTexts["Wen suchst du?"].waitForExistence(timeout: 20), "no search for a person")
        let field = app.searchFields["Name"].firstMatch, hit = app.buttons["member-search.hit"].firstMatch
        field.tap()
        field.typeText(String(person.prefix(2)))
        XCTAssertFalse(hit.waitForExistence(timeout: 3), "people without three letters")
        field.typeText(String(person.dropFirst(2).prefix(1)))
        XCTAssertTrue(hit.waitForExistence(timeout: 20), "\(person) was not found")
        XCTAssertTrue(hit.label.hasPrefix(person), hit.label)
        return hit
    }

    func testANewMessageAsksFirstAndThenOpensTheConversation() throws {
        let app = launch(try stage())
        openConversations(app)
        let empty = app.buttons["directs.newEmpty"], field = find(app, "request.field")
        XCTAssertTrue(empty.waitForExistence(timeout: 20), "the empty list has no way to start")
        attach(app, "new-message-empty")
        let hit = find(from: "directs.newEmpty", app)
        attach(app, "new-message-found")
        hit.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the request does not open")
        field.tap()
        field.typeText(text)
        attach(app, "new-message-request")
        app.buttons["request.send"].tap()
        XCTAssertTrue(waitUntil(timeout: 20) { !field.exists && !app.buttons["newMessage.cancel"].exists }, "the sheet stays open")
        XCTAssertEqual(stub.texts, [text])
        XCTAssertTrue(find(app, "conversations.waiting").waitForExistence(timeout: 20), "the waiting request has no row")

        _ = try stub.otherAccepts()
        XCTAssertTrue(find(app, "conversations.row").waitForExistence(timeout: 60), "no conversation after the yes")
        if UIDevice.current.userInterfaceIdiom == .pad {
            let new = app.buttons["directs.new"].frame
            XCTAssertGreaterThanOrEqual(min(new.width, new.height), 44, "\"Neue Nachricht\" has no round glass of its own: \(new)")
        }
        attach(app, "new-message-list")
        find(from: "directs.new", app).tap()
        XCTAssertTrue(find(app, "conversation.title").waitForExistence(timeout: 30), "the conversation does not open")
        XCTAssertFalse(app.buttons["newMessage.cancel"].exists, "the sheet is still open")
        XCTAssertEqual(stub.texts, [text], "asked a second time")
    }

    func testSomeoneWhoTakesNoRequestsSaysSo() throws {
        let app = launch(try stage())
        openConversations(app)
        let hit = find(from: "directs.new", app)
        stub.refuse(403, "DE.IPHONEBLOG.DM_OFF")
        hit.tap()
        let note = app.staticTexts["newMessage.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 20), "no word on why not")
        XCTAssertEqual(note.label, "\(person) empfängt keine Anfragen.")
        XCTAssertFalse(find(app, "request.field").exists, "the request opens all the same")
        attach(app, "new-message-refused")
    }

    /// Nobody can be found by name: no way to a search, and the empty list says how to begin instead.
    func testNoNewMessageWithoutTheMemberSearch() throws {
        let app = launch(try stage(.off))
        openConversations(app)
        XCTAssertFalse(app.buttons["directs.new"].waitForExistence(timeout: 5), "\"Neue Nachricht\" without a search")
        XCTAssertTrue(waitUntil(timeout: 60) { !self.search.terms.isEmpty }, "the app never asked")
        XCTAssertTrue(app.staticTexts["Tippe im Chat auf einen Namen, um jemandem eine Kontaktanfrage zu schicken."].waitForExistence(timeout: 20), "no word on how to begin")
        XCTAssertFalse(app.buttons["directs.new"].waitForExistence(timeout: 3), "\"Neue Nachricht\" after the answer")
        XCTAssertFalse(app.buttons["directs.newEmpty"].exists)
        attach(app, "new-message-off")
    }

    private func launch(_ proxy: CuttableProxy) -> XCUIApplication { rig.launch(through: proxy, extra: ["IPHONEBLOG_EXPOSE_BADGES": "1"]) }
}
