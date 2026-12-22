@testable import iphoneblog
import XCTest

/// New room messages behind a reaction, an edit or a thread reply (hub#148): what counts as unread.
@MainActor
final class HiddenNewsTests: XCTestCase {
    private typealias Event = HiddenNews.Event
    nonisolated private static let me = "@me:x", anna = "@anna:x"

    private func event(_ n: Int, _ kind: Event.Kind = .message, by sender: String = anna) -> Event {
        Event(id: "$\(n)", sender: sender, date: Date(timeIntervalSince1970: Double(n)), kind: kind)
    }

    /// `events` oldest first, as they were sent.
    private func unread(_ events: [Event], receipts: Set<String>) -> Int {
        HiddenNews.unread(newestFirst: events.reversed(), receipts: receipts, me: Self.me).count
    }

    // MARK: Cases 1a to 1c

    func testAMessageBehindAReactionAnEditOrAThreadReplyIsUnread() {
        for last in [Event.Kind.about("$2"), .threadReply, .other] {
            XCTAssertEqual(unread([event(1), event(2), event(3, last)], receipts: ["$1"]), 1, "\(last)")
        }
    }

    // MARK: Rooms read to the end that automatic back-pagination marked

    /// Showed 2: one receipt, on a thread reply.
    func testAReceiptOnAThreadReplyReadsTheMessagesBeforeIt() {
        XCTAssertEqual(unread([event(1), event(2), event(3, .threadReply)], receipts: ["$3"]), 0)
    }

    /// Showed 600: the same in a long room, more messages than the app asks for.
    func testAReceiptOnAThreadReplyReadsALongRoom() {
        let messages = (1...700).map { event($0) } + [event(701, .threadReply)]
        XCTAssertEqual(unread(messages.suffix(HiddenNews.limit), receipts: ["$701"]), 0)
    }

    /// Showed 1: the main receipt on an older message, the unthreaded one on a later thread reply.
    func testTheNewestReceiptDecides() {
        XCTAssertEqual(unread([event(1), event(2), event(3, .threadReply)], receipts: ["$1", "$3"]), 0)
    }

    // MARK: In doubt no mark

    func testNoReceiptAmongTheEventsMarksNothing() {
        let events = [event(1), event(2), event(3, .about("$2"))]
        XCTAssertEqual(unread(events, receipts: []), 0)
        XCTAssertEqual(unread(events, receipts: ["$0"]), 0)
    }

    // MARK: Own messages

    func testAnOwnMessageOrReactionInTheRoomReadsUpToIt() {
        XCTAssertEqual(unread([event(1), event(2), event(3, by: Self.me), event(4, .threadReply)], receipts: ["$1"]), 0)
        XCTAssertEqual(unread([event(1), event(2), event(3, .about("$2"), by: Self.me)], receipts: ["$1"]), 0)
        XCTAssertEqual(unread([event(1), event(2, by: Self.me), event(3), event(4, .threadReply)], receipts: ["$1"]), 1)
    }

    func testAnOwnThreadReplyReadsNothingInTheRoom() {
        let reply = event(3, .threadReply, by: Self.me)
        XCTAssertEqual(unread([event(1), event(2), reply], receipts: ["$1"]), 1)
        XCTAssertEqual(unread([event(1), event(2), reply, event(4, .about("$3"), by: Self.me)], receipts: ["$1"]), 1)
    }

    // MARK: The server's answers

    private func json(_ id: String, type: String = "m.room.message", content: [String: Any] = ["body": "x"],
                      extra: [String: Any] = [:]) -> [String: Any] {
        ["event_id": id, "sender": Self.anna, "type": type, "origin_server_ts": 1000, "content": content].merging(extra) { $1 }
    }

    private func relation(_ type: String, _ target: String) -> [String: Any] {
        ["m.relates_to": ["rel_type": type, "event_id": target]]
    }

