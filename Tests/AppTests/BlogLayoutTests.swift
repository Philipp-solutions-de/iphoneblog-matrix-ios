import XCTest
@testable import iphoneblog

/// The blog page is clipped to the screen's width (Alex O., #bugs 2026-12-05: an old post slid
/// sideways; the first guard, which moved the scroll position back, made the page jitter).
@MainActor
final class BlogLayoutTests: XCTestCase {
    func testThePageIsClippedSidewaysNotScrolledBack() {
        XCTAssertTrue(BlogLayout.css.contains("overflow-x: clip"))
        let script = BlogLayout.clipSideways
        XCTAssertTrue(script.source.contains(BlogLayout.css))
        XCTAssertTrue(script.isForMainFrameOnly)
    }
}

/// The page's end clears the tab bar (#203).
final class BlogBottomRoomTests: XCTestCase {
    func testTheBarsHeightIsAddedOnce() {
        XCTAssertGreaterThanOrEqual(BlogLayout.pageEndMargin, 24, "the last link too close to the tab bar")
        XCTAssertEqual(BlogLayout.bottomRoom(bar: 83, kept: 0), 111)
        XCTAssertEqual(BlogLayout.bottomRoom(bar: 83, kept: 34), 77, "the home indicator counted twice")
        XCTAssertEqual(BlogLayout.bottomRoom(bar: 0, kept: 34), 0)
        XCTAssertEqual(BlogLayout.bottomRoom(bar: 83, kept: -5), 111)
    }
}
