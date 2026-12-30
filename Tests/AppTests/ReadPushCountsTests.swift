import XCTest
@testable import iphoneblog

/// The extension's sweep while the app is closed (ios#471): the server's unread counts decide
/// which delivered pushes were read elsewhere, and an unread one never goes.
final class ReadPushCountsTests: XCTestCase {
    private typealias Push = ReadPushCounts.Push
    private typealias Timeline = ReadPushCounts.Timeline

    private func push(_ id: String, _ room: String = "!r", root: String? = nil, at seconds: Double?) -> Push {
        Push(id: id, roomID: room, threadRoot: root, date: seconds.map { Date(timeIntervalSince1970: $0) })
    }

    private func counts(rooms: [String: Int], threads: [Timeline: Int] = [:]) -> ReadPushCounts.Counts {
        ReadPushCounts.Counts(rooms: rooms, threads: threads)
    }

    func testACountOfZeroRemovesTheTimelinesPushes() {
        let pushes = [push("a", at: 1), push("b", at: 2), push("other", "!s", at: 3)]
        let read = ReadPushCounts.read(pushes, counts: counts(rooms: ["!r": 0, "!s": 1]), arriving: nil)
        XCTAssertEqual(read, ["a", "b"])
    }

    func testTheNewestNStay() {
        let pushes = [push("old", at: 1), push("mid", at: 2), push("new", at: 3)]
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: counts(rooms: ["!r": 2]), arriving: nil), ["old"])
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: counts(rooms: ["!r": 5]), arriving: nil), [])
    }

    /// The done-when of #471: read on the web, then the next message comes to the same room.
    func testThePushArrivingNowIsTakenOffItsTimelinesCount() {
        let pushes = [push("read on the web", at: 1)]
        let now = counts(rooms: ["!r": 1])
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: now, arriving: Timeline(roomID: "!r", root: nil)), ["read on the web"])
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: now, arriving: Timeline(roomID: "!r", root: "$t")), [],
                       "a reply in a thread is not one of the room's own count")
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: now, arriving: nil), [], "unknown where it arrives: nothing taken off")
    }

    func testThreadsCountApartFromTheRoom() {
        let pushes = [push("room", at: 1), push("thread", root: "$t", at: 2), push("other thread", root: "$u", at: 3)]
        let known = counts(rooms: ["!r": 1], threads: [Timeline(roomID: "!r", root: "$u"): 1])
        // The room keeps its one; "$t" is missing from the server's threads, so it has none.
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: known, arriving: nil), ["thread"])
    }

    func testPushesWithoutATimeGoOnlyAtZero() {
        let pushes = [push("timeless", at: nil), push("new", at: 3)]
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: counts(rooms: ["!r": 1]), arriving: nil), [])
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: counts(rooms: ["!r": 0]), arriving: nil), ["new", "timeless"])
    }

    func testARoomTheServerSaidNothingAboutKeepsItsPushes() {
        let pushes = [push("a", at: 1), push("b", root: "$t", at: 2)]
        XCTAssertEqual(ReadPushCounts.read(pushes, counts: counts(rooms: [:]), arriving: nil), [])
    }

    func testCountsFromASyncAnswer() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("""
        {"rooms":{"join":{
          "!r":{"unread_notifications":{"notification_count":2,"highlight_count":1},
                "unread_thread_notifications":{"$t":{"notification_count":1,"highlight_count":1}}},
          "!s":{"unread_notifications":{}}
        }}}
        """.utf8)) as? [String: Any])
        let parsed = ReadPushCounts.counts(fromSync: json)
        XCTAssertEqual(parsed.rooms, ["!r": 2, "!s": 0])
        XCTAssertEqual(parsed.threads, [Timeline(roomID: "!r", root: "$t"): 1])
        XCTAssertEqual(parsed.unread(Timeline(roomID: "!r", root: "$x")), 0)
        XCTAssertNil(parsed.unread(Timeline(roomID: "!gone", root: nil)))
    }

    func testTheSyncAsksOnlyForTheCounts() throws {
        let path = try XCTUnwrap(ReadPushCounts.syncPath(rooms: ["!b:x", "!a:x"]))
        XCTAssertTrue(path.hasPrefix("/_matrix/client/v3/sync?timeout=0&set_presence=offline&filter="), "a push makes nobody active: \(path)")
        XCTAssertFalse(path.contains("since"), "a stateless sync: the app's own position stays")
        let query = try XCTUnwrap(path.components(separatedBy: "filter=").last?.removingPercentEncoding)
        let filter = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(query.utf8)) as? [String: Any])
        let room = try XCTUnwrap(filter["room"] as? [String: Any])
        XCTAssertEqual(room["rooms"] as? [String], ["!a:x", "!b:x"])
        let timeline = try XCTUnwrap(room["timeline"] as? [String: Any])
        XCTAssertEqual(timeline["unread_thread_notifications"] as? Bool, true)
        XCTAssertEqual((room["state"] as? [String: Any])?["types"] as? [String], [])
        XCTAssertNotEqual(ReadPushCounts.syncPath(rooms: ["!a:x"]), ReadPushCounts.syncPath(rooms: ["!a:x"]),
                          "two identical /syncs: Synapse would answer the second from its cache")
    }

    func testAPushFromItsUserInfo() {
        let info: [AnyHashable: Any] = ["room_id": "!r", "event_id": "$e", PushActions.threadRootKey: "$t",
                                        PushActions.eventTimeKey: NSNumber(value: 1_500)]
        XCTAssertEqual(Push(id: "p", userInfo: info), push("p", root: "$t", at: 1.5))
        XCTAssertNil(Push(id: "badge", userInfo: ["unread_count": 3]), "a push without an event is no message push")
    }
}
