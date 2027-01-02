import XCTest

/// A room in #one shows its newest message at larger text sizes: opened with news, with nothing new,
/// and a second time from what the device kept.
final class LargeTextRoomUITests: NewestMessageTestCase {
    func testWithNewsAtAccessibilityXL() throws { try withNews("UICTContentSizeCategoryAccessibilityXL") }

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
}
