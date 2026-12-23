import IBChatKit
import XCTest

/// From when, and for which posts, being on screen means read (ios#551).
final class ChatVisitTests: XCTestCase {
    private let screen: ClosedRange<CGFloat> = 100...700

    /// Posts of 100 points, `newest` with its end at `end`, the older ones above it.
    private func rows(newest: Int, end: CGFloat = 700, count: Int = 6) -> [ChatVisitRule.Row] {
        (0..<count).map { .init(id: "$\(newest - $0)", bottom: end - CGFloat($0) * 100) }
    }

    private func ids(_ range: ClosedRange<Int>) -> Set<String> { Set(range.map { "$\($0)" }) }

    func testOpenedAtTheEndEverythingOnScreenIsRead() {
        var visit = ChatVisitRule()
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"),
                       .init(seen: ["$40", "$39", "$38", "$37", "$36", "$35"], reads: "$40"))
    }

    // C22
    func testNothingIsReadBeforeThePlaceIsReached() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init())
        visit.landed(on: "$7")
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init(), "another post's landing")
        visit.landed(on: "$5")
        XCTAssertEqual(visit.look(rows: rows(newest: 9), visible: screen, newest: "$40").reads, "$9")
    }

    func testScrollingOnTheWayReadsNothingEither() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init())
    }

    // C23
    func testWithoutAPlaceTheEndReadsOnlyOnceTheReaderCameThereThemselves() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.gaveUp()
        XCTAssertEqual(visit.arrival, .fallback)
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads)
        visit.scrolled()
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: "$40").reads)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40")
        XCTAssertEqual(visit.arrival, .readPosition, "the way to the first new post has nothing more to show")
    }

    // C26
    func testASearchHitReadsNothingUntilTheEnd() {
        var visit = ChatVisitRule()
        visit.goes(to: "$20", as: .search)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init(), "the list has not moved yet")
        visit.landed(on: "$20")
        let look = visit.look(rows: rows(newest: 22), visible: screen, newest: "$40")
        XCTAssertNil(look.reads)
        XCTAssertEqual(look.seen.first, "$22", "seen, so what is new lights up")
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40")
        XCTAssertEqual(visit.look(rows: rows(newest: 41), visible: screen, newest: "$42").reads, "$41", "after the end, a visit like any other")
    }

    // C27
    func testFromANotificationItIsReadUpToWhatShows() {
        var visit = ChatVisitRule(arrival: .notification, target: "$20")
        visit.landed(on: "$20")
        XCTAssertEqual(visit.look(rows: rows(newest: 22), visible: screen, newest: "$40").reads, "$22")
    }

    // C32
    func testAPostTallerThanTheScreenIsReadWithItsEnd() {
        var visit = ChatVisitRule()
        let tall = [ChatVisitRule.Row(id: "$9", bottom: 1_400), .init(id: "$8", bottom: 200)]
        XCTAssertEqual(visit.look(rows: tall, visible: screen, newest: "$9"), .init(seen: ["$8"], reads: "$8"))
        XCTAssertEqual(visit.look(rows: [.init(id: "$9", bottom: 690)], visible: screen, newest: "$9").reads, "$9")
        XCTAssertNil(visit.look(rows: [.init(id: "$7", bottom: 60)], visible: screen, newest: "$9").reads, "under the bar at the top")
    }

    func testAPostWithItsEndUnderTheComposerIsNotSeen() {
        var visit = ChatVisitRule()
        XCTAssertEqual(visit.look(rows: rows(newest: 40, end: 760), visible: screen, newest: "$40").reads, "$39")
    }

    // A gap in the sync, or a jump into older messages: the list swaps its posts first and finds
    // its place after that. What shows in between nobody asked to see.
    func testASwappedTimelineReadsNothingUntilItsPlaceIsReached() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        visit.goes(to: "$10", as: .notification)
        visit.timeline(holds: ids(1...30), isSwapping: true)
        XCTAssertEqual(visit.look(rows: rows(newest: 30), visible: screen, newest: nil), .init(), "between the swap and the landing")
        visit.landed(on: "$10")
        XCTAssertEqual(visit.look(rows: rows(newest: 12), visible: screen, newest: nil).reads, "$12")
    }

    func testAGapInTheMiddleOfTheListTakesThePlaceAway() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 20), visible: screen, newest: "$40")
        visit.timeline(holds: ids(81...100), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 90), visible: screen, newest: "$100"), .init())
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 92), visible: screen, newest: "$100").reads, "$92", "the reader moves on from here")
    }

    func testAGapWhileAtTheEndStaysAtTheEnd() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 20), visible: screen, newest: "$20")
        visit.timeline(holds: ids(81...100), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100").reads, "$100")
    }

    func testBackToTheLiveTimelineItsEndIsThePlace() {
        var visit = ChatVisitRule(arrival: .search, target: "$10")
        visit.landed(on: "$10")
        _ = visit.look(rows: rows(newest: 12), visible: screen, newest: nil)
        visit.timeline(holds: ids(60...100), isSwapping: true)
        XCTAssertEqual(visit.look(rows: rows(newest: 80), visible: screen, newest: "$100"), .init())
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100").reads, "$100")
    }

    /// Older messages load while the visit is open: the place and what was seen stay.
    func testOlderPostsArrivingAboveChangeNothing() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$35")
        visit.timeline(holds: ids(30...40), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init())
        visit.landed(on: "$35")
        XCTAssertEqual(visit.look(rows: rows(newest: 38), visible: screen, newest: "$40").reads, "$38")
        visit.timeline(holds: ids(1...40), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 38), visible: screen, newest: "$40").reads, "$38")
    }

    func testOlderPostsArrivingBeforeTheLandingDoNotEndTheWay() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.timeline(holds: ids(30...40), isSwapping: false)
        visit.timeline(holds: ids(5...40), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init())
    }
}
