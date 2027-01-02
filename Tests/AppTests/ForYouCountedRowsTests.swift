import XCTest
@testable import iphoneblog

/// Für dich's list follows its tab (hub#205, ios#556): every conversation the server counts can be found in the list, the rows add up to
/// the tab's number, and a room the member has left has no rows.
@MainActor
final class ForYouCountedRowsTests: XCTestCase {
    private typealias Counts = ReadPushCounts.Counts
    private typealias Timeline = ReadPushCounts.Timeline

    private func note(_ id: String, room: String = "!a", thread: String? = nil, at seconds: Double,
                      unread: Bool = true, highlight: Bool = false) -> MentionsModel.Mention {
        MentionsModel.Mention(id: id, roomID: room, place: .channel(roomID: room, threadRoot: thread, name: "allgemein"),
                              senderID: "@a:x", senderName: "A", body: "text \(id)", date: Date(timeIntervalSince1970: seconds),
                              threadRoot: thread, unread: unread, highlight: highlight, isArticle: false)
    }

    private func rows(_ notes: [MentionsModel.Mention], _ server: Counts?, hidden: [MentionsModel.Mention] = [],
                      roomNames: [String: String] = [:], names: [String: String] = [:]) -> [ForYouModel.Conversation] {
        ForYouModel.conversations(notes, threads: [], names: names, me: "@me:x",
                                  counted: server.map { ForYouBadge.perTimeline(server: $0, notifications: notes, hidden: hidden) },
                                  roomNames: roomNames)
    }

    private func sum(_ rows: [ForYouModel.Conversation]) -> Int { rows.reduce(0) { $0 + $1.unread } }

    /// hub#205: the server still counts a room's message whose entry the list lost after a day,
    /// and a thread's older replies. Each gets its row or its number; the rows make the tab's.
    func testTheRowsAddUpToTheTabWhenTheServerCountsMore() {
        let server = Counts(rooms: ["!alle": 1, "!b": 0], threads: [Timeline(roomID: "!b", root: "$t"): 3])
        let list = [note("$m", room: "!b", thread: "$t", at: 100, highlight: true)]
        let shown = rows(list, server, roomNames: ["!alle": "Alle"], names: ["!b|$t": "Der Faden"])
        let tab = ForYouBadge.count(server: server, notifications: list)
        XCTAssertEqual(tab, 4)
        XCTAssertEqual(sum(shown), tab, "the rows do not add up to the tab: \(shown.map { "\($0.id) \($0.unread)" })")
        XCTAssertEqual(shown.first { $0.id == "!b|$t" }?.unread, 3, "the thread's row counts what the server counts")
        let alle = shown.first { $0.roomID == "!alle" }
        XCTAssertEqual(alle?.unread, 1, "no row for the room the list lost")
        XCTAssertEqual(alle?.topic, "#Alle", "a row without posts shows the room's name")
        XCTAssertEqual(alle?.open, .room("!alle"))
    }

