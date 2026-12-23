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

    /// Undo brings the code back, for a closed code and for a picked emoji; it stays when typing
    /// goes on, and redo and a second undo change nothing else.
    func testUndoBringsTheCodeBack() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ])
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "channel did not open")
        composer.tap()
        composer.typeText("Haha :joy:")
        expect("Haha 😂", in: composer)
        press([.command], app, composer)
        expect("Haha :joy:", in: composer)
        press([.command, .shift], app, composer)
        expect("Haha 😂", in: composer)
        press([.command], app, composer)
        expect("Haha :joy:", in: composer)
        composer.typeText(" ja")
        expect("Haha :joy: ja", in: composer)
        // UIKit takes typed letters back in one step or in several, as it groups them.
        for _ in 1...3 where composer.value as? String != "Haha :joy:" {
            press([.command], app, composer)
            XCTAssertTrue((composer.value as? String ?? "").hasPrefix("Haha :joy:"), "undo of typed letters took the code")
        }
        expect("Haha :joy:", in: composer)

        composer.typeText(" ja :sweat_sm")
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ":sweat_smile:")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 20), "no suggestion for :sweat_sm")
        suggestion.tap()
        expect("Haha :joy: ja 😅", in: composer)
        press([.command], app, composer)
        expect("Haha :joy: ja :sweat_sm", in: composer)
        composer.typeText("x")
        expect("Haha :joy: ja :sweat_smx", in: composer)
    }

    /// Undo or redo from a hardware keyboard. The simulator loses some of these key presses, with
    /// plain words too: then the app's undo manager hears nothing and the text stays, so the key
    /// is pressed again. That one undo is enough is EmojiCodesTests' part.
    private func press(_ modifiers: XCUIElement.KeyModifierFlags, _ app: XCUIApplication, _ composer: XCUIElement) {
        let before = composer.value as? String ?? ""
        for _ in 1...4 {
            app.typeKey("z", modifierFlags: modifiers)
            // Read directly: one look can take 3 seconds, which a short expectation counts as "no".
            let end = Date().addingTimeInterval(6)
            repeat {
                if composer.value as? String != before { return }
            } while Date() < end
        }
    }

    private func expect(_ text: String, in composer: XCUIElement) {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 20), .completed,
                       "the composer shows \"\(composer.value as? String ?? "nothing")\", not \"\(text)\"")
    }
}
