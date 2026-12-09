import XCTest

/// The back swipe in a #one room works as in iOS (#289, "Yes, like iOS"): the room follows the
/// finger from the left edge, springs back when let go early, and closes on a full swipe. The
/// room has no navigation bar; the back button sits in its pills.
final class RoomBackSwipeUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func openRoom() throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(app.buttons["one.roomBar.back"].waitForExistence(timeout: 10), "no back button in the pills")
        return app
    }

    /// From the screen's left edge to `to` (share of the width), held there so the finger stops
    /// before it lifts: no flick.
    private func swipeFromLeftEdge(_ app: XCUIApplication, to: CGFloat, hold: TimeInterval) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: hold)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Let go a quarter of the way: the room springs back and stays open, with the back button
    /// where it was. The old strip closed the room after 60 pt, a quarter of the way included.
    /// Then a full swipe goes back to the hub.
    func testAHalfSwipeSpringsBackAndAFullSwipeGoesBack() throws {
        let app = try openRoom()
        let back = app.buttons["one.roomBar.back"]
        let restingX = back.frame.minX

        swipeFromLeftEdge(app, to: 0.3, hold: 0.6)
        sleep(1) // the spring back
        attach(app, "after the half swipe")
        XCTAssertTrue(app.buttons["room-send_button"].exists, "a half swipe closed the room")
        XCTAssertFalse(app.buttons["one.threads"].isHittable, "the hub is on top after a half swipe")
        XCTAssertTrue(back.isHittable, "the back button is not hittable after the spring back")
        XCTAssertEqual(back.frame.minX, restingX, accuracy: 2, "the room did not spring all the way back")

        swipeFromLeftEdge(app, to: 0.9, hold: 0.1)
        XCTAssertTrue(app.buttons["room-send_button"].waitForNonExistence(timeout: 10), "a full swipe left the room open")
        XCTAssertTrue(app.buttons["one.threads"].waitForExistence(timeout: 10), "a full swipe did not land on the hub")
        attach(app, "after the full swipe")
    }
}
