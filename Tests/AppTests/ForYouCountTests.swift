import XCTest
@testable import iphoneblog

/// Für dich is the notification centre (ios#413, rules v2 of 2026-12-15): its list, its tab badge
/// and the app icon show one number, the unread notifications, in messages. Neu (threads I am in,
/// a room's new messages, a mark "ungelesen") never counts here.
@MainActor
final class ForYouCountTests: XCTestCase {
    private let me = "@me:x"

    private func note(_ id: String, room: String = "!a", thread: String? = nil, at seconds: Double,
                      unread: Bool = true, highlight: Bool = false, article: Bool = false) -> MentionsModel.Mention {
        let place: MentionsModel.Mention.Place = article
            ? .discussion(rootEventID: id, title: "Artikel \(id)")
            : .channel(roomID: room, threadRoot: thread, name: "allgemein")
        return MentionsModel.Mention(id: id, roomID: room, place: place, senderID: "@a:x", senderName: "A", body: "text \(id)",
                                     date: Date(timeIntervalSince1970: seconds), threadRoot: thread, unread: unread,
                                     highlight: highlight, isArticle: article)
    }

    private func thread(_ room: String, _ root: String, unread: Bool) -> InvolvedThread {
        InvolvedThread(roomID: room, roomName: "r", rootEventID: root, rootText: "Start", rootSenderID: "@a:x", rootSenderName: nil,
                       replies: 3, latestSenderID: nil, latestSenderName: nil, latestText: nil, lastActivity: Date(timeIntervalSince1970: 1),
                       isUnread: unread)
    }

    // MARK: One number, in messages

    func testAThreadWithThreeMentionsCountsThree() {
        let notes = [note("$1", thread: "$t", at: 1, highlight: true), note("$2", thread: "$t", at: 2, highlight: true),
                     note("$3", thread: "$t", at: 3, highlight: true)]
        XCTAssertEqual(ForYouModel.count(notes), 3)
        let rows = ForYouModel.conversations(notes, threads: [], names: [:], me: me)
        XCTAssertEqual(rows.count, 1, "one row per conversation")
        XCTAssertEqual(rows.first?.unread, 3, "the row says what the badge says")
    }

    /// C27: a tap opens the thread at the oldest mention not read yet, which the list knows
    /// before the thread is loaded.
    func testAThreadsRowNamesItsOldestUnreadMention() {
        let notes = [note("$1", thread: "$t", at: 1, unread: false, highlight: true), note("$2", thread: "$t", at: 2),
                     note("$3", thread: "$t", at: 3, highlight: true), note("$4", thread: "$t", at: 4, highlight: true)]
        XCTAssertEqual(ForYouModel.conversations(notes, threads: [], names: [:], me: me).first?.mention, "$3")
        XCTAssertNil(ForYouModel.conversations([notes[0], notes[1]], threads: [], names: [:], me: me).first?.mention,
                     "nothing mentions me: the thread opens at its first new reply")
    }

    func testListRowsAddUpToTheBadge() {
        let notes = [
            note("$m1", at: 10, highlight: true),                    // a mention in the room
            note("$a1", room: "!b", at: 11),                          // a room on "Alle"
            note("$a2", room: "!b", at: 12),
            note("$r1", room: "!b", at: 5, unread: false),            // read: not counted
            note("$t1", thread: "$t", at: 13),                        // a followed thread
            note("$art", room: "!blog", at: 14, article: true),       // a new article
        ]
        let rows = ForYouModel.conversations(notes, threads: [], names: [:], me: me)
        XCTAssertEqual(rows.map(\.unread).reduce(0, +), ForYouModel.count(notes))
        XCTAssertEqual(ForYouModel.count(notes), 5)
    }

    func testReadNotificationsStayInTheListButDoNotCount() {
        let notes = [note("$1", at: 1, unread: false, highlight: true), note("$2", room: "!b", at: 2, unread: false)]
        XCTAssertEqual(ForYouModel.count(notes), 0)
        let rows = ForYouModel.conversations(notes, threads: [], names: [:], me: me)
        XCTAssertEqual(rows.count, 2, "folded under Gelesen, not gone")
        XCTAssertTrue(rows.allSatisfy { $0.unread == 0 })
    }

    // MARK: Neu is not a notification

    func testThreadsIAmInWithoutANotificationAreNotListed() {
        let rows = ForYouModel.conversations([], threads: [thread("!a", "$t", unread: true)], names: [:], me: me)
        XCTAssertTrue(rows.isEmpty, "a thread without a mention and not followed is not in Für dich")
    }

