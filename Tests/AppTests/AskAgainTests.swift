import XCTest
@testable import iphoneblog

/// The app's one way to ask the server again (ios#607): after a failure, with a pause that grows
/// up to a limit, until an answer comes or the asking ends.
@MainActor
final class AskAgainTests: XCTestCase {
    func testAFailedFirstAnswerIsAskedAgainWithGrowingPauses() async {
        var tries = 0
        var pauses: [Duration] = []
        let answered = await AskAgain.until(first: .seconds(1), longest: .seconds(5), wait: { pauses.append($0) }) {
            tries += 1
            return tries == 5
        }
        XCTAssertTrue(answered)
        XCTAssertEqual(tries, 5)
        XCTAssertEqual(pauses, [.seconds(1), .seconds(2), .seconds(4), .seconds(5)])
    }

    func testAnAnswerAtOnceAsksOnce() async {
        var tries = 0
        var pauses = 0
        await AskAgain.until(wait: { _ in pauses += 1 }) {
            tries += 1
            return true
        }
        XCTAssertEqual(tries, 1)
        XCTAssertEqual(pauses, 0)
    }

    func testTheAskingEndsWhenItIsOver() async {
        var tries = 0
        var over = false
        let answered = await AskAgain.until(wait: { _ in if tries == 3 { over = true } }, isOver: { over }) {
            tries += 1
            return false
        }
        XCTAssertFalse(answered)
        XCTAssertEqual(tries, 3, "asked again after the session ended")
    }

    func testAfterAFailureTheFirstAskWaits() async {
        var events: [String] = []
        await AskAgain.until(first: .seconds(30), afterFailure: true, wait: { events.append("wait \($0)") }) {
            events.append("ask")
            return true
        }
        XCTAssertEqual(events, ["wait \(Duration.seconds(30))", "ask"])
    }

    func testACancelledTaskStopsAsking() async {
        var tries = 0
        let task = Task { @MainActor in
            await AskAgain.until(wait: { _ in withUnsafeCurrentTask { $0?.cancel() } }) {
                tries += 1
                return false
            }
        }
        let answered = await task.value
        XCTAssertFalse(answered)
        XCTAssertEqual(tries, 1)
    }

    /// A refusal is an answer: asking again gets the same. A server in trouble or one that asks
    /// to wait is no answer.
    func testWhichStatusIsAnAnswer() {
        for status in [400, 401, 403, 404] { XCTAssertTrue(ChatSession.answered(status: status), "\(status)") }
        for status in [408, 429, 500, 502, 503] { XCTAssertFalse(ChatSession.answered(status: status), "\(status)") }
    }
}
