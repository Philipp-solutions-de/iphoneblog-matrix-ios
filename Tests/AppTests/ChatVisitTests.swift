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

    /// The place was not found in time, and then everything new stands on the screen: it is seen like
    /// anywhere else (C31). It had lit up and stayed new until the reader moved the list.
    func testWithoutAPlaceAnEndThatShowsAllThatIsNewIsRead() {
        var visit = ChatVisitRule(arrival: .fallback)
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "the marks do not know yet")
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40", firstNew: "$30").reads, "it stands above the screen")
        XCTAssertEqual(visit.arrival, .fallback)
        let look = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40", firstNew: "$38")
        XCTAssertEqual(look.reads, "$40")
        XCTAssertEqual(look.startsAt, "$38", "the line goes above it")
        XCTAssertEqual(visit.arrival, .readPosition, "no way to it to offer any more")
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40", firstNew: "$38").startsAt, "once")
    }

    func testWithoutAPlaceTheFirstNewPostAloneIsNotTheEnd() {
        var visit = ChatVisitRule(arrival: .fallback)
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: "$40", firstNew: "$28").reads, "more is new below")
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: nil, firstNew: "$28").reads, "the end is not loaded")
        XCTAssertEqual(visit.arrival, .fallback)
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

    func testAGapWithNothingNewWhileAtTheEndStaysAtTheEnd() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 20), visible: screen, newest: "$20")
        visit.timeline(holds: ids(81...100), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100").reads, "$100")
    }

    /// The timeline around a post becomes the live one again once its end is reached, just after the
    /// landing: the list still shows the post, so it stands where it was to go (C27).
    func testATimelineSwappedAfterTheLandingReadsWhereThePostStillShows() {
        var visit = ChatVisitRule(arrival: .notification, target: "$10")
        visit.timeline(holds: ids(1...12), isSwapping: true)
        visit.landed(on: "$10")
        XCTAssertEqual(visit.look(rows: rows(newest: 11), visible: screen, newest: nil).reads, "$11")
        visit.timeline(holds: ids(1...13), isSwapping: true)
        XCTAssertEqual(visit.look(rows: rows(newest: 12), visible: screen, newest: nil).reads, "$12")
    }

    /// With that post out of sight the list may be anywhere.
    func testATimelineSwappedAfterTheLandingReadsNothingWithoutThePost() {
        var visit = ChatVisitRule(arrival: .notification, target: "$10")
        visit.landed(on: "$10")
        visit.timeline(holds: ids(1...40), isSwapping: true)
        XCTAssertEqual(visit.look(rows: rows(newest: 30), visible: screen, newest: nil), .init())
    }

    /// The same swap can come before anyone has told of the landing. What the screen shows counts:
    /// it had waited for a post in plain sight, and read nothing (C27).
    func testAPostInSightIsReachedThoughNobodyToldOfTheLanding() {
        var visit = ChatVisitRule(arrival: .notification, target: "$10")
        visit.timeline(holds: ids(1...12), isSwapping: true)
        visit.stands(at: rows(newest: 30), visible: screen)
        XCTAssertEqual(visit.target, "$10", "it is not in sight yet")
        visit.stands(at: rows(newest: 10, end: 750), visible: screen)
        XCTAssertEqual(visit.target, "$10", "its end is under the composer")
        visit.stands(at: rows(newest: 12), visible: screen)
        XCTAssertNil(visit.target)
        XCTAssertEqual(visit.look(rows: rows(newest: 12), visible: screen, newest: "$12").reads, "$12")
    }

    /// A timeline can be empty for a moment while it is built again. That is no gap: with the posts
    /// back, the list stands where the reader had it.
    func testATimelineEmptyForAMomentKeepsThePlace() {
        var visit = ChatVisitRule()
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 20), visible: screen, newest: "$40").reads, "$20")
        visit.timeline(holds: [], isSwapping: false)
        XCTAssertEqual(visit.look(rows: [], visible: screen, newest: nil), .init())
        visit.timeline(holds: ids(1...40), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 21), visible: screen, newest: "$40").reads, "$21")
    }

    /// Nor does that moment hide a gap: other posts came back than the ones on screen before.
    func testAGapBehindAnEmptyMomentStillTakesThePlaceAway() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 20), visible: screen, newest: "$40")
        visit.timeline(holds: [], isSwapping: false)
        XCTAssertEqual(visit.look(rows: [], visible: screen, newest: "$40"), .init())
        visit.timeline(holds: ids(81...100), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 90), visible: screen, newest: "$100"), .init())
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

    // MARK: The place it opened at (C19)

    /// However far the rows move while they are measured, the list still stands where it opened.
    func testItStandsWhereItOpenedUntilTheReaderMoves() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        XCTAssertFalse(visit.isWhereItOpened, "on its way")
        visit.leaves() // a list that has no place yet shows its end first
        visit.placed()
        visit.landed(on: "$5")
        XCTAssertTrue(visit.isWhereItOpened)
        visit.timeline(holds: ids(1...40), isSwapping: false)
        _ = visit.look(rows: rows(newest: 11), visible: screen, newest: "$40")
        XCTAssertTrue(visit.isWhereItOpened, "older posts came")
        visit.scrolled()
        XCTAssertFalse(visit.isWhereItOpened, "a finger moved it")
    }

    /// "Zum Ende springen", a tap on the status bar, a jump to another post.
    func testAWayTheReaderAskedForIsNotTakenBack() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.placed()
        visit.landed(on: "$5")
        visit.leaves()
        XCTAssertFalse(visit.isWhereItOpened)

        // Between the place and the first look, which only then calls it landed.
        var early = ChatVisitRule(arrival: .readPosition, target: "$5")
        early.placed()
        early.leaves()
        early.landed(on: "$5")
        XCTAssertFalse(early.isWhereItOpened)

        early.goes(to: "$9", as: .readPosition)
        early.placed()
        early.landed(on: "$9")
        XCTAssertTrue(early.isWhereItOpened, "asked to go to the first new post again")
    }

    // MARK: The reader goes to the end before the landing was noted (C28, C30)

    /// The room stood at its first new post and nobody had told of it yet when the reader tapped
    /// "Zum Ende springen": the newest was on screen and stayed unread for 20 s.
    func testTheEndTheReaderAskedForIsReadThoughNobodyToldOfTheLanding() {
        for arrival in [ChatNews.Arrival.readPosition, .notification, .search] {
            var visit = ChatVisitRule(arrival: arrival, target: "$5")
            visit.goesToEnd()
            XCTAssertNil(visit.target)
            XCTAssertFalse(visit.isWhereItOpened)
            XCTAssertEqual(visit.look(rows: rows(newest: 22), visible: screen, newest: "$40"), .init(), "on the way")
            visit.timeline(holds: ids(1...40), isSwapping: true)
            XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40", "\(arrival)")
            XCTAssertEqual(visit.arrival, .readPosition, "nothing is lost: no way back to offer")
        }
    }

    /// The word of the old landing can still come.
    func testALateLandingDoesNotTakeTheEndBack() {
        for isNoted in [false, true] {
            var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
            if isNoted { visit.landed(on: "$5") }
            visit.goesToEnd()
            visit.landed(on: "$5")
            XCTAssertEqual(visit.look(rows: rows(newest: 22), visible: screen, newest: "$40"), .init(), "still on the way")
            XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40")
            // From there a tap on a quote of that same post is a jump like any other.
            visit.timeline(holds: ids(1...20), isSwapping: true)
            visit.landed(on: "$5")
            XCTAssertEqual(visit.look(rows: rows(newest: 9), visible: screen, newest: nil).reads, "$9")
        }
    }

    /// On the way the reader can still want something else.
    func testOnTheWayToTheEndTheReaderCanStopOrGoElsewhere() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.goesToEnd()
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 22), visible: screen, newest: "$40").reads, "$22", "a finger stopped it here")

        visit.goesToEnd()
        visit.goes(to: "$5", as: .readPosition)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init(), "back to the first new post")
        visit.landed(on: "$5")
        XCTAssertEqual(visit.look(rows: rows(newest: 9), visible: screen, newest: "$40").reads, "$9")
    }

    /// The same with a finger: it starts where the post stands, so the list has arrived.
    func testAFingerThatStartsAtThePlaceReadsTheEnd() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.scrolled(from: rows(newest: 9), visible: screen)
        XCTAssertNil(visit.target)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40")
    }

    /// The list only passes its end while it loads: nobody asked for it (C22, C23).
    func testTheEndPassedWhileLoadingIsNotRead() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.leaves() // the list shows its end first
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init())
        visit.scrolled(from: rows(newest: 40), visible: screen)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40"), .init(), "a touch there is no way to the end")
        XCTAssertEqual(visit.target, "$5")
    }

    // MARK: More came than fits (C34, C36)

    /// The list stood at its end and stayed there while the app was away or a gap closed: the
    /// newest post is on screen, and nobody saw those above it.
    func testMoreThanFitsAtTheEndGoesToTheFirstNewPost() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        let back = visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41")
        XCTAssertEqual(back, .init(goesTo: "$41"), "60 posts came, six are on screen")
        XCTAssertEqual(visit.arrival, .readPosition)
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41"), .init(), "on its way")
        visit.landed(on: "$41")
        XCTAssertEqual(visit.look(rows: rows(newest: 46), visible: screen, newest: "$100", firstNew: "$41").reads, "$46")
        // The reader goes to the end: that reads everything (C30).
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$47").reads, "$100")
    }

    func testAfterAGapAtTheEndItGoesToTheFirstNewPostToo() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 20), visible: screen, newest: "$20")
        visit.timeline(holds: ids(81...100), isSwapping: false)
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$21").goesTo, "$21")
    }

    func testNewsThatFitsAtTheEndIsReadWithoutAJump() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        XCTAssertEqual(visit.look(rows: rows(newest: 43), visible: screen, newest: "$43", firstNew: "$41"),
                       .init(seen: ["$43", "$42", "$41", "$40", "$39", "$38"], reads: "$43"))
    }

    /// The marks hear of a reading a moment later: until then they still name what was just read.
    func testReachingTheEndIsNotUndoneByMarksThatLagBehind() {
        var visit = ChatVisitRule()
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41").reads, "$100")
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41").reads, "$100")
        XCTAssertEqual(visit.readAtEnd, "$100")
    }

    /// The reader's own post reads what stands before it, so nothing is new.
    func testTheReadersOwnPostAsTheNewestIsNoReasonToGoBack() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: nil).reads, "$100")
    }

    /// Coming to the end by hand is not standing there; nor is a room that opened there for want
    /// of a place, where the button leads to the news (C23).
    func testOnlyAListThatStoodAtTheEndGoesBack() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41").reads, "$100")

        var lost = ChatVisitRule(arrival: .fallback)
        for _ in 0..<2 {
            let look = lost.look(rows: rows(newest: 40), visible: screen, newest: "$40", firstNew: "$5")
            XCTAssertNil(look.goesTo)
            XCTAssertNil(look.reads)
        }
    }

    // MARK: How long a room waits

    /// A dead network: a request that never answers holds nothing up.
    @MainActor
    func testARequestThatNeverAnswersDoesNotHoldTheRoom() async {
        func opens(known: String?, refresh: @escaping @MainActor @Sendable () async -> Void, ask: @escaping @MainActor @Sendable () async -> String) async -> String?? {
            var start: String??
            let isOpen = expectation(description: "open")
            Task {
                start = .some(await ChatOpeningWait.start(quick: .milliseconds(100), limit: .milliseconds(300), refresh: refresh,
                                                          known: { known }, ask: ask))
                isOpen.fulfill()
            }
            await fulfillment(of: [isOpen], timeout: 3)
            return start
        }
        let never: @MainActor @Sendable () async -> Void = { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
        let atKnown = await opens(known: "$5", refresh: never, ask: { "$6" })
        XCTAssertEqual(atKnown, .some("$5"), "the marks know the first new post")
        let asked = await opens(known: nil, refresh: never, ask: { "$6" })
        XCTAssertEqual(asked, .some("$6"))
        let nothing = await opens(known: nil, refresh: { }, ask: { await never(); return "$6" })
        XCTAssertEqual(nothing, .some(nil), "no answer: at the end, reading nothing")
    }

    /// Another screen can cover the room for longer than the first tries last.
    func testACoveredListIsLookedAtAgainWhenItShows() {
        XCTAssertEqual(ChatOpeningWait.pause(round: 0, isInWindow: false), .milliseconds(200))
        XCTAssertEqual(ChatOpeningWait.pause(round: 5_000, isInWindow: true), .seconds(1), "still there, under something")
        XCTAssertNil(ChatOpeningWait.pause(round: 150, isInWindow: false), "gone; its return starts a new look")
    }

    // MARK: Coming back (C36)

    func testWhatCameMeanwhileIsWaitedForBeforeAnythingIsSeen() {
        var catchUp = ChatCatchUp()
        let start = ContinuousClock.now
        XCTAssertFalse(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start), "in front all the time: the list may lack a post")
        XCTAssertTrue(catchUp.isWaiting(isBehind: true, holdsNewest: true, now: start), "the marks do not know yet what came")
        XCTAssertTrue(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start + .seconds(1)), "they do, the list has only a part")
        XCTAssertFalse(catchUp.isWaiting(isBehind: false, holdsNewest: true, now: start + .seconds(2)))
        XCTAssertFalse(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start + .seconds(3)), "over until the next time")
    }

    func testWaitingForWhatCameEnds() {
        var catchUp = ChatCatchUp()
        let start = ContinuousClock.now
        XCTAssertTrue(catchUp.isWaiting(isBehind: true, holdsNewest: false, now: start))
        XCTAssertTrue(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start + .seconds(9)))
        XCTAssertFalse(catchUp.isWaiting(isBehind: true, holdsNewest: false, now: start + .seconds(10)), "no network, or a post the list never shows")
        XCTAssertFalse(catchUp.isWaiting(isBehind: true, holdsNewest: false, now: start + .seconds(11)), "said once per return")
        XCTAssertFalse(catchUp.isWaiting(isBehind: false, holdsNewest: true, now: start + .seconds(12)))
        XCTAssertTrue(catchUp.isWaiting(isBehind: true, holdsNewest: true, now: start + .seconds(60)), "away once more")
    }
}
