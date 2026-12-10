import XCTest
@testable import iphoneblog

/// The blog page is clipped to the screen's width (Alex O., #bugs 2026-12-05: an old post slid
/// sideways; the first guard, which moved the scroll position back, made the page jitter).
@MainActor
final class BlogLayoutTests: XCTestCase {
    func testThePageIsClippedSidewaysNotScrolledBack() {
        XCTAssertTrue(BlogLayout.css.contains("overflow-x: clip"))
        // On `html` it keeps the theme's sticky headline from sticking (#318).
        XCTAssertTrue(BlogLayout.css.hasPrefix("body {"), BlogLayout.css)
        XCTAssertFalse(BlogLayout.css.contains("html"), BlogLayout.css)
        let script = BlogLayout.clipSideways
        XCTAssertTrue(script.source.contains(BlogLayout.css))
        XCTAssertTrue(script.isForMainFrameOnly)
    }

    /// A page loaded at 0 points wide took the smallest srcset picture (w320) for good
    /// (2026-12-10): the web view starts at the screen's size.
    func testTheWebViewNeverStartsAtZeroWidth() {
        XCTAssertEqual(BlogLayout.startFrame(screen: CGRect(x: 0, y: 0, width: 1024, height: 1366)).width, 1024)
        XCTAssertGreaterThan(BlogLayout.startFrame(screen: .zero).width, 0)
        XCTAssertGreaterThan(BlogWebModel(start: URL(string: "about:blank")!).webView.frame.width, 0)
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
