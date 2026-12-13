import XCTest
@testable import iphoneblog

/// The icon's number after a push (ios#366): everything read, and the icon still showed the
/// push's number, because the app's count had not changed since it last wrote it.
final class IconBadgeTests: XCTestCase {
    func testTheSameCountIsWrittenOnce() {
        var badge = IconBadge()
        XCTAssertEqual(badge.update(0), 0, "the first count replaces whatever the icon showed")
        XCTAssertNil(badge.update(0))
        XCTAssertEqual(badge.update(2), 2)
    }

    func testAfterAPushTheUnchangedCountIsWrittenAgain() {
        var badge = IconBadge()
        _ = badge.update(0)
        // In the background a push sets the icon to the server's count; the app comes back with 0.
        XCTAssertEqual(badge.iconMayHaveChanged(), 0, "the icon keeps the push's number")
        XCTAssertNil(badge.update(0), "written once is enough")
    }

    func testTheCountWrittenAfterAPushIsTheLatest() {
        var badge = IconBadge()
        _ = badge.update(3)
        _ = badge.update(1)
        XCTAssertEqual(badge.iconMayHaveChanged(), 1)
    }
}
