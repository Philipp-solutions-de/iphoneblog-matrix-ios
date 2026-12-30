import XCTest

/// The date that floats over a #one room while it scrolls (Element X's floating date) stands
/// below the room bar, not behind it (ios#457: on an iPhone 18 Pro Max, build 919, it sat behind
/// the bar with the room's name). The Glass room bar floats over the timeline; the date kept
/// the timeline's own top. A room of its own in #one, so the shared channel stays as it is.
final class RoomDateUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheFloatingDateStandsBelowTheRoomBar() throws {
        // The iPad opens a #one room in the Foyer's card, with no bar floating over it.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "no floating room bar on the iPad")
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Datumtest \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        try me.send("Hallo", in: room)
        try other.join(room)
        for n in 1...40 { _ = try other.send("Datum \(n) \(stamp)", in: room) }

        let app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        let newest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Datum 40 \(stamp)")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 60), "the room does not show its messages")
        let back = app.buttons["one.roomBar.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no room bar")
        let pills = app.descendants(matching: .any)["one.roomBar"]
        let barBottom = max(back.frame.maxY, pills.exists ? pills.frame.maxY : 0)

        // Up through the room: the date shows while it moves and a moment after.
        let date = app.descendants(matching: .any)["room.floatingDate"]
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        var seen: CGRect?
        for _ in 0..<4 where seen == nil {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 600, thenHoldForDuration: 0.3)
            // One look finds the date and measures it: it fades, and on a busy Mac a second look comes too late.
            if date.waitForExistence(timeout: 1) { seen = try? date.snapshot().frame }
        }
        let frame = try XCTUnwrap(seen, "no floating date while the room scrolls")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "room-floating-date"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertGreaterThanOrEqual(frame.minY, barBottom,
                                    "the floating date at \(frame) is behind the room bar (to \(barBottom))")
        XCTAssertLessThan(frame.minY, barBottom + 40, "the floating date at \(frame) is far below the room bar (to \(barBottom))")
    }

    private func launch(room: String) -> XCUIApplication {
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
        return app
    }
}
