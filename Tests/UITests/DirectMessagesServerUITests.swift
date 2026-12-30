import XCTest

/// Direct messages (hub#234) between two people who both use the app, one after the other on this
/// device, on a server that has them: no stub in between. A local run only; without
/// IPHONEBLOG_TEST_DM_PASSWORD, the password of the accounts dm1, dm2 …, it skips. Each test takes a
/// pair of its own, for the server lets nobody ask the same person twice.
final class DirectMessagesServerUITests: DirectMessagesTestCase {
    private struct Person {
        let login: String, name: String, server: TestServer
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
    }

    private func pair(_ number: Int) throws -> (asker: Person, asked: Person) {
        guard let password = env["IPHONEBLOG_TEST_DM_PASSWORD"], !password.isEmpty else { throw XCTSkip("no server with direct messages") }
        func person(_ number: Int) throws -> Person {
            let server = try TestServer.signIn(user: "dm\(number)", password: password)
            addTeardownBlock { server.signOut() }
            return Person(login: "dm\(number)", name: try XCTUnwrap(server.displayName()), server: server)
        }
        addTeardownBlock { @MainActor in XCUIApplication().terminate() }
        let pair = (asker: try person(number * 2 - 1), asked: try person(number * 2))
        // A repeat starts as the first try did: nobody blocked.
        for one in [pair.asker, pair.asked] { try one.server.setAccountData("m.ignored_user_list", ["ignored_users": [String: Any]()]) }
        return pair
    }

    /// Their conversation, with nothing unread from a try before.
    private func conversation(_ asker: Person, _ asked: Person) throws -> String {
        let room = try asker.server.askOnServer(asked.server.userID, text: "Hallo?")
        try asked.server.join(room)
        try asked.server.readToNewest(in: room, isPrivate: true)
        return room
    }

