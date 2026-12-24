@testable import iphoneblog
import IBChatKit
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

    // MARK: The mark

    /// C10, C52: what VoiceOver reads for a mark, and the number on the pill.
    func testAMarkIsReadOut() {
        XCTAssertEqual(NewsMark.spoken("a", .none), "a")
        XCTAssertEqual(NewsMark.spoken("a", .dot), "a, neu")
        XCTAssertEqual(NewsMark.spoken("a", .mentions(1)), "a, 1 Erwähnung")
        XCTAssertEqual(NewsMark.spoken("a", .mentions(2)), "a, 2 Erwähnungen")
        XCTAssertEqual(NewsMark.count(3), "3")
        XCTAssertEqual(NewsMark.count(100), "99+")
    }

    /// Until the server has answered for a room, the SDK's own counts mark it.
    func testWithoutAnAnswerTheRoomListMarksTheRoom() {
        var room = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        XCTAssertEqual(RoomSummary.fallback(room), .none)
        room.sdkUnread = 2
        XCTAssertEqual(RoomSummary.fallback(room), .dot)
        room.serverMentions = 1
        XCTAssertEqual(RoomSummary.fallback(room), .mentions(1))
        room.sdkUnread = 0
        room.serverMentions = 0
        room.isMarkedUnread = true
        XCTAssertEqual(RoomSummary.fallback(room), .dot)
        XCTAssertEqual(RoomSummary.fallback(nil), .none)
    }

    /// Marked "ungelesen" here, the row says so before the sync does, and a sync that is behind
    /// changes nothing (ios#551, C40). "Für dich", the tiles and the room bar go by the rows.
    @MainActor
    func testC40ARoomMarkedHereIsMarkedInItsRowAtOnce() async throws {
        let list = RoomListModel(), marks = RoomMarks { _, _ in }
        list.marks = marks
        var row = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        list.publish([row])
        try await marks.set(row.id, marked: true)
        XCTAssertEqual(list.rooms.map(\.isMarkedUnread), [true], "at once")
        row.lastActivity = 1
        list.publish([row])
        XCTAssertEqual(list.rooms.map(\.isMarkedUnread), [true], "over a late sync")
        row.isMarkedUnread = true
        list.publish([row])
        row.isMarkedUnread = false
        list.publish([row])
        XCTAssertEqual(list.rooms.map(\.isMarkedUnread), [false], "read on another device")
    }

    /// The marks' own request does not come through (ios#551): the room list's counts keep the dots alive.
    @MainActor
    func testWithoutAnAnswerTheRoomListsCountsMakeTheDot() {
        let store = ChatNewsStore(around: .init())
        var room = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        XCTAssertEqual(RoomSummary.mark(room.id, room, news: store), .none)
        room.sdkUnread = 2
        XCTAssertEqual(RoomSummary.mark(room.id, room, news: store), .dot)
        room.serverMentions = 1
        XCTAssertEqual(RoomSummary.mark(room.id, room, news: store), .mentions(1))
        var feed = ChatNewsFeed(userID: "@me:x")
        feed.setReadBase(Date(timeIntervalSince1970: 0))
        _ = feed.sync(["rooms": [room.id: ["timeline": [[String: Any]]()]]])
        store.show(feed, rooms: [room.id])
        XCTAssertEqual(RoomSummary.mark(room.id, room, news: store), .none, "its answer wins once it is there")
    }
}
