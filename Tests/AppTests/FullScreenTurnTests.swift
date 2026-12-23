import UIKit
import XCTest
@testable import iphoneblog

/// Which full screen turns to landscape by itself, and to which side (hub#184).
final class FullScreenTurnTests: XCTestCase {
    func testAWideVideoOnAnIPhoneTurns() {
        XCTAssertTrue(OrientationGate.turns(videoSize: CGSize(width: 1920, height: 1080), onPad: false))
        XCTAssertTrue(OrientationGate.turns(videoSize: CGSize(width: 1080, height: 1080), onPad: false), "a square one too")
    }

    func testAVideoNotLoadedYetCountsAsWide() {
        XCTAssertTrue(OrientationGate.turns(videoSize: .zero, onPad: false))
    }

    func testAnUprightVideoStaysUpright() {
        XCTAssertFalse(OrientationGate.turns(videoSize: CGSize(width: 1080, height: 1920), onPad: false))
    }

    func testTheIPadNeverTurnsByItself() {
        XCTAssertFalse(OrientationGate.turns(videoSize: CGSize(width: 1920, height: 1080), onPad: true))
    }

    /// The side the phone is held in; held upright or flat (the orientation lock reports upright),
    /// the top of the picture goes to the left, as before.
    func testTheSideFollowsThePhone() {
        XCTAssertEqual(OrientationGate.landscape(heldAs: .landscapeRight), .landscapeLeft)
        XCTAssertEqual(OrientationGate.landscape(heldAs: .landscapeLeft), .landscapeRight)
        for held: UIDeviceOrientation in [.portrait, .faceUp, .faceDown, .unknown, .portraitUpsideDown] {
            XCTAssertEqual(OrientationGate.landscape(heldAs: held), .landscapeRight, "held \(held.rawValue)")
        }
    }
}
