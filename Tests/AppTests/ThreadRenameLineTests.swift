import Combine
@testable import IBChatKit
import XCTest

/// Where a renamed thread's line stands among its messages (hub#143), and that nothing takes it
/// for one.
@MainActor
final class ThreadRenameLineTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    /// The `day`th of December 2026, at `hour`.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func message(_ id: String, _ date: Date) -> RoomTimelineItemProtocol {
        RedactedRoomTimelineItem(id: .event(uniqueID: .init(id), eventOrTransactionID: .eventID("$" + id)), body: id, timestamp: date,
                                 isOutgoing: false, isEditable: false, canBeRepliedTo: false,
                                 sender: TimelineItemSender(id: "@anna:x", displayName: "Anna"))
    }

    private func day(_ id: String, _ date: Date) -> RoomTimelineItemProtocol {
        SeparatorRoomTimelineItem(id: .virtual(uniqueID: .init(id)), timestamp: date)
    }

    private func line(_ id: String, _ date: Date) -> ChatThreadRename {
        ChatThreadRename(eventID: id, date: date, text: id)
    }

    private func ids(_ items: [RoomTimelineItemProtocol]) -> [String] {
        items.map { $0.id.uniqueID.value.replacingOccurrences(of: ChatThreadRenames.prefix, with: "+") }
    }

    private func placed(_ lines: [ChatThreadRename], _ items: [RoomTimelineItemProtocol]) -> [String] {
        ids(ChatThreadRenames.place(lines, in: items, calendar: calendar))
    }

    /// Between the messages it happened between, several in a row in their order, and at the end.
    func testALineStandsWhereTheNameChanged() {
        let items = [day("mon", at(7, 9)), message("a", at(7, 9)), message("b", at(7, 12))]
        XCTAssertEqual(placed([line("3", at(7, 13)), line("2", at(7, 11)), line("1", at(7, 10))], items),
                       ["mon", "a", "+1", "+2", "b", "+3"])
        XCTAssertEqual(placed([], items), ["mon", "a", "b"])
    }

    /// Older than the oldest message loaded: it waits for its page.
    func testALineOlderThanTheLoadedMessagesWaits() {
        let items = [day("tue", at(8, 9)), message("b", at(8, 9))]
        XCTAssertEqual(placed([line("1", at(7, 10)), line("2", at(8, 10))], items), ["tue", "b", "+2"])
        XCTAssertEqual(placed([line("1", at(7, 10))], []), [], "nothing before the messages are there")
    }

    /// Under its own day: the timeline's separator, or one of its own on a day without messages.
    func testALineStandsUnderItsDay() {
        let items = [day("mon", at(7, 9)), message("a", at(7, 9)), day("wed", at(9, 12)), message("b", at(9, 12))]
        XCTAssertEqual(placed([line("1", at(7, 22))], items), ["mon", "a", "+1", "wed", "b"], "the evening before")
        XCTAssertEqual(placed([line("1", at(9, 8))], items), ["mon", "a", "wed", "+1", "b"], "the same morning")
        XCTAssertEqual(placed([line("1", at(8, 8)), line("2", at(8, 9))], items), ["mon", "a", "+day-1", "+1", "+2", "wed", "b"], "the day between")
        XCTAssertEqual(placed([line("1", at(10, 8))], items), ["mon", "a", "wed", "b", "+day-1", "+1"], "a day after the last message")
    }

    /// Above the "Neu" divider: that one stands right before the first new message.
    func testTheNeuDividerStaysAtTheFirstNewMessage() {
        let neu = ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("neu")))
        let items = [message("a", at(7, 9)), neu, message("b", at(7, 12))]
        XCTAssertEqual(placed([line("1", at(7, 10))], items), ["a", "+1", "neu", "b"])
    }

    /// In the thread only, once however often the rows are built, and never an event.
    func testTheRowsOfOneThreadAreReplacedAndAreNoMessages() {
        let store = ChatThreadRenames.shared
        defer { store.reset() }
        store.set(["!room|$root": [line("1", at(7, 10))]])
        var items = [message("a", at(7, 9)), message("b", at(7, 12))]
        store.insert(into: &items, roomID: "!room", rootEventID: "$root")
        store.insert(into: &items, roomID: "!room", rootEventID: "$root")
        XCTAssertEqual(ids(items), ["a", "+1", "b"])
        XCTAssertFalse(items[1] is EventBasedTimelineItemProtocol)
        XCTAssertNil(items[1].id.eventID)
        XCTAssertEqual(store.text(items[1].id.uniqueID), "1")

        var other = [message("a", at(7, 9)), message("b", at(7, 12))]
        store.insert(into: &other, roomID: "!room", rootEventID: "$other")
        XCTAssertEqual(ids(other), ["a", "b"])
    }

    /// Only the thread whose lines changed builds its rows again.
    func testOnlyAChangedThreadIsAnnounced() {
        let store = ChatThreadRenames.shared
        defer { store.reset() }
        store.set(["r|1": [line("1", at(7, 10))], "r|2": [line("2", at(7, 10))]])
        var changed: [String] = []
        let watch = store.changes.sink { changed.append($0) }
        store.set(["r|1": [line("1", at(7, 10))], "r|2": [line("2", at(7, 10)), line("3", at(7, 11))]])
        store.set(["r|1": [line("1", at(7, 10))]])
        XCTAssertEqual(changed, ["r|2", "r|2"])
        watch.cancel()
    }
}
