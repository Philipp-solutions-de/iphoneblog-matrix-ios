import IBChatKit
import XCTest

/// Stumm, Normal, Folgen: what shows and what counts (C39, C57 to C64, C73 to C86, C100, C107 to C109). As in
/// ChatNewsTests: post `$n` was written at second n, and the reader joined at 0.
final class ChatNewsStepsTests: XCTestCase {
    private typealias Mark = ChatNews.Mark
    private typealias Post = ChatNews.Post
    private typealias Room = ChatNews.Room
    private typealias Thread = ChatNews.Thread
    private typealias Receipt = ChatNews.Receipt

    /// A thread, and whether it was let back in while its room is on Stumm.
    private struct Listed {
        var thread: Thread
        var isLifted: Bool
    }

    private let me = "@me:x"
    private var news: ChatNews { ChatNews(account: .init(userID: me)) }
    /// "Erwähnungen und Antworten" is off.
    private var switchedOff: ChatNews { ChatNews(account: .init(userID: me, mentionsOn: false)) }

    private func at(_ second: Int) -> Date { Date(timeIntervalSince1970: Double(second)) }

    private func post(_ n: Int, by sender: String = "@anna:x", mention: Bool = false, toAll: Bool = false, deleted: Bool = false) -> Post {
        Post(id: "$\(n)", sender: sender, date: at(n), isDeleted: deleted, mentionsMe: mention || toAll, isToAll: toAll)
    }

    /// `own`: the thread's own step; for one let back in, the step it was let back in to.
    private func thread(_ root: Int, _ replies: [Post], _ own: ChatStep = .normal, lifted: Bool = false, server: Int? = nil,
                        marked: Bool = false, partial: Bool = false) -> Listed {
        let replies = replies.map { reply in
            var reply = reply
            reply.root = "$\(root)"
            return reply
        }
        return Listed(thread: Thread(root: "$\(root)", replies: replies, isMarkedUnread: marked, own: own, serverCount: server, isPartial: partial),
                      isLifted: lifted)
    }

    private func room(_ step: ChatStep = .normal, _ posts: [Post] = [], threads: [Listed] = [], read receipts: [Receipt] = [],
                      server: Int? = nil, marked: Bool = false, id: String = "!a:x") -> Room {
        let room = Room(id: id, posts: posts, threads: threads.map(\.thread), receipts: receipts, joined: at(0), isMarkedUnread: marked, serverCount: server)
        return on(step, room, lifted: Set(threads.filter(\.isLifted).map(\.thread.root)))
    }

    /// The room on this step, and what that makes of its threads (ChatSteps).
    private func on(_ step: ChatStep, _ room: Room, lifted: Set<String> = []) -> Room {
        var room = room
        let steps = ChatSteps.Settings(rooms: [room.id: step],
                                       threads: Dictionary(uniqueKeysWithValues: room.threads.map { (ChatSteps.key(room.id, $0.root), $0.own) }),
                                       lifted: Set(lifted.map { ChatSteps.key(room.id, $0) }))
        room.step = step
        for index in room.threads.indices { room.threads[index].step = steps.thread(roomID: room.id, root: room.threads[index].root) }
        return room
    }

    private func read(_ scope: ChatNews.Scope, _ n: Int) -> Receipt { Receipt(scope, eventID: "$\(n)", time: at(n)) }

    /// The mark of a room's own posts alone.
    private func mark(_ step: ChatStep, _ posts: [Post], server: Int? = nil) -> Mark { news.mark(of: room(step, posts, server: server)) }

    private func after(_ reading: ChatNews.Reading, _ room: Room) -> Room {
        news.applying(news.changes(for: reading, in: room), to: room)
    }

    // MARK: Every combination

    private enum What: CaseIterable { case nothing, plain, mixed }

    /// Two posts, one of `mixed` means me.
    private func posts(_ what: What, from n: Int) -> [Post] {
        switch what {
        case .nothing: []
        case .plain: [post(n), post(n + 1)]
        case .mixed: [post(n), post(n + 1, mention: true)]
        }
    }

    private let counts: [Int?] = [nil, 0, 1, 2, 9]

