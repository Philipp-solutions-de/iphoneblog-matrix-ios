import IBChatKit
import XCTest

/// Which replies a thread's own copy lacks, and where they go (hub#203).
final class ChatMissingRepliesTests: XCTestCase {
    private typealias Rule = ChatMissingRepliesRule
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Minute `minute` of day `day`.
    private func at(_ minute: Int, day: Int = 0) -> Date { Date(timeIntervalSince1970: TimeInterval(day * 86400 + minute * 60)) }
    private func event(_ id: String?, _ minute: Int, day: Int = 0) -> Rule.Row { .event(id: id, date: at(minute, day: day)) }
    private func known(_ id: String, _ minute: Int, isOwn: Bool = false) -> Rule.Known { .init(id: id, date: at(minute), isOwn: isOwn) }

    private func missing(_ known: [Rule.Known], _ own: [Rule.Row]) -> [String] { Rule.missing(known, in: own, root: "$root").map(\.id) }
    private func merged(_ own: [Rule.Row], _ missing: [Date]) -> [Rule.Pick] { Rule.merged(own: own, missing: missing, calendar: calendar) }

    func testTheNewestReplyIsMissingThoughTheThreadLooksComplete() {
        XCTAssertEqual(missing([known("$1", 1), known("$2", 2)], [.line, event("$root", 0), event("$1", 1)]), ["$2"])
    }

    func testAHoleInTheMiddleIsFoundToo() {
        let all = (1...4).map { known("$\($0)", $0) }
        XCTAssertEqual(missing(all, [event("$root", 0), event("$1", 1), event("$4", 4)]), ["$3", "$2"])
    }

    func testOlderRepliesComeByScrollingBack() {
        let all = (1...4).map { known("$\($0)", $0) }
        XCTAssertEqual(missing(all, [event("$3", 3)]), ["$4"], "without the root there is more to load")
    }

    func testAThreadStillLoadingLacksNothing() {
        XCTAssertEqual(missing([known("$1", 1)], []), [])
        XCTAssertEqual(missing([known("$1", 1)], [.line]), [])
    }

    func testAnOwnReplyOnItsWayIsNotMissing() {
        let own = [event("$root", 0), event(nil, 2)]
        XCTAssertEqual(missing([known("$2", 2, isOwn: true)], own), [])
        XCTAssertEqual(missing([known("$2", 2)], own), ["$2"])
    }

    func testNothingMissingChangesNothing() {
        XCTAssertEqual(merged([.line, event("$root", 0)], []), [.own(0), .own(1)])
    }

    func testAMissingReplyGoesToTheEndOfItsDay() {
        XCTAssertEqual(merged([.line, event("$root", 0), event("$1", 1)], [at(2)]), [.own(0), .own(1), .own(2), .missing(0)])
    }

    func testAMissingReplyOfANewDayBringsItsDateLine() {
        XCTAssertEqual(merged([.line, event("$root", 0)], [at(1, day: 1), at(2, day: 1)]),
                       [.own(0), .own(1), .dateLine(0), .missing(0), .missing(1)])
    }

    func testMissingRepliesStandOnTheirOwnSideOfADateLine() {
        let own: [Rule.Row] = [.line, event("$root", 0), .line, event("$1", 9, day: 1)]
        XCTAssertEqual(merged(own, [at(5)]), [.own(0), .own(1), .missing(0), .own(2), .own(3)], "the day before")
        XCTAssertEqual(merged(own, [at(5, day: 1)]), [.own(0), .own(1), .own(2), .missing(0), .own(3)], "the same day")
        XCTAssertEqual(merged([.line, event("$root", 0), .line, event("$1", 9, day: 2)], [at(5, day: 1)]),
                       [.own(0), .own(1), .dateLine(0), .missing(0), .own(2), .own(3)], "a day of its own")
    }

    func testTheOrderIsByTimeWhateverOrderTheyLoadedIn() {
        XCTAssertEqual(merged([.line, event("$root", 0), event("$3", 3)], [at(4), at(2)]),
                       [.own(0), .own(1), .missing(1), .own(2), .missing(0)])
    }

    // MARK: The search through a long thread

    /// A thread of `count` replies, one a minute, loaded around `start` and on from there.
    @MainActor
    private func search(for wanted: [Int], in count: Int, from start: Int, answers: Bool = true) async -> (found: Rule.Found, loaded: ClosedRange<Int>) {
        var loaded = start...start
        let found = await Rule.search(pages: 20) {
            wanted.filter { !loaded.contains($0) }.map { self.at($0) }
        } newest: {
            self.at(loaded.upperBound)
        } isAtEnd: { direction in
            direction == .forwards ? loaded.upperBound == count : loaded.lowerBound == 1
        } load: { direction in
            guard answers else { return false }
            loaded = direction == .forwards ? loaded.lowerBound...min(count, loaded.upperBound + 50) : max(1, loaded.lowerBound - 50)...loaded.upperBound
            return true
        }
        return (found, loaded)
    }

    func testTheSearchGoesBothWaysFromAReply() async {
        let result = await search(for: [10, 290], in: 300, from: 200)
        XCTAssertEqual(result.found, .all)
    }

    /// The pages ran out, not the thread: that says nothing about the reply.
    func testAReplyFurtherBackThanTheSearchGoesIsNotGivenUp() async {
        let result = await search(for: [5], in: 3000, from: 3000)
        XCTAssertEqual(result.found, .notYet)
        XCTAssertGreaterThan(result.loaded.lowerBound, 5)
    }

