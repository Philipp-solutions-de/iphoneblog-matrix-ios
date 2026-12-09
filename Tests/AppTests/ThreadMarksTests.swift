import XCTest
@testable import iphoneblog

/// Threads marked "ungelesen" (iOS #280): the same account data the web chat reads and writes
/// (chat-web src/markunread.ts, test/markunread.test.ts).
@MainActor
final class ThreadMarksTests: XCTestCase {
    func testTheEventTypeIsTheWebsOne() {
        XCTAssertEqual(ThreadMarks.eventType, "de.iphoneblog.marked_unread_threads")
    }

    func testJunkIsNoFlag() {
        XCTAssertEqual(ThreadMarks.roots(nil), [])
        XCTAssertEqual(ThreadMarks.roots([:]), [])
        XCTAssertEqual(ThreadMarks.roots(["roots": "$a"]), [])
        XCTAssertEqual(ThreadMarks.roots(["roots": ["$a", 3, "b", "$a", "$b"]]), ["$a", "$b"])
    }

    func testFlagGoesLastAndOtherKeysStay() {
        let content: [String: Any] = ["roots": ["$a", "$b"], "x": 1]
        let flagged = ThreadMarks.setting(content, root: "$a", marked: true)
        XCTAssertEqual(ThreadMarks.roots(flagged), ["$b", "$a"])
        XCTAssertEqual(flagged["x"] as? Int, 1)
        let cleared = ThreadMarks.setting(flagged, root: "$b", marked: false)
        XCTAssertEqual(ThreadMarks.roots(cleared), ["$a"])
        XCTAssertEqual(ThreadMarks.roots(ThreadMarks.setting(nil, root: "$new", marked: true)), ["$new"])
        XCTAssertEqual(ThreadMarks.roots(ThreadMarks.setting(nil, root: "$new", marked: false)), [])
    }

    func testOldestFlagsDropOffPastTheLimit() {
        let many = (0..<ThreadMarks.maxPerRoom).map { "$\($0)" }
        let roots = ThreadMarks.roots(ThreadMarks.setting(["roots": many], root: "$newest", marked: true))
        XCTAssertEqual(roots.count, ThreadMarks.maxPerRoom)
        XCTAssertEqual(roots.first, "$1")
        XCTAssertEqual(roots.last, "$newest")
    }

    func testPathIsTheRoomsAccountData() {
        XCTAssertEqual(ThreadMarks.path(userID: "@me:x.de", roomID: "!r:x.de"),
                       "/_matrix/client/v3/user/@me:x.de/rooms/!r:x.de/account_data/de.iphoneblog.marked_unread_threads")
        XCTAssertEqual(ThreadMarks.path(userID: "@me:x.de", roomID: "!a/b?c")?.contains("!a%2Fb%3Fc"), true)
    }

    // MARK: Für dich's badge

    private func mention(_ id: String, room: String, thread: String?, unread: Bool) -> MentionsModel.Mention {
        MentionsModel.Mention(id: id, roomID: room, place: .room(roomID: room, name: nil), senderID: "@a:x", senderName: "A",
                              body: "", date: Date(), threadRoot: thread, unread: unread)
    }

    private func thread(_ room: String, _ root: String, unread: Bool) -> InvolvedThread {
        InvolvedThread(roomID: room, roomName: "r", rootEventID: root, rootText: "", rootSenderID: "@a:x", rootSenderName: nil,
                       replies: 1, latestSenderID: nil, latestSenderName: nil, latestText: nil, lastActivity: Date(), isUnread: unread)
    }

    func testAMarkedThreadCountsOnceAndOnlyWhereFuerDichShowsIt() {
        let threads = [thread("!a", "$1", unread: false), thread("!a", "$2", unread: true)]
        let mentions = [mention("$m", room: "!b", thread: "$3", unread: false), mention("$n", room: "!b", thread: "$4", unread: true)]
        XCTAssertEqual(ForYouModel.badge(mentions: mentions, threads: threads, marked: []), 2)
        // $1 (read, yours) and $3 (read mention) count; $2 and $4 count already; $9 is nowhere.
        let marked: Set = ["!a|$1", "!a|$2", "!b|$3", "!b|$4", "!c|$9"]
        XCTAssertEqual(ForYouModel.badge(mentions: mentions, threads: threads, marked: marked), 4)
    }
}