    /// What one place shows, for each of `counts`.
    private func expected(_ step: ChatStep, _ what: What) -> [Mark] {
        switch (step, what) {
        case (_, .nothing), (.muted, .plain): [.none, .none, .none, .none, .none]
        case (.normal, .plain): [.dot, .dot, .dot, .dot, .dot]
        case (.muted, .mixed), (.normal, .mixed): [.mentions(1), .mentions(1), .mentions(1), .mentions(1), .mentions(1)]
        case (.followed, .plain): [.dot, .dot, .mentions(1, others: true), .mentions(2, others: true), .mentions(2, others: true)]
        case (.followed, .mixed): [.mentions(1), .mentions(1), .mentions(1), .mentions(2, others: true), .mentions(2, others: true)]
        }
    }

    private func sum(_ marks: [Mark]) -> Mark {
        var number = 0, others = false
        for case .mentions(let count, let isOthers) in marks {
            number += count
            others = others || isOthers
        }
        if number > 0 { return .mentions(number, others: others) }
        return marks.contains(.dot) ? .dot : .none
    }

    /// Room step, the thread's own step, let back in or not, what is new in both, and the server's
    /// number: the thread shows its place's mark, "Threads" always the sum of its threads and the room
    /// the sum of its places. A room on Stumm takes from a thread let back in only what means me.
    func testC57ToC60C73ToC83AndC100EveryCombination() {
        for roomStep in ChatStep.allCases {
            for own in ChatStep.allCases {
                for lifted in roomStep == .muted && own != .muted ? [false, true] : [false] {
                    for inRoom in What.allCases {
                        for inThread in What.allCases {
                            for index in counts.indices {
                                check(roomStep, own, lifted: lifted, inRoom, inThread, index)
                            }
                        }
                    }
                }
            }
        }
    }

