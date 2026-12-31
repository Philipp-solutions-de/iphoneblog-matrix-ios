@testable import IBChatKit
import XCTest

/// Which messages of a channel have a thread, from the server's list (hub#198): asked once, kept on
/// the device, never per message. The server here is a list of pages; every request is counted.
@MainActor
final class ThreadRootsTests: XCTestCase {
    private typealias Roots = ChatThreadRoots
    private let room = "!r:test"
    private var folder: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    /// The server's threads, newest activity first, and its answers.
    private var server: [(root: String, thread: Roots.Thread)] = []
    private var pageSize = 100
    private var online = true
    private var asked: [String?] = []

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("thread-roots-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    private func at(_ minutesAgo: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60) }
    private func thread(_ count: Int, _ minutesAgo: Double, by sender: String = "@bea:test") -> Roots.Thread {
        .init(count: count, last: at(minutesAgo), repliers: [sender])
    }

    /// The app as it starts: nothing in memory, only what the device holds.
    private func start(user: String = "@me:test") -> Roots {
        let roots = Roots(folder: folder, delay: .zero, retry: .milliseconds(5)) { [unowned self] in clock }
        roots.attach(userID: user) { [unowned self] _, from in
            asked.append(from)
            guard online else { return nil }
            let first = from.flatMap(Int.init) ?? 0
            let slice = server.dropFirst(first).prefix(pageSize)
            return .init(threads: Dictionary(uniqueKeysWithValues: slice.map { ($0.root, $0.thread) }),
                         reaches: slice.last?.thread.last, next: first + pageSize < server.count ? "\(first + pageSize)" : nil)
        }
        return roots
    }

    /// Until no request has come for a moment.
    private func settle(_ roots: Roots) async {
        var before = -1
        repeat {
            before = asked.count
            try? await Task.sleep(for: .milliseconds(80))
        } while asked.count != before
        roots.flush()
    }

    private func count(_ roots: Roots, _ root: String) -> Int? { roots.thread(roomID: room, rootEventID: root)?.count }

    func testNothingIsAskedBeforeTheChannelShowsItsMessages() async {
        server = [("$a", thread(3, 5))]
        let roots = start()
        await settle(roots)
        XCTAssertTrue(asked.isEmpty)
        roots.needs(roomID: room, since: at(1))
        await settle(roots)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(count(roots, "$a"), 3)
    }

    /// Fifty messages on screen are one request, and opening the channel again soon after is none.
    func testNoRequestPerMessageAndNoneWhileTheListIsFresh() async {
        server = [("$a", thread(3, 5))]
        let roots = start()
        for n in 0..<50 { roots.needs(roomID: room, since: at(Double(n))) }
        await settle(roots)
        XCTAssertEqual(asked.count, 1)
        clock += Roots.freshFor - 1
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        let again = start()
        again.needs(roomID: room, since: at(60))
        await settle(again)
        XCTAssertEqual(asked.count, 1, "asked again although the list is fresh")
        XCTAssertEqual(count(again, "$a"), 3)
    }

    /// Blocked on another device, with the app open or closed (ios#609): the server's list is another
    /// one, so it is read again from its top, however fresh it is, and once.
    func testABlockReadsTheListAgainOnce() async {
        server = [("$a", thread(3, 5)), ("$b", thread(2, 9))]
        var blocked: Set<String>? = []
        let roots = start()
        roots.blocked = { blocked }
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        XCTAssertEqual(asked.count, 1)
        blocked = ["@bert:test"]
        server = [("$a", thread(1, 7)), ("$b", thread(2, 9))]
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        XCTAssertEqual(asked.count, 2, "not read again after a block")
        XCTAssertEqual(count(roots, "$a"), 1)

        let again = start()
        again.blocked = { nil }
        again.needs(roomID: room, since: at(60))
        await settle(again)
        XCTAssertEqual(asked.count, 2, "asked although nobody said yet who is blocked")
        blocked = []
        server = [("$a", thread(3, 5)), ("$b", thread(2, 9))]
        again.blocked = { blocked }
        again.needs(roomID: room, since: at(60))
        await settle(again)
        XCTAssertEqual(asked.count, 3, "unblocked while the app was closed")
        XCTAssertEqual(count(again, "$a"), 3)
    }

    /// Only the newest replier is in the list: a card asks for the others once per count (ios#608).
    func testTheRepliersAreAskedForOncePerCount() async {
        server = [("$a", thread(3, 5)), ("$one", thread(1, 6))]
        let roots = start()
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        func lacks(_ roots: Roots, _ root: String) -> Bool? { roots.thread(roomID: room, rootEventID: root)?.lacksRepliers }
        XCTAssertEqual(lacks(roots, "$a"), true)
        XCTAssertEqual(lacks(roots, "$one"), false, "the one reply is the newest one")
        roots.note(roomID: room, rootEventID: "$a", count: 3, last: at(5), repliers: ["@bea:test", "@chris:test"])
        roots.flush()
        XCTAssertEqual(lacks(start(), "$a"), false, "asked again after a start")
        clock += Roots.freshFor
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        XCTAssertEqual(lacks(roots, "$a"), false, "the list, read again, forgot it")
        server[0].thread = thread(4, 1)
        clock += Roots.freshFor
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        XCTAssertEqual(lacks(roots, "$a"), true, "a new reply can be somebody else's")
    }

    /// The app closed and opened again without a connection: the cards are there, with the last count.
    func testTheListIsThereWithoutAConnection() async {
        server = [("$a", thread(3, 5)), ("$b", thread(12, 500))]
        let roots = start()
        roots.needs(roomID: room, since: at(60))
        await settle(roots)
        online = false
        clock += 3600
        let offline = start()
        XCTAssertEqual(count(offline, "$a"), 3)
        offline.needs(roomID: room, since: at(60))
        await settle(offline)
        XCTAssertEqual(count(offline, "$a"), 3)
        XCTAssertEqual(count(offline, "$b"), 12)
        XCTAssertNil(offline.thread(roomID: room, rootEventID: "$none"), "a thread nobody listed")
    }

    /// Older pages only as far back as the channel shows messages, then all the way.
    func testOlderThreadsFollowAsFarAsTheReaderScrolls() async {
        pageSize = 2
        server = (0..<9).map { ("$\($0)", thread(1, Double($0) * 100 + 10)) }
        let roots = start()
        roots.needs(roomID: room, since: at(50))
        await settle(roots)
        XCTAssertEqual(asked.count, 1)
        XCTAssertNil(count(roots, "$3"))
        roots.needs(roomID: room, since: at(400))
        await settle(roots)
        XCTAssertEqual(asked.count, 3)
        XCTAssertEqual(count(roots, "$3"), 1)
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        XCTAssertEqual(asked.count, 5)
        XCTAssertEqual(count(roots, "$8"), 1)
        roots.needs(roomID: room, since: at(200_000))
        await settle(roots)
        XCTAssertEqual(asked.count, 5, "the list has ended")
    }

    func testAtMostTwentyPagesOfARoom() async {
        pageSize = 1
        server = (0..<40).map { ("$\($0)", thread(1, Double($0))) }
        let roots = start()
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        XCTAssertEqual(asked.count, Roots.pageLimit)
    }

    /// Later only the news are read: an old thread's new reply comes with its count, the rest stays.
    func testNewsAreReadFromTheTopOnly() async {
        pageSize = 2
        server = (0..<8).map { ("$\($0)", thread(1, Double($0) * 100 + 10)) }
        let roots = start()
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        asked = []
        clock += Roots.freshFor
        server.remove(at: 7)
        server.insert(("$7", thread(2, 1, by: "@dom:test")), at: 0)
        roots.needs(roomID: room, since: at(0))
        await settle(roots)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(roots.thread(roomID: room, rootEventID: "$7")?.count, 2)
        XCTAssertEqual(roots.thread(roomID: room, rootEventID: "$7")?.repliers, ["@dom:test", "@bea:test"])
        XCTAssertEqual(count(roots, "$6"), 1)
    }

    /// One thread's own request knows a newer reply than the list: others' news in between still come.
    func testAThreadReadByItselfHidesNoOthersNews() async {
        pageSize = 1
        server = [("$a", thread(1, 100)), ("$b", thread(1, 200))]
        let roots = start()
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        roots.note(roomID: room, rootEventID: "$a", count: 2, last: at(1), repliers: ["@dom:test"])
        XCTAssertEqual(count(roots, "$a"), 2)
        clock += Roots.freshFor
        server = [("$a", thread(2, 1)), ("$b", thread(5, 50))]
        roots.needs(roomID: room, since: at(0))
        await settle(roots)
        XCTAssertEqual(count(roots, "$b"), 5)
    }

    /// A thread whose replies are all deleted leaves the server's list; its card goes, the others stay.
    func testAThreadWithoutRepliesLeftGoes() async {
        pageSize = 2
        server = [("$a", thread(3, 5)), ("$b", thread(2, 6)), ("$c", thread(1, 7)), ("$d", thread(1, 8))]
        let roots = start()
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        clock += Roots.freshFor
        server.removeFirst()
        roots.needs(roomID: room, since: at(0))
        await settle(roots)
        XCTAssertNil(count(roots, "$a"))
        XCTAssertEqual(count(roots, "$d"), 1)
        // Its last reply deleted, seen when the card asked for the thread itself.
        roots.note(roomID: room, rootEventID: "$b", count: 0, last: nil, repliers: [])
        XCTAssertNil(count(roots, "$b"))
        // An old one: with the next full reading, a day later.
        clock += Roots.renewAfter
        server.removeAll { $0.root == "$d" }
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        XCTAssertNil(count(roots, "$d"))
        XCTAssertEqual(count(roots, "$c"), 1)
    }

    /// A channel without threads: one request, no card, and none again while that is fresh.
    func testAChannelWithoutThreads() async {
        let roots = start()
        roots.needs(roomID: room, since: at(10))
        await settle(roots)
        roots.needs(roomID: room, since: at(100_000))
        await settle(roots)
        XCTAssertEqual(asked.count, 1)
        XCTAssertNil(roots.thread(roomID: room, rootEventID: "$a"))
    }

    /// The server does not answer: a few tries, then quiet until a message comes on screen again.
    func testAFailedRequestIsTriedAgain() async {
        server = [("$a", thread(3, 5))]
        online = false
        let roots = start()
        roots.needs(roomID: room, since: at(10))
        await settle(roots)
        XCTAssertEqual(asked.count, 3)
        online = true
        roots.needs(roomID: room, since: at(10))
        await settle(roots)
        XCTAssertEqual(count(roots, "$a"), 3)
    }

    /// Signed out: nothing stays, and another account sees none of it (ios#378).
    func testSignOutForgetsTheList() async {
        server = [("$a", thread(3, 5))]
        let roots = start()
        roots.needs(roomID: room, since: at(10))
        await settle(roots)
        XCTAssertNil(count(start(user: "@other:test"), "$a"))
        roots.forget()
        roots.flush()
        XCTAssertNil(count(roots, "$a"))
        XCTAssertNil(count(start(), "$a"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// The server's answer: count, newest reply and its writer. A deleted first message keeps its
    /// thread while replies are left (they are others'); without a reply there is none.
    func testReadsTheServersAnswer() throws {
        let page = try XCTUnwrap(Roots.Page(Data("""
        {"chunk": [
          {"event_id": "$a", "origin_server_ts": 1000, "unsigned": {"m.relations": {"m.thread": {"count": 24,
            "latest_event": {"sender": "@bea:test", "origin_server_ts": 9000}, "current_user_participated": false}}}},
          {"event_id": "$gone", "origin_server_ts": 500, "content": {}, "unsigned": {"redacted_because": {"type": "m.room.redaction"},
            "m.relations": {"m.thread": {"count": 2, "latest_event": {"sender": "@bea:test", "origin_server_ts": 8000}}}}},
          {"event_id": "$empty", "origin_server_ts": 450, "unsigned": {"m.relations": {"m.thread": {"count": 0}}}},
          {"event_id": "$plain", "origin_server_ts": 400, "unsigned": {}}
        ], "next_batch": "t1"}
        """.utf8)))
        XCTAssertEqual(page.threads, ["$a": .init(count: 24, last: Date(timeIntervalSince1970: 9), repliers: ["@bea:test"]),
                                      "$gone": .init(count: 2, last: Date(timeIntervalSince1970: 8), repliers: ["@bea:test"])])
        XCTAssertEqual(page.next, "t1")
        XCTAssertNil(Roots.Page(Data("<html>".utf8)))
        XCTAssertEqual(Roots.Page.path(roomID: "!r:test", from: "a b"), "/_matrix/client/v1/rooms/%21r%3Atest/threads?limit=100&from=a%20b")
    }

    /// The SDK counts the replies on the device: an old thread's one new reply is not "1 Antwort".
    func testTheCardsCount() {
        XCTAssertEqual(ChatThreadCount.replies(server: nil, timeline: 1, listed: 24, repliers: 1), 24)
        XCTAssertEqual(ChatThreadCount.replies(server: nil, timeline: 25, listed: 24, repliers: 1), 25)
        XCTAssertEqual(ChatThreadCount.replies(server: 23, timeline: 1, listed: 24, repliers: 1), 23)
    }
}
