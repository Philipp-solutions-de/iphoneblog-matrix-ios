import XCTest

/// Contact details (Thorsten, 2026-11-17): a message with a phone number or an email address asks
/// first, since the whole room reads it.
final class ContactsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    func testWarnsBeforeSendingContactDetails() throws {
        let app = try launchInRoom()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "no composer")
        let stamp = "Test \(Int(Date().timeIntervalSince1970))"
        let body = "Erreichbar unter 0170 1234567, \(stamp)"
        composer.tap()
        composer.typeText(body)

        // Abbrechen: nothing goes out, the text stays to be changed.
        app.buttons["room-send_button"].tap()
        XCTAssertTrue(app.alerts["Kontaktdaten senden?"].waitForExistence(timeout: 10), "no warning before sending a phone number")
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "0170 1234567")).firstMatch.exists,
                      "the warning does not name the number")
        save(app, "contact-warning")
        app.alerts.buttons["Abbrechen"].tap()
        // Whether it went out is asked of the server, not of the timeline: in the full channel,
        // a query over every text view's value took 11 to 16 s per look on CI, and three looks
        // within 30 s missed a message that was on screen (nightly run, 2026-12-04).
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        XCTAssertEqual((composer.value as? String) ?? "", body, "Abbrechen lost the text")
        XCTAssertNil(try me.message(in: room, containing: stamp, seconds: 3), "the message went out after Abbrechen")

        // Trotzdem senden: it goes out as written.
        app.buttons["room-send_button"].tap()
        XCTAssertTrue(app.alerts["Kontaktdaten senden?"].waitForExistence(timeout: 10), "no warning the second time")
        app.alerts.buttons["Trotzdem senden"].tap()
        let sent = try XCTUnwrap(me.message(in: room, containing: stamp), "the message did not go out after Trotzdem senden")
        XCTAssertEqual(sent["body"] as? String, body, "the message did not go out as written")
        XCTAssertFalse((composer.value as? String ?? "").contains(stamp), "the composer kept the sent text")
    }

    /// "Kontaktdaten an <Name> senden…" from a person's profile: choose, type the number, confirm by name.
    /// The local test server has no such endpoint, so the app's stub answers (the contract's
    /// requests are unit-tested in ContactShareTests).
    func testSharesContactDetailsWithAnotherMember() throws {
        let other = try TestServer.signIn(2)
        other.signOut()
        let app = try launch(["IPHONEBLOG_CONTACT_SHARE_STUB": "1", "IPHONEBLOG_START_PROFILE": other.userID])
        let share = app.buttons["profile.shareContact"]
        XCTAssertTrue(share.waitForExistence(timeout: 120), "no \"Kontaktdaten an … senden\" on another member's profile")
        // The button names the person and says "senden": sharing sounded public (Kyrios, 2026-12-04).
        // The name comes after the profile loads: wait for it, then the whole wording.
        waitUntil(timeout: 10) { share.label.contains(" senden") }
        XCTAssertTrue(share.label.hasPrefix("Kontaktdaten an ") && share.label.contains(" senden"),
                      "the button reads \"\(share.label)\"")
        XCTAssertFalse(share.label.contains("teilen"), share.label)
        save(app, "profile")
        share.tap()

        XCTAssertTrue(app.descendants(matching: .any)["contactShare.recipient"].waitForExistence(timeout: 20),
                      "the share screen did not open")
        let send = app.buttons["contactShare.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), "no send button")
        XCTAssertFalse(send.isEnabled, "sending is possible before anything is chosen")
        XCTAssertTrue(app.staticTexts["tester@example.org"].waitForExistence(timeout: 10), "the own address is not shown")

        // Under load a tap can land before the screen takes it: tap again when nothing happened.
        let number = app.textFields["contactShare.phoneNumber"]
        for _ in 0..<3 where !number.exists {
            tapSwitch(app.switches["contactShare.phone"])
            _ = number.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(number.exists, "no field for the phone number")
        XCTAssertFalse(send.isEnabled, "sending is possible without a number")
        for _ in 0..<3 where !hasFocus(number) {
            number.tap()
            sleep(1)
        }
        number.typeText("0170 1234567")
        XCTAssertTrue(send.isEnabled, "a valid number does not enable sending")
        save(app, "share")

        send.tap()
        let confirm = app.alerts.matching(NSPredicate(format: "label BEGINSWITH %@", "Kontaktdaten an")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no confirmation naming the recipient")
        XCTAssertTrue(confirm.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "0170 1234567")).firstMatch.exists,
                      "the confirmation does not show the number")
        save(app, "share-confirm")
        confirm.buttons["Senden"].tap()
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Kontaktdaten an", "gesendet.")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no notice after sending")
    }

    /// One's own profile offers no sharing.
    func testOwnProfileOffersNoSharing() throws {
        let me = try TestServer.signIn(1)
        me.signOut()
        let app = try launch(["IPHONEBLOG_CONTACT_SHARE_STUB": "1", "IPHONEBLOG_START_PROFILE": me.userID])
        // The profile shows the ID without its server part, "@name" (#356, MentionsModel.shownID).
        let shown = "@" + me.userID.dropFirst().prefix { $0 != ":" }
        XCTAssertTrue(app.staticTexts[shown].waitForExistence(timeout: 120), "the own profile did not open")
        XCTAssertFalse(app.buttons["profile.shareContact"].exists, "sharing offered with oneself")
    }

    /// Ich › Privatsphäre "Kontaktdaten von anderen empfangen" (#217, infra#136): the switch reads
    /// `receive` from the share GET and sends PUT {"receive": false}; turned on again, PUT true.
    /// A failed PUT puts the switch back and says so. Against the fixture server's contact-share API.
    func testTurnsOffReceivingContactDetails() throws {
        try fixturePost("/contact-share-fixture", ["receive": true, "fail_put": false])
        let app = try launch(["IPHONEBLOG_START_TAB": "me", "IPHONEBLOG_CONTACT_SHARE_URL": "\(fixture)/_iphoneblog/v1/contact-share"])
        let row = app.buttons["me.page.privacy"]
        XCTAssertTrue(row.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        row.tap()

        let toggle = app.switches["me.receiveContacts"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "no \"Kontaktdaten von anderen empfangen\" under Privatsphäre")
        waitUntil(timeout: 10) { toggle.isEnabled && toggle.value as? String == "1" }
        XCTAssertEqual(toggle.value as? String, "1", "the switch does not show the server's receive=true")
        save(app, "receive-contacts-on")

        tapSwitch(toggle)
        waitUntil(timeout: 10) { (try? self.contactShareState()["receive"] as? Bool) == false }
        let afterOff = try contactShareState()
        XCTAssertEqual(afterOff["puts"] as? [NSDictionary], [["receive": false]], "the switch did not send PUT {\"receive\": false}")
        XCTAssertEqual(afterOff["receive"] as? Bool, false)
        waitUntil(timeout: 10) { toggle.isEnabled }
        XCTAssertEqual(toggle.value as? String, "0", "the switch did not stay off")
        save(app, "receive-contacts-off")

        // The server refuses: the switch goes back to off and the page says why.
        try fixturePost("/contact-share-fixture", ["receive": false, "fail_put": true])
        tapSwitch(toggle)
        XCTAssertTrue(app.staticTexts["me.receiveContacts.error"].waitForExistence(timeout: 10), "no message after a failed save")
        waitUntil(timeout: 10) { toggle.isEnabled && toggle.value as? String == "0" }
        XCTAssertEqual(toggle.value as? String, "0", "the switch stayed on after a failed save")
        XCTAssertEqual(try contactShareState()["puts"] as? [NSDictionary], [["receive": true]], "the failed save sent no PUT {\"receive\": true}")
        save(app, "receive-contacts-failed")
        try fixturePost("/contact-share-fixture", ["receive": true, "fail_put": false])
        SharedApp.drop() // the page keeps the error in memory
    }

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    private func contactShareState() throws -> [String: Any] {
        let data = try Data(contentsOf: XCTUnwrap(URL(string: "\(fixture)/contact-share-state")))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func fixturePost(_ path: String, _ body: [String: Any]) throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: fixture + path)))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let done = XCTestExpectation(description: path)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 10)
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }

    private func tapSwitch(_ toggle: XCUIElement) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no switch \(toggle)")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_HOMESERVER": server, "IPHONEBLOG_DEV_USER": user, "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    // MARK: - Helpers

    private func launchInRoom() throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_HOMESERVER": server, "IPHONEBLOG_DEV_USER": user, "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        sleep(3)
        return app
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        guard env["IPHONEBLOG_SHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphoneblog-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
