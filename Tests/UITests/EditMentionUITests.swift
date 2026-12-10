import XCTest

/// An edit keeps its mentions (Alex O., #bugs 2026-12-04: "wenn ich etwas bearbeite, gehen die
/// @Mentions verloren"). A message's `body` holds a mention only as the name; the edit must get
/// the link back from `formatted_body` and send it again, with the person in `m.mentions`.
final class EditMentionUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    func testAnEditKeepsTheMention() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        defer { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = "Edittest \(Int(Date().timeIntervalSince1970))"
        // As the app sends a mention: the name in `body`, the link in `formatted_body`.
        try me.sendContent([
            "msgtype": "m.text",
            "body": "Hallo Anna K. \(stamp)",
            "format": "org.matrix.custom.html",
            "formatted_body": "Hallo <a href=\"https://matrix.to/#/\(anna.userID)\">Anna K.</a> \(stamp)",
            "m.mentions": ["user_ids": [anna.userID]],
        ], in: room)

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "channel did not open")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", stamp)).firstMatch.waitForExistence(timeout: 30),
                      "the message to edit did not arrive")
        sleep(2)
        // The newest message sits just above the composer (message rows report no frame).
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 44)).press(forDuration: 1.2)
        let edit = app.buttons["Bearbeiten"]
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "no Bearbeiten in the own message's menu")
        edit.tap()
        let loaded = NSPredicate(format: "value CONTAINS %@", stamp)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: composer)], timeout: 10), .completed,
                       "the message is not in the composer")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "editing"; shot.lifetime = .keepAlways; add(shot)
        composer.typeText(" ergänzt")
        app.buttons["room-send_button"].tap()

        let event = try XCTUnwrap(me.message(in: room, containing: "\(stamp) ergänzt"), "the edit did not reach the server")
        let new = try XCTUnwrap(event["m.new_content"] as? [String: Any], "not an edit: \(event)")
        let html = new["formatted_body"] as? String ?? ""
        XCTAssertTrue(html.contains("https://matrix.to/#/\(anna.userID)"), "the edit lost the mention link: \(new)")
        XCTAssertEqual(new["body"] as? String, "Hallo Anna K. \(stamp) ergänzt", "the edit's body: \(new)")
        let mentions = ((new["m.mentions"] ?? event["m.mentions"]) as? [String: Any])?["user_ids"] as? [String] ?? []
        XCTAssertTrue(mentions.contains(anna.userID), "the edit does not mention Anna: \(event)")
    }
}
