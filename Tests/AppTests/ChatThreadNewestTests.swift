@testable import IBChatKit
import MatrixRustSDK
import XCTest

/// Where a thread stands in "Threads" (ios#575): by its newest reply, whatever the SDK's list named last.
@MainActor
final class ChatThreadNewestTests: XCTestCase {
    private func event(_ id: String, _ minute: Int, text name: String = "Anna") -> ThreadListItemEvent {
        ThreadListItemEvent(eventId: id, timestamp: UInt64(minute * 60_000), sender: "@anna:example.org",
                            senderProfile: .ready(displayName: name, displayNameAmbiguous: false, avatarUrl: nil, status: nil, call: nil),
                            isOwn: false, content: nil)
    }

    /// As the SDK reports a thread: with the reply that came in last.
    private func item(_ root: String, _ reply: ThreadListItemEvent?, began minute: Int = 0) -> ThreadListItem {
        ThreadListItem(rootEvent: event(root, minute), latestEvent: reply, numReplies: reply == nil ? 0 : 1)
    }

    private func order(_ items: [ThreadListItem], _ newest: ChatThreadNewest, deleted: Set<String> = []) -> [String] {
        items.map { newest.corrected($0, deleted: deleted) }
            .sorted { $0.latestEvent?.timestamp ?? 0 > $1.latestEvent?.timestamp ?? 0 }.map(\.rootEvent.eventId)
    }

    /// The server's page, then an earlier page of the room with old replies of the newest thread.
    func testAnOlderReplyLoadedLaterDoesNotMoveItsThread() {
        let newest = ChatThreadNewest()
        newest.take([.reset(values: []), .append(values: [item("$a", event("$a9", 90)), item("$b", event("$b8", 80)), item("$c", event("$c7", 70))])])
        let late = [event("$a1", 10), event("$a3", 30), event("$a2", 20)]
        newest.take(late.map { .set(index: 0, value: item("$a", $0)) })
        let now = [item("$a", late[2]), item("$b", event("$b8", 80)), item("$c", event("$c7", 70))]
        XCTAssertEqual(order(now, newest), ["$a", "$b", "$c"])
        XCTAssertEqual(newest.corrected(now[0]).latestEvent?.eventId, "$a9", "the row shows an old reply as the last one")
    }

    /// Two updates can come before anybody reads the list, which then holds the old reply only.
    func testAPageAndItsOldReplyInOneUpdate() {
        let newest = ChatThreadNewest()
        newest.take([.append(values: [item("$a", event("$a9", 90))]), .set(index: 0, value: item("$a", event("$a1", 10)))])
        XCTAssertEqual(newest.corrected(item("$a", event("$a1", 10))).latestEvent?.eventId, "$a9")
    }

    /// After the app's next start the page can be read before its update is here.
    func testAPageReadBeforeItsUpdateCounts() {
        let newest = ChatThreadNewest()
        XCTAssertEqual(newest.corrected(item("$a", event("$a9", 90))).latestEvent?.eventId, "$a9")
        newest.take([.set(index: 0, value: item("$a", event("$a1", 10)))])
        XCTAssertEqual(newest.corrected(item("$a", event("$a1", 10))).latestEvent?.eventId, "$a9")
    }

    func testANewReplyLiftsItsThread() {
        let newest = ChatThreadNewest()
        newest.take([.append(values: [item("$a", event("$a9", 90)), item("$b", event("$b8", 80))])])
        newest.take([.set(index: 1, value: item("$b", event("$b10", 100)))])
        XCTAssertEqual(order([item("$a", event("$a9", 90)), item("$b", event("$b10", 100))], newest), ["$b", "$a"])
    }

    func testAReplyOfSomebodyBlockedGivesItsPlaceBack() {
        let newest = ChatThreadNewest()
        var bert = event("$a9", 90)
        bert.sender = "@bert:example.org"
        newest.take([.append(values: [item("$a", event("$a7", 70))]), .set(index: 0, value: item("$a", bert))])
        XCTAssertEqual(newest.corrected(item("$a", bert), blocked: ["@bert:example.org"]).latestEvent?.eventId, "$a7")
        XCTAssertEqual(newest.corrected(item("$a", bert)).latestEvent?.eventId, "$a9", "unblocked it is back")
    }

    func testADeletedReplyGivesItsPlaceBack() {
        let newest = ChatThreadNewest()
        newest.take([.append(values: [item("$a", event("$a7", 70)), item("$b", event("$b8", 80))])])
        newest.take([.set(index: 0, value: item("$a", event("$a9", 90)))])
        let now = [item("$a", event("$a9", 90)), item("$b", event("$b8", 80))]
        XCTAssertEqual(order(now, newest), ["$a", "$b"])
        XCTAssertEqual(order(now, newest, deleted: ["$a9"]), ["$b", "$a"])
        XCTAssertEqual(newest.corrected(now[0], deleted: ["$a9", "$a7"]).latestEvent?.eventId, "$a9", "with none left it stays")
    }

    /// An edit, or the name that was not known at first.
    func testTheSameReplyAgainReplacesItself() {
        let newest = ChatThreadNewest()
        newest.take([.append(values: [item("$a", event("$a9", 90))]), .set(index: 0, value: item("$a", event("$a9", 90, text: "Berta")))])
        XCTAssertEqual(newest.corrected(item("$a", nil)).latestEvent?.senderProfile, event("$a9", 90, text: "Berta").senderProfile)
    }

    // MARK: The times a page from the server leaves out

    /// "$old" began at 10 and got a reply at 90, "$young" began at 50 with one at 60.
    private var page: [ThreadListItem] { [item("$old", event("$old9", 10), began: 10), item("$young", event("$young6", 50), began: 50)] }

