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
            isMuted: { [unowned self] _ in muted }, isRoomMarked: { [unowned self] _ in roomMarked },
            markedThreads: { [unowned self] _ in markedThreads }, isHidden: { [unowned self] _, root in hidden.contains(root) }))
        store.show(feed(events), rooms: [room])
        return store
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
        XCTAssertEqual(store.threadsMark(in: [room]), ChatNews.Mark.none)
        roomMarked = true
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot)
        roomMarked = false; read = [:]; muted = true
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot, "set to Aus: its own dot stays (C18)")
        XCTAssertEqual(store.threadsMark(in: [room]), ChatNews.Mark.none, "but it does not count for Threads")
        XCTAssertEqual(store.threadsMark(in: ["!b:x"]), nil)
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
