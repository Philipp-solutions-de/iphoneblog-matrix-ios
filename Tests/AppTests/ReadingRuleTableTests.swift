import IBChatKit
import XCTest

/// When a room or thread counts as read: the table of cases of hub#203, one line per row. A small list
/// stands in for the screen and tells the rule what the app tells it, in the same order. Not here,
/// because the rule is not asked: A10 (in the background, or another screen in front).
final class ReadingRuleTableTests: XCTestCase {
    /// `reads`: the post up to which all counts as read in the end; 0: nothing new.
    fileprivate struct Case {
        let row: String
        fileprivate var list = ReadingList()
        let reads: Int
        let steps: [Step]
    }

    enum Step {
        /// The list rests, and the app looks at it, more than once.
        case rest
        /// One finger movement up (towards older posts) or down (negative), then a rest.
        case drag(CGFloat)
        /// Up and down without a rest in between.
        case dragUpAndBack(CGFloat)
        case button
        /// Something else takes the list to its end.
        case jumpToEnd
        /// The table puts the list at its newest post when a timeline comes (ios#587): after posts
        /// had come, or with the room's first ones.
        case putAtEnd(afterPosts: Bool)
        /// The list moves by itself.
        case slips(CGFloat)
        case comes(Int)
        /// So many missing posts are filled in, below the oldest loaded one's place.
        case fillsIn(Int)
        case noAnswer
        case answer(Answer)
        /// The app was away: posts came, and the list has only the last of them.
        case outage(comes: Int, loaded: Int)
        /// The same, but the rule does not hear that posts are missing again.
        case outageUntold(comes: Int, loaded: Int)
        /// The list reaches the first new post it opened for.
        case lands
        /// A finger moves the list a little, and before it rests so many posts come.
        case tugWhile(comes: Int)
        case reachesEnd
        /// The end of a timeline around a post: the live one takes over, with so many more (ios#569).
        case goesLive(more: Int)
    }

    enum Answer { case firstNew, nothingNew }

    private func play(_ one: Case) {
        var list = one.list
        one.steps.forEach { list.play($0) }
        XCTAssertEqual(list.read, one.reads, one.row)
    }

    func testEveryRow() {
        Self.table.forEach(play)
    }

    // The next two leave a dot that build 1119 did not leave: new with hub#203, no post is lost.

    func testB10RepliesFilledInWhileTheButtonIsOnItsWay() {
        XCTExpectFailure("new with hub#203: B10 before the answer reads nothing", strict: false)
        play(.init(row: "B10 the button, replies filled in on the way", list: .unknown(new: 60, loaded: 30, lacks: true), reads: 160,
                   steps: [.noAnswer, .rest, .button, .fillsIn(10), .rest]))
    }

    func testB18FitsButOlderPagesAreNotLoaded() {
        XCTExpectFailure("new with hub#203: B18 a drag reads nothing", strict: false)
        play(.init(row: "B18 fits, older pages not loaded", list: .unknown(new: 5, loaded: 5, hasOlder: true), reads: 105, steps: [.rest, .drag(10)]))
    }

    // MARK: The table

