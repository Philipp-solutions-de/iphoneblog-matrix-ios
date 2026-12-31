@testable import IBChatKit
import MatrixRustSDK
import XCTest

/// The SDK empties a timeline when the block list changes and loads it anew (ChatRefill): the list keeps its
/// rows meanwhile, and in the end only the blocked person's are gone (ios#616, ios#619, ios#627). Posts 1 to
/// 60 are there; every tenth is Bert's, who is blocked.
@MainActor
final class ChatRefillTests: XCTestCase {
    private var refill = ChatRefill(), blocked: Set<String> = []
    /// Each time the SDK loads a post it gets a new row.
    private var round = 0
    private static let bert = "@bert:test"
    private let others = (1...60).filter { !$0.isMultiple(of: 10) }

    override func setUp() async throws {
        try await super.setUp()
        refill = ChatRefill()
        blocked = []
        refill.isBlocked = { [weak self] in self?.blocked.contains($0) == true }
        XCTAssertFalse(change(1...60))
    }

    /// The posts come back a page at a time. The list never has fewer than before, and no row changes.
    func testTheRowsStayUntilAllAreLoadedAgain() {
        let before = rows
        XCTAssertTrue(change([], emptied: true), "nobody asks for the posts")
        XCTAssertEqual(rows, before)
        for first in [41, 21, 2] {
            XCTAssertFalse(change(others.filter { $0 >= first }))
            XCTAssertTrue(refill.isHolding, "from \(first) on")
            XCTAssertEqual(rows, before)
        }
        change(others)
        XCTAssertFalse(refill.isHolding)
        XCTAssertEqual(rows, before.filter { others.contains($0.number) }, "only Bert's go, and nobody's row changes")
    }

    /// The app hears of the block before the posts are loaded again.
    func testTheBlockedPersonsPostsGoAtOnce() {
        blocked = [Self.bert]
        change([], emptied: true)
        XCTAssertEqual(numbers, others)
    }

    /// The oldest post was Bert's: one from before it, or the start, says that the way there is loaded.
    func testTheOldestPostIsTheBlockedPersons() {
        for hasOlder in [true, false] {
            refill = ChatRefill()
            change(10...60)
            change([], emptied: true)
            let loaded = others.filter { $0 > 10 }
            change(loaded)
            XCTAssertTrue(refill.lacksOlder)
            if hasOlder { change([9] + loaded) } else { refill.reached(start: true) }
            XCTAssertFalse(refill.isHolding)
            XCTAssertEqual(numbers, hasOlder ? [9] + loaded : loaded)
        }
    }

    /// The room's beginning is on screen, and comes a page after its first post: without it the list slides.
    func testTheRoomsBeginningIsAwaited() {
        change(1...60, beginning: true)
        change([], emptied: true)
        change(others)
        XCTAssertTrue(refill.isHolding && refill.lacksOlder)
        XCTAssertEqual(refill.shown.count, 61)
        change(others, beginning: true)
        XCTAssertFalse(refill.isHolding)
        XCTAssertEqual(refill.shown.count, others.count + 1)
    }

    /// Lifting the block brings the posts back between the others, which keep their rows.
    func testLiftingTheBlockBringsThemBack() {
        change([], emptied: true)
        change(others)
        let before = rows
        change([], emptied: true)
        change(31...60)
        XCTAssertEqual(numbers, others + [60], "Bert's do not come in at the end meanwhile, but for the newest one")
        change(1...60)
        XCTAssertEqual(numbers, Array(1...60))
        XCTAssertEqual(rows.filter { others.contains($0.number) }, before)
    }

    func testANewPostAndOneOnItsWayShowMeanwhile() {
        change(1...60, sending: "weg")
        XCTAssertEqual(numbers, Array(1...60) + [-1])
        change([], emptied: true, sending: "weg")
        XCTAssertEqual(numbers, Array(1...60) + [-1], "the one on its way is there once")
        change([61], sending: "weg")
        XCTAssertEqual(numbers, Array(1...60) + [61, -1])
        change(Array(41...62))
        XCTAssertEqual(numbers, Array(1...62))
        change(1...62)
        XCTAssertEqual(numbers, Array(1...62))
    }

    /// A timeline around a post comes back as it began, in the same step: around that post only.
    func testAroundAPostBothSidesAreAwaited() {
        let before = rows
        XCTAssertTrue(change(25...35, emptied: true, around: true))
        XCTAssertEqual(rows, before)
        XCTAssertTrue(refill.lacksOlder && refill.lacksNewer)
        change(1...35)
        XCTAssertFalse(refill.lacksOlder)
        XCTAssertTrue(refill.lacksNewer)
        XCTAssertEqual(rows, before)
        change(1...59)
        refill.reached(start: false)
        XCTAssertEqual(rows, before.filter { $0.number < 60 }, "the newest was Bert's, and there is none after it")
    }

    /// After a gap in the sync the room goes on with the newest posts. The list must show them, not hide the gap.
    func testAGapShows() {
        XCTAssertFalse(change(81...100, emptied: true))
        XCTAssertFalse(refill.isHolding)
        XCTAssertEqual(numbers, Array(81...100))
    }

    func testNobodyWatches() {
        XCTAssertFalse(change([], emptied: true, watched: false))
        XCTAssertEqual(numbers, [])
    }

    /// Blocked and lifted again before the first round is through.
    func testEmptiedTwice() {
        let before = rows
        change([], emptied: true)
        change(others.filter { $0 > 40 })
        XCTAssertTrue(change([], emptied: true))
        XCTAssertEqual(rows, before)
        change(1...60)
        XCTAssertEqual(rows, before)
    }

    // MARK: - Helpers

    private struct Row: Equatable { let number: Int, id: String }

    private var rows: [Row] {
        refill.shown.compactMap { item in
            guard case .event(let event) = item else { return nil }
            return Row(number: event.id.eventID.flatMap { Int($0.dropFirst()) } ?? -1, id: event.id.uniqueID.value)
        }
    }

    private var numbers: [Int] { rows.map(\.number) }

    @discardableResult
    private func change(_ numbers: some Sequence<Int>, emptied: Bool = false, around: Bool = false, watched: Bool = true, sending: String? = nil,
                        beginning: Bool = false) -> Bool {
        if emptied { round += 1 }
        var items = numbers.map { item(.eventId(eventId: "$\($0)"), $0, row: "\(round)-\($0)") }
        if beginning { items.insert(.virtual(.timelineStart, uniqueID: .init("\(round)-beginning")), at: 0) }
        if let sending { items.append(item(.transactionId(transactionId: sending), 999, row: sending)) }
        return refill.changed(to: items, wasEmptied: emptied, isWatched: watched, isAroundAPost: around)
    }

    private func item(_ id: EventOrTransactionId, _ number: Int, row: String) -> TimelineItemProxy {
        let item = EventTimelineItem(isRemote: true, eventOrTransactionId: id, sender: number.isMultiple(of: 10) ? Self.bert : "@anna:test",
                                     senderProfile: .pending, forwarder: nil, forwarderProfile: nil, isOwn: number == 999, isEditable: false,
                                     content: .callInvite, reactions: [], eventTypeRaw: nil, timestamp: Timestamp(number) * 1000,
                                     localSendState: nil, editSendState: nil, redactionSendState: nil, redactionReason: nil, localCreatedAt: nil,
                                     readReceipts: [:], origin: nil, canBeRepliedTo: true, lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
        return .event(EventTimelineItemProxy(item: item, uniqueID: .init(row)))
    }
}
