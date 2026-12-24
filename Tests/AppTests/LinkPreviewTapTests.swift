@testable import IBChatKit
import LinkPresentation
import XCTest

/// Which link cards in the chat keep LPLinkView's own tap (hub#190): a video's, which plays in
/// the card, but never one that leads to buying #one.
@MainActor
final class LinkPreviewTapTests: XCTestCase {
    private let page = URL(string: "https://example.org/")!
    private var before: (@MainActor (URL) -> Bool)?

    override func setUp() async throws {
        before = ChatKitLinks.opensNothing
        ChatKitLinks.opensNothing = { $0.host() == "blocked.example.org" }
    }

    override func tearDown() async throws {
        ChatKitLinks.opensNothing = before
    }

    private func video() -> LPLinkMetadata {
        let metadata = LPLinkMetadata()
        metadata.remoteVideoURL = URL(string: "https://example.org/video.mp4")
        return metadata
    }

    func testOnlyAVideosCardKeepsItsOwnTap() {
        XCTAssertFalse(LinkPreviewTap.keepsItsOwnTap(page, metadata: nil), "not loaded yet")
        XCTAssertFalse(LinkPreviewTap.keepsItsOwnTap(page, metadata: LPLinkMetadata()))
        XCTAssertTrue(LinkPreviewTap.keepsItsOwnTap(page, metadata: video()))
        let file = LPLinkMetadata()
        file.videoProvider = NSItemProvider()
        XCTAssertTrue(LinkPreviewTap.keepsItsOwnTap(page, metadata: file))
    }

    /// App Review 3.1.3(f): the block on buying #one wins over playing in the card.
    func testABlockedLinksVideoCardFollowsTheRules() {
        let blocked = URL(string: "https://blocked.example.org/")!
        XCTAssertFalse(LinkPreviewTap.keepsItsOwnTap(blocked, metadata: video()))
    }
}
