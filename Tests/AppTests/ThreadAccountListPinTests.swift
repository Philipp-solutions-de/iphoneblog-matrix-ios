@testable import IBChatKit
import XCTest

/// Pins what the pinned and the hidden threads' lists write and keep, before both become one
/// generic list (ios#400; a refactor: these pass unchanged before and after).
final class ThreadAccountListPinTests: XCTestCase {
    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    func testThePinsJSONIsExactlyTheWebsShape() {
        let list = ThreadPinList().toggled(roomID: "!r", rootEventID: "$1", now: at(5))
        XCTAssertEqual(list.json, #"{"pins":[{"event_id":"$1","pinned_ts":5000,"room_id":"!r"}]}"#)
        XCTAssertEqual(ThreadPinList().json, #"{"pins":[]}"#)
    }

    func testTheHiddenJSONIsExactlyTheWebsShape() {
        let list = ThreadHiddenList().setting(true, roomID: "!r", rootEventID: "$1", now: at(5))
        XCTAssertEqual(list.json, #"{"hidden":[{"event_id":"$1","hidden_ts":5000,"room_id":"!r"}]}"#)
        XCTAssertEqual(ThreadHiddenList().json, #"{"hidden":[]}"#)
    }

    func testHidingAgainMakesItTheNewestAndShowingAnUnknownChangesNothing() {
        var list = ThreadHiddenList()
        list = list.setting(true, roomID: "!r", rootEventID: "$1", now: at(1))
        list = list.setting(true, roomID: "!r", rootEventID: "$2", now: at(2))
        list = list.setting(true, roomID: "!r", rootEventID: "$1", now: at(3))
        XCTAssertEqual(list.entries, [.init(roomID: "!r", rootEventID: "$2", hiddenTS: 2000),
                                      .init(roomID: "!r", rootEventID: "$1", hiddenTS: 3000)])
        XCTAssertEqual(list.setting(false, roomID: "!r", rootEventID: "$9"), list)
        XCTAssertFalse(list.setting(false, roomID: "!r", rootEventID: "$1").isHidden(roomID: "!r", rootEventID: "$1"))
    }

    func testAtMostFiveHundredHiddenTheOldestShowsAgain() {
        var list = ThreadHiddenList()
        for i in 0...ThreadHiddenList.limit {
            list = list.setting(true, roomID: "!r", rootEventID: "$\(i)", now: at(Double(i)))
        }
        XCTAssertEqual(ThreadHiddenList.limit, 500)
        XCTAssertEqual(list.entries.count, ThreadHiddenList.limit)
        XCTAssertFalse(list.isHidden(roomID: "!r", rootEventID: "$0"))
        XCTAssertTrue(list.isHidden(roomID: "!r", rootEventID: "$\(ThreadHiddenList.limit)"))
        // Past the limit the list is newest first.
        XCTAssertEqual(list.entries.first?.rootEventID, "$\(ThreadHiddenList.limit)")
    }

    func testPastTheLimitThePinsAreNewestFirstAndBelowItInPinOrder() {
        var list = ThreadPinList()
        list = list.toggled(roomID: "!r", rootEventID: "$a", now: at(1))
        list = list.toggled(roomID: "!r", rootEventID: "$b", now: at(2))
        XCTAssertEqual(list.pins.map(\.rootEventID), ["$a", "$b"])
        for i in 0..<ThreadPinList.limit {
            list = list.toggled(roomID: "!s", rootEventID: "$\(i)", now: at(Double(10 + i)))
        }
        XCTAssertEqual(ThreadPinList.limit, 50)
        XCTAssertEqual(list.pins.first?.rootEventID, "$\(ThreadPinList.limit - 1)")
        XCTAssertFalse(list.isPinned(roomID: "!r", rootEventID: "$a"))
        XCTAssertFalse(list.isPinned(roomID: "!r", rootEventID: "$b"))
    }

    func testTheEventTypesStay() {
        XCTAssertEqual(ThreadPinList.eventType, "de.iphoneblog.pinned_threads")
        XCTAssertEqual(ThreadHiddenList.eventType, "de.iphoneblog.hidden_threads")
    }

    func testAPinListIsNoHiddenListAndTheOtherWayRound() {
        XCTAssertFalse(ThreadHiddenList(json: #"{"pins":[]}"#).isReadable)
        XCTAssertFalse(ThreadPinList(json: #"{"hidden":[]}"#).isReadable)
        let hiddenWithPinKey = #"{"hidden":[{"room_id":"!r","event_id":"$1","pinned_ts":5}]}"#
        XCTAssertEqual(ThreadHiddenList(json: hiddenWithPinKey).entries, [], "each list reads its own time key")
    }
}
