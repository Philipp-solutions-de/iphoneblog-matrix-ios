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

    /// Writing on after the way back, as a member does: a tap into the field and a word. Where the tap
    /// lands decides where iOS puts the cursor, so three taps: well behind the text's end, on the end
    /// itself, and in the middle of the text. Behind the end and on it, the word goes behind the draft;
    /// in the middle it goes where the tap was, never to the very start.
    func testATapBehindTheTextWritesOnBehindIt() throws { try writesOn(.behindTheEnd) }
    func testATapOnTheTextsEndWritesOnBehindIt() throws { try writesOn(.onTheEnd) }
    func testATapInTheTextNeverWritesAtTheStart() throws { try writesOn(.inTheMiddle) }

    private enum Tap { case behindTheEnd, onTheEnd, inTheMiddle }

    private func writesOn(_ tap: Tap) throws {
        // Short enough to leave room behind its end in an iPhone's field.
        let text = "Halb geschrieben \(Int(Date().timeIntervalSince1970) % 10000)"
        var app = try openRoom()
        let composer = field(app)
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        empty(composer)
        focus(composer)
        composer.typeText(text)
        app.buttons["one.roomBar.back"].tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForNonExistence(timeout: 10), "the room did not close")

        app = try openRoom()
        let again = field(app)
        addTeardownBlock { @MainActor in
            guard again.exists, (again.value as? String ?? "").contains("Halb geschrieben") else { return }
            self.empty(again)
            XCTAssertTrue(self.waitUntil(timeout: 5) { !(again.value as? String ?? "").contains("Halb geschrieben") },
                          "the draft could not be emptied: \(again.value as? String ?? "nil")")
            if app.buttons["one.roomBar.back"].exists { app.buttons["one.roomBar.back"].tap() }
            _ = app.buttons["room-send_button"].waitForNonExistence(timeout: 10)
        }
        XCTAssertTrue(waitUntil(timeout: 20) { (again.value as? String ?? "").contains(text) }, "the draft is not back")
        let frame = again.frame
        // The text's width in the field's font (17 pt, as Compound's body), from its left edge.
        let width = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17)]).width
        XCTAssertLessThan(13 + width, frame.width * 0.85, "the draft fills the field: no room behind its end")
        let x: CGFloat
        switch tap {
        case .behindTheEnd: x = frame.width * 0.97
        // The text starts about 13 pt in (the text container's inset and line padding).
        case .onTheEnd: x = min(13 + width, frame.width - 4)
        case .inTheMiddle: x = 13 + width / 2
        }
        again.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: frame.height / 2)).tap()
        _ = waitUntil(timeout: 3) { (again.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        again.typeText("X")
        let value = again.value as? String ?? ""
        attach(app, "written on, \(tap)")
        if tap == .inTheMiddle {
            XCTAssertFalse(value.hasPrefix("X"), "a tap in the text wrote at its very start: \(value)")
        } else {
            XCTAssertEqual(value, text + "X", "a tap \(tap) wrote elsewhere than behind the draft")
        }
    }
}
