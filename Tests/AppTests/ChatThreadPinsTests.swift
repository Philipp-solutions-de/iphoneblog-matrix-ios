@testable import IBChatKit
@testable import iphoneblog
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

/// The Threads list's sections: Angeheftet, Neueste, Stumm.
final class ChatThreadSectionsTests: XCTestCase {
    private struct Item: Equatable {
        let id: String
        var pin: Int?
        var muted = false
        let minute: Double
    }

    private func split(_ items: [Item]) -> [ChatThreadSections.Kind: [String]] {
        ChatThreadSections.split(items, pinRank: \.pin, isMuted: \.muted,
                                 lastActivity: { Date(timeIntervalSince1970: $0.minute * 60) })
            .mapValues { $0.map(\.id) }
    }

    func testPinnedByRankRestByActivityMutedLast() {
        let result = split([Item(id: "old", minute: 1), Item(id: "p1", pin: 1, minute: 9), Item(id: "new", minute: 5),
                            Item(id: "p0", pin: 0, minute: 2), Item(id: "h", muted: true, minute: 8)])
        XCTAssertEqual(result[.pinned], ["p0", "p1"])
        XCTAssertEqual(result[.recent], ["new", "old"])
        XCTAssertEqual(result[.muted], ["h"])
    }

    /// C17: a thread with news stands above threads with a newer reply that is read.
    func testThreadsWithNewsStandOnTopOfNeueste() {
        let result = ChatThreadSections.split(["read", "new", "newest", "older"], pinRank: { _ in nil }, isMuted: { _ in false },
                                              rank: { ["new", "older"].contains($0) ? 0 : 1 },
                                              lastActivity: { Date(timeIntervalSince1970: ["read": 3, "new": 2, "newest": 4, "older": 1][$0] ?? 0) })
        XCTAssertEqual(result[.recent], ["new", "older", "newest", "read"])
    }

    /// A pinned thread that is muted shows only under Stumm.
    func testMutedWinsOverPinned() {
        let result = split([Item(id: "both", pin: 0, muted: true, minute: 1)])
        XCTAssertEqual(result[.pinned], [])
        XCTAssertEqual(result[.muted], ["both"])
    }

    func testPageSizes() {
        XCTAssertEqual(ChatThreadSections.pageSize(.pinned), 5)
        XCTAssertEqual(ChatThreadSections.pageSize(.recent), 25)
        XCTAssertEqual(ChatThreadSections.pageSize(.muted), 25)
    }

    /// Folding "Neueste" left an empty screen (phlp, 2026-12-07); only the other two fold.
    func testOnlyPinnedAndMutedFold() {
        XCTAssertTrue(ChatThreadSections.isFoldable(.pinned))
        XCTAssertFalse(ChatThreadSections.isFoldable(.recent))
        XCTAssertTrue(ChatThreadSections.isFoldable(.muted))
    }

    /// "Noch keine Threads" only when none can come any more; threads that are there and left out
    /// with their muted rooms are not "none".
    func testTheHintWaitsUntilNothingCanCome() {
        XCTAssertNil(ChatThreadSections.hint(isEmpty: true, isComplete: false, hasLeftOut: false))
        XCTAssertNil(ChatThreadSections.hint(isEmpty: false, isComplete: true, hasLeftOut: false))
        XCTAssertEqual(ChatThreadSections.hint(isEmpty: true, isComplete: true, hasLeftOut: false), .noThreads)
        XCTAssertEqual(ChatThreadSections.hint(isEmpty: true, isComplete: true, hasLeftOut: true), .allMuted)
        // Without an answer nobody knows whether there are any (ios#596).
        XCTAssertEqual(ChatThreadSections.hint(isEmpty: true, isComplete: false, hasLeftOut: false, isMissingRooms: true), .noConnection)
        XCTAssertNil(ChatThreadSections.hint(isEmpty: false, isComplete: false, hasLeftOut: false, isMissingRooms: true))
    }

    /// A number, a dot, the rest; within each the newest reply first.
    func testANumberStandsAboveADot() {
        let marks: [String: ChatNews.Mark] = ["dot": .dot, "dot2": .dot, "number": .mentions(1), "read": .none]
        let result = ChatThreadSections.split(["read", "dot", "number", "dot2"], pinRank: { _ in nil }, isMuted: { _ in false },
                                              rank: { ChatThreadSections.rank(marks[$0] ?? .none) },
                                              lastActivity: { Date(timeIntervalSince1970: ["read": 4, "dot": 2, "dot2": 3, "number": 1][$0] ?? 0) })
        XCTAssertEqual(result[.recent], ["number", "dot2", "dot", "read"])
    }

    /// The threads as the list places them: a thread's step, its mark, and the minute of its newest reply.
    private typealias Row = (id: String, step: ChatSteps.ThreadStep, mark: ChatNews.Mark, minute: Double)

    private func placed(_ rows: [Row]) -> [ChatThreadSections.Kind: [String]] {
        func place(_ row: Row) -> ChatSteps.ListPlace { row.step.place(needsReader: row.mark != .none) }
        return ChatThreadSections.split(rows.filter { place($0) != .left }, pinRank: { _ in nil }, isMuted: { place($0) == .folded },
                                        rank: { ChatThreadSections.rank($0.mark) },
                                        lastActivity: { Date(timeIntervalSince1970: $0.minute * 60) })
            .mapValues { $0.map(\.id) }
    }