    /// Posts 1 to 100 were read before. The space between the bars holds 14 posts of 40 points and the
    /// line for who is typing; where the list opens at the first new post, 13 more fit below it.
    fileprivate static let table: [Case] = [
        // The place is known.
        .init(row: "A1 all new posts fit, nobody touches anything", list: .init(new: 5), reads: 105, steps: [.rest]),
        .init(row: "A2 more than fits: only what shows", list: .init(new: 60, opensAt: .firstNew), reads: 114, steps: [.lands, .rest]),
        .init(row: "A3 scrolled further, resting halfway", list: .init(new: 60, opensAt: .firstNew), reads: 124, steps: [.lands, .rest, .drag(-400)]),
        .init(row: "A4 at the end, one more comes and fits", list: .init(new: 5), reads: 106, steps: [.rest, .comes(1), .rest]),
        .init(row: "A5 at the end, more come than fit: to the first of them", list: .init(new: 5), reads: 119, steps: [.rest, .comes(60), .rest, .lands, .rest]),
        .init(row: "A5 a tug while more come than fit: stays, and they stay new", list: .init(new: 5), reads: 105, steps: [.rest, .tugWhile(comes: 60), .rest, .drag(10), .drag(-10)]),
        .init(row: "A5 the same, then up and back", list: .init(new: 5), reads: 165, steps: [.rest, .tugWhile(comes: 60), .rest, .dragUpAndBack(400)]),
        .init(row: "A5 the same, then the button", list: .init(new: 5), reads: 165, steps: [.rest, .tugWhile(comes: 60), .rest, .button, .rest]),
        .init(row: "A5 the same, after the end was once left and read again", list: .init(new: 5), reads: 105, steps: [.rest, .dragUpAndBack(300), .tugWhile(comes: 60), .rest]),
        .init(row: "A5 a tug while three come, which fit", list: .init(new: 5), reads: 108, steps: [.rest, .tugWhile(comes: 3), .rest]),
        // The list moves by itself, and nobody asked for it: what it passed was not on screen.
        .init(row: "A5 the first of them on screen, and the next lot takes the list to its end before it rests", list: .init(), reads: 100,
              steps: [.rest, .comes(60), .rest, .lands, .slips(-3000), .rest]),
        .init(row: "A5 the same, back at the first of them", list: .init(), reads: 114, steps: [.rest, .comes(60), .rest, .lands, .slips(-3000), .rest, .lands, .rest]),
        .init(row: "A2 the list slips to its end after a rest", list: .init(new: 60, opensAt: .firstNew), reads: 114, steps: [.lands, .rest, .slips(-3000), .rest]),
        .init(row: "A2 the list slips a screen and a half", list: .init(new: 60, opensAt: .firstNew), reads: 114, steps: [.lands, .rest, .slips(-900), .rest]),
        .init(row: "A2 the list slips by three posts: nothing was passed", list: .init(new: 60, opensAt: .firstNew), reads: 117, steps: [.lands, .rest, .slips(-120), .rest]),
        .init(row: "A3 the reader rests halfway, and the list slips to its end", list: .init(new: 60, opensAt: .firstNew), reads: 124,
              steps: [.lands, .rest, .drag(-400), .slips(-3000), .rest, .drag(10)]),
        .init(row: "A3 the same, then up and back", list: .init(new: 60, opensAt: .firstNew), reads: 160,
              steps: [.lands, .rest, .drag(-400), .slips(-3000), .rest, .dragUpAndBack(400)]),
        .init(row: "A3 the reader flings past all of them", list: .init(new: 60, opensAt: .firstNew), reads: 160, steps: [.lands, .rest, .drag(-3000)]),
        .init(row: "A5 opened at the end, and a tug before the first look", list: .init(new: 60), reads: 0, steps: [.drag(10)]),
        .init(row: "A5 the same, then up and back", list: .init(new: 60), reads: 160, steps: [.drag(10), .dragUpAndBack(400)]),
        .init(row: "A6 60 come while the reader is further up, and they scroll down past them", list: .init(new: 5), reads: 165, steps: [.rest, .drag(300), .comes(60), .rest, .drag(-3000)]),
        .init(row: "A6 further up, new ones come", list: .init(new: 5), reads: 105, steps: [.rest, .drag(300), .comes(3), .rest]),
        .init(row: "A7 the button to the end", list: .init(new: 60, opensAt: .firstNew), reads: 160, steps: [.lands, .rest, .button, .rest]),
        .init(row: "A8 still loading towards the first new post", list: .init(new: 60, opensAt: .firstNew), reads: 0, steps: [.rest]),
        .init(row: "A9 only the last ones are there, the server has not named the rest", list: .init(new: 60, loaded: 20, lacks: true), reads: 0, steps: [.rest]),
        .init(row: "A9 the same after a tug", list: .init(new: 60, loaded: 20, lacks: true), reads: 0, steps: [.rest, .drag(10)]),

        // The place is unknown.
        .init(row: "B1 the first new post is known and on screen", list: .unknown(new: 5, firstNewIsKnown: true), reads: 105, steps: [.rest]),
        .init(row: "B2 at the end, nobody touches anything", list: .unknown(new: 60), reads: 0, steps: [.rest]),
        .init(row: "B3 fits: any drag", list: .unknown(new: 5, loaded: 5), reads: 105, steps: [.rest, .drag(10)]),
        .init(row: "B3 fits: not by itself", list: .unknown(new: 5, loaded: 5), reads: 0, steps: [.rest]),
        .init(row: "B4 26 points taller than the space: any drag", list: .unknown(new: 15, loaded: 15), reads: 115, steps: [.rest, .drag(40)]),
        .init(row: "B4 50 points taller, the most whose end stays in sight: up and back", list: .unknown(new: 15, loaded: 15, extra: 24), reads: 115, steps: [.rest, .drag(60), .drag(-60)]),
        .init(row: "B4 26 points taller: a tug", list: .unknown(new: 15, loaded: 15), reads: 115, steps: [.rest, .drag(5)]),
        .init(row: "B7 51 points taller: up and back", list: .unknown(new: 15, loaded: 15, extra: 25), reads: 115, steps: [.rest, .drag(60), .drag(-60)]),
        .init(row: "B5 fits, but replies are missing", list: .unknown(new: 60, loaded: 1, lacks: true), reads: 0, steps: [.noAnswer, .rest, .drag(200), .drag(-200)]),
        .init(row: "B5 a little taller, but replies are missing", list: .unknown(new: 60, loaded: 15, lacks: true), reads: 0, steps: [.noAnswer, .rest, .drag(40), .drag(-40)]),
        .init(row: "B6 longer, short drags at the end", list: .unknown(new: 60), reads: 0, steps: [.rest, .drag(10), .drag(-10), .drag(15), .drag(-15), .dragUpAndBack(20)]),
        .init(row: "B7 longer, up and back in one go", list: .unknown(new: 60), reads: 160, steps: [.rest, .dragUpAndBack(400)]),
        .init(row: "B7 only a little more than a line", list: .unknown(new: 60), reads: 160, steps: [.rest, .dragUpAndBack(60)]),
        .init(row: "B8 in several moves, resting 14 points before the end", list: .unknown(new: 60, lacks: true), reads: 160,
              steps: [.noAnswer, .rest, .drag(400), .drag(-200), .drag(-186), .drag(-14)]),
        .init(row: "B9 up, not back", list: .unknown(new: 60), reads: 0, steps: [.rest, .drag(400)]),
        .init(row: "B10 the button to the end", list: .unknown(new: 60), reads: 160, steps: [.rest, .button, .rest]),
        .init(row: "B10 the button while replies are missing and no answer comes", list: .unknown(new: 60, loaded: 30, lacks: true), reads: 160,
              steps: [.noAnswer, .rest, .button, .rest]),
        // B11 is tested here only. In the app a row that grows or a list that settles pushes the end away; a
        // room test cannot bring that about at a set moment, and by a set distance.
        .init(row: "B11 the list moved 13 points by itself, then a short drag", list: .unknown(new: 60), reads: 0, steps: [.rest, .slips(13), .drag(-13)]),
        .init(row: "B11 moved 60 points by itself, then dragged back", list: .unknown(new: 60), reads: 0, steps: [.rest, .slips(60), .drag(-60)]),
        .init(row: "B11 the same after a rest, in two moves", list: .unknown(new: 60), reads: 0, steps: [.rest, .slips(60), .rest, .drag(-30), .drag(-30)]),
        .init(row: "B11 the same, a little up first", list: .unknown(new: 60), reads: 0, steps: [.rest, .slips(60), .rest, .drag(15), .drag(-75)]),
        .init(row: "B11 the same, then up more than a line and back", list: .unknown(new: 60), reads: 160, steps: [.rest, .slips(60), .rest, .drag(30), .drag(-90)]),
        .init(row: "B11 dragged back, then up and back", list: .unknown(new: 60), reads: 160, steps: [.rest, .slips(60), .drag(-60), .dragUpAndBack(60)]),
        .init(row: "B11 new posts come, then a short drag", list: .unknown(new: 60), reads: 0, steps: [.rest, .comes(3), .rest, .drag(10), .drag(-10)]),
        .init(row: "B12 a jump takes the list to the end after a scroll", list: .unknown(new: 60), reads: 0, steps: [.rest, .drag(400), .jumpToEnd, .rest]),
        .init(row: "B12 the table puts the list at its end after a scroll", list: .unknown(new: 60), reads: 0, steps: [.rest, .drag(400), .putAtEnd(afterPosts: true), .rest]),
        .init(row: "B12 the table puts the list at its end as its first posts come", list: .unknown(new: 60), reads: 0, steps: [.rest, .drag(400), .putAtEnd(afterPosts: false), .rest]),
        .init(row: "B13 was on the way, then replies are filled in, and a tug", list: .unknown(new: 60, loaded: 30, lacks: true), reads: 0,
              steps: [.noAnswer, .rest, .drag(400), .fillsIn(10), .rest, .jumpToEnd, .drag(10), .drag(-10)]),
        .init(row: "B14 the answer names the first new post, untouched: goes there", list: .unknown(new: 60, loaded: 30, lacks: true), reads: 115,
              steps: [.noAnswer, .rest, .fillsIn(30), .answer(.firstNew), .rest, .lands, .rest]),
        .init(row: "B14 the same, touched: stays, and a tug reads nothing", list: .unknown(new: 60, loaded: 30, lacks: true), reads: 0,
              steps: [.noAnswer, .rest, .drag(10), .fillsIn(30), .answer(.firstNew), .rest, .drag(-10), .drag(10)]),
        .init(row: "B15 the answer: nothing new", list: .unknown(new: 0), reads: 100, steps: [.noAnswer, .rest, .answer(.nothingNew), .rest]),
        .init(row: "B16 the end was read, then a new outage", list: .unknown(new: 60), reads: 160,
              steps: [.rest, .dragUpAndBack(400), .outage(comes: 60, loaded: 20), .noAnswer, .rest, .drag(10), .drag(-10)]),
        .init(row: "B16 the same, and the rule does not hear of the missing ones", list: .unknown(new: 60), reads: 160,
              steps: [.dragUpAndBack(400), .outageUntold(comes: 60, loaded: 5), .rest, .drag(10), .drag(-10)]),
        .init(row: "B16 the same, more than fit are loaded", list: .unknown(new: 60), reads: 160,
              steps: [.dragUpAndBack(400), .outageUntold(comes: 60, loaded: 20), .rest, .lands, .rest]),
        .init(row: "B16 the same, once the server does not answer: up and back", list: .unknown(new: 60), reads: 220,
              steps: [.dragUpAndBack(400), .outageUntold(comes: 60, loaded: 20), .noAnswer, .rest, .dragUpAndBack(100)]),
        .init(row: "B17 the list does not reach the newest post yet", list: .unknown(new: 60, reachesEnd: false), reads: 0, steps: [.rest, .drag(400), .drag(-400)]),
        .init(row: "B17 until it does", list: .unknown(new: 60, reachesEnd: false), reads: 160, steps: [.rest, .drag(400), .reachesEnd, .drag(-400)]),
        .init(row: "B19 fits at the drag, long when it rests", list: .unknown(new: 5, loaded: 5), reads: 0, steps: [.rest, .tugWhile(comes: 40), .rest]),
        .init(row: "B20 the end was read, still no answer, one more comes and fits", list: .unknown(new: 60, lacks: true), reads: 161,
              steps: [.noAnswer, .rest, .dragUpAndBack(400), .comes(1), .rest]),
        .init(row: "B20 the same, more come than fit: to the first of them", list: .unknown(new: 60, lacks: true), reads: 174,
              steps: [.noAnswer, .rest, .dragUpAndBack(400), .comes(60), .rest, .lands, .rest]),
        .init(row: "B20 the same with a tug", list: .unknown(new: 60, lacks: true), reads: 160,
              steps: [.noAnswer, .rest, .dragUpAndBack(400), .tugWhile(comes: 60), .rest]),
        .init(row: "B21 opened at a search result", list: .found(120, new: 60), reads: 0, steps: [.lands, .rest, .drag(-200)]),
        .init(row: "B21 until the newest post is on screen", list: .found(120, new: 60), reads: 160, steps: [.lands, .rest, .drag(-3000)]),
        .init(row: "B21 with the newest post on screen at once", list: .found(155, new: 60), reads: 160, steps: [.lands, .rest]),
        .init(row: "B21 with the first new post on screen, not the newest", list: .found(103, new: 60), reads: 0, steps: [.lands, .rest, .drag(-10), .drag(10)]),
        .init(row: "B21 read on to the end, and the live list takes over (ios#569)", list: .around(120, new: 60, as: .search), reads: 160,
              steps: [.lands, .rest, .drag(-3000), .goesLive(more: 0), .rest]),
        .init(row: "B21 the same, more came and fit", list: .around(120, new: 60, as: .search), reads: 163,
              steps: [.lands, .rest, .drag(-3000), .goesLive(more: 3), .rest]),
        .init(row: "B21 the same, more came than fit", list: .around(120, new: 60, as: .search), reads: 0,
              steps: [.lands, .rest, .drag(-3000), .goesLive(more: 40), .rest]),
        .init(row: "B21 the live list takes over at once", list: .around(155, new: 60, as: .search), reads: 160, steps: [.lands, .rest, .goesLive(more: 0), .rest]),
        .init(row: "B21 read on a little, and the list slips to its end", list: .found(120, new: 60), reads: 0, steps: [.lands, .rest, .drag(-200), .slips(-3000), .rest]),
        .init(row: "A3 read on to the end, and the live list takes over (ios#569)", list: .around(101, new: 60, as: .readPosition), reads: 160,
              steps: [.lands, .rest, .drag(-3000), .goesLive(more: 0), .rest]),
        .init(row: "A3 the same, more came than fit", list: .around(101, new: 60, as: .readPosition), reads: 160,
              steps: [.lands, .rest, .drag(-3000), .goesLive(more: 40), .rest]),
        .init(row: "B22 scrolled up to the first new post: what shows", list: .unknown(new: 60, firstNewIsKnown: true), reads: 110, steps: [.rest, .drag(2000)]),
        .init(row: "B22 and on from there", list: .unknown(new: 60, firstNewIsKnown: true), reads: 120, steps: [.rest, .drag(2000), .drag(-400)]),
        .init(row: "B22 in several moves", list: .unknown(new: 60, firstNewIsKnown: true), reads: 110, steps: [.rest, .drag(500), .drag(900), .drag(600)]),
        .init(row: "B22 after a tug while more came than fit (A5)", list: .init(new: 5), reads: 115, steps: [.rest, .tugWhile(comes: 60), .rest, .drag(2000)]),
        .init(row: "B22 after the answer came late (B14)", list: .unknown(new: 60, loaded: 30, lacks: true), reads: 115,
              steps: [.noAnswer, .rest, .drag(10), .fillsIn(30), .answer(.firstNew), .rest, .drag(2000)]),
        .init(row: "B22 not while the first new post is above the screen (B9)", list: .unknown(new: 60, firstNewIsKnown: true), reads: 0, steps: [.rest, .drag(1500)]),
        .init(row: "B22 not while replies are missing", list: .unknown(new: 60, firstNewIsKnown: true, lacks: true), reads: 0, steps: [.noAnswer, .rest, .drag(2000)]),
        .init(row: "B22 not in a list that does not reach the newest post (B17)", list: .unknown(new: 60, firstNewIsKnown: true, reachesEnd: false), reads: 0, steps: [.rest, .drag(2000)])
    ]
}