    func testAReplyFoundWithTheLastPageIsFound() async {
        let result = await search(for: [2000], in: 3000, from: 3000)
        XCTAssertEqual(result.found, .all)
    }

    /// Nothing is left to load where it would be: it has no row.
    func testOnlyTheThreadsEndSaysAReplyHasNoRow() async {
        let after = await search(for: [400], in: 300, from: 200)
        XCTAssertEqual(after.found, .noRowForTheRest)
        XCTAssertEqual(after.loaded, 200...300, "it looked where the reply cannot be")
    }

    func testARequestWithoutAnAnswerSaysNothing() async {
        let result = await search(for: [10], in: 300, from: 200, answers: false)
        XCTAssertEqual(result.found, .noAnswer)
    }

    // MARK: What may be read before the server has named the replies

    /// The line about missing replies stands above the first one after the gap (ios#640).
    func testTheLineStandsAtTheGap() {
        let rows = [reply("root", 1), .line, reply("a", 2), .line, reply("c", 4), reply("d", 5), reply(nil, 6)]
        let date = { Date(timeIntervalSince1970: $0) }
        XCTAssertNil(Rule.afterGap(rows, root: "root", unknownBefore: nil, missing: []), "nothing is missing")
        XCTAssertEqual(Rule.afterGap(rows, root: "root", unknownBefore: "c", missing: []), "c")
        XCTAssertEqual(Rule.afterGap(rows, root: "root", unknownBefore: nil, missing: [date(4.5), date(3)]), "c", "the oldest gap")
        XCTAssertEqual(Rule.afterGap(rows, root: "root", unknownBefore: "d", missing: [date(1.5)]), "a", "the upper one of two")
        // The first message is no reply, and one on its way has no place yet.
        XCTAssertEqual(Rule.afterGap(rows, root: "root", unknownBefore: nil, missing: [date(0)]), "a")
        XCTAssertNil(Rule.afterGap(rows, root: "root", unknownBefore: nil, missing: [date(5.5)]), "nothing sent stands after it")
    }

    func testTheServersCountSaysWhetherRepliesAreMissing() {
        func isShort(_ shown: Int, newest: TimeInterval = 9, root: Bool = true, counted: Int?, latest: TimeInterval = 9, short: Bool = false) -> Bool? {
            Rule.isShort(shown: shown, newest: Date(timeIntervalSince1970: newest), hasRoot: root,
                         counted: counted.map { .init(replies: $0, latest: Date(timeIntervalSince1970: latest), isShort: short) })
        }
        XCTAssertNil(isShort(2, counted: nil), "not counted")
        XCTAssertEqual(isShort(2, counted: 81), true)
        XCTAssertEqual(isShort(2, counted: 2), false, "one new reply, and it is here")
        XCTAssertNil(isShort(20, root: false, counted: 200), "older ones come by scrolling back")
        XCTAssertEqual(isShort(20, root: false, counted: 200, short: true), true)
        XCTAssertNil(isShort(20, root: false, counted: 5, latest: 3), "counted before they came")
        XCTAssertEqual(isShort(200, root: false, counted: 200, short: true), false, "all of them are here by now")
    }

    private func hold(_ isIncomplete: Bool = true, reachedEnd: Bool = false, hasFailed: Bool = false, waited: Int = 1) -> ChatMissingRepliesRule.Hold {
        ChatMissingRepliesRule.hold(isIncomplete: isIncomplete, reachedEnd: reachedEnd, hasFailed: hasFailed, waited: .seconds(waited))
    }

    func testAThreadWithoutAGapIsNeverHeld() {
        XCTAssertEqual(hold(false), .no)
        XCTAssertEqual(hold(false, hasFailed: true, waited: 60), .no)
    }

    func testFilledInRepliesWaitForTheAnswerButNotForEver() {
        XCTAssertEqual(hold(), .wait)
        XCTAssertEqual(hold(hasFailed: true), .cannotTell)
        XCTAssertEqual(hold(waited: 21), .cannotTell)
    }

    /// Read up to 2, as in the app: a time later than the last read one is new.
    private func startsAmongNew(_ rows: [ChatMissingRepliesRule.Row]) -> Bool {
        ChatMissingRepliesRule.startsAmongNew(rows, root: "root") { $0 <= Date(timeIntervalSince1970: 2) }
    }

    private func reply(_ id: String?, _ time: TimeInterval) -> ChatMissingRepliesRule.Row {
        .event(id: id, date: Date(timeIntervalSince1970: time))
    }

    func testOnlyTheLastOfManyNewRepliesMayHideOthers() {
        XCTAssertTrue(startsAmongNew([.line, reply("60", 60), reply("61", 61)]))
    }

    func testACopyThatHoldsAReadReplyGoesOnWithoutAGap() {
        XCTAssertFalse(startsAmongNew([reply("2", 2), .line, reply("3", 3), reply("4", 4)]))
    }

    /// None of it is read, and nothing can lie before the first message.
    func testACopyFromTheThreadsStartHasNoGap() {
        XCTAssertFalse(startsAmongNew([reply("root", 3), reply("4", 4)]))
    }

    func testAnEmptyCopyAndAMessageOnItsWayAreNoNewReplies() {
        XCTAssertFalse(startsAmongNew([]))
        XCTAssertFalse(startsAmongNew([.line, reply(nil, 5)]))
    }

    func testTheReaderAtTheEndIsNotHeld() {
        XCTAssertEqual(hold(reachedEnd: true), .no)
        XCTAssertEqual(hold(reachedEnd: true, hasFailed: true), .no)
    }
}
