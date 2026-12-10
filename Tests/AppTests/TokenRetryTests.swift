import XCTest
@testable import iphoneblog

/// An expired token gets one fresh one; only the answer to that counts (#328).
final class TokenRetryTests: XCTestCase {
    /// The tokens a fake route saw, and how often a fresh one was asked for.
    private actor Log {
        var sent: [String] = []
        var refreshes = 0
        func send(_ token: String) { sent.append(token) }
        func refreshed() { refreshes += 1 }
    }

    private func run(answers: [Int], fresh: String?) async throws -> (status: Int, sent: [String], refreshes: Int) {
        let log = Log()
        var remaining = answers
        let status = try await TokenRetry.send(token: "old", refresh: { _ in await log.refreshed(); return fresh },
                                               status: { $0 }) { token in
            await log.send(token)
            return remaining.removeFirst()
        }
        return (status, await log.sent, await log.refreshes)
    }

    func testAnExpiredTokenIsRefreshedAndTheRequestSentAgain() async throws {
        let result = try await run(answers: [401, 200], fresh: "new")
        XCTAssertEqual(result.status, 200)
        XCTAssertEqual(result.sent, ["old", "new"])
        XCTAssertEqual(result.refreshes, 1)
    }

    func testNoFreshTokenKeepsTheRefusal() async throws {
        let result = try await run(answers: [401], fresh: nil)
        XCTAssertEqual(result.status, 401, "signed out, as before")
        XCTAssertEqual(result.sent, ["old"], "no second request without a fresh token")
    }

    func testTheSameTokenAgainIsNoFreshOne() async throws {
        let result = try await run(answers: [401], fresh: "old")
        XCTAssertEqual(result.status, 401)
        XCTAssertEqual(result.sent, ["old"])
    }

    func testASecond401IsTheAnswerWithoutALoop() async throws {
        let result = try await run(answers: [401, 401], fresh: "new")
        XCTAssertEqual(result.status, 401, "a real refusal stays signed out")
        XCTAssertEqual(result.sent, ["old", "new"])
        XCTAssertEqual(result.refreshes, 1)
    }

    func testAnAcceptedTokenAsksForNothing() async throws {
        let result = try await run(answers: [200], fresh: "new")
        XCTAssertEqual(result.status, 200)
        XCTAssertEqual(result.refreshes, 0)
    }

    func testOtherRefusalsAreNotRetried() async throws {
        let result = try await run(answers: [403], fresh: "new")
        XCTAssertEqual(result.status, 403, "not a member: no refresh")
        XCTAssertEqual(result.refreshes, 0)
    }
}
