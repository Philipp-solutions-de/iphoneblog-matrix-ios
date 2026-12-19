import XCTest
@testable import iphoneblog

/// A reply's picture in an article's discussion loads the copy that is sharp where it is drawn
/// (#474): the public thumbnail (320 px) was shown up to 280 pt wide, blurry on 2x and 3x screens.
final class ReplyPictureTests: XCTestCase {
    private let full = URL(string: "https://example.org/_iphoneblog/v1/blog/media/abc.jpg")!
    private let thumb = URL(string: "https://example.org/_iphoneblog/v1/blog/media/abc-t.jpg")!

    private func media(w: Int = 800, h: Int = 600, thumbW: Int? = 320, thumbH: Int? = 240) -> GuestAPI.Media {
        GuestAPI.Media(url: full, w: w, h: h, thumbnailUrl: thumbW == nil ? nil : thumb, thumbnailW: thumbW, thumbnailH: thumbH)
    }

    /// 280 pt on a 3x iPhone needs 840 px, on a 2x one 560 px: the 320 px thumbnail is too small.
    func testTheRowLoadsTheFullCopyOnRetinaScreens() {
        XCTAssertEqual(ReplyPicture.source(media(), width: 280, scale: 3), full)
        XCTAssertEqual(ReplyPicture.source(media(), width: 280, scale: 2), full)
    }

    /// The thumbnail only where it has the drawn pixels.
    func testTheThumbnailOnlyWhereItIsSharp() {
        XCTAssertEqual(ReplyPicture.source(media(), width: 160, scale: 2), thumb, "320 px for 160 pt at 2x")
        XCTAssertEqual(ReplyPicture.source(media(), width: 280, scale: 1), thumb, "320 px for 280 pt at 1x")
    }

    /// A small picture: its full copy is no sharper than the thumbnail, so the thumbnail does.
    func testASmallPictureKeepsItsThumbnail() {
        XCTAssertEqual(ReplyPicture.source(media(w: 330, h: 200, thumbW: 320, thumbH: 194), width: 280, scale: 3), thumb)
    }

    func testWithoutAThumbnailTheFullCopy() {
        XCTAssertEqual(ReplyPicture.source(media(thumbW: nil, thumbH: nil), width: 160, scale: 2), full)
    }
}
