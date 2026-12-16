import XCTest

// Waits on a condition, not on the clock (ios#405). A fixed sleep costs its full time on every
// run and still fails when the machine is slower than the guess; these return as soon as the
// condition holds, and `assertStays` fails at the first moment a "must stay" check breaks.

extension XCTestCase {
    /// Waits until `condition` holds; whether it did within `timeout`.
    @discardableResult
    func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
        if condition() { return true }
        let predicate = NSPredicate { _, _ in condition() }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    /// Checks that `condition` holds for the whole of `duration`, for something that must not
    /// change after a sync or a refetch. Fails at the first moment it breaks, not at the end.
    func assertStays(for duration: TimeInterval, _ message: @autoclosure () -> String,
                     file: StaticString = #filePath, line: UInt = #line, _ condition: @escaping () -> Bool) {
        let broken = NSPredicate { _, _ in !condition() }
        let expectation = XCTNSPredicateExpectation(predicate: broken, object: nil)
        if XCTWaiter.wait(for: [expectation], timeout: duration) == .completed {
            XCTFail(message(), file: file, line: line)
        }
    }
}

extension XCUIElement {
    /// Waits until the element is on screen and can take a tap; whether it could within `timeout`.
    @discardableResult
    func waitUntilHittable(timeout: TimeInterval) -> Bool {
        guard waitForExistence(timeout: timeout) else { return false }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: self)
        return XCTWaiter.wait(for: [hittable], timeout: timeout) == .completed
    }
}

/// The system's photo picker, which runs outside the app.
enum PhotoPicker {
    /// The GIFs build.sh puts into the library: every picture but the photo dated 2001-01-01
    /// (scripts/build.sh, test_photos), whatever day the library imported them.
    static func gifs(in app: XCUIApplication) -> XCUIElementQuery {
        app.images.matching(NSPredicate(format: "(label BEGINSWITH 'Foto' OR label BEGINSWITH 'Photo' OR label CONTAINS 'GIF') AND NOT (label CONTAINS '2001')"))
    }
}
