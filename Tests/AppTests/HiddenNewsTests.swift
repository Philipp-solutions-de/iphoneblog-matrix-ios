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
    private func unread(_ events: [Event], receipts: Set<String>) -> Int? {
        HiddenNews.unread(newestFirst: events.reversed(), receipts: receipts, me: Self.me)?.count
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

    // MARK: In doubt no answer

    func testNoReceiptAmongTheEventsDecidesNothing() {
        let events = [event(1), event(2), event(3, .about("$2"))]
        XCTAssertNil(unread(events, receipts: []))
        XCTAssertNil(unread(events, receipts: ["$0"]))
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
        XCTAssertEqual(HiddenNews.checked(fromAnswer: answer(thread: "$1"), me: Self.me).mapValues(\.unread.count), ["!a:x": 1])
        XCTAssertEqual(HiddenNews.checked(fromAnswer: answer(thread: nil), me: Self.me),
                       ["!a:x": .init(unread: [], upTo: Date(timeIntervalSince1970: 1))])
        XCTAssertEqual(HiddenNews.checked(fromAnswer: [:], me: Self.me), [:])
    }

    // MARK: Asking

    func testARoomIsAskedOncePerNewestEventWhateverTheSDKCounts() {
        let quiet = RoomSummary(id: "!a:x", name: "a", isDirect: false)
        var counted = RoomSummary(id: "!b:x", name: "b", isDirect: false)
        counted.sdkUnread = 1
        let plain = RoomSummary(id: "!c:x", name: "c", isDirect: false)
        var asked: [String: String] = [:]
        func ask(_ rooms: [RoomSummary], _ newest: [String: String]) -> [String] {
            HiddenNewsFinder.toAsk(rooms, newest: newest, asked: &asked)
        }
        let newest = ["!a:x": "$1", "!b:x": "$2", "!later:x": "$3"]
        XCTAssertEqual(ask([quiet, counted, plain], newest), ["!a:x", "!b:x"])
        XCTAssertEqual(ask([quiet, counted, plain], newest), [])
        counted.sdkUnread = 0
        XCTAssertEqual(ask([quiet, counted], newest), [])
        XCTAssertEqual(ask([quiet, counted], ["!a:x": "$4"]), ["!a:x"])
        // In the list only now.
        XCTAssertEqual(ask([RoomSummary(id: "!later:x", name: "d", isDirect: false)], newest), ["!later:x"])
    }

    /// The server's answers for `rooms`: "Alt" read, "Neu" behind a thread reply, which is read
    /// too for `readRooms` (an unthreaded receipt on the reply).
    private func answer(_ body: Data, readRooms: Set<String>) throws -> Data {
        let asked = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let rooms = try XCTUnwrap(asked["room_subscriptions"] as? [String: Any]).keys
        let timeline = [json("$1"), json("$2"), json("$3", content: relation("m.thread", "$2"))]
        let receipts = rooms.map { ($0, ["content": [readRooms.contains($0) ? "$3" : "$1": ["m.read": [Self.me: ["ts": 1]]]]]) }
        return try JSONSerialization.data(withJSONObject: [
            "rooms": Dictionary(uniqueKeysWithValues: rooms.map { ($0, ["timeline": timeline]) }),
            "extensions": ["receipts": ["rooms": Dictionary(uniqueKeysWithValues: receipts)]],
        ] as [String: Any])
    }

    private func sync(_ rooms: [String]) -> [String: Any] {
        let event = json("$3", content: relation("m.thread", "$2"))
        return ["rooms": ["join": Dictionary(uniqueKeysWithValues: rooms.map { ($0, ["timeline": ["events": [event]]]) })]]
    }

    private func row(_ id: String, sdkUnread: Int, lastActivity: UInt64? = 1000) -> RoomSummary {
        var row = RoomSummary(id: id, name: id, isDirect: false)
        (row.sdkUnread, row.lastActivity) = (sdkUnread, lastActivity)
        return row
    }

    private func settled(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// The SDK counts 1 in both rooms, having seen the messages arrive. One is read up to the
    /// thread reply. And the other keeps its mark when the SDK's count falls to 0 unread.
    func testTheServersAnswerCorrectsTheSDKsCount() async {
        let rooms = RoomListModel()
        let finder = HiddenNewsFinder(rooms: rooms, me: Self.me, send: { try self.answer($0, readRooms: ["!read:x"]) },
                                      refresh: { _ in }, isUnread: { _, _ in true })
        rooms.publish([row("!read:x", sdkUnread: 1), row("!new:x", sdkUnread: 1)])
        XCTAssertEqual(rooms.rooms.map(\.unreadMessages), [1, 1])
        finder.look(fromSync: sync(["!read:x", "!new:x"]))
        await settled { rooms.checkedUnread.count == 2 }
        XCTAssertEqual(rooms.rooms.map(\.unreadMessages), [0, 1])
        rooms.publish([row("!read:x", sdkUnread: 1), row("!new:x", sdkUnread: 0)])
        XCTAssertEqual(rooms.rooms.map(\.unreadMessages), [0, 1])
    }

    func testAFailedRequestIsAskedAgainWithTheNextCounts() async {
        let rooms = RoomListModel()
        var sent = 0
        let finder = HiddenNewsFinder(rooms: rooms, me: Self.me, send: {
            sent += 1
            if sent == 1 { throw URLError(.timedOut) }
            return try self.answer($0, readRooms: [])
        }, refresh: { _ in }, isUnread: { _, _ in true })
        rooms.publish([row("!a:x", sdkUnread: 0)])
        finder.look(fromSync: sync(["!a:x"]))
        await settled { sent == 1 }
        try? await Task.sleep(for: .milliseconds(20))
        rooms.publish([row("!a:x", sdkUnread: 0)])
        XCTAssertEqual(sent, 1)
        finder.look(fromSync: sync(["!a:x"]))
        await settled { rooms.checkedUnread.count == 1 }
        XCTAssertEqual(sent, 2)
        XCTAssertEqual(rooms.rooms.map(\.unreadMessages), [1])
    }

    /// A message after the answer: the SDK's count at once, and the server's counts once more.
    func testANewerMessageOvertakesTheAnswer() async {
        let rooms = RoomListModel()
        var recounts = 0
        let finder = HiddenNewsFinder(rooms: rooms, me: Self.me, send: { try self.answer($0, readRooms: ["!a:x"]) },
                                      refresh: { _ in }, isUnread: { _, _ in true }, recount: { recounts += 1 })
        rooms.publish([row("!a:x", sdkUnread: 1)])
        finder.look(fromSync: sync(["!a:x"]))
        await settled { rooms.checkedUnread.count == 1 }
        XCTAssertEqual(rooms.rooms.map(\.unreadMessages), [0])
        XCTAssertEqual(recounts, 0)
        for _ in 0..<2 { rooms.publish([row("!a:x", sdkUnread: 2, lastActivity: 2000)]) }
        XCTAssertEqual(rooms.rooms.map(\.unreadMessages), [2])
        XCTAssertEqual(recounts, 1)
        // The newest event is a room message now: the answer goes.
        finder.look(fromSync: ["rooms": ["join": ["!a:x": ["timeline": ["events": [json("$4")]]]]]])
        XCTAssertEqual(rooms.checkedUnread, [:])
    }

    // MARK: The rows

    func testRowsGoByTheAnswerUntilSomethingNewerArrives() {
        func unread(_ row: RoomSummary, _ answer: [String: RoomSummary.CheckedUnread]) -> Int {
            RoomListModel.withCheckedUnread([row], answer)[0].unreadMessages
        }
        let read = ["!a:x": RoomSummary.CheckedUnread(count: 0, upTo: 1000)]
        XCTAssertEqual(unread(row("!a:x", sdkUnread: 3), [:]), 3)
        XCTAssertEqual(unread(row("!a:x", sdkUnread: 3), read), 0)
        XCTAssertEqual(unread(row("!a:x", sdkUnread: 3, lastActivity: nil), read), 0)
        XCTAssertEqual(unread(row("!a:x", sdkUnread: 3, lastActivity: 1001), read), 3)
        XCTAssertEqual(unread(row("!a:x", sdkUnread: 0), ["!a:x": .init(count: 2, upTo: 1000)]), 2)
    }
}