    /// The app, signed in as this person.
    private func launch(_ person: Person, _ extra: [String: String] = [:]) -> XCUIApplication {
        var place = ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_EXPOSE_BADGES": "1", "IPHONEBLOG_READ_START": "1",
                     "IPHONEBLOG_DEV_USER": person.login, "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_DM_PASSWORD"] ?? ""]
        if !RedDotsRig.isPad { place["IPHONEBLOG_START_HUB"] = "1" }
        return TestApp.launch(place.merging(extra) { $1 }, fresh: true)
    }

    private func ask(_ asker: Person, _ asked: Person, _ text: String) {
        let app = launch(asker, ["IPHONEBLOG_START_PROFILE": asked.server.userID])
        write(text, in: app)
        app.buttons["request.send"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { !self.find(app, "request.field").exists }, "the request was not sent")
    }

    private func say(_ text: String, in app: XCUIApplication) {
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "no composer")
        composer.tap()
        composer.typeText(text)
        app.buttons["room-send_button"].tap()
    }

    private func isShown(_ text: String, _ app: XCUIApplication, timeout: TimeInterval = 60) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: timeout)
    }

    /// The one conversation or request in the list, opened.
    private func open(_ id: String, _ app: XCUIApplication) {
        openConversations(app)
        let row = find(app, id)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "no \(id)")
        row.tap()
    }

    func testAskAcceptAndWriteBothWays() throws {
        let (asker, asked) = try pair(1)
        ask(asker, asked, "Hast du kurz Zeit?")

        var app = launch(asked)
        expectBadges(app, "foryou=0 icon=0", dot: true, "a request: dots, no number", timeout: 120)
        open("conversations.requests", app)
        XCTAssertTrue(app.staticTexts["request.text"].waitForExistence(timeout: 20), "the request does not open")
        XCTAssertEqual(app.staticTexts["request.text"].label, "Hast du kurz Zeit?")
        expectBadges(app, "foryou=0 icon=0", "seen")
        app.buttons["request.accept"].tap()
        XCTAssertTrue(find(app, "conversation.accepted").waitForExistence(timeout: 60), "the yes is not a line")
        XCTAssertTrue(isShown("Hast du kurz Zeit?", app), "the sentence is not in the conversation")
        say("Ja, gern", in: app)
        // As both apps keep it, for the clients that sort by it.
        let room = try XCTUnwrap((asker.server.accountData("m.direct")?[asked.server.userID] as? [String])?.first, "not in m.direct")
        XCTAssertNotNil(try asker.server.message(in: room, containing: "Ja, gern"), "the answer did not go out")
        expectBadges(app, "foryou=0 icon=0", "one's own yes and message")

        // The yes and the message.
        app = launch(asker)
        expectBadges(app, "foryou=2 icon=2 direct=2", "the yes and a message", timeout: 120)
        attach(app, "dm-server-two")
        openForYou(app)
        XCTAssertTrue(isShown("Ja, gern", app), "no row in \"Für dich\"")
        backToDirekt(app)
        open("conversations.row", app)
        XCTAssertTrue(find(app, "conversation.accepted").waitForExistence(timeout: 30), "the yes is not a line")
        expectBadges(app, "foryou=0 icon=0", "after reading")
        XCTAssertEqual(try asked.server.receipts(of: asker.server.userID, in: room), [], "the other one sees that it was read")
        say("Wie war es am See?", in: app)
        XCTAssertNotNil(try asked.server.message(in: room, containing: "am See", seconds: 30), "the message did not go out")
        attach(app, "dm-server-conversation")

        app = launch(asked)
        expectBadges(app, "foryou=1 icon=1 direct=1", "a message back", timeout: 120)
        open("conversations.row", app)
        XCTAssertTrue(isShown("Wie war es am See?", app), "the message is not in the conversation")
        expectBadges(app, "foryou=0 icon=0", "after reading it")
        XCTAssertEqual(try asker.server.receipts(of: asked.server.userID, in: room), [], "the other one sees that it was read")
    }

    /// The no is the asked one's alone; the other still waits, and after a withdrawal waits longer.
    func testANoStaysWithTheOneWhoSaidIt() throws {
        let (asker, asked) = try pair(2)
        ask(asker, asked, "Magst du reden?")
        var app = launch(asked)
        open("conversations.requests", app)
        XCTAssertTrue(app.buttons["request.decline"].waitForExistence(timeout: 20))
        app.buttons["request.decline"].tap()
        XCTAssertTrue(app.buttons["decline.only"].waitForExistence(timeout: 10))
        app.buttons["decline.only"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { !self.find(app, "conversations.requests").exists && !app.buttons["request.decline"].exists }, "the request is still there")
        expectBadges(app, "foryou=0 icon=0", "declined")
        XCTAssertTrue(waitUntil(timeout: 20) { ((try? asked.server.accountData("de.iphoneblog.dm_seen"))?["hidden"] as? [String])?.isEmpty == false }, "not written")

        app = launch(asker)
        open("conversations.waiting", app)
        XCTAssertTrue(app.buttons["sent.withdraw"].waitForExistence(timeout: 20), "it no longer waits for the one who asked")
        app.buttons["sent.withdraw"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { !self.find(app, "conversations.waiting").exists && !app.buttons["sent.withdraw"].exists }, "not withdrawn")
        let note = tapAsk(launch(asker, ["IPHONEBLOG_START_PROFILE": asked.server.userID]))
        XCTAssertTrue(note.label.contains("ab dem"), note.label)
    }

    /// Said yes in another client, and a message is there before the app starts. The server has summed
    /// it by then (every 30 s), with the invitation if that counted: one message is one, now and more
    /// than a minute later.
    func testAYesElsewhereCountsOnlyTheMessage() throws {
        let (asker, asked) = try pair(5)
        let room = try asker.server.askOnServer(asked.server.userID, text: "Hallo?")
        try asked.server.join(room)
        try asker.server.send("Bist du da?", in: room)
        sleep(35)
        let app = launch(asked)
        expectBadges(app, "foryou=1 icon=1 direct=1", "one message", timeout: 120)
        assertStays(for: 75, "the number changed: \(badges(app))") { self.badges(app) == "foryou=1 icon=1 direct=1" }
        XCTAssertEqual(try asked.server.notificationCount(in: room), 1, "the server counts the invitation")
        XCTAssertEqual(try asker.server.receipts(of: asked.server.userID, in: room), [], "the other one sees a receipt")
    }

    func testABlockedPersonIsNoLongerHeard() throws {
        let (asker, asked) = try pair(3)
        let room = try conversation(asker, asked)
        try asker.server.send("Bist du da?", in: room)
        let app = launch(asked, ["IPHONEBLOG_START_PROFILE": asker.server.userID])
        let block = app.buttons["profile.block"]
        XCTAssertTrue(block.waitForExistence(timeout: 120), "the profile did not open")
        expectBadges(app, "foryou=1 icon=1 direct=1", "a message", timeout: 120)
        block.tap()
        XCTAssertTrue(app.alerts.buttons["Blockieren"].waitForExistence(timeout: 10), "no question before blocking")
        app.alerts.buttons["Blockieren"].tap()
        expectBadges(app, "foryou=0 icon=0", "blocked")
        // What is written before the server knows of the block still counts there.
        XCTAssertTrue(waitUntil(timeout: 20) {
            ((try? asked.server.accountData("m.ignored_user_list"))?["ignored_users"] as? [String: Any])?[asker.server.userID] != nil
        }, "not blocked on the server")
        try asker.server.send("Hörst du mich?", in: room, mention: asked.server.userID)
        sleep(8)
        XCTAssertEqual(badges(app), "foryou=0 icon=0", "a blocked person counts")
        XCTAssertEqual(try asked.server.notificationCount(in: room), 0, "the server still counts")
    }

    /// Blocked in another client while the app runs: the number goes without a new start, though the
    /// server still counts the message from before.
    func testABlockFromElsewhereTakesTheNumber() throws {
        let (asker, asked) = try pair(6)
        let room = try conversation(asker, asked)
        try asker.server.send("Bist du da?", in: room)
        let app = launch(asked)
        expectBadges(app, "foryou=1 icon=1 direct=1", "a message", timeout: 120)
        try asked.server.setAccountData("m.ignored_user_list", ["ignored_users": [asker.server.userID: [String: Any]()]])
        expectBadges(app, "foryou=0 icon=0", "blocked elsewhere", timeout: 30)
        assertStays(for: 10, "the number is back: \(badges(app))") { self.badges(app) == "foryou=0 icon=0" }
    }

    /// The same for a request that still waits: its row and its dot go.
    func testABlockFromElsewhereTakesTheRequest() throws {
        let (asker, asked) = try pair(7)
        _ = try asker.server.askOnServer(asked.server.userID, text: "Hallo?")
        let app = launch(asked)
        expectBadges(app, "foryou=0 icon=0", dot: true, "a request", timeout: 120)
        openConversations(app)
        XCTAssertTrue(find(app, "conversations.requests").waitForExistence(timeout: 20), "no request in the list")
        try asked.server.setAccountData("m.ignored_user_list", ["ignored_users": [asker.server.userID: [String: Any]()]])
        expectBadges(app, "foryou=0 icon=0", "blocked elsewhere", timeout: 30)
        XCTAssertTrue(waitUntil(timeout: 5) { !self.find(app, "conversations.requests").exists }, "the request stays in the list")
    }

    /// And with the conversation open: the blocked one's messages go, one's own and the field stay.
    func testABlockFromElsewhereLeavesTheOpenConversation() throws {
        let (asker, asked) = try pair(8)
        let room = try conversation(asker, asked)
        try asker.server.send("Bist du da?", in: room)
        try asked.server.send("Ja, gerade eben.", in: room)
        let app = launch(asked)
        open("conversations.row", app)
        XCTAssertTrue(isShown("Bist du da?", app) && isShown("Ja, gerade eben.", app), "the conversation did not open")
        try asked.server.setAccountData("m.ignored_user_list", ["ignored_users": [asker.server.userID: [String: Any]()]])
        XCTAssertTrue(waitUntil(timeout: 30) { !self.isShown("Bist du da?", app, timeout: 0) }, "a blocked person's message stays")
        XCTAssertTrue(isShown("Ja, gerade eben.", app, timeout: 30), "one's own message is gone too")
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.exists, "no composer")
        attach(app, "dm-blocked-elsewhere-open")
    }

    /// "Neue Nachricht" (hub#241) with the server's own search for members (hub#206): someone in #one is
    /// found and asked; who left the search is not, and nobody outside #one is.
    func testANewMessageFindsOnlyMembersWhoWantToBeFound() throws {
        let (asker, asked) = try pair(9)
        let setting = "de.iphoneblog.member_search"
        try asked.server.setAccountData(setting, [:])
        addTeardownBlock { try? asked.server.setAccountData(setting, [:]) }
        let app = launch(asker)
        openConversations(app)
        app.buttons["directs.new"].tap()
        let field = app.searchFields["Name"].firstMatch, hits = app.buttons.matching(identifier: "member-search.hit")
        let nobody = app.staticTexts["Kein Treffer"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no search for a person")
        func retype(_ text: String) {
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + text)
        }
        retype(asked.name)
        XCTAssertTrue(hits.firstMatch.waitForExistence(timeout: 30), "\(asked.name) was not found")
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(hits.firstMatch.label.hasPrefix(asked.name), hits.firstMatch.label)
        attach(app, "new-message-server")

        // In the Blog's room as everyone, not in #one.
        retype("Anna")
        XCTAssertTrue(nobody.waitForExistence(timeout: 30), "someone outside #one is found")

        try asked.server.setAccountData(setting, ["listed": false])
        retype(asked.name)
        XCTAssertTrue(nobody.waitForExistence(timeout: 30), "found although they left the search")

        try asked.server.setAccountData(setting, ["listed": true])
        retype("Per")
        retype(asked.name)
        XCTAssertTrue(hits.firstMatch.waitForExistence(timeout: 30), "not found after they came back")
        hits.firstMatch.tap()
        XCTAssertTrue(find(app, "request.field").waitForExistence(timeout: 30), "the request does not open")
    }

    func testWhoTakesNoRequestsIsNotAsked() throws {
        let (asker, asked) = try pair(4)
        let app = launch(asked, ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        page.tap()
        let toggle = app.switches["me.receiveRequests"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "no \"Anfragen empfangen\"")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 30) { (try? asked.server.accountData("de.iphoneblog.dm_settings"))?["receive"] as? Bool == false }, "the server did not get the choice")
        let note = tapAsk(launch(asker, ["IPHONEBLOG_START_PROFILE": asked.server.userID]))
        XCTAssertTrue(note.label.contains("empfängt keine Anfragen"), note.label)
    }
}
