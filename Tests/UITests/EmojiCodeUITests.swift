import XCTest

/// An emoji by its code in the composer (hub#147): one picked from the list, one closed with a
/// colon; the text typed after each stands behind it, and a time and a smiley stay as typed.
final class EmojiCodeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testACodeBecomesItsEmoji() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")

        let composer = app.textViews["room-message_composer"].firstMatch
        composer.tap()
        let stamp = String(Int(Date().timeIntervalSince1970))
        composer.typeText("\(stamp) :sweat_sm")
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ":sweat_smile:")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 20), "no suggestion for :sweat_sm")
        suggestion.tap()
        XCTAssertTrue(suggestion.waitForNonExistence(timeout: 5), "the list stayed open")
        composer.typeText(" um 10:30 :tada: :D")
        app.buttons["room-send_button"].tap()

        let content = try XCTUnwrap(me.message(in: room, containing: stamp), "the message did not arrive")
        XCTAssertEqual(content["body"] as? String, "\(stamp) 😅 um 10:30 🎉 :D")
    }
}
