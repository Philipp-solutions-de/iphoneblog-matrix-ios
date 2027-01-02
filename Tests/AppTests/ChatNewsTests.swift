import IBChatKit
import XCTest

/// What is new and what is read (ios#551), case by case: the numbers are the shared case table's,
/// the same in the web chat's tests. Pure, no server and no screen. Times are seconds, and post
/// `$n` was written at second n; the reader joined at 0.
///
/// Every test that expects "nothing" also checks, in the same test, that the ordinary case beside
/// it is new: an answer of "nothing is ever new" passes none of them.
final class ChatNewsTests: XCTestCase {
    private typealias Post = ChatNews.Post
    private typealias Room = ChatNews.Room
    private typealias Thread = ChatNews.Thread
    private typealias Receipt = ChatNews.Receipt

    private let me = "@me:x", anna = "@anna:x", ben = "@ben:x"
    private var news: ChatNews { ChatNews(account: .init(userID: me)) }

    private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }

    private func post(_ n: Int, by sender: String? = nil, in root: Int? = nil, kind: Post.Kind = .message,
                      imported: Bool = false, deleted: Bool = false, mention: Bool = false) -> Post {
        Post(id: "$\(n)", sender: sender ?? anna, date: at(Double(n)), root: root.map { "$\($0)" }, kind: kind,
             isImported: imported, isDeleted: deleted, mentionsMe: mention)
    }

    private func thread(_ root: Int, _ replies: [Post], marked: Bool = false) -> Thread {
        Thread(root: "$\(root)", replies: replies, isMarkedUnread: marked)
    }

    private func read(_ scope: ChatNews.Scope, _ n: Int) -> Receipt {
        Receipt(scope, eventID: "$\(n)", time: at(Double(n)))
    }

    private func makeRoom(_ id: String = "!a:x", _ posts: [Post] = [], threads: [Thread] = [], read receipts: [Receipt] = [],
                      joined: Double = 0) -> Room {
        Room(id: id, posts: posts, threads: threads, receipts: receipts, joined: at(joined))
    }

    /// A room read up to post 1, with a thread under it that has one new reply.
    private var roomWithThreadNews: Room {
        makeRoom("!a:x", [post(1)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1)])
    }

    private func after(_ reading: ChatNews.Reading, _ room: Room) -> Room {
        news.applying(news.changes(for: reading, in: room), to: room)
    }

    // MARK: What is new

    func testC01AMessageMarksItsRoom() {
        let unread = makeRoom("!a:x", [post(1), post(2)], read: [read(.main, 1)])
        XCTAssertEqual(news.state(of: post(1), in: unread), .read)
        XCTAssertEqual(news.state(of: post(2), in: unread), .new)
        XCTAssertEqual(news.mark(of: unread), .dot)
    }

    /// Whether I write in the thread or not.
    func testC02AReplyMarksThreadRoomAndThreads() {
        for mine in [false, true] {
            let start = mine ? [post(2, by: me, in: 1), post(3, in: 1)] : [post(2, by: ben, in: 1), post(3, in: 1)]
            let room = makeRoom("!a:x", [post(1)], threads: [thread(1, start)], read: [read(.main, 1)])
            XCTAssertEqual(news.mark(of: room.threads[0], in: room), .dot, "thread, mine: \(mine)")
            XCTAssertEqual(news.mark(of: room), .dot, "room, mine: \(mine)")
            XCTAssertEqual(news.threadsMark([room]), .dot, "Threads, mine: \(mine)")
        }
    }

    func testC03RoomKeepsItsDotUntilBothAreRead() {
        var room = makeRoom("!a:x", [post(1), post(3)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1)])
        XCTAssertEqual(news.mark(of: room), .dot)
        room.receipts.append(read(.main, 3))
        XCTAssertEqual(news.mark(of: room), .dot, "the thread is still new")
        room.receipts.append(read(.thread("$1"), 2))
        XCTAssertEqual(news.mark(of: room), .none)
    }

    func testC04MyOwnPostIsReadAndReadsWhatCameBefore() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3, by: me), post(4)], read: [read(.main, 1)])
        XCTAssertEqual([post(2), post(3, by: me), post(4)].map { news.state(of: $0, in: room) }, [.read, .read, .new])
    }

    /// My reply reads its thread, not the room, and my message the room, not its threads.
    func testC04MyOwnPostReadsOnlyWhereItIs() {
        let replied = makeRoom("!a:x", [post(1), post(2)], threads: [thread(1, [post(3, in: 1), post(4, by: me, in: 1)])], read: [read(.main, 1)])
        XCTAssertEqual(news.state(of: post(3, in: 1), in: replied), .read)
        XCTAssertEqual(news.state(of: post(2), in: replied), .new)
        let wrote = makeRoom("!a:x", [post(1), post(4, by: me)], threads: [thread(1, [post(3, in: 1)])], read: [read(.main, 1)])
        XCTAssertEqual(news.state(of: post(3, in: 1), in: wrote), .new)
    }

    func testC05ReactionsEditsRenamesAndJoinsAreNeverNew() {
        let quiet = makeRoom("!a:x", [post(1), post(2, kind: .other)], threads: [thread(1, [post(3, in: 1, kind: .other)])], read: [read(.main, 1)])
        XCTAssertEqual(news.state(of: post(2, kind: .other), in: quiet), .read)
        XCTAssertEqual(news.mark(of: quiet), .none)
        var loud = quiet
        loud.posts.append(post(4))
        XCTAssertEqual(news.mark(of: loud), .dot, "a message after them is new")
    }

    /// A reaction after the newest message hides no message (the room's newest event says nothing).
    func testC05AReactionAfterAMessageDoesNotHideIt() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3, kind: .other)], read: [read(.main, 1)])
        XCTAssertEqual(news.mark(of: room), .dot)
    }

    func testC06ABotsPostIsNew() {
        let room = makeRoom("!a:x", [post(1), post(2, by: "@bot:x")], read: [read(.main, 1)])
        XCTAssertEqual(news.mark(of: room), .dot)
    }

    func testC07ImportedPostsAreNeverNew() {
        var room = makeRoom("!a:x", [post(1), post(2, imported: true)], threads: [thread(1, [post(3, in: 1, imported: true)])], read: [read(.main, 1)])
        XCTAssertEqual(news.state(of: post(2, imported: true), in: room), .read)
        XCTAssertEqual(news.mark(of: room), .none)
        XCTAssertEqual(news.threadsMark([room]), .none)
        room.threads[0].replies.append(post(4, in: 1))
        XCTAssertEqual(news.threadsMark([room]), .dot, "a real reply in an imported thread is new")
    }

    func testC08DeletingTheOnlyNewPostTakesTheDotsAway() {
        var room = roomWithThreadNews
        XCTAssertEqual(news.mark(of: room), .dot)
        room.threads[0].replies = [post(2, in: 1, deleted: true)]
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .none)
        XCTAssertEqual(news.mark(of: room), .none)
        XCTAssertEqual(news.threadsMark([room]), .none)
    }

    func testC09PostsOfPeopleIIgnoreAreNeverNew() {
        let room = makeRoom("!a:x", [post(1), post(2)], threads: [thread(1, [post(3, in: 1)])], read: [read(.main, 1)])
        XCTAssertEqual(news.mark(of: room), .dot)
        let ignoring = ChatNews(account: .init(userID: me, ignored: [anna]))
        XCTAssertEqual(ignoring.state(of: post(2), in: room), .read)
        XCTAssertEqual(ignoring.mark(of: room), .none)
        XCTAssertEqual(ignoring.threadsMark([room]), .none)
    }

    func testC10MentionsShowTheirNumberAllTheWayUp() {
        let room = makeRoom("!a:x", [post(1), post(5, mention: true)],
                        threads: [thread(1, [post(2, in: 1, mention: true), post(3, in: 1), post(4, in: 1, mention: true)])],
                        read: [read(.main, 1)])
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .mentions(2))
        XCTAssertEqual(news.mark(of: room), .mentions(3))
        XCTAssertEqual(news.threadsMark([room]), .mentions(2), "a mention outside threads is none of Threads'")
        var read = room
        read.receipts.append(self.read(.thread("$1"), 4))
        XCTAssertEqual(news.mark(of: read), .mentions(1), "read mentions do not count")
    }

    // MARK: Upward and back

    func testC11ReadingTheLastNewPostClearsEveryParent() {
        let room = roomWithThreadNews
        XCTAssertEqual(news.threadsMark([room]), .dot)
        let done = after(.seen("$2", root: "$1"), room)
        XCTAssertEqual(news.mark(of: done.threads[0], in: done), .none)
        XCTAssertEqual(news.mark(of: done), .none)
        XCTAssertEqual(news.threadsMark([done]), .none)
    }

    /// The heart of it: a room read to its end leaves the replies nobody saw new.
    func testC12ARoomReadToItsEndKeepsTheDotOfItsThread() {
        let room = makeRoom("!a:x", [post(1), post(5)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1)])
        let done = after(.seen("$5", root: nil), room)
        XCTAssertEqual(news.state(of: post(5), in: done), .read)
        XCTAssertEqual(news.state(of: post(2, in: 1), in: done), .new, "older than the message read, and still not seen")
        XCTAssertEqual(news.mark(of: done), .dot)
        XCTAssertEqual(news.threadsWithNews(in: done), ["$1"])
    }

    func testC12TheRoomsReceiptIsMainAndNeverUnthreaded() {
        let room = makeRoom("!a:x", [post(1), post(5)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1)])
        XCTAssertEqual(news.changes(for: .seen("$5", root: nil), in: room).receipts, [read(.main, 5)])
    }

    func testC12TheNewestThreadWithNewsComesFirst() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3)],
                        threads: [thread(1, [post(7, in: 1)]), thread(2, [post(9, in: 2)]), thread(3, [post(8, by: me, in: 3)])],
                        read: [read(.main, 3)])
        XCTAssertEqual(news.threadsWithNews(in: room), ["$2", "$1"])
    }

    func testC13AThreadReadLeavesTheRoomsOtherNews() {
        let room = makeRoom("!a:x", [post(1), post(3)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1), read(.thread("$1"), 2)])
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .none)
        XCTAssertEqual(news.mark(of: room), .dot)
        XCTAssertEqual(news.threadsMark([room]), .none)
    }

    func testC16APlainMessageIsNoneOfThreads() {
        let room = makeRoom("!a:x", [post(1), post(2)], read: [read(.main, 1)])
        XCTAssertEqual(news.mark(of: room), .dot)
        XCTAssertEqual(news.threadsMark([room]), .none)
        XCTAssertEqual(news.threadsWithNews(in: room), [])
    }

    /// Hidden in an older version is Stumm now. The other steps' cases: ChatNewsStepsTests.
    func testC18AHiddenThreadHasNoDotOfItsOwnAnyMore() {
        var room = roomWithThreadNews
        XCTAssertEqual(news.mark(of: room), .dot)
        room.threads[0].own = .muted
        room.threads[0].step = .init(step: .muted, throughRoom: false)
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .none)
        XCTAssertEqual(news.mark(of: room), .none)
        XCTAssertEqual(news.threadsMark([room]), .none)
    }

    /// So is a room set to "Aus".
    func testC57ARoomSetToAusHasNoDotOfItsOwnAnyMore() {
        var room = roomWithThreadNews
        XCTAssertEqual(news.mark(of: room), .dot)
        room.step = .muted
        room.threads[0].step = .init(step: .muted, throughRoom: true)
        XCTAssertEqual(news.mark(of: room), .none)
        XCTAssertEqual(news.threadsMark([room]), .none)
    }

    // MARK: Opening

    func testC19OpensAtTheFirstNewPost() {
        let room = makeRoom("!a:x", [post(1), post(4), post(5)], threads: [thread(1, [post(2, in: 1), post(3, in: 1)])],
                        read: [read(.main, 1), read(.thread("$1"), 2)])
        XCTAssertEqual(news.opening(room), .firstNew("$4"))
        XCTAssertEqual(news.opening(room, root: "$1"), .firstNew("$3"))
    }

    func testC20OpensAtTheEndWithNothingNew() {
        var room = makeRoom("!a:x", [post(1), post(2)], read: [read(.main, 1)])
        XCTAssertEqual(news.opening(room), .firstNew("$2"))
        room.receipts = [read(.main, 2)]
        XCTAssertEqual(news.opening(room), .end)
    }

    func testC21EachNewPostLightsUpOncePerVisit() {
        var visit = ChatNewsFlash()
        XCTAssertEqual(visit.lights(seen: ["$1", "$2"], new: ["$2", "$3"]), ["$2"])
        XCTAssertEqual(visit.lights(seen: ["$2", "$3"], new: ["$2", "$3"]), ["$3"], "later while scrolling, and $2 not again")
        XCTAssertEqual(visit.lights(seen: ["$1", "$2", "$3"], new: ["$2", "$3"]), [], "scrolled back")
        var next = ChatNewsFlash()
        XCTAssertEqual(next.lights(seen: ["$3"], new: ["$3"]), ["$3"], "another visit")
    }

    func testC22LoadsOnUntilTheFirstNewPostIsThere() {
        let far = makeRoom("!a:x", [post(400), post(401)], read: [read(.main, 1)])
        XCTAssertEqual(news.opening(far, loaded: .notYet), .loading, "$400 is only the oldest loaded, not the first new")
        XCTAssertEqual(news.opening(makeRoom("!a:x", [post(1), post(2)], read: [read(.main, 1)]), loaded: .toReadPosition), .firstNew("$2"))
    }

    func testC23APlaceNotFoundOpensAtTheEndAndReadsNothing() {
        let far = makeRoom("!a:x", [post(400), post(401)], read: [read(.main, 1)])
        XCTAssertEqual(news.opening(far, loaded: .failed), .endReadingNothing)
        let unknown = makeRoom("!a:x", [post(400)], read: [Receipt(.main, eventID: "$gone", time: nil)])
        XCTAssertEqual(news.opening(unknown, loaded: .failed), .endReadingNothing)
    }

    /// No receipt at all: the join is the line, for the room and for its threads.
    func testC24EverythingBeforeTheJoinIsRead() {
        let room = makeRoom("!a:x", [post(1), post(99), post(101)],
                        threads: [thread(1, [post(98, in: 1), post(102, in: 1)]), thread(3, [post(97, in: 3)])], joined: 100)
        XCTAssertEqual([post(1), post(99), post(101)].map { news.state(of: $0, in: room) }, [.read, .read, .new])
        XCTAssertEqual([post(98, in: 1), post(102, in: 1)].map { news.state(of: $0, in: room) }, [.read, .new])
        XCTAssertEqual(news.opening(room), .firstNew("$101"))
        XCTAssertEqual(news.threadsWithNews(in: room), ["$1"])
    }

    /// The same server data gives the same answer: nothing kept on the device goes in, and the
    /// receipts' order says nothing.
    func testC25TheAnswerComesFromTheServersDataAlone() {
        let receipts = [read(.main, 1), read(.thread("$1"), 2), read(.unthreaded, 1)]
        func device(_ receipts: [Receipt]) -> Room {
            makeRoom("!a:x", [post(1), post(4)], threads: [thread(1, [post(2, in: 1), post(3, in: 1)])], read: receipts)
        }
        for room in [device(receipts), device(receipts.reversed())] {
            XCTAssertEqual(news.threadsWithNews(in: room), ["$1"])
            XCTAssertEqual(news.opening(room), .firstNew("$4"))
            XCTAssertEqual(news.opening(room, root: "$1"), .firstNew("$3"))
        }
    }

    // MARK: Reading

    /// Read up to the post a notification led to; what came after it stays new.
    func testC27AndC29ReadsUpToThePostSeenAndNoFurther() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3), post(4)], read: [read(.main, 1)])
        let half = after(.seen("$3", root: nil), room)
        XCTAssertEqual([post(2), post(3), post(4)].map { news.state(of: $0, in: half) }, [.read, .read, .new])
        XCTAssertEqual(news.opening(half), .firstNew("$4"), "next time it goes on from there")
        XCTAssertEqual(news.mark(of: half), .dot)
    }

    /// Reaching the end reads what was scrolled past, in a room and in a thread.
    func testC28C30AndC31TheEndReadsEverything() {
        let room = makeRoom("!a:x", [post(1), post(2), post(9)], threads: [thread(1, [post(3, in: 1), post(4, in: 1)])], read: [read(.main, 1)])
        let roomDone = after(.seen("$9", root: nil), room)
        XCTAssertEqual(news.state(of: post(2), in: roomDone), .read)
        let allDone = after(.seen("$4", root: "$1"), roomDone)
        XCTAssertEqual(news.state(of: post(3, in: 1), in: allDone), .read)
        XCTAssertEqual(news.mark(of: allDone), .none)
    }

    /// A reaction or a redaction after the last message belongs to the room, so the server's count
    /// falls to 0 with the main receipt on it.
    func testC28TheRoomsReceiptGoesOnTheNewestEventBehindTheLastMessage() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3, kind: .other)], read: [read(.main, 1)])
        XCTAssertEqual(news.changes(for: .seen("$2", root: nil), in: room).receipts, [read(.main, 3)])
    }

    func testC32APostIsSeenWithItsBottomEdge() {
        func seen(_ bottom: CGFloat, front: Bool = true, active: Bool = true, rest: Bool = true) -> Bool {
            ChatNews.isSeen(bottom: bottom, screen: 100...700, isInFront: front, isActive: active, isAtRest: rest)
        }
        XCTAssertTrue(seen(650))
        XCTAssertTrue(seen(700))
        XCTAssertFalse(seen(701), "a tall post whose end is below the screen")
        XCTAssertFalse(seen(99), "scrolled out at the top")
        XCTAssertFalse(seen(650, front: false))
        XCTAssertFalse(seen(650, rest: false))
        XCTAssertFalse(seen(650, active: false), "C36: the app is in the background")
    }

    /// A receipt says "read up to here", so a jump to one old post must not send one: everything
    /// before it would be read. The end reads all, whatever way the reader came.
    func testC22C23C26AndC27WhatAnArrivalReads() {
        func reads(_ arrival: ChatNews.Arrival, end: Bool = false, scrolled: Bool = false) -> Bool {
            ChatNews.reads(after: arrival, isAtEnd: end, hasScrolled: scrolled)
        }
        XCTAssertTrue(reads(.readPosition))
        XCTAssertTrue(reads(.notification), "C27: read up to there")
        XCTAssertFalse(reads(.search), "C26")
        XCTAssertFalse(reads(.search, scrolled: true), "C26: until the end")
        XCTAssertTrue(reads(.search, end: true, scrolled: true), "C26: the end")
        XCTAssertFalse(reads(.loading, end: true), "C22")
        XCTAssertFalse(reads(.fallback, end: true), "C23: by itself")
        XCTAssertTrue(reads(.fallback, end: true, scrolled: true), "C23: the reader went on")
    }

    /// The server refuses a receipt that names a thread the post is not in (400). A thread's first
    /// post belongs to the room: a message without replies, opened as a thread, sent one each time.
    func testTheFirstPostNeverGetsAReceiptInItsOwnThread() {
        let unanswered = makeRoom("!a:x", [post(1), post(2)], read: [read(.main, 1)])
        let answered = makeRoom("!a:x", [post(1), post(2)], threads: [thread(2, [post(3, in: 2)])], read: [read(.main, 1)])
        for room in [unanswered, answered] {
            let scopes = news.changes(for: .seen("$2", root: "$2"), in: room).receipts.map(\.scope)
            XCTAssertFalse(scopes.contains(.thread("$2")), "\(scopes)")
            XCTAssertFalse(scopes.contains(.unthreaded), "\(scopes)")
        }
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$2"), in: answered).receipts, [read(.thread("$2"), 3)])
    }

    /// A receipt reads what came before it as well: a first post seen in its thread must not read
    /// the messages above it in the room.
    func testTheFirstPostSeenInItsThreadReadsNothingElseInTheRoom() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3)], threads: [thread(3, [post(4, in: 3)])], read: [read(.main, 1)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: room).receipts, [])
        let next = makeRoom("!a:x", [post(1), post(3)], read: [read(.main, 1)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: next).receipts, [read(.main, 3)])
    }

    /// How far the room is read is not known yet: nothing is read and nothing forgotten (ios#668).
    func testTheFirstPostWaitsWhileTheRoomsReadPositionIsNotKnown() {
        // Sent before both, between them, or nobody knows when.
        for sent in [nil, 1.5, 2.5] {
            let unsure = Receipt(.main, eventID: "$x", time: nil, sent: sent.map(at))
            let room = makeRoom("!a:x", [post(1), post(2), post(3)], read: [unsure])
            let changes = news.changes(for: .seen("$3", root: "$3"), in: room)
            XCTAssertEqual(changes.receipts, [], "sent: \(String(describing: sent))")
            // $2 is new for certain where the receipt was sent before it.
            XCTAssertEqual(changes.waits, sent != 1.5, "sent: \(String(describing: sent))")
        }
        // Its place is known: right before the post, and further up.
        let room = makeRoom("!a:x", [post(1), post(2), post(3)], read: [read(.main, 2)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: room), .init(receipts: [read(.main, 3)]))
        let older = makeRoom("!a:x", [post(1), post(2), post(3)], read: [read(.main, 1)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: older), .init())
    }

    /// The room does not have the post yet, and its time is good to the second only.
    func testTheFirstPostWaitsForItsExactTimeWithinTheSecondReadUpTo() {
        for (second, waits) in [(2.0, true), (3.0, true), (3.9, true), (4.0, false), (9.0, false)] {
            let room = makeRoom("!a:x", [post(1)], read: [Receipt(.main, eventID: "$x", time: at(second))])
            XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: room, date: at(3)), .init(waits: waits), "\(second)")
        }
        // Known, its own time decides, whatever the timeline says.
        let room = makeRoom("!a:x", [post(1), post(3)], read: [Receipt(.main, eventID: "$x", time: at(3.5))])
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: room, date: at(3)), .init())
    }

    /// Read already, whatever else is not known: nothing to wait for.
    func testAFirstPostThatIsReadDoesNotWait() {
        let room = makeRoom("!a:x", [post(1), post(3)], read: [read(.main, 3), Receipt(.unthreaded, eventID: "$x", time: nil)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: "$3"), in: room), .init())
    }

    // MARK: Something arrives while I am there

    func testC35TheButtonCountsWhatIsNew() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3, by: me), post(4), post(5, kind: .other), post(6)],
                        threads: [thread(1, [post(7, in: 1), post(8, in: 1), post(9, in: 1)])], read: [read(.main, 1), read(.thread("$1"), 7)])
        XCTAssertEqual(news.newCount(in: room), 2)
        XCTAssertEqual(news.newCount(in: room, root: "$1"), 2)
    }

    // MARK: Marking

    func testC37AThreadMarkedReadClearsItsOwnMarkAndTheParents() {
        var room = roomWithThreadNews
        room.threads[0].isMarkedUnread = true
        XCTAssertEqual(news.changes(for: .thread("$1"), in: room),
                       .init(receipts: [read(.thread("$1"), 2)], clearsThreadMarks: ["$1"]))
        let done = after(.thread("$1"), room)
        XCTAssertEqual(news.mark(of: done), .none)
        XCTAssertEqual(news.threadsMark([done]), .none)
    }

    /// One unthreaded receipt on the newest event of all, a thread reply included, and every mark.
    func testC38ARoomMarkedReadReadsItsThreads() {
        var room = makeRoom("!a:x", [post(1), post(3)], threads: [thread(1, [post(2, in: 1), post(5, in: 1)], marked: true)], read: [read(.main, 1)])
        room.isMarkedUnread = true
        XCTAssertEqual(news.changes(for: .room, in: room),
                       .init(receipts: [read(.unthreaded, 5)], clearsRoomMark: true, clearsThreadMarks: ["$1"]))
        let done = after(.room, room)
        XCTAssertEqual(news.mark(of: done), .none)
        XCTAssertEqual(news.mark(of: done.threads[0], in: done), .none)
    }

    /// A sync hands out one receipt per person and event. Where one of mine stands on the newest
    /// event already, the unthreaded one can get lost to a client that starts later, so what is
    /// new gets its own receipt as well.
    func testC38OwnReceiptsGoAlongWhereOneOfMineIsOnTheNewestEvent() {
        let readToTheEnd = makeRoom("!a:x", [post(1), post(3)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 3)])
        XCTAssertEqual(news.changes(for: .room, in: readToTheEnd).receipts, [read(.unthreaded, 3), read(.thread("$1"), 2)])
        let threadRead = makeRoom("!a:x", [post(1), post(2), post(3)],
                                  threads: [thread(1, [post(5, in: 1)]), thread(2, [post(4, in: 2)])], read: [read(.main, 1), read(.thread("$1"), 5)])
        XCTAssertEqual(news.changes(for: .room, in: threadRead).receipts, [read(.unthreaded, 5), read(.main, 3), read(.thread("$2"), 4)])
        XCTAssertEqual(news.mark(of: after(.room, threadRead)), .none)
    }

    /// The other way round: opening the room after that must not lay a main receipt over the
    /// unthreaded one.
    func testC38OpeningARoomThatIsReadSendsNothing() {
        let room = makeRoom("!a:x", [post(1), post(3)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: nil), in: room).receipts, [read(.main, 3)])
        XCTAssertEqual(news.changes(for: .seen("$3", root: nil), in: after(.room, room)).receipts, [])
        XCTAssertEqual(news.changes(for: .seen("$2", root: "$1"), in: after(.room, room)).receipts, [])
    }

    func testC39AllesGelesenReadsEverythingBelow() {
        let rooms = [roomWithThreadNews,
                     makeRoom("!b:x", [post(1), post(9)], threads: [thread(1, [post(4, in: 1)], marked: true)], read: [read(.main, 1)])]
        XCTAssertEqual(news.threadsMark(rooms), .dot)
        XCTAssertEqual(rooms.map { news.mark(of: after(.room, $0)) }, [.none, .none])
        XCTAssertEqual(news.threadsMark(rooms.map { after(.threads, $0) }), .none)
    }

    func testC40MarkedUnreadShowsOnTheParentsAndMovesNoReadPosition() {
        var room = makeRoom("!a:x", [post(1)], threads: [thread(1, [post(2, in: 1)])], read: [read(.main, 1), read(.thread("$1"), 2)])
        XCTAssertEqual(news.mark(of: room), .none)
        room.threads[0].isMarkedUnread = true
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .dot)
        XCTAssertEqual(news.mark(of: room), .dot)
        XCTAssertEqual(news.threadsMark([room]), .dot)
        XCTAssertEqual(news.state(of: post(2, in: 1), in: room), .read)
        XCTAssertEqual(news.opening(room, root: "$1"), .end)
        room.threads[0].isMarkedUnread = false
        room.isMarkedUnread = true
        XCTAssertEqual(news.mark(of: room), .dot)
        XCTAssertEqual(news.threadsMark([room]), .none, "a room's own mark is none of Threads'")
    }

    func testC41AMarkingThatFailsComesBackWithANotice() {
        for reading in [ChatNews.Reading.thread("$1"), .room, .threads] {
            XCTAssertEqual(ChatNews.afterFailure(of: reading, refused: false), .putBack(notice: true), "\(reading)")
            XCTAssertEqual(ChatNews.afterFailure(of: reading, refused: true), .putBack(notice: true), "\(reading)")
        }
    }

    /// "Gelesen" on a card in Aufholen (C56) is a marking by hand: the receipts of a post seen,
    /// and the failure of a marking, the dot back with a notice (C41), with or without a network.
    func testC56ACardMarkedReadHasTheReceiptsOfSeenAndFailsLikeAMarking() {
        let room = makeRoom("!a:x", [post(1), post(2), post(3)], threads: [thread(1, [post(4, in: 1), post(5, in: 1)])],
                            read: [read(.main, 1)])
        for (marked, seen) in [(ChatNews.Reading.marked("$2", root: nil), ChatNews.Reading.seen("$2", root: nil)),
                               (.marked("$4", root: "$1"), .seen("$4", root: "$1"))] {
            XCTAssertEqual(news.changes(for: marked, in: room), news.changes(for: seen, in: room), "\(marked)")
            XCTAssertEqual(ChatNews.afterFailure(of: marked, refused: false), .putBack(notice: true), "offline: \(marked)")
            XCTAssertEqual(ChatNews.afterFailure(of: marked, refused: true), .putBack(notice: true), "refused: \(marked)")
        }
    }

    /// A card there only for "ungelesen" (C40), nothing new: "Gelesen" takes the mark away.
    func testC56AMarkedCardWithNothingNewLosesItsMark() {
        var room = makeRoom("!a:x", [post(1), post(2)], threads: [thread(1, [post(3, in: 1)], marked: true)],
                            read: [read(.main, 2), read(.thread("$1"), 3)])
        room.isMarkedUnread = true
        XCTAssertTrue(news.changes(for: .marked("$2", root: nil), in: room).clearsRoomMark)
        XCTAssertEqual(news.changes(for: .marked("$3", root: "$1"), in: room).clearsThreadMarks, ["$1"])
    }

    // MARK: Several devices

    func testC44WhoeverReadFurtherWins() {
        let posts = [post(1), post(2), post(3), post(4)]
        for receipts in [[read(.main, 2), read(.main, 3)], [read(.main, 3), read(.main, 2)]] {
            let room = makeRoom("!a:x", posts, read: receipts)
            XCTAssertEqual(posts.map { news.state(of: $0, in: room) }, [.read, .read, .read, .new])
        }
    }

    func testC45WhatWasReadWithoutANetworkGoesOutLater() {
        XCTAssertEqual(ChatNews.afterFailure(of: .seen("$2", root: nil), refused: false), .sendLater)
        var queue = ChatReceiptQueue()
        let first = ChatReceiptQueue.Entry(roomID: "!a:x", receipt: read(.main, 2))
        let further = ChatReceiptQueue.Entry(roomID: "!a:x", receipt: read(.main, 5))
        let thread = ChatReceiptQueue.Entry(roomID: "!a:x", receipt: read(.thread("$1"), 3))
        for entry in [further, first, thread] { queue.add(entry) }
        XCTAssertEqual(queue.waiting, [further, thread], "one per room and scope, the furthest")

        var restarted = ChatReceiptQueue(stored: queue.stored)
        XCTAssertEqual(restarted.waiting, [further, thread], "after a restart")
        restarted.sent(first)
        XCTAssertEqual(restarted.waiting, [further, thread], "an older one arriving takes nothing away")
        restarted.sent(further)
        XCTAssertEqual(restarted.waiting, [thread])
    }

    /// A receipt the server refuses would be refused again: it is not kept. The next one is a new try.
    func testC45ARefusedReceiptIsNotSentAgain() {
        XCTAssertEqual(ChatNews.afterFailure(of: .seen("$2", root: nil), refused: true), .putBack(notice: false))
        XCTAssertEqual(ChatNews.afterFailure(of: .seen("$2", root: nil), refused: false), .sendLater)
    }

    /// Another client's receipt without a thread reads the room and its threads up to there, and
    /// no further.
    func testC46AnUnthreadedReceiptReadsTheRoomAndItsThreads() {
        let room = makeRoom("!a:x", [post(1), post(3), post(6)], threads: [thread(1, [post(2, in: 1), post(5, in: 1)])], read: [read(.unthreaded, 3)])
        XCTAssertEqual([post(1), post(3), post(6)].map { news.state(of: $0, in: room) }, [.read, .read, .new])
        XCTAssertEqual([post(2, in: 1), post(5, in: 1)].map { news.state(of: $0, in: room) }, [.read, .new])
    }

    // MARK: Around it

    /// The Blog's room: an article is a post of the room, a comment a reply in its thread. A video's
    /// comments are the same where the video has a thread (C50).
    func testC49AndC50CommentsMarkThreadsAndTheArticleDoesNot() {
        var blog = makeRoom("!blog:x", [post(1), post(2)], threads: [], read: [read(.main, 1)])
        XCTAssertEqual(news.threadsMark([blog]), .none, "a new article is no thread with news")
        blog.threads = [thread(2, [post(3, in: 2)])]
        XCTAssertEqual(news.mark(of: blog.threads[0], in: blog), .dot)
        XCTAssertEqual(news.threadsMark([blog]), .dot)
    }

    func testC52EveryMarkIsReadOut() {
        XCTAssertNil(ChatNews.Mark.none.spoken)
        XCTAssertEqual(ChatNews.Mark.dot.spoken, "neu")
        XCTAssertEqual(ChatNews.Mark.mentions(1).spoken, "1 Erwähnung")
        XCTAssertEqual(ChatNews.Mark.mentions(3).spoken, "3 Erwähnungen")
    }

    /// The start line counts only for a thread without a receipt of its own.
    func testC53ThreadsNeverOpenedStartAsRead() {
        let started = ChatNews(account: .init(userID: me, readBase: at(100)))
        let room = makeRoom("!a:x", [post(1), post(2), post(150)],
                        threads: [thread(1, [post(50, in: 1), post(101, in: 1)]), thread(2, [post(60, in: 2), post(70, in: 2)])],
                        read: [read(.main, 2), read(.thread("$2"), 60)])
        XCTAssertEqual([post(50, in: 1), post(101, in: 1)].map { started.state(of: $0, in: room) }, [.read, .new])
        XCTAssertEqual(started.state(of: post(70, in: 2), in: room), .new, "opened before: its own receipt decides")
        XCTAssertEqual(news.state(of: post(50, in: 1), in: room), .new, "without the start line")
    }

    /// The start line is the server's time: it is written once, so a device clock that runs ahead
    /// would hide every thread's news on every device.
    func testC53TheStartLineIsTheServersTimeNotTheDevices() async {
        var saved: [Int64] = []
        func settle(newest: Date?, stored: [String: Any]? = nil) async -> Date? {
            await ChatReadBase.settle(newestEvent: newest, clock: at(9_000), load: { stored },
                                      save: { saved.append(($0["ts"] as? NSNumber)?.int64Value ?? -1) })
        }
        let first = await settle(newest: at(500))
        XCTAssertEqual(first, at(500))
        XCTAssertEqual(saved, [500_000])
        let empty = await settle(newest: nil)
        XCTAssertEqual(empty, at(9_000), "no event at all: the device's clock")
        XCTAssertEqual(saved, [500_000, 9_000_000])
        let later = await settle(newest: at(700), stored: ["ts": 500_000])
        XCTAssertEqual(later, at(500))
        XCTAssertEqual(saved, [500_000, 9_000_000], "never changed")
    }

    /// "Could not ask" is not "there is none": writing then would move everyone's start line.
    func testC53WithoutAnAnswerNoStartLineIsWritten() async {
        var saves = 0
        let unknown = await ChatReadBase.settle(newestEvent: at(500), clock: at(500), load: { throw URLError(.notConnectedToInternet) },
                                                save: { _ in saves += 1 })
        XCTAssertNil(unknown)
        XCTAssertEqual(saves, 0)
        let unsaved = await ChatReadBase.settle(newestEvent: at(500), clock: at(500), load: { nil },
                                                save: { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertNil(unsaved, "not kept here alone: the next start tries again")
        let known = await ChatReadBase.settle(newestEvent: at(500), clock: at(500), load: { ["ts": 400_000] }, save: { _ in saves += 1 })
        XCTAssertEqual(known, at(400))
        XCTAssertEqual(saves, 0)
    }

    /// The clients look back to 30 days before the start line and no further, so a thread with
    /// nothing newer counts as read, whatever its own receipt says.
    func testC53AThreadQuietSince30DaysBeforeTheStartLineIsRead() {
        let day = 86_400
        let started = ChatNews(account: .init(userID: me, readBase: at(Double(100 * day))))
        let room = makeRoom("!a:x", [post(1), post(2)],
                        threads: [thread(1, [post(10 * day, in: 1), post(69 * day, in: 1)]),
                                  thread(2, [post(11 * day, in: 2), post(69 * day + 1, in: 2), post(71 * day, in: 2)])],
                        read: [read(.main, 2), read(.thread("$1"), 10 * day), read(.thread("$2"), 11 * day)])
        XCTAssertEqual(started.mark(of: room.threads[0], in: room), .none)
        XCTAssertEqual(started.state(of: post(69 * day, in: 1), in: room), .read)
        XCTAssertEqual(started.mark(of: room.threads[1], in: room), .dot)
        XCTAssertEqual(started.threadsWithNews(in: room), ["$2"])
    }

    /// The first client writes the start line once; nobody changes it.
    func testC53TheStartLineIsWrittenOnce() {
        let first = ChatNews.readBase(stored: nil, now: at(500))
        XCTAssertEqual(first.base, at(500))
        XCTAssertEqual((first.write?["ts"] as? NSNumber)?.int64Value, 500_000)
        let later = ChatNews.readBase(stored: ["ts": 500_000], now: at(900))
        XCTAssertEqual(later.base, at(500))
        XCTAssertNil(later.write)
    }

    func testC54ARoomILeftShowsNothing() {
        var room = roomWithThreadNews
        XCTAssertEqual(news.mark(of: room), .dot)
        room.isMember = false
        XCTAssertEqual(news.mark(of: room), .none)
        XCTAssertEqual(news.threadsMark([room]), .none)
        XCTAssertEqual(news.threadsWithNews(in: room), [])
        // Nor does it count: while something does, the app keeps looking for what clears it (StoreLook).
        XCTAssertEqual(news.newCount(in: room, root: room.threads[0].root), 0)
    }

    /// The receipt's event lies in or before the gap and is not loaded: its time decides, and where
    /// that is not known either, nothing is guessed.
    func testC55AGapInTheSyncReadsNothing() {
        let known = makeRoom("!a:x", [post(10), post(90)], read: [Receipt(.main, eventID: "$40", time: at(40))])
        XCTAssertEqual([post(10), post(90)].map { news.state(of: $0, in: known) }, [.read, .new])
        XCTAssertEqual(news.mark(of: known), .dot)
        let unknown = makeRoom("!a:x", [post(90)], read: [Receipt(.main, eventID: "$40", time: nil)])
        XCTAssertEqual(news.state(of: post(90), in: unknown), .unknown)
    }
}