    func testKinds() {
        XCTAssertEqual(Event(json("$1"))?.kind, .message)
        XCTAssertEqual(Event(json("$1", content: relation("m.thread", "$0")))?.kind, .threadReply)
        XCTAssertEqual(Event(json("$1", content: relation("m.replace", "$0")))?.kind, .about("$0"))
        XCTAssertEqual(Event(json("$1", type: "m.reaction", content: relation("m.annotation", "$0")))?.kind, .about("$0"))
        XCTAssertEqual(Event(json("$1", type: "m.room.member", extra: ["state_key": "@a:x"]))?.kind, .other)
        XCTAssertEqual(Event(json("$1", type: "m.room.redaction"))?.kind, .other)
        XCTAssertEqual(Event(json("$1", extra: ["unsigned": ["redacted_because": ["type": "m.room.redaction"]]]))?.kind, .other)
    }

    func testOnlyRoomsWithAHiddenNewestEventAreAsked() {
        func room(_ event: [String: Any]) -> [String: Any] { ["timeline": ["events": [event]]] }
        let sync: [String: Any] = ["rooms": ["join": [
            "!plain:x": room(json("$1")),
            "!thread:x": room(json("$2", content: relation("m.thread", "$0"))),
            "!empty:x": ["timeline": ["events": [[String: Any]]()]],
        ]]]
        XCTAssertEqual(HiddenNews.newestHidden(fromSync: sync), ["!thread:x": "$2"])
    }

    private func answer(thread: String?) -> [String: Any] {
        var receipt: [String: Any] = ["ts": 1]
        receipt["thread_id"] = thread
        let timeline = [json("$1"), json("$2"), json("$3", content: relation("m.thread", "$1"))]
        return ["rooms": ["!a:x": ["timeline": timeline]],
                "extensions": ["receipts": ["rooms": ["!a:x": ["type": "m.receipt", "content": [
                    "$1": ["m.read.private": [Self.me: ["ts": 1, "thread_id": "main"]]],
                    "$2": ["m.read": [Self.anna: ["ts": 1]]],
                    "$3": ["m.read": [Self.me: receipt]],
                ]]]]]]
    }

    /// Only this account's receipts, and a thread's own receipt is none of the room's.
    func testReceiptsFromTheAnswer() {
        XCTAssertEqual(HiddenNews.unread(fromAnswer: answer(thread: "$1"), me: Self.me).mapValues(\.count), ["!a:x": 1])
        XCTAssertEqual(HiddenNews.unread(fromAnswer: answer(thread: nil), me: Self.me), [:])
        XCTAssertEqual(HiddenNews.unread(fromAnswer: [:], me: Self.me), [:])
    }

    // MARK: Asking

    func testARoomIsAskedOncePerNewestEventAndOnlyWithoutACount() {
        let quiet = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        var counted = RoomSummary(id: "!b:x", name: "b", isDirect: false)
        counted.sdkUnread = 1
        let plain = RoomSummary(id: "!c:x", name: "c", isDirect: false)
        var asked: [String: String] = [:]
        func ask(_ rooms: [RoomSummary], _ newest: [String: String]) -> [String] {
            HiddenNewsFinder.toAsk(rooms, newest: newest, asked: &asked)
        }
        let newest = ["!a:x": "$1", "!b:x": "$2", "!later:x": "$3"]
        XCTAssertEqual(ask([quiet, counted, plain], newest), ["!a:x"])
        XCTAssertEqual(ask([quiet, counted, plain], newest), [])
        // Read since: its messages were counted, so nothing is hidden behind that event.
        counted.sdkUnread = 0
        XCTAssertEqual(ask([quiet, counted], newest), [])
        XCTAssertEqual(ask([quiet, counted], ["!a:x": "$4"]), ["!a:x"])
        // In the list only now.
        XCTAssertEqual(ask([RoomSummary(id: "!later:x", name: "d", isDirect: false)], newest), ["!later:x"])
    }

    // MARK: The rows

    func testRowsTakeTheFoundMessagesUntilTheSDKCountsMore() {
        var a = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        var b = RoomSummary(id: "!b:x", name: "b", isDirect: false)
        a.sdkUnread = 3
        b.hiddenUnread = 2
        XCTAssertEqual(RoomListModel.withHiddenUnread([a, b], ["!a:x": 1]).map(\.unreadMessages), [3, 0])
        XCTAssertEqual(RoomListModel.withHiddenUnread([a, b], ["!b:x": 1]).map(\.unreadMessages), [3, 1])
    }
}
