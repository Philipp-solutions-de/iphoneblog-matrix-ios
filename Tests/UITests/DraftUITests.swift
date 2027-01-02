import XCTest

/// What is written in a room's field and not sent stays (ios#672): the room is left, the app comes back
/// to it, and the text is in the field again, with the send button on. What is kept as the draft is the
/// composer's model, not what the field shows; were the two apart, the text would be gone here.
final class DraftUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openRoom() throws -> XCUIApplication {
        try XCTSkipIf(RedDotsRig.isPad, "the way back in the room's bar is the iPhone's")
        guard env["IPHONEBLOG_TEST_HOMESERVER"] != nil, env["IPHONEBLOG_TEST_USER"] != nil else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        return app
    }

    private func field(_ app: XCUIApplication) -> XCUIElement { app.textViews["room-message_composer"].firstMatch }

    /// A tap that gives the field the keyboard: after a draft came back, one tap was sometimes not enough.
    private func focus(_ field: XCUIElement, at point: CGVector = CGVector(dx: 0.5, dy: 0.5)) {
        let focused = { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        for _ in 0..<3 where !focused() {
            field.coordinate(withNormalizedOffset: point).tap()
            _ = waitUntil(timeout: 3, focused)
        }
        XCTAssertTrue(focused(), "the field does not take the keyboard")
    }

    /// Empties the field, whatever an earlier run left in it: the cursor goes behind the text first (a
    /// tap at the field's end), then every character is deleted.
    private func empty(_ field: XCUIElement) {
        guard !(field.value as? String ?? "").isEmpty, field.value as? String != field.placeholderValue else { return }
        focus(field, at: CGVector(dx: 0.97, dy: 0.5))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        let length = (field.value as? String ?? "").count
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: length + 2))
    }

    func testTextNotSentIsThereAgainAfterLeavingTheRoom() throws {
        let text = "Halb geschrieben \(Int(Date().timeIntervalSince1970))"
        var app = try openRoom()
        let composer = field(app)
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        empty(composer)
        focus(composer)
        composer.typeText(text)
        XCTAssertTrue(app.buttons["room-send_button"].isEnabled, "the send button is off with text in the field")

        let back = app.buttons["one.roomBar.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no back button in the pills")
        back.tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForNonExistence(timeout: 10), "the room did not close")

        app = try openRoom()
        let again = field(app)
        addTeardownBlock { @MainActor in
            // The room is shared with other tests, and a draft outlives the app: empty the field, then
            // leave the room, which saves the empty draft.
            guard again.exists, (again.value as? String ?? "").contains(text) else { return }
            self.empty(again)
            XCTAssertTrue(self.waitUntil(timeout: 5) { !(again.value as? String ?? "").contains("Halb geschrieben") },
                          "the draft could not be emptied: \(again.value as? String ?? "nil")")
            let back = app.buttons["one.roomBar.back"]
            if back.exists { back.tap() }
            _ = app.buttons["room-send_button"].waitForNonExistence(timeout: 10)
        }
        XCTAssertTrue(waitUntil(timeout: 20) { (again.value as? String ?? "").contains(text) },
                      "the text is gone after leaving the room: \(again.value as? String ?? "nil")")
        XCTAssertTrue(app.buttons["room-send_button"].isEnabled, "the text is back, but the send button is off")
    }
}
