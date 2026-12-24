import IBChatKit
import XCTest

/// A tap on a quote or a link is not also a tap on its message, which would open the thread over
/// the place the quote leads to (CI, ios#551: the jump kept the app busy, and the thread opened).
final class ChatRowTapsTests: XCTestCase {
    private let start = ContinuousClock.now
    private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }

    func testATapOnTheRowOpensTheThread() {
        var taps = ChatRowTaps()
        XCTAssertTrue(taps.opensThread(tappedAt: at(0)))
    }

    func testATapOnAQuoteDoesNot() {
        var taps = ChatRowTaps()
        taps.linkTapped(at: at(0))
        XCTAssertFalse(taps.opensThread(tappedAt: at(2)))
    }

    /// The jump lays out a long message, and the row gets to ask only much later.
    func testATapOnAQuoteDoesNotWhileTheAppIsBusy() async throws {
        var taps = ChatRowTaps()
        let tapped = ContinuousClock.now
        taps.linkTapped()
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(taps.opensThread(tappedAt: tapped))
    }

    /// The text view tells of its link after the row's tap.
    func testALinkToldOfAfterTheRowsTapCounts() {
        var taps = ChatRowTaps()
        taps.linkTapped(at: at(150))
        XCTAssertFalse(taps.opensThread(tappedAt: at(0)))
    }

    /// One touch is one link: a second tap, on the row, is meant for the thread.
    func testAQuickTapOnTheRowAfterTheQuoteOpensTheThread() {
        var taps = ChatRowTaps()
        taps.linkTapped(at: at(0))
        XCTAssertFalse(taps.opensThread(tappedAt: at(2)))
        XCTAssertTrue(taps.opensThread(tappedAt: at(250)))
    }

    /// The same when the row never heard of the first touch.
    func testATapWellAfterALinkOpensTheThread() {
        var taps = ChatRowTaps()
        taps.linkTapped(at: at(0))
        XCTAssertTrue(taps.opensThread(tappedAt: at(400)))
    }
}
