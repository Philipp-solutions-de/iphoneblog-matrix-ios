import IBChatKit
@testable import iphoneblog
import XCTest

/// Aufholen, the stack (hub#202): its groups come from the red dots alone, and a walk keeps its
/// order while news arrives. Event `$n` is from second n.
@MainActor
final class CatchUpTests: XCTestCase {
    private let me = "@me:x", anna = "@anna:x"
    private let a = "!a:x", b = "!b:x"
    private var read: [String: [ChatNews.Scope: Double]] = [:]
    private var muted: Set<String> = [], roomMarked: Set<String> = [], hidden: Set<String> = []
    /// The steps as ChatSteps has them; nil: not read yet.
    private var steps: ChatSteps.Settings?

    private func event(_ n: Int, in root: Int? = nil, sender: String? = nil, mention: Bool = false) -> [String: Any] {
        var content: [String: Any] = ["body": "x", "msgtype": "m.text"]
        if mention { content["m.mentions"] = ["user_ids": [me]] }
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": sender ?? anna, "type": "m.room.message", "origin_server_ts": n * 1000, "content": content]
    }

    private func store(_ rooms: [String: [[String: Any]]]) -> ChatNewsStore {
        var feed = ChatNewsFeed(userID: me)
        feed.setReadBase(Date(timeIntervalSince1970: 5))
        let member: [String: Any] = ["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0,
                                     "content": ["membership": "join"]]
        var sync: [String: Any] = [:]
        for (id, events) in rooms { sync[id] = ["initial": true, "timeline": events, "required_state": [member]] }
        _ = feed.sync(["rooms": sync])
        let store = ChatNewsStore(around: .init(
            readUpTo: { [unowned self] room, scope in read[room]?[scope].map { (Date(timeIntervalSince1970: $0), nil) } },
            steps: { [unowned self] in steps },
            isMuted: { [unowned self] in muted.contains($0) }, isRoomMarked: { [unowned self] in roomMarked.contains($0) },
            isHidden: { [unowned self] _, root in hidden.contains(root) }))
        store.show(feed, rooms: Set(rooms.keys))
        return store
    }

    private func places(_ groups: [CatchUpGroup]) -> [String] {
        groups.map { "\($0.roomID == a ? "a" : "b")\($0.root.map { ":" + $0 } ?? "")" }
    }

    func testEmptyHasNoGroups() {
        let store = store([a: [], b: [event(3)]])
        read[b] = [.main: 3]
        store.refresh()
        let groups = CatchUpGroups.current(in: store, .init(rooms: [a, b]))
        XCTAssertEqual(groups, [])
        XCTAssertNil(CatchUpGroups.summary(groups))
        XCTAssertTrue(CatchUpWalk(groups: groups).isAtEnd)
    }

    /// The tile always stands (ios#639), and says "Nichts Neues" only when that is known.
    func testTheWayInSaysNothingNewOnlyOnceEverythingIsAnswered() {
        let empty = ChatNewsStore(around: .init())
        empty.answered(everything: true)
        XCTAssertEqual(CatchUpGroups.wayIn(empty, .init(rooms: [a])), .unknown, "no room is known yet")

        let store = store([a: [], b: [event(3)]])
        read[b] = [.main: 3]
        store.refresh()
        XCTAssertEqual(CatchUpGroups.wayIn(store, .init(rooms: [a, b])), .unknown, "an answer is still missing")
        XCTAssertNil(CatchUpGroups.wayIn(store, .init(rooms: [a, b])).line)
        store.answered(everything: true)
        XCTAssertEqual(CatchUpGroups.wayIn(store, .init(rooms: [a, b])), .nothing)
        XCTAssertEqual(CatchUpGroups.wayIn(store, .init(rooms: [])), .unknown, "the rooms are not listed yet")

        store.isBehind = true
        XCTAssertEqual(CatchUpGroups.wayIn(store, .init(rooms: [a, b])), .unknown, "away since: nobody asked")
        XCTAssertTrue(store.caughtUp(asked: store.timesBehind))
        XCTAssertEqual(CatchUpGroups.wayIn(store, .init(rooms: [a, b])), .unknown, "asked, but not all was answered")

        let news = self.store([a: [event(10)]])
        XCTAssertEqual(CatchUpGroups.wayIn(news, .init(rooms: [a])), .news("1 Raum"), "what is known to be new shows at once")
    }