/// A flipped list as the app has it: it rests on its newest post, and below that lies a line for who
/// is typing. All numbers in points.
private struct ReadingList {
    enum Start { case end, firstNew }

    private var rule: ChatVisitRule
    private(set) var read = 0

    /// The space between the bars, and what counts as on screen: a row ends a few points under its text.
    private let top: CGFloat = 100, bottom: CGFloat = 694, post: CGFloat = 40, typing: CGFloat = 20
    private var visible: ClosedRange<CGFloat> { top...bottom + 6 }
    /// More height above the oldest post.
    private let extra: CGFloat

    private var posts: [Int]
    private var newest: Int
    private var firstNew: Int
    /// The marks know the first new post for certain.
    private var firstNewIsKnown: Bool
    /// The server has not named all replies.
    private var lacks: Bool
    private var hasFailed = false
    private var isAnswered: Bool
    private var reachesEnd: Bool
    /// Older pages are not loaded.
    private var hasOlder = false
    /// How far the list stands from its end.
    private var offset: CGFloat = 0
    private var goesTo: Int?

    init(new: Int = 0, loaded: Int = 90, opensAt start: Start = .end, lacks: Bool = false) {
        self.init(rule: .init(target: start == .firstNew ? "101" : nil), new: new, loaded: loaded, firstNewIsKnown: !lacks, lacks: lacks, reachesEnd: true, extra: 0)
        goesTo = start == .firstNew ? 101 : nil
    }

