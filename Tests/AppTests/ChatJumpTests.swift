@testable import IBChatKit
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

    /// A video opened in its message (hub#252): the list moves only as far as it takes to show all of it.
    func testWhatOpenedShowsWhole() {
        func revealed(_ part: ClosedRange<CGFloat>, limits: ClosedRange<CGFloat>? = nil) -> CGFloat {
            ChatJump.revealed(part, from: 1_000, height: height, top: top, bottom: bottom, limits: limits ?? self.limits)
        }
        XCTAssertEqual(revealed(1_200...1_400), 1_000, "it shows, and the list moved")
        XCTAssertEqual(onScreen(1_050...1_250, at: revealed(1_050...1_250)).bottom, height - bottom - 8)
        XCTAssertEqual(onScreen(1_600...1_800, at: revealed(1_600...1_800)).top, top + 8)
        XCTAssertEqual(onScreen(1_000...2_000, at: revealed(1_000...2_000)).top, top + 8, "a taller one shows its top")
        XCTAssertEqual(revealed(1_050...1_250, limits: 950...2_000), 950, "the end of the list")
    }

    // MARK: The light

    /// Two lists, as a room and its thread side by side.
    private let room = ObjectIdentifier(NSString.self), thread = ObjectIdentifier(NSArray.self)

    func testTheLightComesOnceForTheMessageJumpedTo() {
        let light = ChatJumpLight(), now = Date()
        XCTAssertNil(light.begins(on: "$a", in: room, at: now), "a light before any jump")
        light.land(on: "$a", at: now)
        XCTAssertEqual(light.begins(on: "$a", in: room, at: now), now)
        XCTAssertNil(light.begins(on: "$b", in: room, at: now), "another message lights up")
    }

    /// The row is drawn anew when the reader scrolls back to it later; a second jump lights again.
    func testScrollingBackDoesNotLightAgainButASecondJumpDoes() {
        let light = ChatJumpLight(), now = Date(), later = now.addingTimeInterval(5)
        light.land(on: "$a", at: now)
        _ = light.begins(on: "$a", in: room, at: now)
        XCTAssertNil(light.begins(on: "$a", in: room, at: later))
        light.land(on: "$a", at: later)
        XCTAssertEqual(light.begins(on: "$a", in: room, at: later), later)
    }

    /// On a busy device the row was drawn 1.4 s after it should light, and stayed dark (ios#584).
    func testARowDrawnLateStillLightsUp() {
        let light = ChatJumpLight(), now = Date(), drawn = now.addingTimeInterval(1.5)
        light.land(on: "$a", at: now)
        light.land(on: "$b", at: drawn)
        XCTAssertEqual(light.begins(on: "$a", in: room, at: drawn), drawn)
        XCTAssertNil(light.begins(on: "$a", in: room, at: drawn.addingTimeInterval(5)), "it lights up again")
    }

    /// Nobody saw it, and the reader has long gone elsewhere.
    func testARowNeverDrawnDoesNotLightUpMuchLater() {
        let light = ChatJumpLight(), now = Date()
        light.land(on: "$a", at: now)
        XCTAssertNil(light.begins(on: "$a", in: room, at: now.addingTimeInterval(30)))
    }

    /// The table can give a message another cell while it is lit: the light goes on there and does
    /// not begin again (ios#584).
    func testAnotherCellGoesOnWithTheSameLight() {
        let light = ChatJumpLight(), now = Date()
        light.land(on: "$a", at: now)
        XCTAssertEqual(light.begins(on: "$a", in: room, at: now), now)
        XCTAssertEqual(light.begins(on: "$a", in: room, at: now.addingTimeInterval(0.4)), now)
    }

    func testTwoListsWithTheSameMessageBothLightUp() {
        let light = ChatJumpLight(), now = Date(), next = now.addingTimeInterval(0.4)
        light.land(on: "$a", at: now)
        XCTAssertEqual(light.begins(on: "$a", in: room, at: now), now)
        XCTAssertEqual(light.begins(on: "$a", in: thread, at: next), next)
    }

    func testTheLightComesStaysAndGoes() {
        for (time, strength) in [(-0.1, 0), (0, 0), (0.075, 0.5), (0.15, 1), (0.75, 1), (1.25, 0.5), (1.75, 0), (3, 0)] {
            XCTAssertEqual(ChatJumpLight.strength(after: time), strength, accuracy: 0.001, "after \(time) s")
        }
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

    /// While a room opens the app gets a second room ready, and that room's start ended the first
    /// room's opening: its second ask went to the middle and lit up, as a jump (ios#582).
    func testASecondRoomsStartEndsNoOpening() {
        let start = ChatReadStart()
        _ = start.start("$roomA")
        XCTAssertTrue(start.didOpen("$roomA"))
        _ = start.start("$roomB")
        XCTAssertTrue(start.didOpen("$roomA"), "the second room's start ended the first room's opening")
        XCTAssertTrue(start.didOpen("$roomB"))
        XCTAssertTrue(start.didOpen("$roomA"), "the second room's opening ended the first room's")
        start.settled("$roomA")
        XCTAssertTrue(start.didOpen("$roomB"), "the first room's landing ended the second room's opening")
        // Going to the first room's message after it settled is a jump, and a jump to another
        // message still ends every opening (testAJumpElsewhereEndsAnOpening): no ask names its
        // table, so a jump cannot tell its own room's opening from another's.
        XCTAssertFalse(start.didOpen("$roomA"), "going to it after it settled is a jump")
    }

    /// A link to the message a room opened on is a jump, also while the room still settles.
    func testALinkToTheStartIsAJump() {
        let start = ChatReadStart()
        _ = start.start("$unread")
        XCTAssertTrue(start.didOpen("$unread"))
        XCTAssertEqual(start.link("$unread"), "$unread")
        XCTAssertFalse(start.didOpen("$unread"))
    }

    /// New messages that come into view together light up together, each once (ios#551, C21).
    func testSeveralNewMessagesLightUpTogether() {
        let light = ChatJumpLight(), now = Date()
        light.land(on: "$a", at: now)
        light.land(on: "$b", at: now)
        for id in ["$a", "$b"] {
            XCTAssertEqual(light.begins(on: id, in: room, at: now), now, id)
        }
        XCTAssertNil(light.landing(on: "$c"))
    }

    func testAReplyALinkNamedIsAJump() {
        let start = ChatReadStart()
        XCTAssertEqual(start.link("$reply"), "$reply")
        XCTAssertFalse(start.didOpen("$reply"))
    }
}
