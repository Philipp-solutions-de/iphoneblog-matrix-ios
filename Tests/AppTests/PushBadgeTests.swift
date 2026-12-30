import XCTest
@testable import iphoneblog

/// One count on the app icon (ios#373): a message push showed nothing on the icon until the app
/// was opened, then the app's own count appeared.
final class PushBadgeTests: XCTestCase {
    /// The payload Sygnal sends for a message (event_id_only): the count is `unread_count`,
    /// not `aps.badge`, so the extension has to put it on the icon.
    func testAMessagePushPutsTheServersCountOnTheIcon() {
        let push: [AnyHashable: Any] = [
            "aps": ["mutable-content": 1, "category": "message", "alert": ["loc-key": "Notification", "loc-args": []]],
            "room_id": "!room:example.org", "event_id": "$event", "unread_count": 2,
        ]
        XCTAssertEqual(PushBadge.badge(from: push), 2)
        XCTAssertEqual(PushBadge.badge(from: ["unread_count": "3"]), 3)
        XCTAssertEqual(PushBadge.badge(from: ["unread_count": 0]), 0, "zero clears the icon")
    }

    /// Blocked on a slow connection: the server goes on counting what was unread there (ios#624).
    func testAPushLeavesOutWhatOnlyTheServerCounts() {
        XCTAssertEqual(PushBadge.badge(from: ["unread_count": 3], blockedUnread: 2), 1)
        XCTAssertEqual(PushBadge.badge(from: ["unread_count": 1], blockedUnread: 2), 0, "read on another device meanwhile")
        XCTAssertNil(PushBadge.badge(from: [:], blockedUnread: 2))
    }

    func testAPushWithoutACountLeavesTheIconAlone() {
        XCTAssertNil(PushBadge.badge(from: ["room_id": "!room:example.org", "event_id": "$event"]))
        XCTAssertNil(PushBadge.badge(from: ["unread_count": -1]))
        XCTAssertNil(PushBadge.badge(from: ["unread_count": "viele"]))
    }
}
