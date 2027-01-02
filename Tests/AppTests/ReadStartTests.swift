@testable import IBChatKit
import XCTest

/// Where a room opens (ios#416): the first message of someone else after this account's newest
/// read receipt; nothing unread opens at the end (ChatReadStart).
@MainActor
final class ReadStartTests: XCTestCase {
    private typealias Event = ChatReadStart.Event
    private let me = "@me:x"

    func testOpensOnTheFirstMessageAfterTheReceipt() {
        let after = [Event(id: "$1", sender: "@a:x", type: "m.room.message"),
                     Event(id: "$2", sender: "@b:x", type: "m.room.message")]
        XCTAssertEqual(ChatReadStart.firstUnread(after: after, ownUserID: me), "$1")
    }

    func testNothingAfterTheReceiptOpensAtTheEnd() {
        XCTAssertNil(ChatReadStart.firstUnread(after: [], ownUserID: me))
    }

    func testOwnMessageReadsWhatCameBefore() {
        let after = [Event(id: "$1", sender: "@a:x", type: "m.room.message"),
                     Event(id: "$2", sender: me, type: "m.room.message"),
                     Event(id: "$3", sender: "@a:x", type: "m.room.message")]
        XCTAssertEqual(ChatReadStart.firstUnread(after: after, ownUserID: me), "$3")
        XCTAssertNil(ChatReadStart.firstUnread(after: Array(after.prefix(2)), ownUserID: me))
    }

    func testThreadRepliesEditsAndOtherEventsAreSkipped() {
        let after = [Event(id: "$reply", sender: "@a:x", type: "m.room.message", relType: "m.thread"),
                     Event(id: "$edit", sender: "@a:x", type: "m.room.message", relType: "m.replace"),
                     Event(id: "$reaction", sender: "@a:x", type: "m.reaction", relType: "m.annotation"),
                     Event(id: "$name", sender: "@a:x", type: "m.room.name"),
                     Event(id: "$reply2", sender: "@a:x", type: "m.room.message", relType: "m.reference"),
                     Event(id: "$later", sender: "@b:x", type: "m.room.message")]
        XCTAssertEqual(ChatReadStart.firstUnread(after: after, ownUserID: me), "$reply2")
    }

    func testEncryptedMessagesCount() {
        let after = [Event(id: "$e", sender: "@a:x", type: "m.room.encrypted")]
        XCTAssertEqual(ChatReadStart.firstUnread(after: after, ownUserID: me), "$e")
    }

    func testOwnThreadReplyDoesNotReadTheRoom() {
        let after = [Event(id: "$1", sender: "@a:x", type: "m.room.message"),
                     Event(id: "$mine", sender: me, type: "m.room.message", relType: "m.thread")]
        XCTAssertEqual(ChatReadStart.firstUnread(after: after, ownUserID: me), "$1")
    }

    /// My own deleted one may have been a thread's: it reads nothing. Nobody's deleted one is new.
    func testADeletedPostIsNoPlaceAndReadsNothing() {
        let after = [Event(id: "$gone", sender: "@a:x", type: "m.room.message", isDeleted: true),
                     Event(id: "$1", sender: "@a:x", type: "m.room.message"),
                     Event(id: "$mine", sender: me, type: "m.room.message", isDeleted: true),
                     Event(id: "$edit", sender: me, type: "m.room.message", relType: "m.replace"),
                     Event(id: "$2", sender: "@a:x", type: "m.room.message")]
        XCTAssertEqual(ChatReadStart.firstUnread(after: after, ownUserID: me), "$1")
    }

    // The newest receipt as the position: ReadState.readEvent (ios#446), ReadStateTests.

    /// The server could not be asked (ios#551, C23): only a room known to have nothing new opens at
    /// its end as read; one with news, or not known, opens there reading nothing.
    func testWithoutAnAnswerWhatIsKnownDecides() {
        XCTAssertEqual(ChatReadStart.start(asked: .notFound, known: .end), .end)
        XCTAssertEqual(ChatReadStart.start(asked: .notFound, known: nil), .notFound)
        XCTAssertEqual(ChatReadStart.start(asked: .notFound, known: .endReadingNothing), .notFound)
        XCTAssertEqual(ChatReadStart.start(asked: .at("$1"), known: .end), .at("$1"), "it came while the app was away")
        XCTAssertEqual(ChatReadStart.start(asked: .end, known: nil), .end)
    }

    /// The room was asked for in vain after an absence, and has no receipt: nobody knows (ios#630).
    func testWhatWasKnownBeforeAnAbsenceIsNoNothingNew() async {
        let store = ChatNewsStore.shared, room = "!old-news:x"
        defer { store.forget() }
        let mine: [String: Any] = ["event_id": "$mine", "type": "m.room.message", "sender": me, "origin_server_ts": 5_000, "content": ["body": "x"]]
        let member: [String: Any] = ["event_id": "$join", "type": "m.room.member", "sender": me, "state_key": me, "origin_server_ts": 0,
                                     "content": ["membership": "join"]]
        var feed = ChatNewsFeed(userID: me)
        feed.setReadBase(Date(timeIntervalSince1970: 1))
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": [mine], "required_state": [member]]]])
        store.show(feed, rooms: [room])
        let before = await ChatReadStart.known(roomID: room, root: nil)
        XCTAssertEqual(before, .end)
        store.isBehind = true
        XCTAssertTrue(store.caughtUp(asked: store.timesBehind), "asked, without an answer for the room")
        let after = await ChatReadStart.known(roomID: room, root: nil)
        XCTAssertEqual(after, .notFound)
        // The late answer names a first new post: the old "nothing new" does not win over it.
        let known = store.sureOpening(roomID: room, root: nil)
        XCTAssertEqual(ChatReadStart.start(asked: .notFound, known: known), .notFound)
        XCTAssertEqual(ChatReadStart.late(answer: .at("$16"), known: known, mayMove: true, isShown: { _ in false }), .goes("$16"))
    }

    /// More replies than one answer holds stand between the receipt and the first new post: "nothing
    /// new" would open the room at its end and read it.
    func testNothingFoundIsNotNothingNewWhileTheMarksAreLoading() {
        XCTAssertNil(ChatReadStart.found(nil, known: .loading), "wait for them")
        XCTAssertEqual(ChatReadStart.found(nil, known: .end), .end)
        XCTAssertEqual(ChatReadStart.found(nil, known: nil), .end)
        XCTAssertEqual(ChatReadStart.found("$1", known: .loading), .at("$1"))
    }

    /// The device-only store's data goes once; other keys stay.
    func testStoredPositionsAreRemoved() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ReadStartTests"))
        defaults.removePersistentDomain(forName: "ReadStartTests")
        defer { defaults.removePersistentDomain(forName: "ReadStartTests") }
        defaults.set(["readpos.@me:x.!r:x.main": 1.0], forKey: "readpos.index")
        defaults.set(["event": "$e", "at": 1.0], forKey: "readpos.@me:x.!r:x.main")
        defaults.set(true, forKey: "other")
        ChatReadStart.removeStoredPositions(from: defaults)
        XCTAssertNil(defaults.object(forKey: "readpos.index"))
        XCTAssertNil(defaults.object(forKey: "readpos.@me:x.!r:x.main"))
        XCTAssertEqual(defaults.object(forKey: "other") as? Bool, true)
    }
}
