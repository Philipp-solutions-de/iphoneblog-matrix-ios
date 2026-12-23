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

    /// The web keeps a content's other keys when it writes (chat-web pins.ts togglePin); so does
    /// the app (ios#461).
    func testAWriteKeepsTheContentsOtherKeys() throws {
        let web = #"{"pins":[{"room_id":"!r","event_id":"$1","pinned_ts":5}],"web_only":{"a":1}}"#
        let next = ThreadPinList(json: web).toggled(roomID: "!r", rootEventID: "$2", now: Date(timeIntervalSince1970: 9))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(next.json.utf8)) as? [String: Any])
        XCTAssertEqual(object["web_only"] as? [String: Int], ["a": 1], next.json)
        XCTAssertEqual((object["pins"] as? [Any])?.count, 2, next.json)
        XCTAssertNotEqual(ThreadPinList(json: web), ThreadPinList(json: #"{"pins":[{"room_id":"!r","event_id":"$1","pinned_ts":5}]}"#),
                          "two contents with other keys apart are not the same")
    }
}

/// Hidden threads (Thorsten, 2026-12-06): the account data's JSON next to the pins.
final class ChatThreadHiddenTests: XCTestCase {
    func testHideShowAndRoundTrip() {
        var list = ThreadHiddenList()
        list = list.setting(true, roomID: "!a", rootEventID: "$1", now: Date(timeIntervalSince1970: 100))
        list = list.setting(true, roomID: "!a", rootEventID: "$1", now: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(list.entries.count, 1, "hiding twice keeps one entry")
        XCTAssertTrue(list.isHidden(roomID: "!a", rootEventID: "$1"))
        XCTAssertFalse(list.isHidden(roomID: "!a", rootEventID: "$2"))
        XCTAssertEqual(ThreadHiddenList(json: list.json), list)
        XCTAssertEqual(list.json, #"{"hidden":[{"event_id":"$1","hidden_ts":200000,"room_id":"!a"}]}"#)
        list = list.setting(false, roomID: "!a", rootEventID: "$1")
        XCTAssertFalse(list.isHidden(roomID: "!a", rootEventID: "$1"))
    }

    func testAWriteKeepsTheContentsOtherKeys() throws {
        let web = #"{"hidden":[],"web_only":"bleibt"}"#
        let next = ThreadHiddenList(json: web).setting(true, roomID: "!r", rootEventID: "$1", now: Date(timeIntervalSince1970: 9))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(next.json.utf8)) as? [String: Any])
        XCTAssertEqual(object["web_only"] as? String, "bleibt", next.json)
    }