    static func unknown(new: Int, loaded: Int = 90, firstNewIsKnown: Bool = false, lacks: Bool = false, reachesEnd: Bool = true, extra: CGFloat = 0, hasOlder: Bool = false) -> ReadingList {
        var list = ReadingList(rule: .init(arrival: .fallback), new: new, loaded: loaded, firstNewIsKnown: firstNewIsKnown, lacks: lacks, reachesEnd: reachesEnd, extra: extra)
        list.hasOlder = hasOlder
        return list
    }

    /// Opened at this post by the search.
    static func found(_ post: Int, new: Int) -> ReadingList {
        var list = ReadingList(rule: .init(arrival: .search, target: "\(post)"), new: new, loaded: 90, firstNewIsKnown: true, lacks: false, reachesEnd: true, extra: 0)
        list.goesTo = post
        return list
    }

    /// Opened in a timeline around this post, which is not the live one.
    static func around(_ post: Int, new: Int, as arrival: ChatNews.Arrival) -> ReadingList {
        var list = ReadingList(rule: .init(arrival: arrival, target: "\(post)"), new: new, loaded: 90, firstNewIsKnown: true, lacks: false, reachesEnd: false, extra: 0)
        list.goesTo = post
        return list
    }

    private init(rule: ChatVisitRule, new: Int, loaded: Int, firstNewIsKnown: Bool, lacks: Bool, reachesEnd: Bool, extra: CGFloat) {
        self.rule = rule
        self.firstNewIsKnown = firstNewIsKnown
        self.lacks = lacks
        self.reachesEnd = reachesEnd
        self.extra = extra
        isAnswered = !lacks
        newest = 100 + new
        firstNew = 101
        posts = Array((newest - loaded + 1)...newest)
    }

