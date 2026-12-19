import XCTest
@testable import iphoneblog

/// Für dich without the people this account blocked (ios#492, App Review Guideline 1.2): their
/// notifications from before the block leave the list and its number at once.
@MainActor
final class BlockedForYouTests: XCTestCase {
    private typealias Counts = ReadPushCounts.Counts
    private typealias Timeline = ReadPushCounts.Timeline

    private func note(_ id: String, from sender: String, room: String = "!a", thread: String? = nil,
                      at seconds: Double, unread: Bool = true, highlight: Bool = true) -> MentionsModel.Mention {
        MentionsModel.Mention(id: id, roomID: room, place: .channel(roomID: room, threadRoot: thread, name: "allgemein"),
                              senderID: sender, senderName: "N", body: "text \(id)", date: Date(timeIntervalSince1970: seconds),
                              threadRoot: thread, unread: unread, highlight: highlight, isArticle: false)
    }

    func testABlockedSendersOlderNotificationsLeaveTheList() {
        let all = [note("$1", from: "@troll:x", at: 30), note("$2", from: "@friend:x", at: 20),
                   note("$3", from: "@troll:x", at: 10, unread: false)]
        let split = MentionsModel.split(all, blocked: ["@troll:x"])
        XCTAssertEqual(split.shown.map(\.id), ["$2"])
        XCTAssertEqual(split.hiddenUnread.map(\.id), ["$1"], "only the unread ones come off the count")
    }

    func testNobodyBlockedChangesNothing() {
        let all = [note("$1", from: "@a:x", at: 1), note("$2", from: "@b:x", at: 2)]
        let split = MentionsModel.split(all, blocked: [])
        XCTAssertEqual(split.shown, all)
        XCTAssertTrue(split.hiddenUnread.isEmpty)
    }

    func testTheServersCountLosesTheBlockedOnes() {
        // Room !a: the server counts 3 unread, 2 of them from the blocked person; a thread in !b:
        // 1, the blocked person's only.
        let all = [note("$1", from: "@troll:x", at: 30), note("$2", from: "@troll:x", at: 20),
                   note("$3", from: "@friend:x", at: 10),
                   note("$4", from: "@troll:x", room: "!b", thread: "$t", at: 5)]
        let server = Counts(rooms: ["!a": 3, "!b": 0], threads: [Timeline(roomID: "!b", root: "$t"): 1])
        XCTAssertEqual(ForYouBadge.count(server: server, notifications: all), 4, "before the block")
        let split = MentionsModel.split(all, blocked: ["@troll:x"])
        XCTAssertEqual(ForYouBadge.count(server: server, notifications: split.shown, hidden: split.hiddenUnread), 1)
    }

    func testTheCountNeverDropsBelowTheListsOwnUnread() {
        // The server's answer is older than the list: it does not count the new message yet.
        let all = [note("$1", from: "@troll:x", at: 30), note("$2", from: "@friend:x", at: 20)]
        let server = Counts(rooms: ["!a": 1])
        let split = MentionsModel.split(all, blocked: ["@troll:x"])
        XCTAssertEqual(ForYouBadge.count(server: server, notifications: split.shown, hidden: split.hiddenUnread), 1)
    }

    func testWithoutTheServersCountsTheListCounts() {
        let all = [note("$1", from: "@troll:x", at: 30), note("$2", from: "@friend:x", at: 20)]
        let split = MentionsModel.split(all, blocked: ["@troll:x"])
        XCTAssertEqual(ForYouBadge.count(server: nil, notifications: split.shown, hidden: split.hiddenUnread), 1)
    }
}