    /// C58, C59, C63: muted ones have their own section, unless someone means the reader there or the
    /// reader marked it.
    func testMutedThreadsHaveTheirOwnSection() {
        let muted = ChatSteps.ThreadStep(step: .muted, throughRoom: false), normal = ChatSteps.ThreadStep(step: .normal, throughRoom: false)
        let rows: [Row] = [("1", muted, .none, 10), ("2", muted, .none, 30), ("3", normal, .dot, 11),
                           ("4", muted, .mentions(1), 9), ("5", muted, .dot, 5)]
        XCTAssertEqual(placed(rows)[.recent], ["4", "3", "5"])
        XCTAssertEqual(placed(rows)[.muted], ["2", "1"])
        let read = rows.map { row -> Row in row.id == "4" ? (row.id, row.step, .none, row.minute) : row }
        XCTAssertEqual(placed(read)[.recent], ["3", "5"])
        XCTAssertEqual(placed(read)[.muted], ["2", "1", "4"], "until it is read")
    }

    /// C99: found in the room, not in "Threads". One let back in stands there, read or not.
    func testAMutedRoomsThreadsAreLeftOut() {
        let through = ChatSteps.ThreadStep(step: .muted, throughRoom: true), lifted = ChatSteps.ThreadStep(step: .normal, throughRoom: false)
        let rows: [Row] = [("1", through, .none, 10), ("2", through, .none, 11), ("3", lifted, .none, 13),
                           ("4", through, .mentions(1), 14), ("5", through, .dot, 6)]
        XCTAssertEqual(placed(rows)[.recent], ["4", "5", "3"])
        XCTAssertEqual(placed(rows)[.muted], [])
    }
}

/// Naming one's own thread pins it (C72).
@MainActor
final class NamedThreadPinTests: XCTestCase {
    func testTheFirstNameOfMyOwnThreadPins() {
        XCTAssertTrue(ThreadNames.pins(naming: "Reise", by: "@me", owner: "@me", wasNamed: false))
        XCTAssertFalse(ThreadNames.pins(naming: "Reise", by: "@me", owner: "@me", wasNamed: true), "a rename")
        XCTAssertFalse(ThreadNames.pins(naming: "Reise", by: "@admin", owner: "@me", wasNamed: false), "an admin, another's thread")
        XCTAssertFalse(ThreadNames.pins(naming: " ", by: "@me", owner: "@me", wasNamed: false), "no name")
        XCTAssertFalse(ThreadNames.pins(naming: "Reise", by: "@me", owner: "@me", wasNamed: nil), "not known")
    }

    /// A name taken away again was a name; one by somebody who may not name the thread was none.
    func testANameTakenAwayCounts() {
        typealias Event = ThreadNames.NameEvent
        let power = ThreadNames.Power()
        XCTAssertTrue(ThreadNames.wasNamed([Event(sender: "@me", name: "Reise"), Event(sender: "@me", name: "")], owner: "@me", power: power))
        XCTAssertFalse(ThreadNames.wasNamed([Event(sender: "@anna", name: "Reise")], owner: "@me", power: power))
        XCTAssertFalse(ThreadNames.wasNamed([], owner: "@me", power: power))
    }

    func testAFullListKeepsEveryPinSetByHand() {
        var list = ThreadPinList()
        for i in 1..<ThreadPinList.limit { list = list.toggled(roomID: "!r", rootEventID: "$\(i)", now: Date(timeIntervalSince1970: Double(i))) }
        list = list.named(roomID: "!r", rootEventID: "$named") ?? list
        XCTAssertTrue(list.isPinned(roomID: "!r", rootEventID: "$named"))
        XCTAssertEqual(list.pins.count, ThreadPinList.limit)
        XCTAssertNil(list.named(roomID: "!r", rootEventID: "$more"))
        XCTAssertNil(list.named(roomID: "!r", rootEventID: "$named"), "pinned already: it keeps its place")
    }

    func testAPinComesBackWhereItWas() {
        var list = ThreadPinList().toggled(roomID: "!r", rootEventID: "$old", now: Date(timeIntervalSince1970: 1))
        list = list.toggled(roomID: "!r", rootEventID: "$new", now: Date(timeIntervalSince1970: 2))
        let pin = list.pins[0]
        let without = list.setting(false, roomID: "!r", rootEventID: "$old")
        let back = without.restoring(pin)
        XCTAssertEqual(back?.rank(roomID: "!r", rootEventID: "$old"), 1)
        XCTAssertNil(back?.restoring(pin))
    }
}

/// A thread's long press menu in the Threads list, and the row identity that rebuilds it.
final class ChatThreadMenuTests: XCTestCase {
    func testItemsFollowTheState() {
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false), [.pin])
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: true, canMarkRead: true), [.unpin, .markRead])
        XCTAssertEqual(ChatThreadMenu.items(canPin: false, isPinned: false, canMarkRead: false), [])
        // Read: "Als ungelesen markieren" (iOS #280); unread: only "Als gelesen markieren".
        XCTAssertEqual(ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false, canMarkUnread: true), [.pin, .markUnread])
        XCTAssertEqual(ChatThreadMenu.items(canPin: false, isPinned: false, canMarkRead: true, canMarkUnread: true), [.markRead])
    }

    /// Every state the menu shows is a new row identity, so SwiftUI builds the menu anew.
    func testIdentityChangesWithTheMenu() {
        let id = "!room|$root"
        let states = [ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: false),
                      ChatThreadMenu.items(canPin: true, isPinned: true, canMarkRead: false),
                      ChatThreadMenu.items(canPin: true, isPinned: false, canMarkRead: true)]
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

    /// Two or three buttons, or large type, ask for no longer swipe than one button does.
    func testManyButtonsOpenAsEasilyAsOne() {
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -60, width: width, reveal: 270, button: 104), .open(leading: false))
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -51, width: width, reveal: 270, button: 104), .closed)
        XCTAssertEqual(ThreadSwipeMath.outcome(offset: -300, width: width, reveal: 270, button: 104), .open(leading: false))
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