    /// A thread the server counts but the list does not hold: its row has the thread's name.
    func testAThreadOnlyTheServerCountsHasARowWithItsName() {
        let server = Counts(rooms: ["!b": 0], threads: [Timeline(roomID: "!b", root: "$t"): 2])
        let shown = rows([], server, roomNames: ["!b": "allgemein"], names: ["!b|$t": "Der Faden"])
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown.first?.topic, "Der Faden")
        XCTAssertEqual(shown.first?.place, "#allgemein")
        XCTAssertEqual(shown.first?.open, .thread(roomID: "!b", root: "$t"))
        XCTAssertEqual(shown.first?.unread, 2)
        XCTAssertFalse(shown.first?.topic.isEmpty ?? true)
    }

    /// Never an empty row: without a name, the place says what it is.
    func testARowWithoutAnyNameIsNotEmpty() {
        let server = Counts(rooms: ["!x": 1, "!b": 0], threads: [Timeline(roomID: "!b", root: "$t"): 1])
        for row in rows([], server) {
            XCTAssertFalse(row.topic.trimmingCharacters(in: .whitespaces).isEmpty, "\(row.id)")
        }
    }

    /// ios#556: the list keeps a left room's notifications; the server's answer has no such room.
    /// No row, no number, in the list's count as on the tab.
    func testALeftRoomHasNoRowsAndCountsNothing() {
        let server = Counts(rooms: ["!a": 1], threads: [:])
        let list = [note("$1", room: "!a", at: 10), note("$2", room: "!left", at: 20), note("$3", room: "!left", thread: "$t", at: 30)]
        let shown = rows(list, server)
        XCTAssertEqual(shown.map(\.roomID), ["!a"])
        XCTAssertEqual(sum(shown), ForYouBadge.count(server: server, notifications: list))
        XCTAssertEqual(sum(shown), 1)
    }

    /// A room on "Nur Erwähnungen": the server counts nothing of its messages, so no row comes
    /// for them; a read notification's row stays as it is.
    func testWhatTheServerDoesNotCountGetsNoRow() {
        let server = Counts(rooms: ["!still": 0, "!a": 0], threads: [:])
        let shown = rows([note("$1", room: "!a", at: 10, unread: false)], server)
        XCTAssertEqual(shown.map(\.roomID), ["!a"])
        XCTAssertEqual(sum(shown), 0)
    }

    /// Blocked senders: their unread ones stay off the server's count, row and tab alike.
    func testBlockedSendersStayOffBothSides() {
        let server = Counts(rooms: ["!a": 3], threads: [:])
        let list = [note("$1", room: "!a", at: 10)]
        let hidden = [note("$b1", room: "!a", at: 11), note("$b2", room: "!a", at: 12)]
        let shown = rows(list, server, hidden: hidden)
        XCTAssertEqual(sum(shown), ForYouBadge.count(server: server, notifications: list, hidden: hidden))
        XCTAssertEqual(sum(shown), 1)
    }

    /// Without the server's counts yet, the list alone, as before.
    func testWithoutTheServersCountsTheListAlone() {
        let list = [note("$1", room: "!a", at: 10), note("$2", room: "!left", at: 20)]
        let shown = rows(list, nil)
        XCTAssertEqual(sum(shown), 2)
        XCTAssertEqual(sum(shown), ForYouModel.count(list))
    }

    /// What a row only the server counts is read up to: the newest message of the room's own.
    func testTheNewestOfARoomIsNoReplyNoEditAndNoDeletedOne() {
        func event(_ id: String, _ seconds: Int, relation: String? = nil, deleted: Bool = false) -> [String: Any] {
            var event: [String: Any] = ["event_id": id, "origin_server_ts": seconds * 1000, "content": [String: Any]()]
            if let relation { event["content"] = ["m.relates_to": ["rel_type": relation, "event_id": "$x"]] }
            if deleted { event["unsigned"] = ["redacted_because": ["type": "m.room.redaction"]] }
            return event
        }
        let skipped = [event("$reply", 9, relation: "m.thread"), event("$edit", 8, relation: "m.replace"), event("$gone", 7, deleted: true)]
        let newest = ChatSession.newestOwn(skipped + [event("$own", 5), event("$older", 4)])
        XCTAssertEqual(newest?.eventID, "$own")
        XCTAssertEqual(newest?.date, Date(timeIntervalSince1970: 5))
        XCTAssertNil(ChatSession.newestOwn(skipped), "a page of a thread's replies only: the next page is asked for")
    }

    /// hub#205: a failed request for the server's counts tries again, past the calls' pause and
    /// doubling, within about a minute in all.
    func testAFailedCountRequestTriesAgainPastThePause() {
        XCTAssertEqual(ChatSession.serverCountsRetry(after: -5, previous: 1), 2)
        XCTAssertEqual(ChatSession.serverCountsRetry(after: 9.5, previous: 2), 10)
        XCTAssertEqual(ChatSession.serverCountsRetry(after: 0, previous: 40), 60)
        var wait: TimeInterval = 1, total: TimeInterval = 1
        for _ in 1..<ChatSession.serverCountsTries {
            wait = ChatSession.serverCountsRetry(after: 0, previous: wait)
            total += wait
        }
        XCTAssertLessThan(total, 100, "the UI tests wait 120 s")
    }
}