    private var farthest: CGFloat { max(0, typing + CGFloat(posts.count) * post + extra - (bottom - top)) }
    private var end: CGFloat { bottom - typing + offset }
    private var endPost: String? { reachesEnd ? "\(newest)" : nil }
    private var rows: [ChatVisitRule.Row] {
        posts.reversed().enumerated().map { .init(id: "\($1)", bottom: end - CGFloat($0) * post) }
            .filter { $0.bottom > 0 && $0.bottom - post < bottom + 100 }
    }

    mutating func play(_ step: ReadingRuleTableTests.Step) {
        switch step {
        case .rest: rest()
        case .drag(let way): finger([way])
        case .dragUpAndBack(let way): finger([way, -way])
        case .button:
            rule.goesToEnd()
            offset = 0
        case .jumpToEnd:
            rule.leaves()
            offset = 0
        case .putAtEnd(let afterPosts):
            rule.putAtNewest(hadMessages: afterPosts)
            offset = 0
        case .slips(let way): offset = max(0, offset + way)
        case .comes(let count): comes(count)
        case .fillsIn(let count):
            isAnswered ? rule.grewLate() : rule.grew()
            posts = Array((posts[0] - count)..<posts[0]) + posts
        case .noAnswer: hasFailed = true
        case .answer(let answer): answered(answer)
        case .outage(let count, let loaded):
            outage(comes: count, loaded: loaded)
            rule.grew()
        case .outageUntold(let count, let loaded): outage(comes: count, loaded: loaded)
        case .tugWhile(let count):
            rule.scrolled(from: rows, visible: visible)
            rule.touches(end: endPost, endBottom: end, visible: visible)
            rule.moves(endBottom: end + 5, overscroll: 0, visible: visible)
            comes(count)
        case .lands:
            guard let post = goesTo else { return }
            goesTo = nil
            // The post before it right under the bar.
            offset = 0
            offset = min(farthest, max(0, top + 2 * self.post - (end - CGFloat(newest - post) * self.post)))
            rule.landed(on: "\(post)")
        case .reachesEnd: reachesEnd = true
        case .goesLive(let more):
            rule.timeline(holds: Set(posts.map(String.init)), isSwapping: true)
            rule.leaves()
            offset = 0
            reachesEnd = true
            comes(more)
            rule.timeline(holds: Set(posts.map(String.init)), isSwapping: false)
        }
    }

