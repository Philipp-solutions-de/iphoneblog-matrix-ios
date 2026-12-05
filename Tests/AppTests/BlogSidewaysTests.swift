import XCTest
@testable import iphoneblog

/// The Blog page does not slide sideways unzoomed (Alex O., #bugs 2026-12-05: an old post's
/// too-wide quote cut the text off on the left).
final class BlogSidewaysTests: XCTestCase {
    func testAShiftedPageGoesBackToItsLeftEdge() {
        XCTAssertEqual(BlogSideways.pinnedX(offsetX: 14, insetLeft: 0, zoom: 1, minimumZoom: 1), 0)
        XCTAssertEqual(BlogSideways.pinnedX(offsetX: 3, insetLeft: 8, zoom: 1, minimumZoom: 1), -8)
        XCTAssertNil(BlogSideways.pinnedX(offsetX: 0, insetLeft: 0, zoom: 1, minimumZoom: 1), "already at the edge")
    }

    func testZoomedInTheReaderPansFreely() {
        XCTAssertNil(BlogSideways.pinnedX(offsetX: 120, insetLeft: 0, zoom: 2, minimumZoom: 1))
    }
}
