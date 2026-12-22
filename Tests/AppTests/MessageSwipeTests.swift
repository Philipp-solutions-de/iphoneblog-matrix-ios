@testable import IBChatKit
import XCTest

/// A message's swipe (Shim/MessageSwipe.swift): how far the row moves, and what letting go does.
/// Right as in Apple Mail (hub#145): short leaves the row open, past half the row acts.
final class MessageSwipeTests: XCTestCase {
    private let width: CGFloat = 402
    /// "Thread öffnen" and "Zitieren" in a channel, "Zitieren" alone in a thread.
    private let both = MessageSwipeMath.reveal(widths: [92, 68])
    private let quote = MessageSwipeMath.reveal(widths: [68])

    func testTheGapHoldsTheButtons() {
        XCTAssertEqual(both, 92 + 6 + 68 + 8)
        XCTAssertEqual(quote, 68 + 8)
        XCTAssertEqual(MessageSwipeMath.reveal(widths: []), 0)
    }

    func testAShortSwipeLeavesTheRowOpen() {
        for reveal in [both, quote] {
            XCTAssertEqual(MessageSwipeMath.outcome(offset: reveal / 2 + 1, width: width, reveal: reveal), .open)
            XCTAssertEqual(MessageSwipeMath.outcome(offset: reveal, width: width, reveal: reveal), .open)
        }
    }

    func testAFullSwipeActs() {
        // Half the row for one button; two need their width and 40 pt.
        XCTAssertEqual(MessageSwipeMath.outcome(offset: 200, width: width, reveal: quote), .open)
        XCTAssertEqual(MessageSwipeMath.outcome(offset: 201, width: width, reveal: quote), .full)
        XCTAssertEqual(MessageSwipeMath.outcome(offset: both + 39, width: width, reveal: both), .open)
        XCTAssertEqual(MessageSwipeMath.outcome(offset: both + 40, width: width, reveal: both), .full)
    }

    func testATinySwipeCloses() {
        XCTAssertEqual(MessageSwipeMath.outcome(offset: both / 2, width: width, reveal: both), .closed)
        XCTAssertEqual(MessageSwipeMath.outcome(offset: 0, width: width, reveal: quote), .closed)
    }

    /// A wide iPad row acts after 240 pt, not after half its width.
    func testAWideRowNeedsNoLongerSwipe() {
        XCTAssertEqual(MessageSwipeMath.outcome(offset: 239, width: 1000, reveal: both), .open)
        XCTAssertEqual(MessageSwipeMath.outcome(offset: 240, width: 1000, reveal: both), .full)
    }

    func testRightFollowsTheFinger() {
        XCTAssertEqual(MessageSwipeMath.offset(dx: 120, width: width, allowsRight: true), 120)
        XCTAssertEqual(MessageSwipeMath.offset(dx: 900, width: width, allowsRight: true), width)
        XCTAssertEqual(MessageSwipeMath.offset(dx: 200, width: width, allowsRight: false), 0, "no button, no movement")
    }

    func testAnOpenRowSwipedBackClosesAndDoesNotReact() {
        XCTAssertEqual(MessageSwipeMath.offset(dx: -30, start: both, width: width, allowsRight: true), both - 30)
        XCTAssertEqual(MessageSwipeMath.offset(dx: -400, start: both, width: width, allowsRight: true), 0)
    }

    /// The left swipe is as it was: eased, 100 pt at most, past 50 pt after about 134 pt.
    func testLeftSwipeIsUnchanged() {
        XCTAssertGreaterThan(MessageSwipeMath.offset(dx: -130, width: width, allowsRight: true), -50)
        XCTAssertLessThan(MessageSwipeMath.offset(dx: -140, width: width, allowsRight: true), -50)
        XCTAssertEqual(MessageSwipeMath.offset(dx: -2000, width: width, allowsRight: true), -100)
        XCTAssertEqual(MessageSwipeMath.offset(dx: -200, width: width, allowsRight: false),
                       MessageSwipeMath.offset(dx: -200, width: width, allowsRight: true))
    }

    func testButtonsStayInReach() {
        // One line under a follow-up message's space: up into it.
        let line = MessageSwipeMath.buttonFrame(rowHeight: 22, touchY: 11, roomAbove: 16)
        XCTAssertEqual(line.minY, -14)
        XCTAssertEqual(line.height, 36)
        // One line under the sender's name: no further up than the space there.
        XCTAssertEqual(MessageSwipeMath.buttonFrame(rowHeight: 22, touchY: 11, roomAbove: 3).minY, -3)
        // A long message: at the finger, inside the message.
        XCTAssertEqual(MessageSwipeMath.buttonFrame(rowHeight: 800, touchY: 400, roomAbove: 16).minY, 372)
        XCTAssertEqual(MessageSwipeMath.buttonFrame(rowHeight: 800, touchY: 2, roomAbove: 16).minY, 0)
        XCTAssertEqual(MessageSwipeMath.buttonFrame(rowHeight: 800, touchY: 799, roomAbove: 16).minY, 744)
    }
}
