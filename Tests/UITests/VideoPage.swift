import XCTest

extension XCUIApplication {
    /// Leaves the video page as YouTube's is left (2026-12-09): a swipe down on the video, which
    /// sits at the top of the screen. A playing video goes on in the mini player.
    func swipeDownTheVideo() {
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.16))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 450)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        // The page slides away before the tab beneath takes touches again.
        _ = staticTexts["episode.title"].waitForNonExistence(timeout: 5)
    }
}
