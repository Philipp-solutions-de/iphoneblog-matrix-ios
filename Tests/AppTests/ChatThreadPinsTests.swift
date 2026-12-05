@testable import IBChatKit
import XCTest

/// Pinned threads (Kyrios, 2026-12-05): the account data's JSON, the same the web reads
/// (iphoneblog-wordpress docs/chat.md, Interfaces, Pinned threads), and their order.
final class ChatThreadPinsTests: XCTestCase {
    func testPinUnpinAndOrder() {
        var list = ThreadPinList()
        list = list.toggled(roomID: "!a", rootEventID: "$1", now: Date(timeIntervalSince1970: 100))
        list = list.toggled(roomID: "!b", rootEventID: "$2", now: Date(timeIntervalSince1970: 200))
        XCTAssertTrue(list.isPinned(roomID: "!a", rootEventID: "$1"))
        // The newest pin on top.
        XCTAssertEqual(list.rank(roomID: "!b", rootEventID: "$2"), 0)
        XCTAssertEqual(list.rank(roomID: "!a", rootEventID: "$1"), 1)
        XCTAssertNil(list.rank(roomID: "!c", rootEventID: "$3"))
        list = list.toggled(roomID: "!a", rootEventID: "$1")
        XCTAssertFalse(list.isPinned(roomID: "!a", rootEventID: "$1"))
        XCTAssertEqual(list.pins.count, 1)
    }

    func testTheJSONRoundTripsAndReadsTheWebsFormat() {
        let web = #"{"pins":[{"room_id":"!r:x","event_id":"$root","pinned_ts":1764928000000}]}"#
        let list = ThreadPinList(json: web)
        XCTAssertEqual(list.pins, [.init(roomID: "!r:x", rootEventID: "$root", pinnedTS: 1_764_928_000_000)])
        XCTAssertEqual(ThreadPinList(json: list.json), list)
        XCTAssertEqual(ThreadPinList(json: nil).pins, [])
        XCTAssertEqual(ThreadPinList(json: "kaputt").pins, [])
    }

    func testAtMostFiftyPinsTheOldestDropsOff() {
        var list = ThreadPinList()
        for i in 0...ThreadPinList.limit {
            list = list.toggled(roomID: "!r", rootEventID: "$\(i)", now: Date(timeIntervalSince1970: Double(i)))
        }
        XCTAssertEqual(list.pins.count, ThreadPinList.limit)
        XCTAssertFalse(list.isPinned(roomID: "!r", rootEventID: "$0"), "the oldest pin stays")
        XCTAssertTrue(list.isPinned(roomID: "!r", rootEventID: "$\(ThreadPinList.limit)"))
    }

    /// Agreed with the web (chat.md): bad entries are skipped, the first per thread wins, and a
    /// content that is not a pin list is not readable (and so never overwritten).
    func testReadingIsStrict() {
        let json = #"{"pins":[{"room_id":"!r","event_id":"$1","pinned_ts":5},{"room_id":"!r","event_id":"$1","pinned_ts":9},"#
            + #"{"room_id":"!r","event_id":"$2"},{"room_id":"!r","event_id":"$3","pinned_ts":"7"},"#
            + #"{"room_id":"!r","event_id":"$4","pinned_ts":true},{"room_id":1,"event_id":"$5","pinned_ts":1}]}"#
        let list = ThreadPinList(json: json)
        XCTAssertEqual(list.pins, [.init(roomID: "!r", rootEventID: "$1", pinnedTS: 5)])
        XCTAssertTrue(list.isReadable)
        XCTAssertFalse(ThreadPinList(json: #"{"pinned":[]}"#).isReadable)
        XCTAssertFalse(ThreadPinList(json: "kaputt").isReadable)
        XCTAssertTrue(ThreadPinList(json: nil).isReadable, "no content yet may be written")
    }
}