    private func check(_ roomStep: ChatStep, _ own: ChatStep, lifted: Bool, _ inRoom: What, _ inThread: What, _ index: Int) {
        let server = counts[index]
        let at = "room \(roomStep) \(inRoom), thread \(own) \(inThread), let back in: \(lifted), server: \(server ?? -1)"
        // The second thread is always the same: a dot, where its room lets it.
        let threads = [thread(1, posts(inThread, from: 10), own, lifted: lifted, server: server), thread(2, [post(20)])]
        let room = room(roomStep, posts(inRoom, from: 30), threads: threads, server: server)
        let mark = expected(roomStep == .muted && !lifted ? .muted : own, inThread)[index]
        let other: Mark = roomStep == .muted ? .none : .dot
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), mark, at)
        XCTAssertEqual(news.threadsMark([room]), sum([mark, other]), "Threads, " + at)
        let up = roomStep == .muted ? expected(.muted, inThread)[index] : mark
        XCTAssertEqual(news.mark(of: room), sum([expected(roomStep, inRoom)[index], up, other]), "room, " + at)
    }

    /// Over several rooms too.
    func testC75ThreadsIsTheSumOverTheRooms() {
        let a = room(.normal, threads: [thread(1, [post(10), post(11)], .followed, server: 2), thread(2, [post(12)])])
        let b = room(.muted, threads: [thread(3, [post(13), post(14, mention: true)])], id: "!b:x")
        let c = room(.normal, [post(15, mention: true)], id: "!c:x")
        XCTAssertEqual(news.threadsMark([a, b, c]), .mentions(3, others: true), "a message in a room is none of Threads'")
        XCTAssertEqual(news.threadsMark([c]), .none)
    }

    // MARK: Stumm

    func testC57NewsInARoomOnStummShowsNowhere() {
        let threads = [thread(1, [post(10)]), thread(2, [post(11)], .followed, server: 1)]
        XCTAssertEqual(news.mark(of: room(.normal, [post(20)], threads: threads)), .mentions(1, others: true))
        let quiet = room(.muted, [post(20)], threads: threads, server: 4)
        XCTAssertEqual(news.mark(of: quiet), .none)
        XCTAssertEqual(quiet.threads.map { news.mark(of: $0, in: quiet) }, [.none, .none])
        XCTAssertEqual(news.threadsMark([quiet]), .none)
        XCTAssertEqual(news.threadsWithNews(in: quiet), [])
    }

    func testC58NewsInAThreadOnStummShowsNowhere() {
        let both = room(.normal, threads: [thread(1, [post(10)], .muted, server: 1), thread(2, [post(11)])])
        XCTAssertEqual(news.mark(of: both.threads[0], in: both), .none)
        XCTAssertEqual(news.threadsWithNews(in: both), ["$2"], "not behind \"1 Thread mit Neuem\" (C12)")
        let alone = room(.normal, threads: [thread(1, [post(10)], .muted)])
        XCTAssertEqual(news.mark(of: alone), .none)
        XCTAssertEqual(news.threadsMark([alone]), .none)
    }

    func testC59AMentionOnStummCountsAllTheWayUpAndNothingElseDoes() {
        let replies = [post(10), post(11, mention: true), post(12)]
        for room in [room(.normal, threads: [thread(1, replies, .muted)]), room(.muted, threads: [thread(1, replies)])] {
            XCTAssertEqual(news.mark(of: room.threads[0], in: room), .mentions(1), "\(room.step)")
            XCTAssertEqual(news.mark(of: room), .mentions(1), "\(room.step)")
            XCTAssertEqual(news.threadsMark([room]), .mentions(1), "\(room.step)")
            XCTAssertEqual(news.threadsWithNews(in: room), ["$1"], "the pill leads somewhere")
            let done = after(.seen("$11", root: "$1"), room)
            XCTAssertEqual(news.mark(of: done), .none, "read, and what is left is quiet again")
        }
        XCTAssertEqual(mark(.muted, [post(10), post(11, mention: true)]), .mentions(1), "a message in the room")
    }

    func testC60AFollowedThreadWorksAgainOnceItsRoomIsOffStumm() {
        let quiet = room(.muted, threads: [thread(1, [post(10)], .followed, server: 1)])
        XCTAssertEqual(news.mark(of: quiet.threads[0], in: quiet), .none)
        XCTAssertEqual(news.mark(of: quiet), .none)
        let loud = on(.normal, quiet)
        XCTAssertEqual(news.mark(of: loud.threads[0], in: loud), .mentions(1, others: true))
        XCTAssertEqual(news.mark(of: loud), .mentions(1, others: true))
    }

    /// Let back in from a room on Stumm it marks "Threads" and not the room; a mention marks both.
    func testC100AThreadLetBackInMarksThreadsAndNotItsRoom() {
        let normal = room(.muted, threads: [thread(1, [post(10)], lifted: true)])
        XCTAssertEqual(news.mark(of: normal.threads[0], in: normal), .dot)
        XCTAssertEqual(news.threadsMark([normal]), .dot)
        XCTAssertEqual(news.mark(of: normal), .none)
        XCTAssertEqual(news.threadsWithNews(in: normal), ["$1"], "in the room it can be found")
        let followed = room(.muted, threads: [thread(1, [post(10), post(11), post(12, mention: true)], .followed, lifted: true, server: 3)])
        XCTAssertEqual(news.mark(of: followed.threads[0], in: followed), .mentions(3, others: true))
        XCTAssertEqual(news.threadsMark([followed]), .mentions(3, others: true))
        XCTAssertEqual(news.mark(of: followed), .mentions(1))
    }

    /// "@alle" on Folgen in a thread let back in is ordinary news in the first version, and counts
    /// as my name everywhere else (C85).
    func testC85AndC100AlleInAThreadLetBackIn() {
        let replies = [post(10, toAll: true)]
        let followed = room(.muted, threads: [thread(1, replies, .followed, lifted: true, server: 1)])
        XCTAssertEqual(news.mark(of: followed.threads[0], in: followed), .mentions(1, others: true), "as every new post there")
        XCTAssertEqual(news.threadsMark([followed]), .mentions(1, others: true))
        XCTAssertEqual(news.mark(of: followed), .none)
        for other in [room(.muted, threads: [thread(1, replies, lifted: true)]), room(.muted, threads: [thread(1, replies, .followed)]),
                      room(.normal, threads: [thread(1, replies, .muted)])] {
            XCTAssertEqual(news.mark(of: other), .mentions(1))
        }
    }

    /// Straight to Folgen: the server still counts nothing that shows here.
    func testC61OffStummStraightToFolgen() {
        let quiet = room(.muted, [post(20)], threads: [thread(1, [post(10)], .followed)], server: 4)
        XCTAssertEqual(news.mark(of: on(.followed, quiet)), .mentions(1, others: true), "without the reading")
        XCTAssertEqual(news.mark(of: on(.followed, after(.offStumm(root: nil), quiet))), .none)
    }

    /// Taken off Stumm: a receipt for each place, none for all, and none of the old posts shows.
    func testC61ARoomTakenOffStummIsReadPlaceByPlace() {
        let quiet = room(.muted, [post(20), post(30)],
                         threads: [thread(1, [post(10), post(40)]), thread(2, [post(15)], .followed, server: 1), thread(3, [post(5)])],
                         read: [read(.thread("$3"), 5)])
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet),
                       .init(receipts: [read(.main, 30), read(.thread("$1"), 40), read(.thread("$2"), 15)]), "nothing for what is read")
        var loud = on(.normal, after(.offStumm(root: nil), quiet))
        XCTAssertEqual(news.mark(of: loud), .none)
        XCTAssertEqual(news.threadsMark([loud]), .none)
        loud.posts.append(post(50))
        XCTAssertEqual(news.mark(of: loud), .dot, "the next one shows")
    }

    func testC61ReadsUpToJustBeforeTheFirstPostThatMeansMe() {
        let quiet = room(.muted, [post(20), post(21, mention: true), post(22)],
                         threads: [thread(1, [post(10, mention: true), post(11)]),
                                   thread(2, [post(12), post(13), post(14, mention: true), post(15, mention: true)])])
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts, [read(.main, 20), read(.thread("$2"), 13)])
        let loud = on(.normal, after(.offStumm(root: nil), quiet))
        XCTAssertEqual(news.opening(loud), .firstNew("$21"))
        XCTAssertEqual(news.opening(loud, root: "$1"), .firstNew("$10"))
        XCTAssertEqual(news.opening(loud, root: "$2"), .firstNew("$14"))
        XCTAssertEqual(news.mark(of: loud), .mentions(4))
    }

    /// Two posts of the same moment: a receipt on the first would read the second too.
    func testC61AMentionOfTheSameMomentStaysNew() {
        var twin = post(20, mention: true)
        twin.id = "$20b"
        let quiet = room(.muted, [post(19), post(20), twin])
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts, [read(.main, 19)])
        XCTAssertEqual(news.mark(of: after(.offStumm(root: nil), quiet)), .mentions(1))
    }

    /// A mention that is read is no reason to stop.
    func testC61AReadMentionDoesNotCount() {
        let quiet = room(.muted, [post(20, mention: true), post(21)], read: [read(.main, 20)])
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts, [read(.main, 21)])
    }

    /// The news of a thread let back in was there to see all the time, and one on Stumm by itself
    /// stays on it.
    func testC61LeavesThreadsAloneThatDoNotChange() {
        let quiet = room(.muted, threads: [thread(1, [post(10)], lifted: true), thread(2, [post(11)], .followed, lifted: true, server: 1),
                                           thread(3, [post(12)], .muted), thread(4, [post(13)])])
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts, [read(.thread("$4"), 13)])
    }

    /// One thread, on Stumm by itself or let back in from its room.
    func testC61AThreadTakenOffStummReadsItselfOnly() {
        for room in [room(.normal, [post(20)], threads: [thread(1, [post(10)], .muted), thread(2, [post(11)], .muted)]),
                     room(.muted, [post(20)], threads: [thread(1, [post(10)]), thread(2, [post(11)])])] {
            XCTAssertEqual(news.changes(for: .offStumm(root: "$1"), in: room).receipts, [read(.thread("$1"), 10)], "\(room.step)")
        }
    }

    /// Asked too late, or for a place that was never on Stumm, it would read news that was in sight.
    func testC61ReadsNothingThatIsNotOnStumm() {
        for step in [ChatStep.normal, .followed] {
            let loud = room(step, [post(20)], threads: [thread(1, [post(10)]), thread(2, [post(11)], .muted)])
            XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: loud), .init(), "\(step)")
            XCTAssertEqual(news.changes(for: .offStumm(root: "$1"), in: loud), .init(), "\(step)")
        }
        let lifted = room(.muted, threads: [thread(1, [post(10)], lifted: true)])
        XCTAssertEqual(news.changes(for: .offStumm(root: "$1"), in: lifted), .init())
    }

    /// One of the posts that are missing may mean me: no receipt over them.
    func testC61WhileOlderPostsAreMissingNothingIsRead() {
        var quiet = room(.muted, [post(20)], threads: [thread(1, [post(10)], partial: true), thread(2, [post(11)])])
        quiet.missingBefore = at(20)
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts, [read(.thread("$2"), 11)])
        quiet.missingBefore = nil
        quiet.threads[0].isPartial = false
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts,
                       [read(.main, 20), read(.thread("$1"), 10), read(.thread("$2"), 11)])
    }

    /// The mark by hand is no old post: it was there on Stumm too (C63).
    func testC61KeepsTheMarksByHand() {
        let quiet = room(.muted, [post(20)], threads: [thread(1, [post(10)], marked: true)], marked: true)
        XCTAssertEqual(news.changes(for: .offStumm(root: nil), in: quiet).receipts, [read(.main, 20), read(.thread("$1"), 10)])
        let loud = on(.normal, after(.offStumm(root: nil), quiet))
        XCTAssertEqual(news.mark(of: loud.threads[0], in: loud), .dot)
        XCTAssertEqual(news.mark(of: loud), .dot)
        XCTAssertEqual(news.opening(loud), .end)
    }

    /// Opened while on Stumm it is a room like any other.
    func testC62OnStummItOpensFlashesAndIsReadAsUsual() {
        let quiet = room(.muted, [post(20), post(21)], threads: [thread(1, [post(10), post(11)])], read: [read(.main, 20), read(.thread("$1"), 10)])
        XCTAssertEqual(news.opening(quiet), .firstNew("$21"))
        XCTAssertEqual(news.opening(quiet, root: "$1"), .firstNew("$11"))
        XCTAssertEqual(news.state(of: post(21), in: quiet), .new)
        XCTAssertEqual(news.newCount(in: quiet), 1)
        XCTAssertEqual(news.newCount(in: quiet, root: "$1"), 1)
        XCTAssertEqual(news.changes(for: .seen("$21", root: nil), in: quiet).receipts, [read(.main, 21)])
        XCTAssertEqual(news.mark(of: quiet), .none)
    }

    func testC63MarkedByHandShowsOnStummAndOnTheParents() {
        for room in [room(.normal, threads: [thread(1, [], .muted, marked: true)]), room(.muted, threads: [thread(1, [], marked: true)]),
                     room(.muted, threads: [thread(1, [], lifted: true, marked: true)])] {
            XCTAssertEqual(news.mark(of: room.threads[0], in: room), .dot, "\(room.step)")
            XCTAssertEqual(news.mark(of: room), .dot, "\(room.step)")
            XCTAssertEqual(news.threadsMark([room]), .dot, "\(room.step)")
            XCTAssertEqual(news.threadsWithNews(in: room), ["$1"], "\(room.step)")
        }
        let own = room(.muted, marked: true)
        XCTAssertEqual(news.mark(of: own), .dot)
        XCTAssertEqual(news.threadsMark([own]), .none)
        let numbered = room(.normal, threads: [thread(1, [post(10, mention: true)], .muted, marked: true)])
        XCTAssertEqual(news.mark(of: numbered), .mentions(1), "a number, no dot beside it")
    }

    /// The newest reply is deleted and those before it are not here: a dot until they are, but not on Stumm.
    func testC57AndC58WhatIsNotKnownYetMakesNoDotOnStumm() {
        let marks = [ChatStep.muted, .normal, .followed].map { step in
            let room = room(.normal, threads: [thread(1, [post(11, deleted: true)], step, server: 3, partial: true)])
            return news.mark(of: room.threads[0], in: room)
        }
        XCTAssertEqual(marks, [.none, .dot, .dot])
    }

    // MARK: Normal and Folgen

    func testC73NewsOnNormalIsADotWhateverTheServerCounts() {
        XCTAssertEqual(mark(.normal, [post(10), post(11)], server: 2), .dot)
        XCTAssertEqual(mark(.normal, [], server: 2), .none)
    }

    func testC74AMessageInAFollowedRoomIsANumber() {
        let followed = room(.followed, [post(10)], server: 1)
        XCTAssertEqual(news.mark(of: followed), .mentions(1, others: true))
        XCTAssertEqual(news.threadsMark([followed]), .none, "none of Threads'")
    }

    /// The same whether I write there or not.
    func testC75AReplyInAFollowedThreadIsANumberAllTheWayUp() {
        for replies in [[post(10)], [post(9, by: me), post(10)]] {
            let room = room(.normal, threads: [thread(1, replies, .followed, server: 1)])
            XCTAssertEqual(news.mark(of: room.threads[0], in: room), .mentions(1, others: true))
            XCTAssertEqual(news.mark(of: room), .mentions(1, others: true))
            XCTAssertEqual(news.threadsMark([room]), .mentions(1, others: true))
        }
    }

    /// Each post once, whatever it counts for.
    func testC75AMentionInAFollowedThreadIsOne() {
        let room = room(.normal, threads: [thread(1, [post(10, mention: true)], .followed, server: 1)])
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .mentions(1))
        XCTAssertEqual(news.mark(of: room), .mentions(1))
        XCTAssertEqual(news.threadsMark([room]), .mentions(1))
    }

    func testC76AndC77TheNumberGoesUpUntilItIsRead() {
        var room = room(.followed, [post(10), post(11)], server: 2)
        XCTAssertEqual(news.mark(of: room), .mentions(2, others: true))
        room.posts.append(post(12))
        room.serverCount = 3
        XCTAssertEqual(news.mark(of: room), .mentions(3, others: true))
        room = after(.seen("$12", root: nil), room)
        XCTAssertEqual(news.mark(of: room), .none, "read here, and the server's count is still the old one")
        room.posts.append(post(13))
        XCTAssertEqual(news.mark(of: room), .mentions(1, others: true), "never more than what is new")
    }

    /// The server's count can be from before a reading or a deletion.
    func testC107TheNumberIsNeverHigherThanWhatIsNew() {
        let half = room(.followed, [post(10), post(11), post(12)], read: [read(.main, 11)], server: 3)
        XCTAssertEqual(news.mark(of: half), .mentions(1, others: true))
        XCTAssertEqual(mark(.followed, [post(10), post(11, deleted: true)], server: 2), .mentions(1, others: true), "C8")
        XCTAssertEqual(mark(.followed, [post(10, deleted: true)], server: 1), .none, "C8")
        // Older ones are not here: the server knows how many.
        let partial = room(.normal, threads: [thread(1, [post(12)], .followed, server: 7, partial: true)])
        XCTAssertEqual(news.mark(of: partial.threads[0], in: partial), .mentions(7, others: true))
        var gap = room(.followed, [post(12)], server: 7)
        gap.missingBefore = at(12)
        XCTAssertEqual(news.mark(of: gap), .mentions(7, others: true))
    }

    func testC80AReplyInAThreadOnNormalDoesNotRaiseItsFollowedRoomsNumber() {
        let quiet = room(.followed, threads: [thread(1, [post(10)])], server: 0)
        XCTAssertEqual(news.mark(of: quiet.threads[0], in: quiet), .dot)
        XCTAssertEqual(news.threadsMark([quiet]), .dot)
        XCTAssertEqual(news.mark(of: quiet), .dot, "C2: it marks the room")
        let busy = room(.followed, [post(20)], threads: [thread(1, [post(10)])], server: 1)
        XCTAssertEqual(news.mark(of: busy), .mentions(1, others: true))
    }

    func testC81OnNormalTheNumberIsWhatMeansMe() {
        let five = room(.normal, [post(10), post(11), post(12, mention: true), post(13), post(14)])
        XCTAssertEqual(news.mark(of: five), .mentions(1))
        XCTAssertEqual(news.mark(of: after(.seen("$12", root: nil), five)), .dot, "that one is read, others are not")
    }

    /// The server counts from the step on, so older news keeps its dot by itself.
    func testC82OlderNewsKeepsItsDotOnFolgen() {
        XCTAssertEqual(mark(.followed, [post(10), post(11)], server: 0), .dot)
        XCTAssertEqual(mark(.followed, [post(10), post(11), post(12)], server: 1), .mentions(1, others: true))
        XCTAssertEqual(mark(.followed, [post(10), post(11)], server: 2), .mentions(2, others: true), "on Folgen before: the server still counts them")
    }

    /// The server goes on counting what had notified; the row does not.
    func testC83OffFolgenTheNumberGoes() {
        let posts = [post(10), post(11)]
        XCTAssertEqual(mark(.followed, posts, server: 2), .mentions(2, others: true))
        XCTAssertEqual(mark(.normal, posts, server: 2), .dot)
        XCTAssertEqual(mark(.muted, posts, server: 2), .none)
        XCTAssertEqual(mark(.normal, posts + [post(12, mention: true)], server: 3), .mentions(1), "what means me keeps its number")
    }

    /// "Erwähnungen" only when every counted post means me (C52).
    func testC52ANumberOnFolgenIsReadOutAsNewPosts() {
        let mixed = [post(10), post(11), post(12, mention: true)]
        XCTAssertEqual(mark(.followed, mixed, server: 3).spoken, "3 neue Beiträge")
        XCTAssertEqual(mark(.followed, [post(10)], server: 1).spoken, "1 neuer Beitrag")
        XCTAssertEqual(mark(.followed, mixed).spoken, "1 Erwähnung", "without the server's number")
        XCTAssertEqual(mark(.normal, mixed, server: 3).spoken, "1 Erwähnung")
        let named = (10...12).map { post($0, mention: true) }
        XCTAssertEqual(mark(.followed, named, server: 3).spoken, "3 Erwähnungen")
        XCTAssertEqual(switchedOff.mark(of: room(.followed, named, server: 3)).spoken, "3 neue Beiträge", "C108")
    }

    func testC52ASumIsReadOutAsMentionsOnlyWhenAllOfItIs() {
        let named = thread(1, [post(10, mention: true)]), plain = thread(2, [post(11)], .followed, server: 1)
        XCTAssertEqual(news.mark(of: room(.normal, [post(20, mention: true)], threads: [named])).spoken, "2 Erwähnungen")
        let both = room(.normal, threads: [named, plain])
        XCTAssertEqual(news.mark(of: both).spoken, "2 neue Beiträge")
        XCTAssertEqual(news.threadsMark([both]).spoken, "2 neue Beiträge")
        XCTAssertEqual(news.mark(of: room(.normal, threads: [named, thread(2, [post(11)])])).spoken, "1 Erwähnung", "a dot adds no number")
    }

    /// Before the server's number is here, or while it is behind, a mention is a number all the same.
    func testC10AMentionInAFollowedPlaceNeedsNoServerCount() {
        XCTAssertEqual(mark(.followed, [post(10), post(11, mention: true)]), .mentions(1))
        XCTAssertEqual(mark(.followed, [post(10, mention: true), post(11, mention: true)], server: 1), .mentions(2))
    }

    /// A sticker or a poll does not notify, so the server counts none.
    func testC109AStickerInAFollowedPlaceIsADot() {
        let room = room(.normal, threads: [thread(1, [post(10)], .followed, server: 0)])
        XCTAssertEqual(news.mark(of: room.threads[0], in: room), .dot)
        XCTAssertEqual(news.mark(of: room), .dot)
        XCTAssertEqual(mark(.followed, [post(10), post(11)], server: 1), .mentions(1, others: true), "with a message beside it")
    }

    /// "Erwähnungen und Antworten" is off: a post that means me is one like any other.
    func testC108WithTheSwitchOffAMentionIsAnOrdinaryPost() {
        let posts = [post(10, mention: true), post(11)]
        func mark(_ step: ChatStep, _ server: Int? = nil) -> Mark { switchedOff.mark(of: room(step, posts, server: server)) }
        XCTAssertEqual(mark(.muted), .none)
        XCTAssertEqual(mark(.normal), .dot)
        XCTAssertEqual(mark(.followed), .dot)
        XCTAssertEqual(mark(.followed, 2), .mentions(2, others: true))
        XCTAssertEqual(switchedOff.changes(for: .offStumm(root: nil), in: room(.muted, posts)).receipts, [read(.main, 11)], "C61: nothing to stop at")
    }

    // MARK: "Threads"

    /// A thread on Stumm can carry a number or a mark by hand: "Alles gelesen" takes it away too.
    func testC39AllesGelesenForThreadsReadsThoseOnStummToo() {
        let loud = room(.normal, [post(20)], threads: [thread(1, [post(10, mention: true)], .muted), thread(2, [], .muted, marked: true),
                                                       thread(3, [post(11)])])
        let quiet = room(.muted, threads: [thread(4, [post(12, mention: true)]), thread(5, [post(13)], lifted: true)], id: "!b:x")
        XCTAssertEqual(news.threadsMark([loud, quiet]), .mentions(2))
        XCTAssertEqual(news.threadsMark([after(.threads, loud), after(.threads, quiet)]), .none)
        XCTAssertEqual(news.mark(of: after(.threads, loud)), .dot, "the message in the room stays new")
    }

    /// The order in "Threads".
    func testC17NumbersStandAboveDotsAndDotsAboveTheRest() {
        XCTAssertEqual([Mark.none, .dot, .mentions(1), .mentions(9, others: true)].map(\.rank), [2, 1, 0, 0])
    }
}
