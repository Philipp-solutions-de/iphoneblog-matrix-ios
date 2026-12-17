import XCTest
@testable import iphoneblog

/// The video page's sheets rest right under the video (ios#454): the correction a sheet makes
/// once it sees where its top edge landed. The numbers are the simulators' (December 2026).
final class VideoPageSheetTests: XCTestCase {
    /// iPhone 17 Pro: the video ends at 288, a 586 pt sheet's top stood at 270.7 (17.3 pt over it).
    func testASheetOverTheVideoGetsLower() throws {
        let fix = try XCTUnwrap(VideoPageSheet.corrected(height: 586, top: 270.7, videoBottom: 288, lift: 0))
        XCTAssertEqual(fix.height, 568.7, accuracy: 0.01)
        XCTAssertEqual(fix.lift, 17.3, accuracy: 0.01)
    }

    /// iPhone SE: the video ends at 231, the sheet's top stood at 241 (a 10 pt gap).
    func testASheetBelowTheVideoGetsTaller() throws {
        let fix = try XCTUnwrap(VideoPageSheet.corrected(height: 436, top: 241, videoBottom: 231, lift: 0))
        XCTAssertEqual(fix.height, 446, accuracy: 0.01)
        XCTAssertEqual(fix.lift, -10, accuracy: 0.01)
    }

    /// The margin learned adds up with what was learned before.
    func testTheMarginAddsToTheOneLearned() throws {
        let fix = try XCTUnwrap(VideoPageSheet.corrected(height: 570, top: 287, videoBottom: 288, lift: 17))
        XCTAssertEqual(fix.lift, 18, accuracy: 0.01)
    }

    /// Right already, or a reading that is no resting sheet's (sliding in from the bottom, or
    /// pulled far by the reader): no change.
    func testNoChangeWhenRightOrNotResting() {
        XCTAssertNil(VideoPageSheet.corrected(height: 568, top: 288.3, videoBottom: 288, lift: 17))
        XCTAssertNil(VideoPageSheet.corrected(height: 568, top: 874, videoBottom: 288, lift: 17))
        XCTAssertNil(VideoPageSheet.corrected(height: 568, top: 120, videoBottom: 288, lift: 17))
    }

    /// Never shorter than 200 pt, whatever the reading.
    func testNeverShorterThan200() throws {
        let fix = try XCTUnwrap(VideoPageSheet.corrected(height: 230, top: 250, videoBottom: 300, lift: 0))
        XCTAssertEqual(fix.height, 200)
    }
}
