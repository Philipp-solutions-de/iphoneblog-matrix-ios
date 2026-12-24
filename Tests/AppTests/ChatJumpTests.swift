import IBChatKit
import XCTest

/// A jump to one message (hub#164): it stands in the middle of the visible part, a taller one
/// from its top edge, and lights up once. The table is flipped: the offset is the screen's bottom
/// edge, and y grows upwards on screen.
@MainActor
final class ChatJumpTests: XCTestCase {
    private let height: CGFloat = 800, top: CGFloat = 100, bottom: CGFloat = 140
    private let limits: ClosedRange<CGFloat> = -140...10_000

    private func offset(_ row: ClosedRange<CGFloat>, limits: ClosedRange<CGFloat>? = nil) -> CGFloat {
        ChatJump.offset(row: row, height: height, top: top, bottom: bottom, limits: limits ?? self.limits)
    }

    /// Where the row's edges are on screen, measured from the table's top edge.
    private func onScreen(_ row: ClosedRange<CGFloat>, at offset: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        (offset + height - row.upperBound, offset + height - row.lowerBound)
    }

    func testARowStandsInTheMiddleBetweenTheBars() {
        let row: ClosedRange<CGFloat> = 3_000...3_060
        let edges = onScreen(row, at: offset(row))
        XCTAssertEqual((edges.top + edges.bottom) / 2, (top + height - bottom) / 2)
        XCTAssertEqual(edges.top - top, height - bottom - edges.bottom, "not as much room above as below")
    }

    func testARowTallerThanTheScreenStartsAtItsTopEdge() {
        let row: ClosedRange<CGFloat> = 3_000...4_500
        XCTAssertEqual(onScreen(row, at: offset(row)).top, top)
    }

    func testARowThatJustFitsShowsWhole() {
        let row: ClosedRange<CGFloat> = 3_000...(3_000 + height - top - bottom)
        let edges = onScreen(row, at: offset(row))
        XCTAssertEqual(edges.top, top)
        XCTAssertEqual(edges.bottom, height - bottom)
    }

    /// Near the newest and the oldest message the table cannot go far enough.
    func testTheEndsOfTheTimelineLimitIt() {
        XCTAssertEqual(offset(0...50), -140)
        XCTAssertEqual(offset(2_950...3_000, limits: -140...2_300), 2_300)
    }

    func testTheGlideStartsAtTheReadersPlaceOrHalfAScreenAway() {
        XCTAssertEqual(ChatJump.glideStart(from: 100, to: 700, height: height), 100)
        XCTAssertEqual(ChatJump.glideStart(from: 100, to: 5_000, height: height), 4_600)
        XCTAssertEqual(ChatJump.glideStart(from: 5_000, to: 100, height: height), 500)
    }

    // MARK: The light

    func testTheLightComesOnceForTheMessageJumpedTo() {
        let light = ChatJumpLight(), now = Date()
        XCTAssertFalse(ChatJumpLight.lights(light.landing, eventID: "$a", seen: nil, now: now), "a light before any jump")
        light.land(on: "$a", at: now)
        XCTAssertTrue(ChatJumpLight.lights(light.landing, eventID: "$a", seen: nil, now: now))
        XCTAssertFalse(ChatJumpLight.lights(light.landing, eventID: "$b", seen: nil, now: now), "another message lights up")
        XCTAssertFalse(ChatJumpLight.lights(light.landing, eventID: "$a", seen: light.landing?.number, now: now), "it lights up twice")
    }

    /// The row is drawn anew when the reader scrolls back to it later; a second jump lights again.
    func testScrollingBackDoesNotLightAgainButASecondJumpDoes() {
        let light = ChatJumpLight(), now = Date()
        light.land(on: "$a", at: now)
        let first = light.landing?.number
        XCTAssertFalse(ChatJumpLight.lights(light.landing, eventID: "$a", seen: nil, now: now.addingTimeInterval(5)))
        light.land(on: "$a", at: now.addingTimeInterval(5))
        XCTAssertTrue(ChatJumpLight.lights(light.landing, eventID: "$a", seen: first, now: now.addingTimeInterval(5)))
    }

    // MARK: What is a jump

    /// The first unread message keeps its place at the top; going to it later is a jump.
    func testTheFirstUnreadMessageIsNoJump() {
        let start = ChatReadStart()
        XCTAssertEqual(start.start("$unread"), "$unread")
        XCTAssertTrue(start.didOpen("$unread"))
        XCTAssertTrue(start.didOpen("$unread"), "the table's second ask moved it")
        start.settled("$unread")
        XCTAssertFalse(start.didOpen("$unread"))
    }

    /// The table asks again when the timeline changes while the room opens. On a busy device that
    /// came more than a second later, counted as a jump, and the room stood with its first new
    /// message in the middle for good (ios#551, C19).
    func testTheOpeningEndsWhenTheRoomStandsNotAfterASecond() async throws {
        let start = ChatReadStart()
        _ = start.start("$unread")
        XCTAssertTrue(start.didOpen("$unread"))
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertTrue(start.didOpen("$unread"), "a late second ask is still the opening")
    }

    /// Another message's landing ends nothing here.
    func testOnlyItsOwnLandingEndsAnOpening() {
        let start = ChatReadStart()
        _ = start.start("$unread")
        XCTAssertTrue(start.didOpen("$unread"))
        start.settled("$other")
        XCTAssertTrue(start.didOpen("$unread"))
    }

    /// Whoever asks for another message meanwhile ends it, and coming back is a jump.
    func testAJumpElsewhereEndsAnOpening() {
        let start = ChatReadStart()
        _ = start.start("$unread")
        XCTAssertTrue(start.didOpen("$unread"))
        XCTAssertFalse(start.didOpen("$other"))
        XCTAssertFalse(start.didOpen("$unread"))
    }

    /// New messages that come into view together light up together, each once (ios#551, C21).
    func testSeveralNewMessagesLightUpTogether() {
        let light = ChatJumpLight(), now = Date()
        light.land(on: "$a", at: now)
        light.land(on: "$b", at: now)
        for id in ["$a", "$b"] {
            let landing = light.landing(on: id)
            XCTAssertTrue(ChatJumpLight.lights(landing, eventID: id, seen: nil, now: now), id)
            XCTAssertFalse(ChatJumpLight.lights(landing, eventID: id, seen: landing?.number, now: now), "\(id) lights up twice")
        }
        XCTAssertNil(light.landing(on: "$c"))
    }

    func testAReplyALinkNamedIsAJump() {
        let start = ChatReadStart()
        XCTAssertEqual(start.link("$reply"), "$reply")
        XCTAssertFalse(start.didOpen("$reply"))
    }
}
