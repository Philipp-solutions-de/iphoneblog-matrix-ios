import XCTest

/// Before someone's first post, once: who will see it, with "Verstanden". Ben (a #one member
/// who has not read it yet) sends twice; the notice comes only before the first.
final class PostingNoticeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testNoticeBeforeTheFirstPostOnly() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER3"],
              let password = env["IPHONEBLOG_TEST_PASSWORD3"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_DEV_USER": user, "IPHONEBLOG_DEV_PASSWORD": password,
        ], fresh: true) // the notice comes before the first post of a session
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "channel did not open")

        // Right after the sign-in the room can still load, and a tap then does not reach the field:
        // again, up to three times. Without the focus the text would have nowhere to go.
        for _ in 0..<3 {
            composer.tap()
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate { element, _ in
                ((element as? XCUIElement)?.value(forKey: "hasKeyboardFocus") as? Bool) == true
            }, object: composer)
            if XCTWaiter.wait(for: [focused], timeout: 5) == .completed { break }
        }
        composer.typeText("Mein erster Beitrag")
        app.buttons["room-send_button"].tap()
        let ok = app.buttons["posting-notice.ok"]
        XCTAssertTrue(ok.waitForExistence(timeout: 20), "no notice before the first post")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'öffentlich auf iphoneblog.de'")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "posting-notice"
        shot.lifetime = .keepAlways
        add(shot)
        ok.tap()
        let first = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Mein erster Beitrag'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20), "the first post was not sent after Verstanden")

        composer.tap()
        composer.typeText("Und noch einer")
        app.buttons["room-send_button"].tap()
        XCTAssertFalse(ok.waitForExistence(timeout: 4), "the notice came again")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Und noch einer'")).firstMatch.waitForExistence(timeout: 20))
    }
}
