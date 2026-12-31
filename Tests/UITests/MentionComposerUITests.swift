import XCTest

/// A mention picked from the composer's list, then text (Alex's message, 2026-11-17): the body
/// goes out plain ("Anna K. Wir könnten …"), the link only in formatted_body, as the spec and the
/// web chat do. A space follows the mention (#301).
final class MentionComposerUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testPickedMentionGoesOutAsPlainBody() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")

        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitUntilHittable(timeout: 30), "the composer takes no tap")
        // The room slides in: a tap on its way misses the field, and the text then had nowhere to go
        // (2026-12-28). One tap, as a person does it, then the keyboard.
        var place = CGRect.null
        waitUntil(timeout: 10) {
            let before = place
            place = composer.frame
            return place == before
        }
        composer.tap()
        guard waitUntil(timeout: 10, { composer.exists && (composer.value(forKey: "hasKeyboardFocus") as? Bool) == true }) else {
            return XCTFail("a tap gives the composer no keyboard: \(ScreenReport.make(app, "composer-without-keyboard"))")
        }
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        composer.typeText("@\(localpart.prefix(3))")
        // "@name", as the list's rows say it: a message by the same person with a link is a button
        // too, and a tap on it opens the link over the composer (nightly run of 2026-12-24).
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "@\(localpart)")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 20), "no suggestion for @\(localpart)")
        suggestion.tap()
        let stamp = "Wir könnten \(Int(Date().timeIntervalSince1970))"
        composer.typeText(stamp)
        app.buttons["room-send_button"].tap()

        let content = try XCTUnwrap(me.message(in: room, containing: stamp), "the message did not arrive")
        let body = content["body"] as? String ?? ""
        let html = content["formatted_body"] as? String ?? ""
        XCTAssertFalse(body.contains("matrix.to"), "the mention went out as a link in body: \(body)")
        XCTAssertFalse(body.contains("]("), "the mention went out as markdown in body: \(body)")
        XCTAssertTrue(html.contains("https://matrix.to/#/\(other.userID)") || html.contains("https://matrix.to/#/%40"),
                      "formatted_body has no mention link: \(html)")
        XCTAssertEqual((content["m.mentions"] as? [String: Any])?["user_ids"] as? [String], [other.userID], "no m.mentions")
        // A space between the name and the text typed after it (#301: "Kyriosuff").
        XCTAssertTrue(html.contains("</a> \(stamp)") || html.contains("</a>&nbsp;\(stamp)") || html.contains("</a>\u{00A0}\(stamp)"),
                      "no space after the mention in formatted_body: \(html)")
        XCTAssertTrue(body.contains(" \(stamp)") || body.contains("\u{00A0}\(stamp)"), "no space after the mention in body: \(body)")
    }
}
