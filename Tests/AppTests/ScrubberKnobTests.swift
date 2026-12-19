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

    /// The podcast page's bar has no knob (#395 pin): with a knob of size 0 the fill ends where a
    /// finger is, the width times the share played, and a finger at x asks for x / width, as the
    /// audio scrubber computed it before it moved onto the one scrubber.
    func testWithoutAKnobTheBarIsLinear() {
        let width: CGFloat = 300
        for progress in [0, 0.1, 0.5, 0.9, 1] {
            XCTAssertEqual(ScrubberKnob.centre(progress: progress, width: width, diameter: 0), width * CGFloat(progress), accuracy: 0.0001)
        }
        XCTAssertEqual(ScrubberKnob.centre(progress: 1.4, width: width, diameter: 0), width, "past the end: full")
        for x: CGFloat in [-20, 0, 75, 150, 300, 340] {
            XCTAssertEqual(ScrubberKnob.progress(at: x, width: width, diameter: 0), Double(min(max(0, x / width), 1)), accuracy: 0.0001)
        }
    }
}
