import IBChatKit
import XCTest
@testable import iphoneblog

/// An invitation does not count as something new (ios#571): one receipt on the join. Times are
/// seconds, and event `$n` is from second n.
@MainActor
final class InviteReceiptsTests: XCTestCase {
    private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }

    private func room(_ id: String = "!a:x", join n: Int = 20, invited: Bool? = true, posts: [Int] = [30],
                      receipts: [ChatNews.Receipt] = []) -> ChatNews.Room {
        var room = ChatNews.Room(id: id, posts: posts.map { .init(id: "$\($0)", sender: "@anna:x", date: at(Double($0))) },
                                 receipts: receipts, joined: at(Double(n)))
        room.joinEvent = "$\(n)"
        room.wasInvited = invited
        return room
    }

    /// The rooms as the marks know them, and what went out.
    private final class Fake {
        var rooms: [ChatNews.Room]
        var sent: [String] = []
        var changes = 0
        var isAway = false
        /// What the server says about a join the marks know too little about, and who was asked for.
        var invited = true
        var asked: [String] = []
        var afterAsking: () -> Void = {}
        var afterSend: () -> Void = {}
        var whileSumming: () -> Void = {}

        init(_ rooms: [ChatNews.Room]) { self.rooms = rooms }

        @MainActor var receipts: InviteReceipts {
            InviteReceipts(rooms: { self.rooms }, now: { Date(timeIntervalSince1970: 1000) }, summing: { self.whileSumming() }, wasInvited: { join in
                self.asked.append(join.eventID)
                if self.isAway { throw URLError(.notConnectedToInternet) }
                self.afterAsking()
                return self.invited
            }, send: { join, scope in
                if self.isAway { throw URLError(.notConnectedToInternet) }
                self.sent.append("\(join.roomID) \(join.eventID) \(scope == .unthreaded ? "all" : scope == .main ? "main" : "thread")")
                self.afterSend()
            }, changed: { self.changes += 1 })
        }
    }

    func testTheReceiptGoesOnTheJoinAndOnlyOnce() async {
        let fake = Fake([room(posts: [10])])
        let receipts = fake.receipts
        await receipts.look()
        await receipts.look()
        await receipts.second?.value
        XCTAssertEqual(fake.sent, ["!a:x $20 all"], "on the join, and no second one: no post was there before it")
        XCTAssertEqual(fake.changes, 1, "the counts are asked for again")
    }

    func testWherePostsWereThereFirstASecondFollowsTheSumming() async {
        let fake = Fake([room("!a:x", posts: [30]), room("!b:x", join: 21, posts: [])])
        fake.whileSumming = { [unowned fake] in fake.sent.append("summed") }
        let receipts = fake.receipts
        await receipts.look()
        await receipts.second?.value
        XCTAssertEqual(fake.sent, ["!a:x $20 all", "!b:x $21 all", "summed", "!a:x $20 main"])
        XCTAssertEqual(fake.changes, 2)
    }

    func testReadMeanwhileThereIsNoSecond() async {
        let fake = Fake([room()])
        fake.whileSumming = { [unowned fake] in
            fake.rooms[0].receipts = [.init(.unthreaded, eventID: "$20", time: Date(timeIntervalSince1970: 20)),
                                      .init(.main, eventID: "$30", time: Date(timeIntervalSince1970: 30))]
        }
        let receipts = fake.receipts
        await receipts.look()
        await receipts.second?.value
        XCTAssertEqual(fake.sent, ["!a:x $20 all"])
    }

    func testWhatCameAfterTheJoinStaysNew() {
        let news = ChatNews(account: .init(userID: "@me:x"))
        let before = room(posts: [10, 30, 40])
        var after = before
        after.receipts = [.init(.unthreaded, eventID: "$20", time: at(20))]
        XCTAssertEqual(news.opening(before), .firstNew("$30"))
        XCTAssertEqual(news.opening(after), news.opening(before))
        XCTAssertEqual(news.mark(of: after), news.mark(of: before))
        XCTAssertEqual(news.readDate(root: nil, in: after), news.readDate(root: nil, in: before))
    }

    func testOnlyARoomNeverReadAndJoinedByInvitation() {
        let now = at(1000)
        XCTAssertNotNil(InviteReceipts.join(of: room(), now: now))
        XCTAssertNil(InviteReceipts.join(of: room(invited: false), now: now), "nothing to take out")
        XCTAssertNil(InviteReceipts.join(of: room(receipts: [.init(.main, eventID: "$30", time: at(30))]), now: now))
        XCTAssertNil(InviteReceipts.join(of: room(receipts: [.init(.unthreaded, eventID: "$5", time: at(5))]), now: now),
                     "back in a room read before: older posts would be read")
        XCTAssertNotNil(InviteReceipts.join(of: room(receipts: [.init(.thread("$30"), eventID: "$31", time: at(31))]), now: now),
                        "a thread's receipt does not reach the room")
        var left = room()
        left.isMember = false
        XCTAssertNil(InviteReceipts.join(of: left, now: now))
    }

    func testAJoinADayAgoIsLeftAlone() {
        // The server has dropped its oldest notifications: a count from the join on would lose posts.
        XCTAssertNil(InviteReceipts.join(of: room(), now: at(20 + 23 * 3600)))
        XCTAssertNotNil(InviteReceipts.join(of: room(), now: at(20 + 22 * 3600)))
    }

    func testAServerThatIsAwayIsAskedAgain() async {
        let fake = Fake([room(posts: [])])
        fake.isAway = true
        let receipts = fake.receipts
        await receipts.look()
        XCTAssertEqual(fake.changes, 0)
        fake.isAway = false
        await receipts.look()
        XCTAssertEqual(fake.sent, ["!a:x $20 all"])
    }

    /// More posts since the join than the marks load at first: they do not know what was before it.
    func testWhatWasBeforeTheJoinIsAskedForOnce() async {
        let fake = Fake([room(invited: nil, posts: []), room("!b:x", join: 21, invited: true, posts: []), room("!c:x", join: 22, invited: false)])
        fake.isAway = true
        let receipts = fake.receipts
        await receipts.look()
        XCTAssertEqual(fake.sent, [], "not known: no receipt")
        fake.isAway = false
        await receipts.look()
        await receipts.look()
        XCTAssertEqual(fake.sent, ["!a:x $20 all", "!b:x $21 all"])
        XCTAssertEqual(fake.asked, ["$20", "$20"], "once without an answer, once with")

        let without = Fake([room(invited: nil)])
        without.invited = false
        let none = without.receipts
        await none.look()
        await none.look()
        XCTAssertEqual(without.sent, [])
        XCTAssertEqual(without.asked, ["$20"])
    }

    func testReadWhileAskedForThereIsNone() async {
        let fake = Fake([room(invited: nil)])
        fake.afterAsking = { [unowned fake] in
            fake.rooms[0].receipts = [.init(.main, eventID: "$30", time: Date(timeIntervalSince1970: 30))]
        }
        await fake.receipts.look()
        XCTAssertEqual(fake.sent, [])
    }

    func testNoneForARoomReadMeanwhile() async {
        let fake = Fake([room("!a:x", posts: []), room("!b:x", join: 21, posts: []), room("!c:x", join: 22, posts: [])])
        fake.afterSend = { [unowned fake] in
            fake.rooms[1].receipts = [.init(.main, eventID: "$30", time: Date(timeIntervalSince1970: 30))]
        }
        await fake.receipts.look()
        XCTAssertEqual(fake.sent, ["!a:x $20 all", "!c:x $22 all"])
    }
}