    func testAThreadIAmInLendsItsStartToItsNotificationRow() {
        let rows = ForYouModel.conversations([note("$1", thread: "$t", at: 5, highlight: true)],
                                             threads: [thread("!a", "$t", unread: true)], names: [:], me: me)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.topic, "Start")
        XCTAssertEqual(rows.first?.replies, 3)
        XCTAssertEqual(rows.first?.unread, 1, "the thread's own Neu does not add to the count")
    }

    func testMarksDoNotCount() {
        // ThreadMarksTests checked the old badge, which counted marks; now a mark is Neu only.
        let notes = [note("$1", thread: "$t", at: 1, unread: false, highlight: true)]
        XCTAssertEqual(ForYouModel.count(notes), 0)
        XCTAssertEqual(ForYouModel.conversations(notes, threads: [], names: [:], me: me).first?.unread, 0)
    }

    // MARK: Rows

    func testEachArticleIsItsOwnRowAndOpensItsDiscussion() {
        let notes = [note("$x", room: "!blog", at: 1, article: true), note("$y", room: "!blog", at: 2, article: true)]
        let rows = ForYouModel.conversations(notes, threads: [], names: [:], me: me)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.reason, .article)
        XCTAssertEqual(rows.first?.topic, "Artikel $y")
        guard case .mention(let newest) = rows.first?.open, case .discussion(let root, _) = newest.place else {
            return XCTFail("an article row opens its discussion")
        }
        XCTAssertEqual(root, "$y")
    }

    func testWhyARowIsThere() {
        let rows = ForYouModel.conversations([
            note("$m", at: 3, highlight: true), note("$n", room: "!b", at: 2), note("$t", thread: "$root", at: 1),
        ], threads: [], names: [:], me: me)
        XCTAssertEqual(rows.map(\.reason), [.mention, .room, .thread], "newest first")
    }

    func testAMentionAmongAlleMessagesMakesTheRowAMention() {
        let rows = ForYouModel.conversations([note("$a", at: 1), note("$m", at: 2, highlight: true), note("$b", at: 3)],
                                             threads: [], names: [:], me: me)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.reason, .mention)
        XCTAssertEqual(rows.first?.unread, 3)
        XCTAssertEqual(rows.first?.latest?.text, "text $b", "the newest message")
    }

    // MARK: Alle gelesen

    func testAlleGelesenReadsEveryUnreadNotificationOncePerTimeline() {
        let notes = [note("$1", at: 1), note("$2", at: 2), note("$t1", thread: "$t", at: 3), note("$old", at: 0, unread: false),
                     note("$art", room: "!blog", at: 4, article: true)]
        let receipts = MentionsModel.receipts(for: notes.filter(\.unread))
        XCTAssertEqual(Set(receipts.map { $0.path.lastPathComponent.removingPercentEncoding }), ["$2", "$t1", "$art"])
    }

    // MARK: What the server's list gives

    func testOnlyMessagesOfOthersAreNotifications() {
        XCTAssertTrue(MentionsModel.isNotification(type: "m.room.message", relType: nil, sender: "@a:x", me: me))
        XCTAssertTrue(MentionsModel.isNotification(type: "m.room.message", relType: "m.thread", sender: "@a:x", me: me))
        XCTAssertFalse(MentionsModel.isNotification(type: "m.room.message", relType: "m.replace", sender: "@a:x", me: me), "an edit")
        XCTAssertFalse(MentionsModel.isNotification(type: "m.room.message", relType: nil, sender: me, me: me), "my own")
        XCTAssertFalse(MentionsModel.isNotification(type: "m.reaction", relType: "m.annotation", sender: "@a:x", me: me))
        XCTAssertFalse(MentionsModel.isNotification(type: "m.room.member", relType: nil, sender: "@a:x", me: me))
    }

    func testAHighlightIsTheTweakNotItsAbsence() {
        XCTAssertTrue(MentionsModel.isHighlight(["notify", ["set_tweak": "highlight"]]))
        XCTAssertTrue(MentionsModel.isHighlight(["notify", ["set_tweak": "highlight", "value": true]]))
        XCTAssertFalse(MentionsModel.isHighlight(["notify", ["set_tweak": "highlight", "value": false]]))
        XCTAssertFalse(MentionsModel.isHighlight(["notify", ["set_tweak": "sound", "value": "default"]]))
        XCTAssertFalse(MentionsModel.isHighlight([]))
    }

    /// Unread by this account's receipts (ReadState, #412), not by the list's own read flag.
    func testUnreadComesFromReadState() async {
        let defaults = UserDefaults(suiteName: "ForYouCountTests")!
        defer { defaults.removePersistentDomain(forName: "ForYouCountTests") }
        let state = ReadState(defaults: defaults)
        state.signIn(userID: me, receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        state.merge(roomID: "!a", root: "$t", Date(timeIntervalSince1970: 2))
        let notes = [note("$1", thread: "$t", at: 1, unread: false), note("$2", thread: "$t", at: 2, unread: true),
                     note("$3", thread: "$t", at: 3, unread: false)]
        let result = MentionsModel.withReadState(notes, state: state)
        XCTAssertEqual(result.map(\.unread), [false, false, true])
        XCTAssertEqual(ForYouModel.count(result), 1)
    }
}

private extension String {
    var lastPathComponent: String { split(separator: "/").last.map(String.init) ?? self }
}
