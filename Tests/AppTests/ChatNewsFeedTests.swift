import IBChatKit
import XCTest

/// What the server's answers become (ios#551). The answers have the shape Synapse gives; times are
/// seconds, and event `$n` is from second n. The joins are at second 0 where a test does not say.
final class ChatNewsFeedTests: XCTestCase {
    private typealias Need = ChatNewsFeed.Need
    private let me = "@me:x", anna = "@anna:x", room = "!a:x"

    private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }

    private func event(_ n: Int, by sender: String? = nil, type: String = "m.room.message", in root: Int? = nil,
                       content: [String: Any] = ["body": "x"], more: [String: Any] = [:]) -> [String: Any] {
        var content = content
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": sender ?? anna, "type": type, "origin_server_ts": n * 1000, "content": content]
            .merging(more) { $1 }
    }

    private func about(_ n: Int, _ target: Int, _ kind: String = "m.annotation") -> [String: Any] {
        event(n, type: kind == "m.annotation" ? "m.reaction" : "m.room.message",
              content: ["m.relates_to": ["rel_type": kind, "event_id": "$\(target)"]])
    }

    private func member(_ n: Int, _ membership: String = "join", before: String? = nil, replaces: Int? = nil) -> [String: Any] {
        var unsigned: [String: Any] = [:]
        if let before { unsigned["prev_content"] = ["membership": before] }
        if let replaces { unsigned["replaces_state"] = "$\(replaces)" }
        return event(n, by: me, type: "m.room.member", content: ["membership": membership], more: ["state_key": me, "unsigned": unsigned])
    }

    /// `receipts`: event → (scope, ts); the scope nil for an unthreaded one.
    private func answer(_ events: [[String: Any]], initial: Bool = false, limited: Bool = false, state: [[String: Any]]? = nil,
                        receipts: [(event: Int, thread: String?, ts: Int)] = [], by reader: String? = nil, type: String = "m.read",
                        room data: [[String: Any]] = [], global: [[String: Any]] = []) -> [String: Any] {
        var value: [String: Any] = ["timeline": events, "limited": limited, "prev_batch": "before"]
        if initial { value["initial"] = true }
        if let state = state ?? (initial ? [member(0)] : nil) { value["required_state"] = state }
        var content: [String: Any] = [:]
        for receipt in receipts {
            var mine: [String: Any] = ["ts": receipt.ts * 1000]
            if let thread = receipt.thread { mine["thread_id"] = thread }
            content["$\(receipt.event)"] = [type: [reader ?? me: mine]]
        }
        return ["pos": "1", "rooms": [room: value],
                "extensions": ["receipts": ["rooms": [room: ["type": "m.receipt", "content": content]]],
                               "account_data": ["global": global, "rooms": [room: data]]]]
    }

    private func threadsPage(_ threads: [(root: Int, latest: Int)], next: String? = nil) -> [String: Any] {
        var page: [String: Any] = ["chunk": threads.map { thread in
            event(thread.root, more: ["unsigned": ["m.relations": ["m.thread": ["count": 5, "latest_event": event(thread.latest, in: thread.root)]]]])
        }]
        page["next_batch"] = next
        return page
    }

    /// The feed after a first answer, whatever it still needs.
    private func started(_ events: [[String: Any]], receipts: [(event: Int, thread: String?, ts: Int)] = [], limited: Bool = false) -> ChatNewsFeed {
        var feed = ChatNewsFeed(userID: me)
        _ = feed.sync(answer(events, initial: true, limited: limited, receipts: receipts))
        return feed
    }

    private func posts(_ feed: ChatNewsFeed) -> [String] { feed.rooms[room]?.posts.map(\.id) ?? [] }
    private func replies(_ feed: ChatNewsFeed, _ root: Int) -> [ChatNews.Post] {
        feed.rooms[room]?.threads.first { $0.root == "$\(root)" }?.replies ?? []
    }

    // MARK: Events

    func testMessagesGoToTheRoomAndRepliesToTheirThread() {
        let feed = started([event(1), event(2, in: 1), event(3)])
        XCTAssertEqual(posts(feed), ["$1", "$3"])
        XCTAssertEqual(replies(feed, 1), [.init(id: "$2", sender: anna, date: at(2), root: "$1")])
        XCTAssertEqual(feed.newestEvent, at(3))
    }

    /// A main receipt on a reaction to a thread's reply is refused, so it must not stand among the
    /// room's own events.
    func testReactionsAndEditsBelongWhereTheirMessageIs() {
        let feed = started([event(1), event(2, in: 1), about(3, 2), about(4, 1, "m.replace"), about(5, 99)])
        XCTAssertEqual(posts(feed), ["$1", "$4"], "$5: nobody knows where its message is")
        XCTAssertEqual(replies(feed, 1).map(\.id), ["$2", "$3"])
        XCTAssertEqual(feed.rooms[room]?.posts.last?.kind, .other)
        XCTAssertEqual(replies(feed, 1).last?.kind, .other)
    }

    func testStateRedactionsAndThreadNamesAreNoMessages() {
        let feed = started([event(1), event(2, type: "m.room.name", more: ["state_key": ""]), event(3, type: "de.iphoneblog.thread.name"),
                            event(4, type: "m.sticker"), event(5, type: "m.poll.start")])
        XCTAssertEqual(feed.rooms[room]?.posts.map(\.kind), [.message, .other, .other, .message, .message])
    }

    func testImportedMentionsAndDeleted() {
        let feed = started([
            event(1, content: ["body": "x", "de.iphoneblog.imported": ["source": "slack"]]),
            event(2, content: ["body": "x", "m.mentions": ["user_ids": [me]]]),
            event(3, content: ["body": "x", "m.mentions": ["user_ids": ["@ben:x"]]]),
            event(4, content: ["body": "x", "m.mentions": ["room": true]]),
            event(5, content: [:], more: ["unsigned": ["redacted_because": ["event_id": "$6"]]]),
        ])
        let all = feed.rooms[room]?.posts ?? []
        XCTAssertEqual(all.map(\.id), ["$1", "$2", "$3", "$4"], "deleted before it was seen: nobody knows where it stood")
        XCTAssertEqual(all.map(\.isImported), [true, false, false, false])
        XCTAssertEqual(all.map(\.mentionsMe), [false, true, false, true])
    }

    /// C8, live: the redaction comes after the post. A deleted reply no longer says which thread it was in.
    func testC08ARedactionDeletesThePostWhereItIs() {
        var feed = started([event(1), event(2, in: 1), event(3)])
        _ = feed.sync(answer([event(4, type: "m.room.redaction", content: ["redacts": "$2"]),
                              event(5, type: "m.room.redaction", content: [:], more: ["redacts": "$3"])]))
        XCTAssertEqual(replies(feed, 1).map(\.isDeleted), [true])
        XCTAssertEqual(feed.rooms[room]?.posts.first { $0.id == "$3" }?.isDeleted, true)
        _ = feed.sync(answer([event(2, content: [:], more: ["unsigned": ["redacted_because": ["event_id": "$4"]]])], initial: true))
        XCTAssertFalse(posts(feed).contains("$2"), "still the thread's")
    }

    // MARK: Receipts

    func testOnlyMyReceiptsCountInEveryScope() {
        var feed = started([event(1), event(2, in: 1), event(3)], receipts: [(3, "main", 9), (2, "$1", 9), (1, nil, 9)])
        XCTAssertEqual(Set((feed.rooms[room]?.receipts ?? []).map(\.scope)), [.main, .thread("$1"), .unthreaded])
        XCTAssertEqual(feed.rooms[room]?.receipts.first { $0.scope == .main }?.time, at(3), "the event's time, not the receipt's")
        _ = feed.sync(answer([event(4)], receipts: [(4, "main", 9)], by: anna))
        XCTAssertEqual(feed.rooms[room]?.receipts.count, 3, "somebody else's")
        _ = feed.sync(answer([], receipts: [(4, "main", 10)], type: "m.read.private"))
        XCTAssertEqual(feed.rooms[room]?.receipts.filter { $0.scope == .main }.compactMap(\.time).max(), at(4))
    }

    /// C55 and the decision on times: ask for the event's own; the receipt's only when it is gone.
    func testAReceiptOnAnEventThatIsNotHereAsksForItsTime() {
        var feed = ChatNewsFeed(userID: me)
        let needs = feed.sync(answer([event(50)], initial: true, receipts: [(20, "main", 40)]))
        XCTAssertTrue(needs.contains(.time(room: room, event: "$20")), "\(needs)")
        XCTAssertEqual(feed.rooms[room]?.receipts, [.init(.main, eventID: "$20", time: nil)], "unknown until then")
        var gone = feed
        feed.time(at(20), of: "$20")
        XCTAssertEqual(feed.rooms[room]?.receipts.first?.time, at(20))
        gone.time(nil, of: "$20")
        XCTAssertEqual(gone.rooms[room]?.receipts.first?.time, at(40))
    }

    // MARK: Joins

    func testC24TheJoinIsTheFirstEventOfThisStay() {
        var feed = ChatNewsFeed(userID: me)
        XCTAssertEqual(feed.sync(answer([], initial: true, state: [member(30, before: "invite", replaces: 20)])).filter(\.isJoined), [])
        XCTAssertEqual(feed.rooms[room]?.joined, at(30))

        // A new name later is a member event too, and is no join.
        var renamed = ChatNewsFeed(userID: me)
        let needs = renamed.sync(answer([], initial: true, state: [member(90, before: "join", replaces: 60)]))
        XCTAssertTrue(needs.contains(.joined(room: room, event: "$60")), "\(needs)")
        XCTAssertNil(renamed.rooms[room]?.joined, "not known yet, and not second 90")
        XCTAssertEqual(renamed.joined(member(60, before: "join", replaces: 30), room: room), [.joined(room: room, event: "$30")])
        XCTAssertEqual(renamed.joined(member(30), room: room), [])
        XCTAssertEqual(renamed.rooms[room]?.joined, at(30))
        _ = renamed.sync(answer([], state: [member(95, before: "join", replaces: 90)]))
        XCTAssertEqual(renamed.rooms[room]?.joined, at(30), "renamed again while here: the join is known")
    }

    func testC54LeavingEndsTheMembership() {
        var feed = started([event(1)])
        XCTAssertEqual(feed.rooms[room]?.isMember, true)
        _ = feed.sync(answer([], state: [member(5, "leave", before: "join", replaces: 0)]))
        XCTAssertEqual(feed.rooms[room]?.isMember, false)
        _ = feed.sync(answer([event(9)], initial: true, state: [member(8, before: "leave", replaces: 5)]))
        XCTAssertEqual(feed.rooms[room]?.isMember, true)
        XCTAssertEqual(feed.rooms[room]?.joined, at(8))
    }

    // MARK: How far back

    /// When it opens; its newest post alone settles the dot (ChatNewsRoomAskTests).
    func testTheRoomIsLoadedBackToItsReadPosition() {
        var feed = ChatNewsFeed(userID: me)
        var needs = feed.sync(answer([event(50), event(51)], initial: true, limited: true, receipts: [(20, "main", 40)]))
        XCTAssertFalse(needs.contains(.older(room: room, from: "before")), "\(needs)")
        feed.time(at(20), of: "$20")
        XCTAssertEqual(feed.want(room: room, root: nil), .older(room: room, from: "before"))
        needs = feed.older(["chunk": [event(49), event(30)], "end": "further"], room: room)
        XCTAssertEqual(needs, [.older(room: room, from: "further")])
        XCTAssertEqual(feed.older(["chunk": [event(21), event(19)], "end": "on"], room: room), [])
        XCTAssertEqual(posts(feed), ["$19", "$21", "$30", "$49", "$50", "$51"])

        var read = ChatNewsFeed(userID: me)
        needs = read.sync(answer([event(50), event(51)], initial: true, limited: true, receipts: [(50, "main", 60)]))
        XCTAssertNil(read.want(room: room, root: nil), "the read position is here")
        XCTAssertFalse(needs.isEmpty, "the threads")
    }

    /// C55: the gap is filled back to the last event known, and says nothing about what is read.
    func testC55AGapIsFilled() {
        var feed = started([event(1), event(2)], receipts: [(1, "main", 3)])
        let needs = feed.sync(answer([event(90), event(91)], limited: true))
        XCTAssertEqual(feed.want(room: room, root: nil), .older(room: room, from: "before"))
        XCTAssertTrue(needs.contains(.threads(room: room, from: nil)), "a reply may be in the gap: \(needs)")
        XCTAssertEqual(posts(feed), ["$1", "$2", "$90", "$91"])
        XCTAssertEqual(feed.older(["chunk": [event(60), event(2), event(1)], "end": "on"], room: room), [])
        XCTAssertEqual(posts(feed), ["$1", "$2", "$60", "$90", "$91"])
        XCTAssertEqual(feed.rooms[room]?.receipts.compactMap(\.time), [at(1)])
        XCTAssertEqual(feed.sync(answer([event(92)])), [], "no gap, nothing to ask")
    }

    // MARK: Threads

    func testThreadsComeWithTheirLatestReplyAndTheNewOnesWithMore() {
        var feed = started([event(1), event(70)], receipts: [(70, "main", 80), (60, "$2", 80)])
        feed.time(at(60), of: "$60")
        XCTAssertEqual(feed.threads(threadsPage([(root: 1, latest: 65), (root: 2, latest: 60)]), room: room), [])
        XCTAssertEqual(feed.missing(), [.replies(room: room, root: "$1", from: nil)], "$2 is read")
        XCTAssertEqual(replies(feed, 2).map(\.id), ["$60"])
        XCTAssertEqual(feed.replies(["chunk": [event(65, in: 1), event(64, in: 1)], "next_batch": "n"], room: room, root: "$1"),
                       [.replies(room: room, root: "$1", from: "n")], "never opened: back to the join")
        XCTAssertEqual(feed.replies(["chunk": [event(63, in: 1)]], room: room, root: "$1"), [])
        XCTAssertEqual(replies(feed, 1).map(\.id), ["$63", "$64", "$65"])
    }

    /// The contract: back to 30 days before the start line.
    func testC53ThreadsAreListedBackTo30DaysBeforeTheStartLine() {
        let day = 86_400
        var feed = started([event(100 * day)])
        feed.setReadBase(at(Double(100 * day)))
        XCTAssertEqual(feed.account.readBase, at(Double(100 * day)))
        XCTAssertEqual(feed.threads(threadsPage([(root: 1, latest: 99 * day), (root: 2, latest: 71 * day)], next: "p2"), room: room),
                       [.threads(room: room, from: "p2")])
        XCTAssertEqual(feed.threads(threadsPage([(root: 3, latest: 69 * day)], next: "p3"), room: room), [])
    }

    /// Everything before the join is read, so nobody looks further back (C24).
    func testC24ThreadsAreListedBackToTheJoin() {
        var feed = ChatNewsFeed(userID: me)
        _ = feed.sync(answer([event(500)], initial: true, state: [member(400, before: "invite", replaces: 1)]))
        XCTAssertEqual(feed.threads(threadsPage([(root: 1, latest: 450)], next: "p2"), room: room).filter(\.isThreads), [.threads(room: room, from: "p2")])
        XCTAssertEqual(feed.threads(threadsPage([(root: 2, latest: 390)], next: "p3"), room: room), [])
    }

    func testALiveReplyJoinsItsThread() {
        var feed = started([event(1)])
        _ = feed.threads(threadsPage([(root: 1, latest: 5)]), room: room)
        XCTAssertEqual(feed.sync(answer([event(6, in: 1), event(7, in: 2)])), [])
        XCTAssertEqual(replies(feed, 1).map(\.id), ["$5", "$6"])
        XCTAssertEqual(replies(feed, 2).map(\.id), ["$7"])
    }

    // MARK: Account data

    func testAccountDataSetsTheFlags() {
        var feed = started([event(1), event(2, in: 1)])
        _ = feed.sync(answer([], room: [["type": "m.marked_unread", "content": ["unread": true]],
                                        ["type": "de.iphoneblog.marked_unread_threads", "content": ["roots": ["$1", "$8"]]]],
                             global: [["type": "m.ignored_user_list", "content": ["ignored_users": ["@troll:x": [:] as [String: Any]]]],
                                      ["type": "de.iphoneblog.read_base", "content": ["ts": 7_000]]]))
        XCTAssertEqual(feed.rooms[room]?.isMarkedUnread, true)
        XCTAssertEqual(Set((feed.rooms[room]?.threads ?? []).filter(\.isMarkedUnread).map(\.root)), ["$1", "$8"])
        XCTAssertEqual(feed.account.ignored, ["@troll:x"])
        XCTAssertEqual(feed.account.readBase, at(7))
        _ = feed.sync(answer([], room: [["type": "m.marked_unread", "content": ["unread": false]],
                                        ["type": "de.iphoneblog.marked_unread_threads", "content": ["roots": [String]()]]]))
        XCTAssertEqual(feed.rooms[room]?.isMarkedUnread, false)
        XCTAssertEqual((feed.rooms[room]?.threads ?? []).contains(where: \.isMarkedUnread), false)
    }

    /// A connection the server forgot starts afresh (`initial`): what is known of the threads stays.
    func testAFreshStartKeepsWhatIsKnown() {
        var feed = started([event(1), event(2, in: 1)], receipts: [(1, "main", 3)])
        _ = feed.sync(answer([event(1), event(9)], initial: true, receipts: [(9, "main", 10)]))
        XCTAssertEqual(posts(feed), ["$1", "$9"])
        XCTAssertEqual(replies(feed, 1).map(\.id), ["$2"])
        XCTAssertEqual(feed.rooms[room]?.receipts.compactMap(\.time).max(), at(9))
    }
}

private extension ChatNewsFeed.Need {
    var isJoined: Bool { if case .joined = self { true } else { false } }
    var isThreads: Bool { if case .threads = self { true } else { false } }
}
