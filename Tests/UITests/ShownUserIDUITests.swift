import XCTest

/// #356: the app shows user IDs without the server part (＠name, not ＠name:server): under the
/// own name on Ich, in a profile and in the composer's ＠ list.
final class ShownUserIDUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String]) -> XCUIApplication {
        let app = TestApp.launch(extra)
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func texts(_ app: XCUIApplication, containing text: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text))
    }

    func testIchAndProfileShowTheIDWithoutTheServer() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let myLocalpart = String(me.userID.dropFirst().prefix { $0 != ":" })

        let app = launch(["IPHONEBLOG_START_TAB": "me"])
        XCTAssertTrue(app.staticTexts["@\(myLocalpart)"].waitForExistence(timeout: 120), "Ich shows no @\(myLocalpart)")
        XCTAssertFalse(texts(app, containing: me.userID).firstMatch.exists, "Ich still shows the full ID")
        shot(app, "Ich")
        app.terminate()

        let otherLocalpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        let profile = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_OPEN_URL": "https://matrix.to/#/\(other.userID)"])
        XCTAssertTrue(profile.buttons["profile.block"].waitForExistence(timeout: 120), "no profile opened")
        XCTAssertTrue(profile.staticTexts["@\(otherLocalpart)"].exists, "the profile shows no @\(otherLocalpart)")
        XCTAssertFalse(texts(profile, containing: other.userID).firstMatch.exists, "the profile still shows the full ID")
        shot(profile, "Profil")
    }

    /// #443: someone without a display name, in a room's sender line, reply quote, thread
    /// summary, mention pill, state line and reaction list.
    func testTheTimelineShowsNoServerPart() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let name = try other.displayName()
        try other.setDisplayName("")
        addTeardownBlock { try? TestServer.signIn(2).setDisplayName(name ?? "") }
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Ohne Namen \(stamp)", in: room)
        _ = try other.send("Antwort im Thread \(stamp)", in: room, thread: root)
        _ = try me.sendContent(["msgtype": "m.text", "body": "Zitat \(stamp)",
                                "m.relates_to": ["m.in_reply_to": ["event_id": root]]], in: room)
        let pill = try me.sendContent(["msgtype": "m.text", "body": "\(other.userID) Hallo \(stamp)", "format": "org.matrix.custom.html",
                                       "formatted_body": "<a href=\"https://matrix.to/#/\(other.userID)\">\(other.userID)</a> Hallo \(stamp)",
                                       "m.mentions": ["user_ids": [other.userID]]], in: room)
        _ = try other.react("👍", to: pill, in: room)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        let last = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Hallo \(stamp)")).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 120), "messages not shown")
        sleep(5) // names, the pill and the quote load
        shot(app, "Raum-ohne-Anzeigenamen")
        XCTAssertFalse(texts(app, containing: other.userID).firstMatch.exists, "a label still shows \(other.userID)")

        let reaction = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "👍")).firstMatch
        XCTAssertTrue(reaction.waitForExistence(timeout: 20), "no reaction")
        reaction.press(forDuration: 1.2)
        XCTAssertTrue(app.staticTexts["@\(localpart)"].firstMatch.waitForExistence(timeout: 20), "no reaction list")
        sleep(1)
        shot(app, "Reaktionen")
        XCTAssertFalse(texts(app, containing: other.userID).firstMatch.exists, "the reaction list shows \(other.userID)")
    }

    /// hub#138: someone without a display name types.
    func testTypingLineShowsNoServerPart() throws {
        let other = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        // Also after a failure: the server does not tell of someone twice, so the next try saw no line.
        defer { try? other.setTyping(false, in: room); other.signOut() }
        let name = try other.displayName()
        try other.setDisplayName("", andWaitIn: room)
        addTeardownBlock { try? TestServer.signIn(2).setDisplayName(name ?? "") }
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        let stamp = "Gleich mehr \(Int(Date().timeIntervalSince1970))"
        _ = try other.send(stamp, in: room)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        let last = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", stamp)).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 120), "message not shown")
        try other.setTyping(true, in: room)
        let line = texts(app, containing: "schreibt…").firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 30), "no typing line")
        sleep(1)
        shot(app, "Tippzeile")
        XCTAssertEqual(line.label, "@\(localpart) schreibt…")
        XCTAssertFalse(texts(app, containing: other.userID).firstMatch.exists, "a label shows \(other.userID)")
    }

    func testMentionListShowsTheIDWithoutTheServer() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        sleep(3)

        let composer = app.textViews["room-message_composer"].firstMatch
        composer.tap()
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        composer.typeText("@\(localpart.prefix(3))")
        // "@name", as the list's rows say it, not a message by the same person (MentionComposerUITests).
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "@\(localpart)")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 20), "no suggestion for @\(localpart)")
        XCTAssertFalse(suggestion.label.contains(other.userID), "the @ list still shows the full ID: \(suggestion.label)")
        shot(app, "Erwähnungsliste")
    }
}
