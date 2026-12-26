import IBChatKit
import XCTest

/// The marks as the screens ask for them (ios#551): what the server said, with this device's own
/// receipts, flags and settings on top. Event `$n` is from second n.
@MainActor
final class ChatNewsStoreTests: XCTestCase {
    private let me = "@me:x", anna = "@anna:x", room = "!a:x"
    private var read: [ChatNews.Scope: Double] = [:]
    private var muted = false, roomMarked = false
    private var markedThreads: Set<String> = []
    private var hidden: Set<String> = []
    private var steps: ChatSteps.Settings?
    /// The server's counts, by root; the room's own under its ID.
    private var counts: [String: Int] = [:]

    private func event(_ n: Int, in root: Int? = nil) -> [String: Any] {
        var content: [String: Any] = ["body": "x"]
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": anna, "type": "m.room.message", "origin_server_ts": n * 1000, "content": content]
    }

    private func feed(_ events: [[String: Any]]) -> ChatNewsFeed {
        var feed = ChatNewsFeed(userID: me)
        feed.setReadBase(Date(timeIntervalSince1970: 5))
        let member: [String: Any] = ["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0,
                                     "content": ["membership": "join"]]
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": events, "required_state": [member]]]])
        return feed
    }

    private func store(_ events: [[String: Any]]) -> ChatNewsStore {
        let store = ChatNewsStore(around: .init(
            readUpTo: { [unowned self] _, scope in read[scope].map { (Date(timeIntervalSince1970: $0), nil) } },
            steps: { [unowned self] in steps }, serverCount: { [unowned self] in counts[$1 ?? $0] },
            isMuted: { [unowned self] _ in muted }, isRoomMarked: { [unowned self] _ in roomMarked },
            markedThreads: { [unowned self] _ in markedThreads }, isHidden: { [unowned self] _, root in hidden.contains(root) }))
        store.show(feed(events), rooms: [room])
        return store
    }

    /// Asked while the posts came in, answered after the app had left (C36, ios#597).
    func testAnAnswerAskedForBeforeTheAppWasAwayDoesNotCatchUp() {
        let store = ChatNewsStore(around: .init())
        let early = store.timesBehind
        store.isBehind = true
        XCTAssertFalse(store.caughtUp(asked: early))
        XCTAssertTrue(store.isBehind, "what came since is still missing")
        XCTAssertTrue(store.caughtUp(asked: store.timesBehind))
        XCTAssertFalse(store.isBehind)
    }

    func testARoomTheServerHasNotAnsweredForHasNoAnswer() {
        let store = store([event(10)])
        XCTAssertEqual(store.mark(roomID: room), .dot)
        XCTAssertNil(store.mark(roomID: "!b:x"), "the caller's own count stands")
        store.show(feed([event(10)]), rooms: [])
        XCTAssertNil(store.mark(roomID: room), "loaded, but not to the end")
    }