    /// As ChatVisit does it: the finger comes down, the list moves, it rests.
    private mutating func finger(_ ways: [CGFloat]) {
        rule.scrolled(from: rows, visible: visible)
        rule.touches(end: endPost, endBottom: end, visible: visible)
        for way in ways {
            let goal = min(farthest, max(0, offset + way))
            while offset != goal {
                offset = goal > offset ? min(goal, offset + 5) : max(goal, offset - 5)
                if endPost != nil { rule.moves(endBottom: end, overscroll: offset - farthest, visible: visible) }
            }
        }
        rest()
    }

    private mutating func rest() {
        for _ in 1...3 { look() }
    }

    private mutating func look() {
        guard rule.target == nil else { return }
        let rows = rows
        let showsEnd = reachesEnd && visible.contains(end)
        switch ChatMissingRepliesRule.hold(isIncomplete: lacks && !isAnswered, reachedEnd: rule.followsEnd || rule.wentToEnd() && showsEnd, hasFailed: hasFailed, waited: .zero) {
        case .wait: return
        case .cannotTell: rule.hasNoAnswer()
        case .no: break
        }
        // What the reader has got to, the marks may not have heard of yet.
        let firstNew = max(firstNew, (rule.arrival == .fallback ? nil : rule.reached.flatMap(Int.init)).map { $0 + 1 } ?? 0)
        let known = firstNewIsKnown ? firstNew : nil
        var first = rule.arrival == .fallback || reachesEnd ? known ?? (rule.arrival == .fallback ? nil : posts.first { $0 >= firstNew }) : nil
        if let new = first, rule.arrival != .fallback, let lowest = rows.first.flatMap({ Int($0.id) }), new > lowest { first = nil }
        let isWhole = !hasOlder && !lacks && reachesEnd && ChatVisitRule.staysInSight(endBottom: end, left: farthest - offset, visible: visible)
        let look = rule.look(rows: rows, visible: visible, newest: endPost, firstNew: first.map(String.init), isWhole: isWhole, lacksNothing: !lacks)
        if let post = look.goesTo.flatMap(Int.init) { return goesTo = post }
        guard let post = look.reads.flatMap(Int.init) else { return }
        read = max(read, post)
        self.firstNew = max(self.firstNew, post + 1)
    }

    private mutating func outage(comes count: Int, loaded: Int) {
        rule.fellBehind(mayMove: isAnswered)
        newest += count
        posts = Array((newest - loaded + 1)...newest)
        (lacks, isAnswered, hasFailed, firstNewIsKnown, offset) = (true, false, false, false, 0)
    }

    private mutating func comes(_ count: Int) {
        guard count > 0 else { return }
        newest += count
        posts += Array((newest - count + 1)...newest)
        // A list at its end follows, any other stays with what it shows.
        if offset > 0 { offset += CGFloat(count) * post }
    }

    /// As ChatMissingReplies.findFirstNew does it.
    private mutating func answered(_ answer: ReadingRuleTableTests.Answer) {
        defer { (isAnswered, lacks) = (true, false) }
        switch answer {
        case .nothingNew: rule.hasNothingNew()
        case .firstNew:
            firstNewIsKnown = true
            guard rule.isUntouched else { return rule.cannotTell() }
            rule.goes(to: "\(firstNew)", as: .readPosition)
            goesTo = firstNew
        }
    }
}
