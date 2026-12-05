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
