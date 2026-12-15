import CoreGraphics
import XCTest
@testable import iphoneblog

/// The iPad's corner card takes room only from what stands under it, by its real height (#385).
@MainActor
final class MiniPlayerRoomTests: XCTestCase {
    /// An 11-inch iPad in landscape: the card 400 × 62 in the bottom trailing corner, 20 pt in
    /// from the edges and the safe area's foot.
    private let card = CGRect(x: 1210 - 20 - 400, y: 834 - 20 - 20 - 62, width: 400, height: 62)

    func testAScreenUnderTheCardEndsAboveIt() {
        let detail = CGRect(x: 400, y: 80, width: 794, height: 738)
        let room = MiniPlayerRoom.cornerRoom(screen: detail, foot: detail.maxY, card: card)
        XCTAssertEqual(detail.maxY - room, card.minY - MiniPlayerRoom.gap, "the screen does not end just above the card")
        XCTAssertGreaterThan(room, 70, "the old fixed 70 pt left the card over the composer")
    }

    func testAListBesideTheCardKeepsItsHeight() {
        let list = CGRect(x: 16, y: 80, width: 380, height: 738)
        XCTAssertEqual(MiniPlayerRoom.cornerRoom(screen: list, foot: list.maxY, card: card), 0)
    }

    func testTheSafeAreaBelowCounts() {
        let tab = CGRect(x: 0, y: 0, width: 1210, height: 834)
        XCTAssertEqual(MiniPlayerRoom.cornerRoom(screen: tab, foot: tab.maxY - 20, card: card), 62 + 20 + MiniPlayerRoom.gap)
    }

    func testNoCardMeasuredNoRoom() {
        XCTAssertEqual(MiniPlayerRoom.cornerRoom(screen: CGRect(x: 0, y: 0, width: 100, height: 100), foot: 100, card: .zero), 0)
    }
}
