import XCTest
@testable import iphoneblog

/// Für dich's number is the server's (ios#485; infra#383 (a)): the icon (the push's `unread_count`)
/// and the tab show the same number, also after Synapse dropped a day-old notification without a
/// highlight from `/notifications` but kept it in its counts.
@MainActor
final class ForYouBadgeTests: XCTestCase {
    private typealias Counts = ReadPushCounts.Counts
    private typealias Timeline = ReadPushCounts.Timeline

    private func note(_ id: String, room: String = "!a", thread: String? = nil, at seconds: Double,
                      unread: Bool = true, highlight: Bool = false) -> MentionsModel.Mention {
        MentionsModel.Mention(id: id, roomID: room, place: .channel(roomID: room, threadRoot: thread, name: "allgemein"),
                              senderID: "@a:x", senderName: "A", body: "text \(id)", date: Date(timeIntervalSince1970: seconds),
                              threadRoot: thread, unread: unread, highlight: highlight, isArticle: false)
    }

    /// What Synapse's push puts on the icon (push_tools.get_badge_count, group_by_room false):
    /// every room's own count plus its threads'.
    private func pushBadge(_ counts: Counts) -> Int {
        counts.rooms.values.reduce(0, +) + counts.threads.values.reduce(0, +)
    }

    func testADayOldMessageWithoutHighlightStillCountsAsOnTheIcon() {
        // A message in a room on "Alle", unread for 25 h: gone from /notifications, still counted.
        // And a mention and a reply in another room's thread, which /notifications keeps.
        let server = Counts(rooms: ["!alle": 1, "!b": 0], threads: [Timeline(roomID: "!b", root: "$t"): 2])
        let list = [note("$m", room: "!b", thread: "$t", at: 100, highlight: true),
                     note("$r", room: "!b", thread: "$t", at: 90, highlight: true)]
        XCTAssertEqual(ForYouModel.count(list), 2, "the list alone lost the old message")
        let badge = ForYouBadge.count(server: server, notifications: list)
        XCTAssertEqual(badge, 3)
        XCTAssertEqual(badge, pushBadge(server), "the tab says what the icon says")
    }

    func testMentionsAndRepliesStillCount() {
        let list = [note("$m", at: 10, highlight: true), note("$r", room: "!c", thread: "$t", at: 20, highlight: true)]
        let server = Counts(rooms: ["!a": 1, "!c": 0], threads: [Timeline(roomID: "!c", root: "$t"): 1])
        XCTAssertEqual(ForYouBadge.count(server: server, notifications: list), 2)
        XCTAssertEqual(ForYouBadge.count(server: nil, notifications: list), 2, "before the first answer: the list's count")
    }

    func testAReadConversationIsZeroBeforeTheServerHearsOfIt() {
        // Read here a moment ago: the list knows; the counts are from before the receipt.
        let list = [note("$new", thread: "$t", at: 50, unread: false), note("$old", thread: "$t", at: 40, unread: false)]
        let server = Counts(rooms: ["!a": 1], threads: [Timeline(roomID: "!a", root: "$t"): 4])
        XCTAssertEqual(ForYouBadge.count(server: server, notifications: list), 1,
                       "the thread's receipt reads its older, day-old ones too; the room's own timeline still counts")
    }

    func testANewNotificationCountsBeforeTheNextAnswer() {
        let list = [note("$fresh", room: "!d", at: 60, highlight: true)]
        let server = Counts(rooms: ["!d": 0])
        XCTAssertEqual(ForYouBadge.count(server: server, notifications: list), 1)
    }

    func testARoomTheAccountLeftDoesNotCount() {
        // Left with a mention in the room and one in its thread unread: /notifications still lists
        // both, the server's answer has the room no more, and the push leaves it out (infra#383).
        let list = [note("$l", room: "!left", at: 70, highlight: true),
                     note("$lt", room: "!left", thread: "$t", at: 71, highlight: true),
                     note("$m", room: "!b", at: 72, highlight: true)]
        let server = Counts(rooms: ["!b": 1, "!quiet": 0])
        XCTAssertEqual(ForYouModel.count(list), 3)
        let badge = ForYouBadge.count(server: server, notifications: list)
        XCTAssertEqual(badge, 1)
        XCTAssertEqual(badge, pushBadge(server), "the tab says what the icon says")
        XCTAssertEqual(ForYouBadge.count(server: Counts(), notifications: list), 0, "left every room")
    }

    func testTheCountsComeFromOneSyncForEveryRoom() throws {
        let path = try XCTUnwrap(ReadPushCounts.syncPath(rooms: nil, nonce: "n"))
        let filter = try XCTUnwrap(path.components(separatedBy: "filter=").last?.removingPercentEncoding)
        let room = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(filter.utf8)) as? [String: Any])?["room"] as? [String: Any])
        XCTAssertNil(room["rooms"], "no room list: every room of the account")
        XCTAssertEqual((room["timeline"] as? [String: Any])?["unread_thread_notifications"] as? Bool, true,
                       "a room's count without its threads, each thread its own, as the push sums them")
    }
}
