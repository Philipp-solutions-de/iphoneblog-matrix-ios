import XCTest
@testable import iphoneblog

/// When the server is asked for its counts: soon after a new post in a place on Folgen, and once
/// for all that moved meanwhile.
@MainActor
final class CountsAskTests: XCTestCase {
    private var posts: Set<String> = []
    private var waits = 0, asks = 0
    private var shown: [Int] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var asking: [CheckedContinuation<[String: Any]?, Never>] = []

    private func make() -> CountsAsk {
        CountsAsk(wait: { [unowned self] in
            waits += 1
            await withCheckedContinuation { waiting.append($0) }
        }, posts: { [unowned self] in posts }, ask: { [unowned self] in
            asks += 1
            return await withCheckedContinuation { asking.append($0) }
        }, show: { [unowned self] in shown.append($0["n"] as? Int ?? -1) })
    }

    private func settle() async { for _ in 0..<50 { await Task.yield() } }

    /// The moment is over, for every one started.
    private func pass() async {
        await settle()
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
        await settle()
    }

    private func answer(_ n: Int?) async {
        let all = asking
        asking = []
        all.forEach { $0.resume(returning: n.map { ["n": $0] }) }
        await settle()
    }

    private func post(_ id: String, _ counts: CountsAsk) async {
        posts.insert(id)
        counts.arrived(posts)
        await settle()
    }

    override func tearDown() async throws {
        waiting.forEach { $0.resume() }
        asking.forEach { $0.resume(returning: nil) }
        waiting = []
        asking = []
    }

    func testANewPostAsksOnceAndTheAnswerShows() async {
        let counts = make()
        await post("$1", counts)
        await pass()
        await answer(1)
        XCTAssertEqual(shown, [1])
        counts.arrived(posts)
        await pass()
        XCTAssertEqual(asks, 1, "nothing newer: the answer has it")
    }

    func testPostsInOneMomentShareOneRequestAndDoNotPutItOff() async {
        let counts = make()
        for n in 1...5 { await post("$\(n)", counts) }
        XCTAssertEqual(waits, 1)
        await pass()
        await answer(5)
        XCTAssertEqual(asks, 1)
        XCTAssertEqual(shown, [5])
    }

    /// The list hears of a post after its room: the request is there already.
    func testTheListNamingACountedPostAsksNoSecondTime() async {
        let counts = make()
        await post("$1", counts)
        counts.listMoved(from: [], to: ["$1"])
        await pass()
        counts.listMoved(from: [], to: ["$1"])
        await answer(1)
        counts.listMoved(from: [], to: ["$1"])
        await pass()
        XCTAssertEqual(asks, 1)
        counts.listMoved(from: ["$1"], to: ["$1", "$elsewhere"])
        await pass()
        XCTAssertEqual(asks, 2, "a mention in a place on Normal")
    }

    func testAsBeforeTheListAsksWhenItIsFirstLoadedReadOrChanged() async {
        let counts = make()
        counts.listMoved(from: nil, to: [])
        await pass()
        await answer(0)
        counts.listMoved(from: ["$1"], to: [])
        await pass()
        await answer(0)
        counts.listMoved(from: ["$1"], to: ["$1"])
        await pass()
        await answer(0)
        XCTAssertEqual(asks, 3)
    }

    /// Its receipt has to be there first.
    func testAReadingStartsTheMomentOverAndDropsAnOlderAnswer() async {
        let counts = make()
        await post("$1", counts)
        await pass()
        counts.moved()
        await answer(1)
        XCTAssertEqual(shown, [], "from before the reading")
        await pass()
        await answer(0)
        XCTAssertEqual(shown, [0])
    }

    /// An answer on its way may not know the post: with a 0 in it a number would become a dot.
    func testAnAnswerFromBeforeAPostIsNotShownAndTheNextOneIs() async {
        let counts = make()
        counts.moved()
        await pass()
        await post("$1", counts)
        await answer(0)
        XCTAssertEqual(shown, [])
        await pass()
        await answer(1)
        XCTAssertEqual(shown, [1])
        XCTAssertEqual(asks, 2)
    }

    /// Posts faster than the network: every second answer shows.
    func testABusyChatStillGetsItsNumber() async {
        let counts = make()
        await post("$0", counts)
        for n in 1...4 {
            await pass()
            await post("$\(n)", counts)
            await answer(n)
        }
        XCTAssertEqual(shown, [2, 4])
    }

    func testWithoutAnAnswerTheNextLookAsksAgain() async {
        let counts = make()
        await post("$1", counts)
        await pass()
        await answer(nil)
        counts.arrived(posts)
        await pass()
        await answer(1)
        XCTAssertEqual(shown, [1])
    }

    func testNothingNewInPlacesOnFolgenAsksNothing() async {
        let counts = make()
        counts.arrived([])
        await pass()
        XCTAssertEqual(asks, 0)
    }
}