    func testThisDevicesReceiptCountsAtOnceAndComesBackWhenItFailed() {
        let store = store([event(10), event(20), event(21, in: 10)])
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
        read[.main] = 20
        store.refresh()
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 0)
        XCTAssertEqual(store.mark(roomID: room), .dot, "its thread is still new")
        read[.thread("$10")] = 21
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none)
        read = [:]
        store.refresh()
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
        XCTAssertEqual(store.newCount(roomID: room, root: "$10"), 1)
    }

    func testFlagsAndSettingsOfThisDevice() {
        let store = store([event(10), event(21, in: 10)])
        read = [.unthreaded: 21]
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none)
        markedThreads = ["$3"]
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room, root: "$3"), .dot, "marked, though none of its replies is loaded")
        XCTAssertEqual(store.threadsMark(in: [room]), .dot)
        hidden = ["$3"]
        store.refresh()
        XCTAssertEqual(store.threadsMark(in: [room]), .dot, "C63: hidden is Stumm, and I asked for this dot")
        markedThreads = []
        store.refresh()
        XCTAssertEqual(store.threadsMark(in: [room]), ChatNews.Mark.none)
        roomMarked = true
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot)
        roomMarked = false; read = [:]; muted = true
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none, "C57: set to Aus, it has no dot")
        XCTAssertEqual(store.threadsMark(in: [room]), ChatNews.Mark.none)
        XCTAssertEqual(store.threadsMark(in: ["!b:x"]), nil)
    }

    /// Until the steps are read, "Aus" and hidden stand for Stumm; then only the steps count.
    func testC18AndC57TheStepsWinOverTheSettingsFromBefore() {
        muted = true
        hidden = ["$10"]
        let store = store([event(10), event(21, in: 10)])
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none)
        steps = ChatSteps.Settings()
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot, "no entry is Normal")
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), .dot)
    }

    /// C74, C75: the server's count comes after the post, and moves the marks when it does.
    func testC74AndC75TheServersCountMakesTheDotANumber() {
        steps = ChatSteps.Settings(rooms: [room: .followed], threads: [ChatSteps.key(room, "$10"): .followed])
        let store = store([event(10), event(20), event(21, in: 10)])
        XCTAssertEqual(store.mark(roomID: room), .dot, "no number yet")
        counts = [room: 2, "$10": 1]
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), .mentions(1, others: true))
        XCTAssertEqual(store.mark(roomID: room), .mentions(3, others: true))
        XCTAssertEqual(store.threadsMark(in: [room]), .mentions(1, others: true))
    }

    /// C64, C86: a step changed elsewhere shows with the next refresh.
    func testC64C86AndC100AStepChangedElsewhereMovesTheMarks() {
        steps = ChatSteps.Settings()
        let store = store([event(10), event(21, in: 10)])
        XCTAssertEqual(store.mark(roomID: room), .dot)
        steps = ChatSteps.Settings(rooms: [room: .muted])
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none)
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), ChatNews.Mark.none)
        steps?.lifted = [ChatSteps.key(room, "$10")]
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), .dot, "let back in")
        XCTAssertEqual(store.threadsMark(in: [room]), .dot)
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none, "the room stays quiet")
        steps = ChatSteps.Settings()
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot)
    }

    /// Without a mark on it, a thread on Stumm still has its receipts: they say where it opens.
    func testC62WhatThisDeviceReadOnStummCounts() {
        let store = store([event(10), event(21, in: 10), event(22, in: 10)])
        for quiet in [ChatSteps.Settings(threads: [ChatSteps.key(room, "$10"): .muted]), .init(rooms: [room: .muted])] {
            steps = quiet
            read = [:]
            store.refresh()
            XCTAssertEqual(store.opening(roomID: room, root: "$10"), .firstNew("$21"))
            read[.thread("$10")] = 21
            store.refresh()
            XCTAssertEqual(store.opening(roomID: room, root: "$10"), .firstNew("$22"))
            XCTAssertEqual(store.newCount(roomID: room, root: "$10"), 1)
        }
    }

    /// Taking a room off Stumm, as the app asks for it: before the step changes.
    func testC61TheStoreSaysWhatIsReadWhenARoomComesOffStumm() {
        steps = ChatSteps.Settings(rooms: [room: .muted], threads: [ChatSteps.key(room, "$20"): .muted], lifted: [ChatSteps.key(room, "$10")])
        let store = store([event(10), event(20), event(21, in: 10), event(22, in: 20), event(23, in: 7)])
        XCTAssertEqual(store.changes(for: .offStumm(root: nil), roomID: room).receipts.map(\.scope), [.main, .thread("$7")])
        steps = ChatSteps.Settings()
        store.refresh()
        XCTAssertEqual(store.changes(for: .offStumm(root: nil), roomID: room).receipts, [], "too late")
    }

    /// Older posts are missing: they are asked for, and the step waits for them, but not for long.
    func testC61OffStummWaitsForOlderPostsOnlySoLong() async {
        steps = ChatSteps.Settings(rooms: [room: .muted])
        func gap(_ limited: Bool) -> ChatNewsFeed {
            var feed = ChatNewsFeed(userID: me)
            feed.setReadBase(Date(timeIntervalSince1970: 5))
            _ = feed.sync(["rooms": [room: ["initial": true, "limited": limited, "prev_batch": "t", "timeline": [event(20)], "required_state":
                [["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0, "content": ["membership": "join"]]]]]])
            return feed
        }
        let store = store([])
        store.show(gap(true), rooms: [room])
        var asked: [ChatNewsStore.Place] = []
        store.wants = { asked.append($0) }
        await store.completeForLeavingStumm(roomID: room, root: nil, within: .milliseconds(100))
        XCTAssertEqual(asked, [.init(roomID: room, root: nil)])
        XCTAssertEqual(store.changes(for: .offStumm(root: nil), roomID: room).receipts, [], "not all is known: nothing is read")

        store.wants = { [unowned self] _ in Task { store.show(gap(false), rooms: [room]) } }
        let start = ContinuousClock.now
        await store.completeForLeavingStumm(roomID: room, root: nil, within: .seconds(30))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10), "goes on as soon as they are here")
        XCTAssertEqual(store.changes(for: .offStumm(root: nil), roomID: room).receipts.map(\.eventID), ["$20"])
        store.wants = { _ in XCTFail("nothing is missing") }
        await store.completeForLeavingStumm(roomID: room, root: nil)
    }

    func testC85AlleCountsAsMyNameOnEveryStep() {
        func alle(_ n: Int, in root: Int? = nil) -> [String: Any] {
            var event = event(n, in: root)
            event["content"] = (event["content"] as? [String: Any] ?? [:]).merging(["m.mentions": ["room": true]]) { $1 }
            return event
        }
        let store = store([event(10), alle(20), alle(21, in: 10)])
        for step in ChatStep.allCases {
            steps = ChatSteps.Settings(rooms: [room: step])
            store.refresh()
            XCTAssertEqual(store.mark(roomID: room), .mentions(2), "\(step)")
            XCTAssertEqual(store.threadsMark(in: [room]), .mentions(1), "\(step)")
        }
    }

    /// Nothing else changes with the switch, and the marks move all the same.
    func testC108TheSwitchForMentionsMovesTheMarksAtOnce() {
        var mention = event(10)
        mention["content"] = ["body": "x", "m.mentions": ["user_ids": [me]]] as [String: Any]
        let store = store([mention])
        XCTAssertEqual(store.mark(roomID: room), .mentions(1))
        steps = ChatSteps.Settings(mentionsOn: false)
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot)
        steps = ChatSteps.Settings()
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .mentions(1))
    }

    /// What the server's counts are asked for (CountsAsk): new posts, only in places on Folgen.
    func testC74TheNewPostsInPlacesOnFolgen() {
        steps = ChatSteps.Settings(rooms: [room: .followed], threads: [ChatSteps.key(room, "$20"): .followed])
        let store = store([event(10), event(20), event(21, in: 10), event(22, in: 20)])
        read[.main] = 10
        store.refresh()
        XCTAssertEqual(store.followedNews, ["$20", "$22"], "the reply in the thread on Normal is not among them")
        steps = ChatSteps.Settings(rooms: [room: .muted], threads: [ChatSteps.key(room, "$20"): .followed])
        store.refresh()
        XCTAssertEqual(store.followedNews, [])
        steps?.lifted = [ChatSteps.key(room, "$20")]
        store.refresh()
        XCTAssertEqual(store.followedNews, ["$22"])
    }

    /// Where another device's reading could take a dot away: what is new, not what is only marked.
    func testWhereADotShows() {
        let store = store([event(10), event(21, in: 10)])
        markedThreads = ["$3"]
        store.refresh()
        XCTAssertEqual(Set(store.placesWithNews), [.init(roomID: room, root: nil), .init(roomID: room, root: "$10")])
        read = [.main: 10]
        store.refresh()
        XCTAssertEqual(store.placesWithNews, [.init(roomID: room, root: "$10")])
    }

    /// "Threads" can list a reply before its answer is here, or a room not answered for.
    func testAThreadIsMarkedReadUpToItsNewestReplyKnownAnywhere() {
        let store = store([event(10), event(21, in: 10)])
        let ahead = store.changes(for: .thread("$10"), roomID: room, newest: ("$30", Date(timeIntervalSince1970: 30)))
        XCTAssertEqual(ahead.receipts, [.init(.thread("$10"), eventID: "$30", time: Date(timeIntervalSince1970: 30))])
        let behind = store.changes(for: .thread("$10"), roomID: room, newest: ("$20", Date(timeIntervalSince1970: 20)))
        XCTAssertEqual(behind.receipts.map(\.eventID), ["$21"])
        let elsewhere = store.changes(for: .thread("$1"), roomID: "!b:x", newest: ("$2", Date(timeIntervalSince1970: 2)))
        XCTAssertEqual(elsewhere.receipts.map(\.eventID), ["$2"])
    }

    /// A post can be on screen before its answer is here.
    func testReadingAPostNotLoadedYetTakesTheTimeGiven() {
        let store = store([event(10)])
        let changes = store.changes(for: .seen("$30", root: nil), roomID: room, date: Date(timeIntervalSince1970: 30))
        XCTAssertEqual(changes.receipts, [.init(.main, eventID: "$30", time: Date(timeIntervalSince1970: 30))])
        let elsewhere = store.changes(for: .seen("$7", root: "$1"), roomID: "!b:x", date: Date(timeIntervalSince1970: 7))
        XCTAssertEqual(elsewhere.receipts, [.init(.thread("$1"), eventID: "$7", time: Date(timeIntervalSince1970: 7))], "a room not answered for")
        let root = store.changes(for: .seen("$1", root: "$1"), roomID: "!b:x", date: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(root.receipts, [], "a first post there: nobody knows what comes before it in the room")
    }

    // C21: what lights up. The post can be on screen before the server's answer names it.
    func testWhatIsNewOnScreen() {
        let store = store([event(10), event(20), event(21, in: 10)])
        read[.main] = 10
        store.refresh()
        func shown(_ n: Int, from sender: String? = nil, in root: String? = nil) -> ChatNews.Post {
            .init(id: "$\(n)", sender: sender ?? anna, date: Date(timeIntervalSince1970: Double(n)), root: root)
        }
        XCTAssertEqual(store.isNew(shown(10), roomID: room), false)
        XCTAssertEqual(store.isNew(shown(20), roomID: room), true)
        XCTAssertEqual(store.isNew(shown(30), roomID: room), true, "just arrived, not in an answer yet")
        XCTAssertEqual(store.isNew(shown(30, from: me), roomID: room), false)
        XCTAssertEqual(store.isNew(shown(21, in: "$10"), roomID: room), true)
        XCTAssertNil(store.isNew(shown(20), roomID: "!b:x"))
        XCTAssertEqual(store.readDate(roomID: room, root: nil), Date(timeIntervalSince1970: 10))
    }

    // C27
    func testTheMentionFuerDichListsAThreadFor() {
        var mention = event(23, in: 10)
        mention["content"] = (mention["content"] as? [String: Any] ?? [:]).merging(["m.mentions": ["user_ids": [me]]]) { $1 }
        let store = store([event(10), event(21, in: 10), mention, event(24, in: 10)])
        XCTAssertEqual(store.newMention(roomID: room, root: "$10"), "$23")
        XCTAssertEqual(store.newMention(roomID: room, root: "$10", listed: "$24"), "$23", "the thread is known: its marks decide")
        read[.thread("$10")] = 23
        store.refresh()
        XCTAssertNil(store.newMention(roomID: room, root: "$10"), "read: the thread opens at its first new reply")
        XCTAssertNil(store.newMention(roomID: room, root: "$10", listed: "$23"), "read here, and the list does not know yet")
    }

    /// A thread too old to be loaded can still carry a mark: every way of reading takes it away.
    /// So does one before the room's first answer is here.
    func testAMarkOnAThreadThatIsNotLoadedIsClearedToo() {
        var feed = ChatNewsFeed(userID: "@me:x")
        feed.setReadBase(Date(timeIntervalSince1970: 0))
        _ = feed.sync(["rooms": ["!old:x": ["timeline": [[String: Any]]()]]])
        for isAnswered in [true, false] {
            let store = ChatNewsStore(around: .init(isRoomMarked: { _ in true }, markedThreads: { _ in ["$old"] }))
            if isAnswered {
                store.show(feed, rooms: ["!old:x"])
                XCTAssertEqual(store.mark(roomID: "!old:x", root: "$old"), .dot)
            }
            for reading in [ChatNews.Reading.room, .threads, .thread("$old"), .seen("$reply", root: "$old")] {
                XCTAssertEqual(store.changes(for: reading, roomID: "!old:x").clearsThreadMarks, ["$old"], "\(reading), answered: \(isAnswered)")
            }
            XCTAssertTrue(store.changes(for: .room, roomID: "!old:x").clearsRoomMark, "answered: \(isAnswered)")
        }
    }
}
