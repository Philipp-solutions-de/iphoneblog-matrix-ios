import UIKit
import XCTest
@testable import iphoneblog

/// Avatars are kept by address and size (#386): a 20 pt thumbnail drawn at 40 pt looked soft.
@MainActor
final class AvatarStoreTests: XCTestCase {
    private func image(pixels: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format).image { _ in }
    }

    override func tearDown() {
        AvatarStore.shared.reset()
        super.tearDown()
    }

    /// A small thumbnail serves its own size, not a larger one: that loads anew.
    func testASmallThumbnailIsNotReusedLarger() {
        let store = AvatarStore.shared
        store.remember(image(pixels: 60), for: "mxc://a")
        XCTAssertNotNil(store.cached("mxc://a", pixels: 60), "20 pt (60 px) should come from the cache")
        XCTAssertNil(store.cached("mxc://a", pixels: 84), "a 20 pt thumbnail reused at 28 pt")
        XCTAssertNil(store.cached("mxc://a", pixels: 120), "a 20 pt thumbnail reused at 40 pt")
    }

    /// A larger one serves every size up to its own, and a smaller one loaded later does not
    /// replace it.
    func testALargerThumbnailServesSmallerSizes() {
        let store = AvatarStore.shared
        store.remember(image(pixels: 120), for: "mxc://b")
        XCTAssertNotNil(store.cached("mxc://b", pixels: 60))
        store.remember(image(pixels: 60), for: "mxc://b")
        XCTAssertNotNil(store.cached("mxc://b", pixels: 120), "the smaller thumbnail replaced the larger")
        XCTAssertNil(store.cached("mxc://c", pixels: 60))
    }
}
