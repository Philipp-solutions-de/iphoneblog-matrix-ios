import XCTest

/// A room in #one shows its newest message at larger text sizes: opened with news, with nothing new,
/// and a second time from what the device kept.
final class LargeTextRoomUITests: NewestMessageTestCase {
    func testWithNewsAtXL() throws { try withNews("UICTContentSizeCategoryXL") }
    func testWithNewsAtXXL() throws { try withNews("UICTContentSizeCategoryXXL") }
    func testWithNewsAtAccessibilityXL() throws { try withNews("UICTContentSizeCategoryAccessibilityXL") }

    func testNothingNewAtXL() throws { try nothingNew("UICTContentSizeCategoryXL") }
    func testNothingNewAtXXL() throws { try nothingNew("UICTContentSizeCategoryXXL") }
    func testNothingNewAtAccessibilityXL() throws { try nothingNew("UICTContentSizeCategoryAccessibilityXL") }

    /// The room opens at the first new message, the arrow leads to the newest, and the next start opens there.
    private func withNews(_ size: String) throws {
        let room = try makeRoom(readUpTo: 15)
        var app = try open(room, size)
        try check(app, room, shows: 16, "opened with news")
        let jump = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(jump.waitForExistence(timeout: 10), "no Zum Ende springen at the first new message; \(trace.lists())")
        jump.tap()
        try check(app, room, shows: Self.count, "after Zum Ende springen")
        XCTAssertTrue(waitUntil(timeout: 30) { (try? room.me.receiptsCover(room.newest, in: room.id, thread: nil)) == true },
                      "no receipt for the newest message")
        app.terminate()

        app = try open(room, size)
        try check(app, room, shows: Self.count, "opened again from the device")
        XCTAssertTrue(app.buttons["room.jumpToEnd"].waitForNonExistence(timeout: 10), "opened again: Zum Ende springen with nothing new; \(trace.lists())")
    }

    /// The room opens at its newest message, without the arrow, the first time and the second.
    private func nothingNew(_ size: String) throws {
        let room = try makeRoom(readUpTo: Self.count)
        for start in ["opened with nothing new", "opened again from the device"] {
            let app = try open(room, size)
            let height = try check(app, room, shows: Self.count, start)
            // The size reached the app: a row of one line is 40 points tall as a rule, 66 at this one.
            if size.contains("Accessibility") { XCTAssertGreaterThan(height, 58, "the text is not at the size the test asked for") }
            XCTAssertTrue(app.buttons["room.jumpToEnd"].waitForNonExistence(timeout: 10),
                          "\(start): Zum Ende springen with nothing new; \(trace.lists())")
            app.terminate()
        }
    }
}
