import XCTest
@testable import iphoneblog

/// The video player's scrubber knob (#307): the whole dot inside the bar at every position.
final class ScrubberKnobTests: XCTestCase {
    func testTheKnobStaysInsideTheBar() {
        for diameter: CGFloat in [12, 18] {
            let width: CGFloat = 350
            let start = ScrubberKnob.centre(progress: 0, width: width, diameter: diameter)
            let end = ScrubberKnob.centre(progress: 1, width: width, diameter: diameter)
            XCTAssertEqual(start - diameter / 2, 0, "at 0:00 the dot's left edge is the bar's")
            XCTAssertEqual(end + diameter / 2, width, "at the end the dot's right edge is the bar's")
            XCTAssertEqual(ScrubberKnob.centre(progress: -1, width: width, diameter: diameter), start)
            XCTAssertEqual(ScrubberKnob.centre(progress: 2, width: width, diameter: diameter), end)
            XCTAssertEqual(ScrubberKnob.centre(progress: 0.5, width: width, diameter: diameter), width / 2)
        }
    }

    func testAFingerSeeksWhereTheKnobWouldStand() {
        let width: CGFloat = 350, diameter: CGFloat = 18
        for progress in [0, 0.25, 0.5, 1] {
            let x = ScrubberKnob.centre(progress: progress, width: width, diameter: diameter)
            XCTAssertEqual(ScrubberKnob.progress(at: x, width: width, diameter: diameter), progress, accuracy: 0.0001)
        }
        XCTAssertEqual(ScrubberKnob.progress(at: 0, width: width, diameter: diameter), 0)
        XCTAssertEqual(ScrubberKnob.progress(at: width, width: width, diameter: diameter), 1)
        XCTAssertEqual(ScrubberKnob.progress(at: 5, width: 10, diameter: 18), 0, "a bar narrower than the knob")
    }
}
