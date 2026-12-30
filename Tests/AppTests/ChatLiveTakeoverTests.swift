@testable import IBChatKit
import XCTest

/// The live timeline takes over once it has what is on screen, and not much later if it never gets that far (ios#612).
@MainActor
final class ChatLiveTakeoverTests: XCTestCase {
    /// The live timeline: it holds the messages from `oldest` on.
    private final class Live {
        var oldest = 21
        var pages: [Int] = []
        var failures = 0
        var loads = 0

        func holds(_ eventID: String) -> Bool { Int(eventID.dropFirst()).map { $0 >= oldest } ?? false }

        func load(until eventID: String) async -> Bool {
            loads += 1
            return await ChatLiveTakeover.load(pause: .milliseconds(1)) { holds(eventID) } isAtStart: { oldest <= 1 } page: {
                if failures > 0 {
                    failures -= 1
                    return false
                }
                guard !pages.isEmpty else { return true }
                let next = pages.removeFirst()
                Task { oldest = next } // after the answer
                return true
            }
        }
    }

    private let live = Live()
    private var asksAgain = 0

    private func ask(_ takeover: ChatLiveTakeover, from oldest: String?) -> Bool {
        takeover.isReady(from: oldest) { [live] in live.holds($0) } load: { [live] in await live.load(until: $0) } lookAgain: { [weak self] in self?.asksAgain += 1 }
    }

    private func untilAskedAgain(line: UInt = #line) async throws {
        for _ in 0..<500 where asksAgain == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(asksAgain, 1, line: line)
        asksAgain = 0
    }

    func testAtOnceWhenAllOnScreenIsThere() {
        let takeover = ChatLiveTakeover()
        XCTAssertTrue(ask(takeover, from: "$21"))
        XCTAssertTrue(ask(takeover, from: nil), "nothing on screen to lose")
        XCTAssertEqual(live.loads, 0)
    }

    func testItLoadsFirstAndOnlyOnce() async throws {
        let takeover = ChatLiveTakeover()
        live.pages = [17, 9]
        XCTAssertFalse(ask(takeover, from: "$13"))
        XCTAssertFalse(ask(takeover, from: "$13"), "it is still loading")
        try await untilAskedAgain()
        XCTAssertEqual(live.loads, 1)
        XCTAssertEqual(live.oldest, 9)
        XCTAssertTrue(ask(takeover, from: "$13"))
        // The reader has scrolled up meanwhile and is back at the end, with older ones on screen.
        live.pages = [1]
        XCTAssertFalse(ask(takeover, from: "$5"))
        try await untilAskedAgain()
        XCTAssertTrue(ask(takeover, from: "$5"))
    }

    func testOnePageThatFailsIsAskedForAgain() async throws {
        let takeover = ChatLiveTakeover()
        (live.pages, live.failures) = ([9], 1)
        XCTAssertFalse(ask(takeover, from: "$13"))
        try await untilAskedAgain()
        XCTAssertTrue(live.holds("$13"))
    }

    /// Without the older messages it takes over all the same: else nothing new would come in.
    func testItTakesOverWhenLoadingDoesNotHelp() async throws {
        for (pages, failures) in [([], 2), ([17, 1], 0)] {
            let takeover = ChatLiveTakeover()
            (live.oldest, live.pages, live.failures) = (21, pages, failures)
            XCTAssertFalse(ask(takeover, from: "$0"))
            try await untilAskedAgain()
            XCTAssertTrue(ask(takeover, from: "$0"))
            takeover.timelineChanged()
            live.failures = 2
            XCTAssertFalse(ask(takeover, from: "$0"), "another timeline tries again")
            try await untilAskedAgain()
        }
    }

    func testItDoesNotWaitForAnAnswerThatNeverComes() async throws {
        let takeover = ChatLiveTakeover(patience: .milliseconds(50))
        XCTAssertFalse(takeover.isReady(from: "$1", holds: { _ in false }, load: { _ in
            try? await Task.sleep(for: .seconds(60))
            return true
        }, lookAgain: { [weak self] in self?.asksAgain += 1 }))
        try await untilAskedAgain()
        XCTAssertTrue(ask(takeover, from: "$1"))
    }
}
