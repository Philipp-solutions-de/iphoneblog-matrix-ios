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

    // MARK: A thread's first post (C14, ios#668)

    func testAThreadsFirstPostOnScreenIsReadWithItsNewestReply() {
        var visit = ChatVisitRule()
        let look = visit.look(rows: rows(newest: 12, count: 3), visible: screen, newest: "$12")
        XCTAssertEqual(look.postsRead(inThread: "$10"), ["$12", "$10"])
        XCTAssertEqual(look.postsRead(inThread: nil), ["$12"], "a room's own posts")
        var alone = ChatVisitRule()
        XCTAssertEqual(alone.look(rows: rows(newest: 10, count: 1), visible: screen, newest: "$10").postsRead(inThread: "$10"), ["$10"], "once")
    }

    func testAThreadsFirstPostThatIsNotOnScreenIsNotRead() {
        var visit = ChatVisitRule()
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").postsRead(inThread: "$10"), ["$40"], "far above")
        var under = ChatVisitRule()
        XCTAssertEqual(under.look(rows: rows(newest: 12, end: 250, count: 3), visible: screen, newest: "$12").postsRead(inThread: "$10"), ["$12"],
                       "its end is under the bar")
    }

    /// C23, C26: where a look reads nothing, it does not read the first post either.
    func testWhereNothingMayBeReadAThreadsFirstPostIsNotReadEither() {
        // At the end without its place, and at a search hit with more replies below.
        for (arrival, newest) in [(ChatNews.Arrival.fallback, "$12"), (.search, "$40")] {
            var visit = ChatVisitRule(arrival: arrival)
            let look = visit.look(rows: rows(newest: 12, count: 3), visible: screen, newest: newest)
            XCTAssertEqual(look.seen, ["$12", "$11", "$10"])
            XCTAssertEqual(look.postsRead(inThread: "$10"), [], "\(arrival)")
        }
        var visit = ChatVisitRule(arrival: .readPosition, target: "$11")
        XCTAssertEqual(visit.look(rows: rows(newest: 12, count: 3), visible: screen, newest: "$12").postsRead(inThread: "$10"), [], "still on its way")
    }

    /// C27: opened from a reply's notification.
    func testFromANotificationTheFirstPostOnScreenIsReadToo() {
        var visit = ChatVisitRule(arrival: .notification, target: "$12")
        visit.landed(on: "$12")
        XCTAssertEqual(visit.look(rows: rows(newest: 12, count: 3), visible: screen, newest: "$12").postsRead(inThread: "$10"), ["$12", "$10"])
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
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: "$40", firstNew: "$28").reads, "replies are missing")
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: nil, firstNew: "$28", lacksNothing: true).reads, "the end is not loaded")
        XCTAssertEqual(visit.arrival, .fallback)
    }

    /// By hand to where the button leads: from there on it reads the same way (hub#203, B22).
    func testScrolledUpToTheFirstNewPostWhatShowsIsRead() {
        var visit = ChatVisitRule(arrival: .fallback)
        touch(&visit, end: "$40")
        leaveEnd(&visit)
        XCTAssertNil(visit.look(rows: rows(newest: 34), visible: screen, newest: "$40", firstNew: "$28", lacksNothing: true).reads, "it stands above the screen")
        let look = visit.look(rows: rows(newest: 30), visible: screen, newest: "$40", firstNew: "$28", lacksNothing: true)
        XCTAssertEqual(look.reads, "$30")
        XCTAssertEqual(look.startsAt, "$28", "the line goes above it")
        XCTAssertEqual(visit.arrival, .readPosition, "no way to it to offer any more")
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 34), visible: screen, newest: "$40", firstNew: "$31", lacksNothing: true).reads, "$34")

        var found = ChatVisitRule(arrival: .search)
        XCTAssertNil(found.look(rows: rows(newest: 30), visible: screen, newest: "$40", firstNew: "$28", lacksNothing: true).reads, "a search result (C26)")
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
        visit.leaves() // a list that has no place yet shows its end first
        XCTAssertFalse(visit.staysAt("$5"), "on its way")
        visit.placed()
        XCTAssertTrue(visit.staysAt("$5"), "put there, and the landing not told yet")
        XCTAssertFalse(visit.staysAt("$4"), "it goes to another post")
        visit.landed(on: "$5")
        XCTAssertTrue(visit.staysAt("$5"))
        visit.timeline(holds: ids(1...40), isSwapping: false)
        _ = visit.look(rows: rows(newest: 11), visible: screen, newest: "$40")
        XCTAssertTrue(visit.staysAt("$5"), "older posts came")
        visit.scrolled()
        XCTAssertFalse(visit.staysAt("$5"), "a finger moved it")
    }

    /// "Zum Ende springen", a tap on the status bar, a jump to another post.
    func testAWayTheReaderAskedForIsNotTakenBack() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.placed()
        visit.landed(on: "$5")
        visit.leaves()
        XCTAssertFalse(visit.staysAt("$5"))

        // Between the place and the first look, which only then calls it landed.
        var early = ChatVisitRule(arrival: .readPosition, target: "$5")
        early.placed()
        early.leaves()
        early.landed(on: "$5")
        XCTAssertFalse(early.staysAt("$5"))

        early.goes(to: "$9", as: .readPosition)
        early.placed()
        early.landed(on: "$9")
        XCTAssertTrue(early.staysAt("$9"), "asked to go to the first new post again")
    }

    // MARK: The reader goes to the end before the landing was noted (C28, C30)

    /// The room stood at its first new post and nobody had told of it yet when the reader tapped
    /// "Zum Ende springen": the newest was on screen and stayed unread for 20 s.
    func testTheEndTheReaderAskedForIsReadThoughNobodyToldOfTheLanding() {
        for arrival in [ChatNews.Arrival.readPosition, .notification, .search] {
            var visit = ChatVisitRule(arrival: arrival, target: "$5")
            visit.goesToEnd()
            XCTAssertNil(visit.target)
            XCTAssertFalse(visit.staysAt("$5"))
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
        touch(&visit, end: "$100")
        leaveEnd(&visit)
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
        touch(&visit, end: "$40")
        leaveEnd(&visit)
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41").reads, "$100")

        var lost = ChatVisitRule(arrival: .fallback)
        for _ in 0..<2 {
            let look = lost.look(rows: rows(newest: 40), visible: screen, newest: "$40", firstNew: "$5")
            XCTAssertNil(look.goesTo)
            XCTAssertNil(look.reads)
        }
    }

    /// The list was in the reader's hand when 60 posts came: it stays, and they stay new (ios#583).
    func testATugWhileMoreComeThanFitReadsNothing() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        for _ in 0..<2 {
            touch(&visit, end: "$40")
            XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41"),
                           .init(seen: ["$100", "$99", "$98", "$97", "$96", "$95"]))
        }
        XCTAssertEqual(visit.arrival, .fallback, "Zum ersten Neuen shows")
        touch(&visit, end: "$100")
        leaveEnd(&visit)
        XCTAssertEqual(visit.look(rows: rows(newest: 100), visible: screen, newest: "$100", firstNew: "$41").reads, "$100", "C31")
    }

    /// The place is not known, and all there is stands on the screen or nearly: a drag reads it, also when
    /// the first new post is just above the screen.
    func testATugInAShortPlaceMovesNobody() {
        var visit = ChatVisitRule(arrival: .fallback)
        _ = visit.look(rows: rows(newest: 7), visible: screen, newest: "$7", firstNew: "$1", isWhole: true)
        touch(&visit, end: "$7")
        XCTAssertEqual(visit.look(rows: rows(newest: 7), visible: screen, newest: "$7", firstNew: "$1", isWhole: true).reads, "$7")
    }

    /// Posts pushed the end down, and the reader only brings it back (ios#583).
    func testAnEndPushedAwayAndBroughtBackReadsNothing() {
        for isLookedAt in [false, true] {
            for (up, reads) in [(0, nil), (24, nil), (25, "$40")] as [(CGFloat, String?)] {
                var visit = ChatVisitRule(arrival: .fallback)
                _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
                if isLookedAt { _ = visit.look(rows: rows(newest: 40, end: 760), visible: screen, newest: "$40") }
                visit.scrolled()
                visit.touches(end: "$40", endBottom: 760, visible: screen)
                visit.moves(endBottom: 760 + up, overscroll: -500, visible: screen)
                XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, reads, "\(up) further, looked at: \(isLookedAt)")
            }
        }
    }

    /// A tap on a quoted post takes the list up without a finger on it. From there down to the end is a way.
    func testBackToTheEndAfterAJumpReadsAll() {
        var visit = ChatVisitRule(arrival: .fallback)
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        visit.leaves()
        XCTAssertNil(visit.look(rows: rows(newest: 20), visible: screen, newest: "$40").reads)
        visit.scrolled()
        visit.touches(end: "$40", endBottom: 2700, visible: screen)
        visit.moves(endBottom: 2600, overscroll: -500, visible: screen)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40", "C31")
    }

    /// The end was read, and nobody was away since: the list has all that came after it.
    func testTheListFollowsAnEndThatWasRead() {
        var visit = ChatVisitRule()
        XCTAssertFalse(visit.followsEnd)
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        XCTAssertTrue(visit.followsEnd)
        for lose: (inout ChatVisitRule) -> Void in [{ $0.fellBehind() }, { $0.fellBehind(mayMove: false) }, { $0.grew() }, { $0.cannotTell() },
                                                    { $0.timeline(holds: ["$90", "$91"], isSwapping: false) }] {
            var lost = visit
            lose(&lost)
            XCTAssertFalse(lost.followsEnd)
            _ = lost.look(rows: rows(newest: 40), visible: screen, newest: "$40")
            XCTAssertFalse(lost.followsEnd, "the same end once more tells nothing about what came")
        }
        visit.timeline(holds: ["$40", "$41"], isSwapping: false)
        XCTAssertTrue(visit.followsEnd)
        var touched = visit
        touched.scrolled()
        touched.fellBehind(mayMove: false)
        XCTAssertFalse(touched.isUntouched, "a list that was moved stays")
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

    /// The marks have their answer before the list is looked at, which has only a part (ios#597).
    func testAnAnswerBeforeTheFirstLookStillWaitsForTheRest() {
        var catchUp = ChatCatchUp(wasAway: true)
        let start = ContinuousClock.now
        XCTAssertTrue(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start), "the first part counts as seen")
        XCTAssertTrue(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start + .seconds(1)))
        XCTAssertFalse(catchUp.isWaiting(isBehind: false, holdsNewest: true, now: start + .seconds(2)))
        XCTAssertFalse(catchUp.isWaiting(isBehind: false, holdsNewest: false, now: start + .seconds(3)), "over until the next time")
        var other = ChatCatchUp(wasAway: true)
        XCTAssertFalse(other.isWaiting(isBehind: false, holdsNewest: true, now: start), "nothing came meanwhile")
        XCTAssertFalse(other.isWaiting(isBehind: false, holdsNewest: false, now: start + .seconds(1)))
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

    // MARK: Replies filled in, the thread's list not answered (hub#203)

    func testWithoutAnAnswerASmallScrollReadsNothingAndTheEndReads() {
        var visit = ChatVisitRule()
        visit.cannotTell()
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "nobody scrolled")
        visit.scrolled()
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: "$40").reads, "a small scroll in the gap")
        visit.scrolled()
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40", "C31")
    }

    /// "Zum ersten Neuen" shows for `.fallback` only: it goes once the answer knows of nothing new.
    func testALateAnswerWithNothingNewEndsTheSearchForThePlace() {
        var visit = ChatVisitRule(arrival: .fallback)
        visit.hasNothingNew()
        XCTAssertEqual(visit.arrival, .readPosition)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40", "as in any thread")
    }

    func testNothingNewLeavesAPlaceAloneThatTheListIsOnItsWayTo() {
        var visit = ChatVisitRule(arrival: .notification, target: "$5")
        visit.hasNothingNew()
        XCTAssertEqual(visit.arrival, .notification)
        XCTAssertEqual(visit.target, "$5")
    }

    func testATouchCountsAlsoWhileTheListStillLoads() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        XCTAssertTrue(visit.isUntouched)
        visit.scrolled()
        XCTAssertFalse(visit.isUntouched)
        var sent = ChatVisitRule()
        sent.leaves()
        XCTAssertFalse(sent.isUntouched, "Zum Ende springen")
    }

    /// Touched while the thread was still short, then the replies are filled in under the reader.
    func testAScrollFromBeforeTheRepliesCameReadsNothing() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 1, count: 1), visible: screen, newest: "$1")
        visit.scrolled()
        visit.grew()
        XCTAssertFalse(visit.hasScrolled)
        XCTAssertFalse(visit.isUntouched, "nothing may jump")
        visit.cannotTell()
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads)
        XCTAssertFalse(visit.isUntouched)
        touch(&visit, end: "$40")
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "a tug at the end")
        leaveEnd(&visit)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40", "C23")
    }

    /// The same before the first look, and the place counts as known: the marks said "nothing new" (ios#628).
    func testAScrollBeforeTheFirstLookReadsNothingFilledInAfterIt() {
        var visit = ChatVisitRule()
        touch(&visit, end: "$1")
        visit.grew()
        let look = visit.look(rows: rows(newest: 80), visible: screen, newest: "$80", firstNew: "$2")
        XCTAssertNil(look.reads, "replies nobody has seen")
        XCTAssertNil(look.goesTo, "the list is the reader's")
        XCTAssertEqual(visit.arrival, .fallback, "Zum ersten Neuen shows")
        touch(&visit, end: "$80")
        leaveEnd(&visit)
        XCTAssertEqual(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80", firstNew: "$2").reads, "$80", "C31")
    }

    /// Those filled in fit on the screen: they are seen, as always.
    func testAScrollBeforeTheFirstLookReadsWhatFits() {
        var visit = ChatVisitRule()
        touch(&visit, end: "$1")
        visit.grew()
        XCTAssertEqual(visit.look(rows: rows(newest: 4, count: 4), visible: screen, newest: "$4", firstNew: "$2").reads, "$4")
    }

    /// Nothing was filled in: the list opened at its end, a tug came before the first look, and the marks say
    /// only now what is new above the screen. The end was never left, so nothing above it was seen (A5). A
    /// room and a thread go by the same rule; a room has no `grew`.
    func testATugBeforeTheFirstLookDoesNotReadWhatIsAboveTheScreen() {
        for isThread in [false, true] {
            var visit = ChatVisitRule()
            touch(&visit, end: "$80")
            if isThread { visit.grew(); touch(&visit, end: "$80") }
            let look = visit.look(rows: rows(newest: 80), visible: screen, newest: "$80", firstNew: "$41")
            XCTAssertNil(look.reads, "posts nobody has seen, thread: \(isThread)")
            XCTAssertNil(look.goesTo, "the list is the reader's")
            XCTAssertEqual(visit.arrival, .fallback, "Zum ersten Neuen shows")
            touch(&visit, end: "$80")
            leaveEnd(&visit)
            XCTAssertEqual(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80", firstNew: "$41").reads, "$80", "C31")
        }
    }

    /// The same, and the reader pulled up a little and stays there: what lies above was not on screen either.
    func testAPullUpBeforeTheFirstLookDoesNotReadWhatIsAboveTheScreen() {
        var visit = ChatVisitRule()
        touch(&visit, end: "$80")
        visit.moves(endBottom: screen.upperBound + 150, overscroll: -500, visible: screen)
        let look = visit.look(rows: rows(newest: 78, end: 650), visible: screen, newest: "$80", firstNew: "$41")
        XCTAssertNil(look.reads, "posts nobody has seen")
        XCTAssertNil(look.goesTo, "the list is the reader's")
        XCTAssertEqual(visit.arrival, .fallback, "Zum ersten Neuen shows")
    }

    /// Landed at the first new post and scrolled on before the first look: that is read as always.
    func testAScrollOnFromTheFirstNewPostBeforeTheFirstLookReads() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$41")
        visit.landed(on: "$41")
        touch(&visit, end: "$80")
        XCTAssertEqual(visit.look(rows: rows(newest: 50), visible: screen, newest: "$80", firstNew: "$41").reads, "$50")
    }

    /// A place of about the screen's height: any drag reads it, also when the first new post is just above.
    func testATugBeforeTheFirstLookReadsAShortPlace() {
        var visit = ChatVisitRule()
        touch(&visit, end: "$7")
        XCTAssertEqual(visit.look(rows: rows(newest: 7), visible: screen, newest: "$7", firstNew: "$1", isWhole: true).reads, "$7")
    }

    /// A move after the replies were filled in is the reader's own way, as before.
    func testAScrollAfterTheRepliesCameReadsAtTheEnd() {
        var visit = ChatVisitRule()
        touch(&visit, end: "$1")
        visit.grew()
        touch(&visit, end: "$80")
        leaveEnd(&visit)
        XCTAssertEqual(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80", firstNew: "$2").reads, "$80")
    }

    // MARK: Someone writes (ios#611)

    /// The list stood at its end and more came than fits: it stays under the text, and what came stays new.
    func testMoreThanFitsWhileSomeoneWritesMovesNothing() {
        var visit = ChatVisitRule()
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40")
        let look = visit.look(rows: rows(newest: 70), visible: screen, newest: "$70", firstNew: "$41", isWriting: true)
        XCTAssertNil(look.goesTo)
        XCTAssertNil(look.reads, "posts nobody has seen")
        XCTAssertEqual(visit.arrival, .fallback, "Zum ersten Neuen shows")
    }

    /// The same where the marks say so before the first look.
    func testAListThatPassedNewPostsBeforeTheFirstLookStaysWhileSomeoneWrites() {
        var visit = ChatVisitRule()
        let look = visit.look(rows: rows(newest: 70), visible: screen, newest: "$70", firstNew: "$41", isWriting: true)
        XCTAssertNil(look.goesTo)
        XCTAssertNil(look.reads)
        XCTAssertEqual(visit.arrival, .fallback)
    }

    /// What fits is read while someone writes, as always.
    func testWhatFitsIsReadWhileSomeoneWrites() {
        var visit = ChatVisitRule()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        XCTAssertEqual(visit.look(rows: rows(newest: 42), visible: screen, newest: "$42", firstNew: "$41", isWriting: true).reads, "$42")
    }

    // MARK: A tug at the end is no way to it (C23, hub#203)

    private func touch(_ visit: inout ChatVisitRule, end: String?) {
        visit.scrolled()
        visit.touches(end: end)
    }

    /// Up and back without a rest in between.
    private func leaveEnd(_ visit: inout ChatVisitRule) {
        visit.moves(endBottom: screen.upperBound + 80, overscroll: -500, visible: screen)
        visit.moves(endBottom: screen.upperBound - 10, overscroll: -580, visible: screen)
    }

    /// One reply of 80 on the phone, and a finger on it: all 80 counted as read.
    func testATugBeforeTheAnswerReadsNothing() {
        var visit = ChatVisitRule()
        touch(&visit, end: "$80")
        visit.moves(endBottom: screen.upperBound - 10, overscroll: 0, visible: screen)
        visit.moves(endBottom: screen.upperBound + 60, overscroll: 70, visible: screen)
        XCTAssertFalse(visit.wentToEnd(), "a short list pulled down springs back")
        // The answer: the replies are filled in, and the reader has touched the list.
        visit.grew()
        visit.cannotTell()
        XCTAssertNil(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads)
        XCTAssertEqual(visit.arrival, .fallback, "Zum ersten Neuen stays")
    }

    func testATugAfterTheListWasRefusedReadsNothing() {
        var visit = ChatVisitRule()
        XCTAssertNil(rest(&visit, rows(newest: 80), newest: "$80"))
        for _ in 0..<3 {
            touch(&visit, end: "$80")
            visit.moves(endBottom: screen.upperBound - 5, overscroll: -500, visible: screen)
            XCTAssertNil(rest(&visit, rows(newest: 80), newest: "$80"))
        }
    }

    /// The end is out of sight for a moment, and nobody went anywhere.
    func testANewReplyBelowDuringATugIsNoWay() {
        var visit = ChatVisitRule(arrival: .fallback)
        touch(&visit, end: "$80")
        XCTAssertNil(visit.look(rows: rows(newest: 80), visible: screen, newest: "$81").reads, "$81 is below the screen")
        XCTAssertFalse(visit.wentToEnd())
        XCTAssertNil(visit.look(rows: rows(newest: 81), visible: screen, newest: "$81").reads)
    }

    /// The list follows its end: many new posts push the old one off the top, and nobody moved.
    func testManyNewRepliesAfterATugReadNothing() {
        for isRefusedInBetween in [false, true] {
            var visit = ChatVisitRule(arrival: .fallback)
            touch(&visit, end: "$80")
            XCTAssertNil(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads)
            if isRefusedInBetween { visit.hasNoAnswer() }
            XCTAssertNil(visit.look(rows: rows(newest: 110), visible: screen, newest: "$110").reads)
            touch(&visit, end: "$110")
            XCTAssertNil(visit.look(rows: rows(newest: 110), visible: screen, newest: "$110").reads, "another tug")
            XCTAssertFalse(visit.wentToEnd())
        }
    }

    /// The same before the first look after the tug.
    func testManyNewRepliesRightAfterATugReadNothing() {
        var visit = ChatVisitRule(arrival: .fallback)
        touch(&visit, end: "$80")
        XCTAssertNil(visit.look(rows: rows(newest: 110), visible: screen, newest: "$110").reads)
        XCTAssertFalse(visit.wentToEnd())
    }

    /// The list settles by itself after the answer, and its end stands a little below the edge: the next
    /// tug finds it there and did not take it there.
    func testATugAfterTheListMovedALittleReadsNothing() {
        var visit = ChatVisitRule(arrival: .fallback)
        touch(&visit, end: "$80")
        XCTAssertNil(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads)
        XCTAssertNil(visit.look(rows: rows(newest: 80, end: 712), visible: screen, newest: "$80").reads, "by itself")
        touch(&visit, end: "$80")
        visit.moves(endBottom: 712, overscroll: -500, visible: screen)
        XCTAssertNil(visit.look(rows: rows(newest: 80, end: 712), visible: screen, newest: "$80").reads)
        XCTAssertNil(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads)
        XCTAssertFalse(visit.wentToEnd())
    }

    // MARK: No answer: the way to the end goes over several rests

    /// A rest while the list is refused, as the table tells it.
    private func rest(_ visit: inout ChatVisitRule, _ rows: [ChatVisitRule.Row], newest: String) -> String? {
        visit.hasNoAnswer()
        return visit.look(rows: rows, visible: screen, newest: newest).reads
    }

    /// Far up, a rest there, and a rest less than a line below the end's place.
    private func farUpAndAlmostBack(_ visit: inout ChatVisitRule, end: CGFloat = 712) {
        XCTAssertNil(rest(&visit, rows(newest: 80), newest: "$80"))
        touch(&visit, end: "$80")
        visit.moves(endBottom: screen.upperBound + 250, overscroll: -500, visible: screen)
        XCTAssertNil(rest(&visit, rows(newest: 73), newest: "$80"))
        touch(&visit, end: "$80")
        visit.moves(endBottom: end, overscroll: -500, visible: screen)
        XCTAssertNil(rest(&visit, rows(newest: 80, end: end), newest: "$80"), "not there yet")
    }

    /// The other side of `testATugAfterTheListMovedALittleReadsNothing`: here the reader took the end there
    /// themselves. 14 points before its place are 8 below the edge.
    func testTheLastDragToTheEndReadsAllAfterARestJustBeforeIt() {
        for end: CGFloat in [708, 712] {
            var visit = ChatVisitRule()
            farUpAndAlmostBack(&visit, end: end)
            touch(&visit, end: "$80")
            visit.moves(endBottom: screen.upperBound - 6, overscroll: -500, visible: screen)
            XCTAssertEqual(rest(&visit, rows(newest: 80), newest: "$80"), "$80", "C31")
        }
    }

    /// Read at the end, the way is used up: the next outage starts anew.
    func testANewOutageAfterTheEndWasReadStartsAnew() {
        var visit = ChatVisitRule()
        farUpAndAlmostBack(&visit)
        touch(&visit, end: "$80")
        XCTAssertEqual(rest(&visit, rows(newest: 80), newest: "$80"), "$80")
        XCTAssertNil(rest(&visit, rows(newest: 80), newest: "$80"))
        XCTAssertNil(rest(&visit, rows(newest: 110), newest: "$110"), "nobody moved")
        XCTAssertFalse(visit.wentToEnd())
    }

    /// The answer and the replies it fills in, also those that come only after it, say: a new start.
    func testATugAfterTheAnswerFilledRepliesInReadsNothing() {
        for comes: (inout ChatVisitRule) -> Void in [{ $0.cannotTell() }, { $0.grewLate() }] {
            var visit = ChatVisitRule()
            farUpAndAlmostBack(&visit)
            comes(&visit)
            touch(&visit, end: "$80")
            XCTAssertNil(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads)
        }
        var button = ChatVisitRule(arrival: .fallback)
        button.goesToEnd()
        button.grewLate()
        XCTAssertEqual(button.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads, "$80", "Zum Ende springen, still on the way")
        var known = ChatVisitRule()
        touch(&known, end: "$80")
        known.grewLate()
        XCTAssertTrue(known.hasScrolled, "with its place known the list goes on")
    }

    /// A message of one's own takes the list to the end; the button is the reader's way there.
    func testSentToTheEndAfterAScrollIsNoWayEither() {
        for isButton in [false, true] {
            var visit = ChatVisitRule()
            farUpAndAlmostBack(&visit)
            if isButton { visit.goesToEnd() }
            visit.leaves()
            XCTAssertEqual(rest(&visit, rows(newest: 80), newest: "$80"), isButton ? "$80" : nil)
        }
    }

    func testALineAwayAndBackReadsAll() {
        for isAtRest in [false, true] {
            var visit = ChatVisitRule(arrival: .fallback)
            touch(&visit, end: "$80")
            if isAtRest {
                XCTAssertNil(visit.look(rows: rows(newest: 80, end: 730), visible: screen, newest: "$80").reads)
            } else {
                visit.moves(endBottom: 730, overscroll: -500, visible: screen)
            }
            XCTAssertEqual(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads, "$80")
        }
    }

    func testAwayAndBackReadsAll() {
        var visit = ChatVisitRule(arrival: .fallback)
        touch(&visit, end: "$80")
        leaveEnd(&visit)
        XCTAssertTrue(visit.wentToEnd())
        XCTAssertEqual(visit.look(rows: rows(newest: 80), visible: screen, newest: "$80").reads, "$80")
        var far = ChatVisitRule(arrival: .fallback)
        touch(&far, end: nil)
        XCTAssertTrue(far.wentToEnd(), "a timeline that does not reach the end")
    }

    func testTheWayIsForgottenWithTheScroll() {
        for forget: (inout ChatVisitRule) -> Void in [{ $0.grew() }, { $0.cannotTell() }, { $0.goes(to: "$1", as: .readPosition) },
                                                      { $0.goes(to: "$1", as: .readPosition); $0.gaveUp() }] {
            var visit = ChatVisitRule()
            touch(&visit, end: "$80")
            leaveEnd(&visit)
            forget(&visit)
            XCTAssertFalse(visit.wentToEnd())
            touch(&visit, end: "$80")
            XCTAssertFalse(visit.wentToEnd())
        }
        var button = ChatVisitRule()
        button.goesToEnd()
        button.cannotTell()
        XCTAssertTrue(button.wentToEnd(), "Zum Ende springen, still on the way")
    }

    /// All there is fits on the screen: its end cannot go out of sight, so a scroll is enough.
    func testAShortPlaceIsReadByAScroll() {
        var visit = ChatVisitRule(arrival: .fallback)
        XCTAssertNil(visit.look(rows: rows(newest: 3, count: 3), visible: screen, newest: "$3", isWhole: true).reads, "by itself")
        touch(&visit, end: "$3")
        XCTAssertEqual(visit.look(rows: rows(newest: 3, count: 3), visible: screen, newest: "$3", isWhole: true).reads, "$3")
    }

    /// However much taller than the screen a place is: a scroll to its oldest post and back reads it.
    /// Less than a line taller, the end does not leave the screen on that way. The end stands on the
    /// edge, or a line higher, where the list leaves room for who is typing.
    func testAPlaceOfAnyHeightIsReadByAScroll() {
        for (end, left, isWhole) in [(694, 0, true), (694, 20, true), (694, 30, true), (694, 31, false), (694, 400, false),
                                     (674, 0, true), (674, 45, true), (674, 50, true), (674, 51, false)] as [(CGFloat, CGFloat, Bool)] {
            let whole = ChatVisitRule.staysInSight(endBottom: end, left: left, visible: screen)
            XCTAssertEqual(whole, isWhole, "\(left) over, end at \(end)")
            var visit = ChatVisitRule(arrival: .fallback)
            touch(&visit, end: "$3")
            visit.moves(endBottom: end + left, overscroll: 0, visible: screen)
            XCTAssertEqual(visit.look(rows: rows(newest: 3, count: 3), visible: screen, newest: "$3", isWhole: whole).reads, "$3", "\(left) over, end at \(end)")
        }
        XCTAssertTrue(ChatVisitRule.staysInSight(endBottom: 694, left: -40, visible: screen), "pulled past the oldest post")
    }

    /// The button's tap is the reader's way to the end, also when a look comes while the list is under way.
    func testTheButtonToTheEndReadsAlsoWithoutAnAnswer() {
        var visit = ChatVisitRule()
        visit.hasNoAnswer()
        visit.scrolled()
        visit.hasNoAnswer()
        XCTAssertNil(visit.look(rows: rows(newest: 30), visible: screen, newest: "$40").reads, "above the end")
        visit.goesToEnd()
        visit.leaves()
        visit.hasNoAnswer()
        XCTAssertNil(visit.look(rows: rows(newest: 35), visible: screen, newest: "$40").reads, "not there yet")
        XCTAssertTrue(visit.hasScrolled)
        XCTAssertEqual(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads, "$40", "C31")
    }

    func testRepliesFilledInAfterTheButtonAreNotRead() {
        var visit = ChatVisitRule()
        visit.goesToEnd()
        visit.grew()
        visit.cannotTell()
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads)
    }

    /// Sent to the end by something else, such as a message of one's own: no way of the reader.
    func testLeavingAloneIsNoWayToTheEnd() {
        var visit = ChatVisitRule()
        visit.cannotTell()
        visit.leaves()
        XCTAssertNil(visit.look(rows: rows(newest: 40), visible: screen, newest: "$40").reads)
    }

    /// Back in front: only a list that stood at its end may go to the first new reply.
    func testAfterTheAppWasAwayOnlyAListAtItsEndMayMove() {
        var visit = ChatVisitRule()
        visit.scrolled()
        _ = visit.look(rows: rows(newest: 40), visible: screen, newest: "$40")
        visit.fellBehind()
        XCTAssertTrue(visit.isUntouched)
        visit.scrolled()
        XCTAssertFalse(visit.isUntouched, "touched since")
        _ = visit.look(rows: rows(newest: 30), visible: screen, newest: "$40")
        visit.fellBehind()
        XCTAssertFalse(visit.isUntouched, "further up")
    }

    func testCannotTellLeavesAPlaceOnTheWayAlone() {
        var visit = ChatVisitRule(arrival: .readPosition, target: "$5")
        visit.cannotTell()
        visit.hasNoAnswer()
        XCTAssertEqual(visit.arrival, .readPosition)
        XCTAssertEqual(visit.target, "$5")
    }
}
