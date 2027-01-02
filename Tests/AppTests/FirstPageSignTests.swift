import IBChatKit
import XCTest

/// Where a room's loading sign stands while its first messages load (hub#151): in the middle of
/// the empty part, not right above the composer.
final class FirstPageSignTests: XCTestCase {
    private func center(_ contentHeight: CGFloat, endReached: Bool = false) -> CGFloat? {
        ChatFirstPage.signCenter(top: 100, bottom: 700, contentHeight: contentHeight, endReached: endReached)
    }

    func testAnEmptyRoomShowsItInTheMiddle() {
        XCTAssertEqual(center(0), 400)
    }

    func testAboveTheNewestMessageItStandsInTheMiddleOfTheRest() {
        XCTAssertEqual(center(100), 350)
    }

    func testAFilledRoomLeavesItToTheRowAboveTheOldestMessage() {
        XCTAssertNil(center(300))
        XCTAssertNil(center(5000))
    }

    func testARoomLoadedToItsStartShowsNone() {
        XCTAssertNil(center(0, endReached: true))
        XCTAssertNil(center(100, endReached: true))
    }
}