    func testUnreadableContentIsNeverOurs() {
        XCTAssertTrue(ThreadHiddenList(json: nil).isReadable)
        let broken = ThreadHiddenList(json: #"{"pins":[]}"#)
        XCTAssertFalse(broken.isReadable)
        XCTAssertEqual(broken.entries, [])
        let mixed = ThreadHiddenList(json: #"{"hidden":[{"room_id":"!r","event_id":"$x","hidden_ts":true},{"room_id":"!r","event_id":"$y","hidden_ts":5}]}"#)
        XCTAssertEqual(mixed.entries, [.init(roomID: "!r", rootEventID: "$y", hiddenTS: 5)])
    }
}

/// The Threads list's sections: Angeheftet, Neueste, Ausgeblendet.
final class ChatThreadSectionsTests: XCTestCase {
    private struct Item: Equatable {
        let id: String
        var pin: Int?
        var hidden = false
        let minute: Double
    }

    private func split(_ items: [Item]) -> [ChatThreadSections.Kind: [String]] {
        ChatThreadSections.split(items, pinRank: \.pin, isHidden: \.hidden,
                                 lastActivity: { Date(timeIntervalSince1970: $0.minute * 60) })
            .mapValues { $0.map(\.id) }
    }

    func testPinnedByRankRestByActivityHiddenLast() {
        let result = split([Item(id: "old", minute: 1), Item(id: "p1", pin: 1, minute: 9), Item(id: "new", minute: 5),
                            Item(id: "p0", pin: 0, minute: 2), Item(id: "h", hidden: true, minute: 8)])
        XCTAssertEqual(result[.pinned], ["p0", "p1"])
        XCTAssertEqual(result[.recent], ["new", "old"])
        XCTAssertEqual(result[.hidden], ["h"])
    }

    /// C17: a thread with news stands above threads with a newer reply that is read.
    func testThreadsWithNewsStandOnTopOfNeueste() {
        let result = ChatThreadSections.split(["read", "new", "newest", "older"], pinRank: { _ in nil }, isHidden: { _ in false },
                                              isNew: { ["new", "older"].contains($0) },
                                              lastActivity: { Date(timeIntervalSince1970: ["read": 3, "new": 2, "newest": 4, "older": 1][$0] ?? 0) })
        XCTAssertEqual(result[.recent], ["new", "older", "newest", "read"])
    }

    /// A thread the web still has pinned but is hidden here shows only under Ausgeblendet.
    func testHiddenWinsOverPinned() {
        let result = split([Item(id: "both", pin: 0, hidden: true, minute: 1)])
        XCTAssertEqual(result[.pinned], [])
        XCTAssertEqual(result[.hidden], ["both"])
    }

    func testPageSizes() {
        XCTAssertEqual(ChatThreadSections.pageSize(.pinned), 5)
        XCTAssertEqual(ChatThreadSections.pageSize(.recent), 25)
        XCTAssertEqual(ChatThreadSections.pageSize(.hidden), 25)
    }

    /// Folding "Neueste" left an empty screen (phlp, 2026-12-07); only the other two fold.
    func testOnlyPinnedAndHiddenFold() {
        XCTAssertTrue(ChatThreadSections.isFoldable(.pinned))
        XCTAssertFalse(ChatThreadSections.isFoldable(.recent))
        XCTAssertTrue(ChatThreadSections.isFoldable(.hidden))
    }

    /// An empty "Meine" explains itself (hub#188); before, only an empty "Alle" did.
    func testAnEmptyMineSaysWhatBelongsThere() {
        XCTAssertEqual(ChatThreadSections.hint(shown: [Item](), mineOnly: true), .noOwnThreads)
        XCTAssertEqual(ChatThreadSections.hint(shown: [Item](), mineOnly: false), .noThreads)
    }

    /// A thread that is only pinned or only hidden has its section, so no hint lies over it.
    func testAThreadInAnySectionKeepsTheHintAway() {
        for item in [Item(id: "plain", minute: 1), Item(id: "pinned", pin: 0, minute: 1), Item(id: "hidden", hidden: true, minute: 1)] {
            for mineOnly in [true, false] {
                XCTAssertNil(ChatThreadSections.hint(shown: [item], mineOnly: mineOnly), "\(item.id), mineOnly \(mineOnly)")
            }
        }
    }
}

/// A thread's long press menu in the Threads list, and the row identity that rebuilds it.
final class ChatThreadMenuTests: XCTestCase {
    func testItemsFollowTheState() {
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false, isHidden: false), [.pin, .hide])
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: true, canMarkRead: true, isHidden: false), [.unpin, .markRead, .hide])
        // Hidden (and so unpinned): "Einblenden", never "Ausblenden" (v1.0.0-rc3).
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false, isHidden: true), [.pin, .unhide])
        XCTAssertEqual(ChatThreadMenu.items(canPin: false, isPinned: false, canMarkRead: false, isHidden: false), [.hide])
        // Read: "Als ungelesen markieren" (iOS #280); unread: only "Als gelesen markieren".
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false, canMarkUnread: true, isHidden: false),
                       [.pin, .markUnread, .hide])
        XCTAssertEqual(ChatThreadMenu.items(canPin: false, isPinned: false, canMarkRead: true, canMarkUnread: true, isHidden: false),
                       [.markRead, .hide])
    }

    /// Every state the menu shows is a new row identity, so SwiftUI builds the menu anew.
    func testIdentityChangesWithTheMenu() {
        let id = "!room|$root"
        let states = [ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false, isHidden: false),
                      ChatThreadMenu.items(canPin: true, isPinned: true, canMarkRead: false, isHidden: false),
                      ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false, isHidden: true),
                      ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: true, isHidden: false)]
        let identities = states.map { ChatThreadMenu.identity(id, items: $0) }
        XCTAssertEqual(Set(identities).count, states.count, "\(identities)")
        XCTAssertNotEqual(ChatThreadMenu.identity("!room|$other", items: states[0]), identities[0])
    }
}

/// The Threads list's swipe (Thorsten, 2026-12-06): a short swipe only reveals, half the row acts.
final class ThreadRowSwipeTests: XCTestCase {
    private let width: CGFloat = 390
    private let reveal: CGFloat = 104

    func testAShortSwipeOnlyReveals() {
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: 80, width: width, reveal: reveal), .open(leading: true))
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -120, width: width, reveal: reveal), .open(leading: false))
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -194, width: width, reveal: reveal), .open(leading: false))
    }

    func testHalfTheRowActs() {
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: 195, width: width, reveal: reveal), .swipedRight)
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -260, width: width, reveal: reveal), .swipedLeft)
    }

    func testATinySwipeCloses() {
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: 30, width: width, reveal: reveal), .closed)
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -51, width: width, reveal: reveal), .closed)
    }

    /// On a narrow row acting still needs the button plus a margin.
    func testNarrowRowsKeepAMargin() {
        XCTAssertEqual(ThreadSwipeMath.fullThreshold(width: 200, reveal: reveal), 144)
    }
}

/// The store's copy lags this device's own write until the sync brings it back (ios#461).
final class StoredAccountDataTests: XCTestCase {
    func testAReadBeforeTheWriteCameBackIsIgnored() {
        var stored = StoredAccountData<Int>()
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(stored.read(1, now: start), 1, "nothing written: the store counts")
        stored.wrote(2, now: start)
        XCTAssertNil(stored.read(1, now: start.addingTimeInterval(3)), "the old copy undid the write")
        XCTAssertEqual(stored.read(2, now: start.addingTimeInterval(4)), 2)
        XCTAssertEqual(stored.read(3, now: start.addingTimeInterval(5)), 3, "after the write came back, another device's change counts")
    }

    func testAWriteThatNeverComesBackStopsCounting() {
        var stored = StoredAccountData<Int>()
        let start = Date(timeIntervalSince1970: 1000)
        stored.wrote(2, now: start)
        XCTAssertEqual(stored.read(1, now: start.addingTimeInterval(StoredAccountData<Int>.patience + 1)), 1)
        stored.wrote(4, now: start)
        stored.failed()
        XCTAssertEqual(stored.read(1, now: start), 1, "a failed write still held the store's copy back")
    }
}
