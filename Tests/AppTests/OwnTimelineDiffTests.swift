// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import XCTest
@testable import iphoneblog

/// Our own timeline (tab "two") applies the SDK's diffs to plain values: every kind of diff,
/// out-of-range indices that must not crash, local echoes that keep their identity, and the
/// rows the view draws from the items.
final class OwnTimelineDiffTests: XCTestCase {
    // MARK: Diffs on plain values

    func testEveryDiffKind() {
        var list = [1, 2, 3]
        list.apply(.append([4, 5]))
        XCTAssertEqual(list, [1, 2, 3, 4, 5])
        list.apply(.pushFront(0))
        list.apply(.pushBack(6))
        XCTAssertEqual(list, [0, 1, 2, 3, 4, 5, 6])
        list.apply(.popFront)
        list.apply(.popBack)
        XCTAssertEqual(list, [1, 2, 3, 4, 5])
        list.apply(.insert(2, 9))
        XCTAssertEqual(list, [1, 2, 9, 3, 4, 5])
        list.apply(.set(2, 8))
        XCTAssertEqual(list, [1, 2, 8, 3, 4, 5])
        list.apply(.remove(2))
        XCTAssertEqual(list, [1, 2, 3, 4, 5])
        list.apply(.truncate(3))
        XCTAssertEqual(list, [1, 2, 3])
        list.apply(.truncate(10))
        XCTAssertEqual(list, [1, 2, 3], "truncating to more than there is changes nothing")
        list.apply(.reset([7, 8]))
        XCTAssertEqual(list, [7, 8])
        list.apply(.clear)
        XCTAssertEqual(list, [])
    }

    /// An insert at the end is an append; the SDK sends it so after a back-pagination.
    func testInsertAtTheEnd() {
        var list = [1, 2]
        XCTAssertTrue(list.apply(.insert(2, 3)))
        XCTAssertEqual(list, [1, 2, 3])
    }

    /// A diff that does not fit is skipped and reported, never a crash; the next reset heals.
    func testOutOfRangeIsSkipped() {
        var list = [1, 2]
        XCTAssertFalse(list.apply(.set(5, 9)))
        XCTAssertFalse(list.apply(.remove(2)))
        XCTAssertFalse(list.apply(.insert(3, 9)))
        XCTAssertFalse(list.apply(.insert(-1, 9)))
        XCTAssertEqual(list, [1, 2])
        var empty: [Int] = []
        XCTAssertFalse(empty.apply(.popFront))
        XCTAssertFalse(empty.apply(.popBack))
        XCTAssertTrue(empty.apply(.reset([1])))
        XCTAssertEqual(empty, [1])
    }

    /// Diffs apply in the order the SDK sent them: a batch reads as one update.
    func testABatchInOrder() {
        var list: [String] = []
        let batch: [OwnTimelineDiff<String>] = [.reset(["a", "b"]), .pushBack("c"), .remove(0), .insert(0, "z"), .set(2, "C")]
        for diff in batch { list.apply(diff) }
        XCTAssertEqual(list, ["z", "b", "C"])
    }

    // MARK: Local echoes

    /// The server's echo replaces the local one by `set` at the same index with the same unique
    /// ID: the item keeps its ID (and so its cell) while its event ID arrives and its state turns
    /// sent.
    func testLocalEchoKeepsItsIdentity() {
        var items = [message("u1", event: "$a", text: "alt")]
        items.apply(.pushBack(message("u2", transaction: "t1", text: "neu", state: .sending)))
        XCTAssertEqual(items.last?.message?.sendState, .sending)
        XCTAssertEqual(items.last?.message?.itemID, .transactionId(transactionId: "t1"))

        items.apply(.set(1, message("u2", event: "$b", text: "neu")))
        XCTAssertEqual(items.map(\.id), ["u1", "u2"], "the echo changed its identity")
        XCTAssertEqual(items.last?.message?.eventID, "$b")
        XCTAssertEqual(items.last?.message?.sendState, .sent)
        XCTAssertEqual(items.last?.message?.itemID, .eventId(eventId: "$b"))
    }

    /// A failed send stays in the list, marked, until it is retried.
    func testFailedSendStays() {
        var items = [message("u1", transaction: "t1", text: "x", state: .sending)]
        items.apply(.set(0, message("u1", transaction: "t1", text: "x", state: .failed)))
        XCTAssertEqual(items.first?.message?.sendState, .failed)
        XCTAssertEqual(items.first?.id, "u1")
    }

    // MARK: Rows

    /// A sender's run shows the name once; another sender, a pause or a day starts a new run.
    func testRunsOfASender() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let items = [
            message("1", event: "$1", sender: "@a", date: start),
            message("2", event: "$2", sender: "@a", date: start.addingTimeInterval(60)),
            message("3", event: "$3", sender: "@b", date: start.addingTimeInterval(120)),
            message("4", event: "$4", sender: "@b", date: start.addingTimeInterval(120 + 6 * 60)),
            OwnTimelineItem(id: "d", kind: .dateSeparator(start)),
            message("5", event: "$5", sender: "@b", date: start.addingTimeInterval(800)),
        ]
        let rows = OwnTimelineLayout.rows(items)
        XCTAssertEqual(rows.map(\.startsGroup), [true, false, true, true, true, true])
    }

    /// Read markers, the timeline's start and empty state lines draw nothing yet; a focused
    /// message is marked.
    func testRowsSkipUndrawnKindsAndMarkTheFocus() {
        let items = [
            OwnTimelineItem(id: "s", kind: .timelineStart),
            message("1", event: "$1"),
            OwnTimelineItem(id: "r", kind: .readMarker),
            OwnTimelineItem(id: "e", kind: .state("")),
            OwnTimelineItem(id: "j", kind: .state("Anna ist beigetreten")),
            message("2", event: "$2"),
        ]
        let rows = OwnTimelineLayout.rows(items, highlighted: "$2")
        XCTAssertEqual(rows.map(\.id), ["1", "j", "2"])
        XCTAssertEqual(rows.map(\.isHighlighted), [false, false, true])
    }

    func testDateSeparatorWords() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(OwnDateSeparatorRow.label(now, now: now, calendar: calendar), "Heute")
        XCTAssertEqual(OwnDateSeparatorRow.label(now.addingTimeInterval(-86_400), now: now, calendar: calendar), "Gestern")
    }

    // MARK: Helpers

    private func message(_ id: String, event: String? = nil, transaction: String? = nil, sender: String = "@a:x",
                         text: String = "Hallo", date: Date = Date(timeIntervalSince1970: 1_800_000_000),
                         state: OwnSendState = .sent) -> OwnTimelineItem {
        OwnTimelineItem(id: id, kind: .message(OwnMessage(
            eventID: event, transactionID: transaction, senderID: sender, senderName: nil, isOwn: true, date: date,
            content: .text(body: text, html: nil, style: .normal), isEdited: false, reactions: [], sendState: state,
            threadRootEventID: nil, threadReplies: 0, inReplyToEventID: nil)))
    }
}

#endif
