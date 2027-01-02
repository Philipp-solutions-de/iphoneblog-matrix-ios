import IBChatKit
import XCTest

/// Where a thread opened from "Für dich" starts (ChatThreadCount.firstNew, issue 240): the oldest
/// reply of others after the read point, by the same rule as the "N neu" count.
@MainActor
final class ThreadFirstNewTests: XCTestCase {
    private let me = "@me:example.org"
    private let bea = "@bea:example.org"
    private let dom = "@dom:example.org"
    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + minute * 60) }
    private func reply(_ sender: String, _ minute: Double) -> ChatThreadCount.Reply {
        .init(senderID: sender, date: at(minute), eventID: "$\(minute)")
    }

    private func firstNew(_ log: [ChatThreadCount.Reply], readUpTo: Date?, followed: Bool = true) -> String? {
        ChatThreadCount.firstNew(log, ownUserID: me, readUpTo: readUpTo, followed: followed)
    }

    /// The server lists the newest first; the oldest unread one is picked, not the newest.
    func testPicksTheOldestReplyAfterTheReadMark() {
        let log = [reply(bea, 9), reply(dom, 7), reply(bea, 5), reply(dom, 2)]
        XCTAssertEqual(firstNew(log, readUpTo: at(4)), "$5.0")
        XCTAssertEqual(firstNew(log.reversed(), readUpTo: at(4)), "$5.0")
    }

    /// Nothing new: nil, and the thread opens as before.
    func testNothingNewIsNil() {
        let log = [reply(bea, 3), reply(dom, 1)]
        XCTAssertNil(firstNew(log, readUpTo: at(3)))
        XCTAssertNil(firstNew([], readUpTo: nil))
    }

    /// Your own reply reads the thread up to it; replies of others after it are new.
    func testOwnReplyMovesTheReadPoint() {
        let log = [reply(bea, 8), reply(me, 6), reply(dom, 4)]
        XCTAssertEqual(firstNew(log, readUpTo: at(1)), "$8.0")
        XCTAssertNil(firstNew([reply(me, 8), reply(dom, 4)], readUpTo: nil))
    }

    /// A thread you follow but never read starts at the first reply of others.
    func testNeverReadStartsAtTheFirstReply() {
        let log = [reply(bea, 5), reply(dom, 2)]
        XCTAssertEqual(firstNew(log, readUpTo: nil), "$2.0")
        XCTAssertNil(firstNew(log, readUpTo: nil, followed: false))
    }

    /// A reply without an event ID cannot be opened at; the next one can.
    func testSkipsRepliesWithoutAnEvent() {
        let log = [reply(bea, 7), .init(senderID: dom, date: at(5))]
        XCTAssertEqual(firstNew(log, readUpTo: at(1)), "$7.0")
    }

    /// The count and the start agree: as many new as "N neu" says, the first of them picked.
    func testAgreesWithTheCount() {
        let log = [reply(bea, 9), reply(me, 6), reply(dom, 7), reply(bea, 3)]
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: at(2), followed: true), 2)
        XCTAssertEqual(firstNew(log, readUpTo: at(2)), "$7.0")
    }

    // MARK: More replies than were fetched (C22)

    func testTheOldestReplyFetchedIsNotTheFirstNewOne() {
        let log = (61...160).map { reply(dom, Double($0)) }
        func start(_ log: [ChatThreadCount.Reply], total: Int, readUpTo: Date?) -> ChatThreadCount.Start {
            ChatThreadCount.start(log, total: total, ownUserID: me, readUpTo: readUpTo)
        }
        XCTAssertEqual(start(log, total: 160, readUpTo: at(5)), .unknown, "55 new ones lie before those fetched")
        XCTAssertEqual(start(log, total: 160, readUpTo: nil), .unknown)
        XCTAssertEqual(start(log, total: 160, readUpTo: at(61)), .at("$62.0"))
        XCTAssertEqual(start(log, total: 160, readUpTo: at(160)), .end)
        XCTAssertEqual(start(log, total: 100, readUpTo: at(5)), .at("$61.0"), "all of them are here")
        XCTAssertEqual(start(log + [reply(me, 70)], total: 161, readUpTo: at(5)), .at("$71.0"), "written since: read up to there")
    }

    /// The request for the total failed (ios#629): the newest 100 are not all there are.
    func testWithoutATotalTheOldestReplyFetchedIsNotTheFirstNewOne() {
        let log = (61...160).map { reply(dom, Double($0)) }
        func start(_ readUpTo: Date?) -> ChatThreadCount.Start {
            ChatThreadCount.start(log, total: ChatThreadCount.total(bundled: nil, fetched: log.count, hasMore: true), ownUserID: me, readUpTo: readUpTo)
        }
        XCTAssertEqual(start(at(5)), .unknown)
        XCTAssertEqual(start(nil), .unknown)
        XCTAssertEqual(start(at(61)), .at("$62.0"), "one that is read is among them")
        XCTAssertEqual(start(at(160)), .end)
    }

    func testTheTotalIsTheServersOrAllThatWasFetched() {
        XCTAssertEqual(ChatThreadCount.total(bundled: 160, fetched: 100, hasMore: true), 160)
        XCTAssertEqual(ChatThreadCount.total(bundled: nil, fetched: 7, hasMore: false), 7)
        XCTAssertNil(ChatThreadCount.total(bundled: nil, fetched: 100, hasMore: true))
    }
}
