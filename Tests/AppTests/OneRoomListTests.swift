@testable import iphoneblog
import XCTest

/// One rule for which #one rooms each list shows, and one badge (#390). These pin what the hub's
/// tiles, the room bar and the Foyer showed before the lists shared them.
final class OneRoomListTests: XCTestCase {
    private func room(_ name: String, locked: Bool = false) -> ChatSession.OneRoom {
        .init(id: "!\(name):x", name: name, topic: nil, locked: locked)
    }

    private var all: [ChatSession.OneRoom] {
        [room("Allgemein"), room("software", locked: true), room("bugs"), room("Releases"), room("market")]
    }

    private func names(_ place: OneRoomList.Place) -> [String] { OneRoomList.rooms(all, in: place).map(\.name) }

    // MARK: Which rooms

    func testTilesShowEveryRoomInOrderLockedOnesToo() {
        XCTAssertEqual(names(.tiles), ["Allgemein", "software", "bugs", "Releases", "market"])
    }

    func testTheRoomBarLeavesOutBugsAndReleasesButNotLockedRooms() {
        XCTAssertEqual(names(.bar), ["Allgemein", "software", "market"])
        XCTAssertEqual(OneRoomList.rooms([room("#bugs"), room("RELEASES")], in: .bar), [])
    }

    /// The only change #390 makes: the iPad's Foyer lists locked rooms too, as the iPhone's hub
    /// and room bar do (Thorsten, 2026-12-15: "show locked rooms on both sizes").
    func testTheFoyerShowsLockedRoomsAsTheIPhoneDoes() {
        XCTAssertEqual(names(.foyer), names(.tiles))
        XCTAssertTrue(OneRoomList.rooms([room("software", locked: true)], in: .foyer).first?.locked == true)
    }

    // MARK: The badge

    func testPillAndTileShowACountOnlyWithUnreadMessages() {
        for look in [RoomBadge.Look.pill, .tile] {
            XCTAssertFalse(RoomBadge.shows(count: 0, mention: false, look: look))
            XCTAssertFalse(RoomBadge.shows(count: 0, mention: true, look: look))
            XCTAssertTrue(RoomBadge.shows(count: 1, mention: false, look: look))
            XCTAssertEqual(RoomBadge.text(count: 3, mention: false, look: look), "3")
            XCTAssertEqual(RoomBadge.text(count: 3, mention: true, look: look), "@3")
            XCTAssertEqual(RoomBadge.text(count: 100, mention: true, look: look), "@99+")
        }
    }

    func testTheFoyerShowsAMentionAloneAsAnAt() {
        for chosen in [false, true] {
            let look = RoomBadge.Look.foyer(chosen: chosen)
            XCTAssertFalse(RoomBadge.shows(count: 0, mention: false, look: look))
            XCTAssertTrue(RoomBadge.shows(count: 0, mention: true, look: look))
            XCTAssertEqual(RoomBadge.text(count: 5, mention: true, look: look), "@")
            XCTAssertEqual(RoomBadge.text(count: 5, mention: false, look: look), "5")
            XCTAssertEqual(RoomBadge.text(count: 120, mention: false, look: look), "99+")
        }
    }
}