    private func answer(_ minutes: [String: Int], next: String? = nil) -> ChatThreadRoots.Page {
        .init(threads: minutes.mapValues { .init(count: 1, last: Date(timeIntervalSince1970: Double($0 * 60)), repliers: []) }, reaches: nil, next: next)
    }

    private func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: Double(minute * 60)) }

    func testAnOldThreadStandsAtItsNewestReplyNotWhereItBegan() async {
        let newest = ChatThreadNewest()
        XCTAssertEqual(order(page, newest), ["$young", "$old"], "what the SDK says")
        XCTAssertNil(newest.date(page[0]), "a time that is not known counts for nothing")
        var asked: [String?] = []
        let times = ChatThreadTimes(newest, known: { _, _ in nil }, fetch: { from in
            asked.append(from)
            return self.answer(["$old": 90, "$young": 60], next: "more")
        })
        times.took(page)
        XCTAssertEqual(asked, [], "a page alone asks for nothing")
        await times.load(page)
        XCTAssertEqual(order(page, newest), ["$old", "$young"])
        XCTAssertEqual(newest.date(page[0]), at(90))
        await times.load(page)
        XCTAssertEqual(asked, [nil], "one request for all of them")
        // An old reply loads with the room.
        XCTAssertEqual(order([item("$old", event("$old2", 20), began: 10), page[1]], newest), ["$old", "$young"])
    }

    func testTimesTheDotsKnowNeedNoRequest() async {
        let newest = ChatThreadNewest(), dates = ["$old9": at(90), "$young6": at(60)]
        let times = ChatThreadTimes(newest, known: { dates[$1] }, fetch: { _ in XCTFail("asked the server"); return nil })
        times.took(page)
        await times.load(page)
        XCTAssertEqual(order(page, newest), ["$old", "$young"])
    }

    /// Without an answer the next call asks again; it reads no further than the list is long.
    func testAFailedRequestIsAskedAgainAndTheListIsNotReadToItsEnd() async {
        let newest = ChatThreadNewest()
        var answers: [ChatThreadRoots.Page?] = [nil, answer(["$old": 90], next: "a"), answer(["$x": 5, "$y": 4], next: "b"), answer(["$young": 60])]
        let times = ChatThreadTimes(newest, known: { _, _ in nil }, fetch: { _ in answers.removeFirst() })
        times.took(page)
        await times.load(page)
        XCTAssertEqual(Set(newest.undated.keys), ["$old", "$young"])
        await times.load(page)
        XCTAssertEqual(Set(newest.undated.keys), ["$young"])
        XCTAssertEqual(answers.count, 1, "three threads read for a list of two")
    }

    /// Under a finger the rows stay; the times are there once it is gone, without another request.
    func testTimesWaitWhileTheListScrolls() async {
        let newest = ChatThreadNewest()
        var isCalm = false, asked = 0
        let times = ChatThreadTimes(newest, known: { _, _ in nil }, fetch: { _ in
            asked += 1
            return self.answer(["$old": 90, "$young": 60])
        }, isCalm: { isCalm })
        times.took(page)
        await times.load(page)
        XCTAssertEqual(order(page, newest), ["$young", "$old"])
        XCTAssertFalse(times.isMissing(page))
        isCalm = true
        XCTAssertTrue(times.learn())
        XCTAssertEqual(order(page, newest), ["$old", "$young"])
        XCTAssertEqual(asked, 1)
    }

    /// The list loads from the top again and names a reply the app has not seen: it is the newest.
    func testANewerReplyWithoutItsTimeIsStillTheNewest() {
        let newest = ChatThreadNewest()
        newest.take([.set(index: 0, value: item("$a", event("$a8", 80)))])
        let again = item("$a", event("$a9", 0))
        XCTAssertEqual(newest.corrected(again).latestEvent?.eventId, "$a9")
        newest.learn { _, reply in reply == "$a9" ? self.at(90) : nil }
        XCTAssertEqual(newest.date(again), at(90))
        XCTAssertTrue(newest.undated.isEmpty)
    }

    /// While its time is not known: an old reply that loads with the room does not pass it, and one
    /// written after the list came does.
    func testWhatComesWhileTheTimeIsNotKnown() {
        let newest = ChatThreadNewest(now: { self.at(100) })
        let listed = item("$a", event("$a9", 10), began: 10)
        newest.take(listed)
        let old = item("$a", event("$a5", 50), began: 10)
        XCTAssertEqual(newest.corrected(old).latestEvent?.eventId, "$a9")
        newest.learn { _, _ in self.at(40) }
        XCTAssertEqual(newest.corrected(old).latestEvent?.eventId, "$a5", "the time once known counts, not the guess")

        let other = ChatThreadNewest(now: { self.at(100) })
        other.take(listed)
        XCTAssertEqual(other.corrected(item("$a", event("$a10", 110), began: 10)).latestEvent?.eventId, "$a10")
        XCTAssertTrue(other.undated.isEmpty, "nothing to ask for")
    }

    func testAThreadWithoutRepliesStaysAsItIs() {
        XCTAssertNil(ChatThreadNewest().corrected(item("$a", nil)).latestEvent)
    }

    /// Every deleted reply the marks know of, and no other post.
    func testDeletedRepliesOfARoom() {
        func post(_ id: String, root: String?, deleted: Bool) -> ChatNews.Post {
            .init(id: id, sender: "@anna:example.org", date: .now, root: root, isDeleted: deleted)
        }
        let room = ChatNews.Room(id: "!r", posts: [post("$p", root: nil, deleted: true)],
                                 threads: [.init(root: "$a", replies: [post("$a1", root: "$a", deleted: false), post("$a2", root: "$a", deleted: true)])],
                                 joined: nil)
        XCTAssertEqual(ChatNewsStore.deletedReplies(room), ["$a2"])
    }
}
