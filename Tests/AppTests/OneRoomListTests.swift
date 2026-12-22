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

    // MARK: The server's mention counts

    /// The rows carry the newest counts, whichever came first, the rooms or the counts (hub#148).
    func testRowsTakeTheServersNewestMentionCounts() {
        var old = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        old.serverMentions = 0
        var gone = RoomSummary(id: "!b:x", name: "b", isDirect: false)
        gone.serverMentions = 2
        let rows = RoomListModel.withServerMentions([old, gone], ["!a:x": 1])
        XCTAssertEqual(rows.map(\.unreadMentions), [1, 0])
    }

    // MARK: The badge

    /// The room bar's pill. The hub's tiles and the Foyer's rows draw design C3's marks (ios#460).
    func testThePillShowsUnreadMessagesAndMentions() {
        let look = RoomBadge.Look.pill
        XCTAssertFalse(RoomBadge.shows(count: 0, mention: false, look: look))
        // A mention in a thread leaves the room's count at 0: "@" alone (hub#148).
        XCTAssertTrue(RoomBadge.shows(count: 0, mention: true, look: look))
        XCTAssertEqual(RoomBadge.text(count: 0, mention: true, look: look), "@")
        XCTAssertTrue(RoomBadge.shows(count: 1, mention: false, look: look))
        XCTAssertEqual(RoomBadge.text(count: 3, mention: false, look: look), "3")
        XCTAssertEqual(RoomBadge.text(count: 3, mention: true, look: look), "@3")
        XCTAssertEqual(RoomBadge.text(count: 100, mention: true, look: look), "@99+")
    }

    func testThePillSpeaksItsNews() {
        XCTAssertEqual(RoomBadge.spoken(name: "a", count: 0, mention: false), "a")
        XCTAssertEqual(RoomBadge.spoken(name: "a", count: 2, mention: false), "a, 2 ungelesen")
        XCTAssertEqual(RoomBadge.spoken(name: "a", count: 2, mention: true), "a, 2 ungelesen, Erwähnung")
        XCTAssertEqual(RoomBadge.spoken(name: "a", count: 0, mention: true), "a, Erwähnung")
    }
}