    func testTheWayInOpensTheStackOnlyWithNewsAndIsReadOut() {
        XCTAssertTrue(CatchUpWayIn.news("1 Raum").hasNews)
        XCTAssertFalse(CatchUpWayIn.nothing.hasNews || CatchUpWayIn.unknown.hasNews)
        XCTAssertEqual([CatchUpWayIn.news("1 Raum"), .nothing, .unknown].map(\.spoken),
                       ["Aufholen, 1 Raum", "Aufholen, Nichts Neues", "Aufholen, wird geladen"])
    }

    func testARoomsOwnPostsAndEachThreadAreGroupsTheNewestFirst() {
        let store = store([a: [event(10), event(11), event(20, in: 10)], b: [event(30), event(31, in: 30)]])
        let groups = CatchUpGroups.current(in: store, .init(rooms: [a, b]))
        XCTAssertEqual(places(groups), ["b:$30", "b", "a:$10", "a"])
        XCTAssertEqual(CatchUpGroups.summary(groups), "2 Räume, 2 Threads")
    }

    func testAMutedRoomAndAHiddenThreadAreLeftOut() {
        muted = [b]
        hidden = ["$10"]
        let store = store([a: [event(10), event(20, in: 10)], b: [event(30)]])
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a, b]))), ["a"])
    }

    /// A muted room is in the stack only by what means me, in its own posts and in its threads,
    /// and those cards show nothing else (Thorsten 2026-12-24, "Trotzdem zeigen"; C59).
    func testAMutedRoomIsInTheStackOnlyByWhatMeansMe() {
        muted = [a]
        let store = store([a: [event(10, mention: true), event(11), event(20, in: 10, mention: true), event(21, in: 10)], b: [event(30)]])
        let groups = CatchUpGroups.current(in: store, .init(rooms: [a, b]))
        XCTAssertEqual(places(groups), ["b", "a:$10", "a"])
        XCTAssertEqual(groups.first { $0.roomID == a && $0.root == nil }?.mineOnly, ["$10"])
        XCTAssertEqual(groups.first { $0.root == "$10" }?.mineOnly, ["$20"])
        XCTAssertEqual(groups.first { $0.root == "$10" }?.newestID, "$20", "Gelesen reads to the mention, not past it")
        XCTAssertNil(groups.first { $0.roomID == b }?.mineOnly)
        muted = [a, b]
        let both = self.store([a: [event(10)], b: [event(30)]])
        let none = CatchUpGroups.current(in: both, .init(rooms: [a, b]))
        XCTAssertEqual(none, [], "muted rooms without a mention")
        XCTAssertNil(CatchUpGroups.summary(none))
    }

    func testARoomReadToItsEndKeepsItsThreadAsAGroup() {
        let store = store([a: [event(10), event(20, in: 10)]])
        read[a] = [.main: 10]
        store.refresh()
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a]))), ["a:$10"], "C12")
    }

    func testARoomMarkedUnreadIsAGroupWithoutNewPosts() {
        let store = store([a: [event(10)]])
        read[a] = [.main: 10]
        roomMarked = [a]
        store.refresh()
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a]))), ["a"], "C40")
    }

    func testOnlyTheGivenRoomsCount() {
        let store = store([a: [event(10)], b: [event(20)]])
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a]))), ["a"])
    }

    /// A comment under an article marks "Threads" (C49), and "Aufholen" said "Nichts Neues" (hub#242).
    /// `b`: the Blog room, where an article is a post of the room and no news.
    func testACommentUnderAnArticleIsInTheStackAndTheArticleIsNot() {
        let store = store([a: [event(3)], b: [event(10), event(11), event(20, in: 10)]])
        read[a] = [.main: 3]
        store.refresh()
        store.answered(everything: true)
        let places = CatchUpGroups.Places(rooms: [a], threadsOf: [b])
        XCTAssertEqual(store.threadsMark(in: [a, b]), .dot)
        XCTAssertEqual(self.places(CatchUpGroups.current(in: store, places)), ["b:$10"])
        XCTAssertEqual(CatchUpGroups.wayIn(store, places), .news("1 Thread"))
        read[b] = [.thread("$10"): 20]
        store.refresh()
        XCTAssertEqual(store.threadsMark(in: [a, b]), ChatNews.Mark.none)
        XCTAssertEqual(CatchUpGroups.wayIn(store, places), .nothing, "the new article alone is nothing to catch up on")
    }

    func testAnArticlesCardHasTheArticlesTitle() {
        let article: [String: Any] = ["content": ["body": "Titel\nhttps://example.org/", "de.iphoneblog.article": ["title": "Titel"]]]
        XCTAssertEqual(CatchUpLoader.articleTitle(article), "Titel")
        XCTAssertNil(CatchUpLoader.articleTitle(event(1)))
        XCTAssertNil(CatchUpLoader.articleTitle(["content": ["de.iphoneblog.article": ["title": ""]]]))
    }

    /// An edit comes with the event, in its `unsigned`: the title is the text as it stands now.
    func testTheTitleOfAnEditedStartPost() {
        func edited(_ content: [String: Any], to new: [String: Any]) -> [String: Any] {
            ["type": "m.room.message", "content": content,
             "unsigned": ["m.relations": ["m.replace": ["content": ["m.new_content": new, "body": "* neu"]]]]]
        }
        XCTAssertEqual(CatchUpLoader.text(edited(["msgtype": "m.text", "body": "alt"], to: ["msgtype": "m.text", "body": "neu"])), "neu")
        // An article keeps its title when an edit leaves it out, and takes the edit's when it has one.
        let article: [String: Any] = ["msgtype": "m.text", "body": "alt", "de.iphoneblog.article": ["title": "Alt"]]
        XCTAssertEqual(CatchUpLoader.articleTitle(edited(article, to: ["msgtype": "m.text", "body": "neu"])), "Alt")
        XCTAssertEqual(CatchUpLoader.articleTitle(edited(article, to: ["msgtype": "m.text", "body": "neu", "de.iphoneblog.article": ["title": "Neu"]])), "Neu")
    }

    func testALotOfNewsIsOneGroupPerPlace() {
        var events: [[String: Any]] = []
        for n in 10..<60 { events.append(event(n)) }
        for root in stride(from: 10, to: 40, by: 3) { events.append(event(root + 100, in: root)) }
        let store = store([a: events])
        let groups = CatchUpGroups.current(in: store, .init(rooms: [a]))
        XCTAssertEqual(groups.count, 11)
        XCTAssertEqual(CatchUpGroups.summary(groups), "1 Raum, 10 Threads")
    }

    // MARK: The walk

    private func group(_ room: String, _ root: String? = nil, _ newest: Double) -> CatchUpGroup {
        .init(roomID: room, root: root, newest: Date(timeIntervalSince1970: newest))
    }

    func testTheWalkCountsAndEndsWithWhatWasLeftUnread() {
        let walk = CatchUpWalk(groups: [group(a, nil, 3), group(a, "$1", 2), group(b, nil, 1)])
        XCTAssertEqual(walk.position.number, 1)
        XCTAssertEqual(walk.position.total, 3)
        walk.decide(.read)
        walk.decide(.leftUnread)
        XCTAssertEqual(walk.position.number, 3)
        walk.decide(.read)
        XCTAssertTrue(walk.isAtEnd)
        XCTAssertEqual(walk.readCount, 2)
        XCTAssertEqual(walk.leftUnread, [group(a, "$1", 2)])
        walk.decide(.read)
        XCTAssertEqual(walk.readCount, 2, "nothing to decide past the end")
    }

    func testNewsThatArrivesOnTheWayGoesToTheEnd() {
        let walk = CatchUpWalk(groups: [group(a, nil, 3), group(b, nil, 1)])
        walk.decide(.read)
        walk.update(with: [group(a, nil, 3), group(b, nil, 1), group(b, "$9", 9)])
        XCTAssertEqual(walk.groups.map(\.root), [nil, nil, "$9"], "the read one before its receipt does not come again")
        XCTAssertEqual(walk.position.total, 3)
        walk.update(with: [group(a, nil, 12), group(b, nil, 1), group(b, "$9", 9)])
        XCTAssertEqual(walk.groups.count, 4, "a newer post in a group read on the way: it comes again")
        XCTAssertEqual(walk.groups.last, group(a, nil, 12))
    }

    func testAGroupLeftUnreadDoesNotComeAgainOnTheWay() {
        let walk = CatchUpWalk(groups: [group(a, nil, 3), group(b, nil, 1)])
        walk.decide(.leftUnread)
        walk.update(with: [group(a, nil, 5), group(b, nil, 1)])
        XCTAssertEqual(walk.groups.count, 2)
    }

    /// Somebody is blocked on another device with the stack open (ios#609).
    func testABlockTakesCardsWithoutNewsOutOfTheStack() {
        let walk = CatchUpWalk(groups: [group(a, nil, 9), group(a, "$1", 8), group(a, "$2", 7), group(b, nil, 6)])
        walk.decide(.read)
        walk.blockedChanged([group(a, "$2", 7), group(b, nil, 6)])
        XCTAssertEqual(walk.current, group(a, "$2", 7), "the open card has nothing new left")
        XCTAssertEqual(walk.readCount, 1, "what was decided stays")
        XCTAssertEqual(walk.position.total, 3)
        walk.blockedChanged([group(a, "$1", 8), group(a, "$2", 7), group(b, nil, 6)])
        XCTAssertEqual(walk.groups.map(\.root), [nil, "$2", nil, "$1"], "unblocked it comes back, at the end")
        walk.blockedChanged([])
        XCTAssertTrue(walk.isAtEnd)
    }

    // MARK: By the steps (contract "Stumm / Normal / Folgen")

    func testARoomOnStummIsOutWithItsThreadsButALiftedThreadIsIn() {
        steps = .init(rooms: [b: .muted], threads: [ChatSteps.key(b, "$31"): .followed], lifted: [ChatSteps.key(b, "$31")])
        let store = store([a: [event(10)], b: [event(30), event(31), event(40, in: 30), event(41, in: 31, mention: true)]])
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a, b]))), ["b:$31", "a"])
    }

    func testAThreadOnStummByItselfIsInOnlyWithAMention() {
        steps = .init(threads: [ChatSteps.key(a, "$10"): .muted, ChatSteps.key(a, "$12"): .muted])
        let store = store([a: [event(10), event(20, in: 10, mention: true), event(22, in: 10), event(11), event(21, in: 11),
                               event(12), event(23, in: 12)]])
        let groups = CatchUpGroups.current(in: store, .init(rooms: [a]))
        XCTAssertEqual(places(groups), ["a:$11", "a:$10", "a"], "$12, muted without a mention, is not there")
        XCTAssertEqual(groups.first { $0.root == "$10" }?.mineOnly, ["$20"])
    }

    func testWithMentionsAndAnswersOffAMutedPlaceIsNotThere() {
        steps = .init(rooms: [b: .muted], threads: [ChatSteps.key(a, "$10"): .muted], mentionsOn: false)
        let store = store([a: [event(10), event(20, in: 10, mention: true), event(11)], b: [event(30, mention: true), event(31, in: 30, mention: true)]])
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a, b]))), ["a"])
    }

    func testTheCardOfAMutedPlaceShowsOnlyWhatMeansMe() {
        let events: [[String: Any]] = [event(23, in: 10), event(22, in: 10, mention: true), event(21, in: 10), event(20, in: 10, mention: true)]
        let muted = CatchUpLoader.select(newestFirst: events, mineOnly: ["$22", "$20"]) { _ in true }
        XCTAssertEqual(muted.new.map { $0["event_id"] as? String }, ["$22", "$20"])
        XCTAssertTrue(muted.before.isEmpty, "nothing of the rest around them")
        let plain = CatchUpLoader.select(newestFirst: events, mineOnly: nil) { ($0["event_id"] as? String ?? "") >= "$22" }
        XCTAssertEqual(plain.new.map { $0["event_id"] as? String }, ["$23", "$22"])
        XCTAssertEqual(plain.before.map { $0["event_id"] as? String }, ["$21", "$20"])
    }

    func testFolgenAndNormalAreIn() {
        steps = .init(rooms: [a: .followed], threads: [ChatSteps.key(b, "$30"): .followed])
        let store = store([a: [event(10)], b: [event(30), event(31, in: 30)]])
        XCTAssertEqual(places(CatchUpGroups.current(in: store, .init(rooms: [a, b]))), ["b:$30", "b", "a"])
    }
}
