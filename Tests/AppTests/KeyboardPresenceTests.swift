import XCTest
@testable import iphoneblog

/// The mini player steps aside while the software keyboard is up (#304).
@MainActor
final class KeyboardPresenceTests: XCTestCase {
    func testASoftwareKeyboardCountsAHardwareKeyboardsBarDoesNot() {
        let screen = CGRect(x: 0, y: 0, width: 390, height: 844)
        XCTAssertTrue(KeyboardPresence.covers(CGRect(x: 0, y: 508, width: 390, height: 336), screen: screen))
        XCTAssertFalse(KeyboardPresence.covers(CGRect(x: 0, y: 789, width: 390, height: 55), screen: screen), "a shortcut bar")
        XCTAssertFalse(KeyboardPresence.covers(CGRect(x: 0, y: 844, width: 390, height: 336), screen: screen), "below the screen")
        XCTAssertFalse(KeyboardPresence.covers(.zero, screen: screen))
    }

    func testTheCardGoesWhileTheKeyboardIsUp() {
        let players = EpisodePlayers.shared
        let router = Router()
        KeyboardPresence.shared.set(true)
        defer { KeyboardPresence.shared.set(false) }
        XCTAssertFalse(MiniPlayerHost.showsCard(players, router: router), "a card over the keyboard")
    }
}
