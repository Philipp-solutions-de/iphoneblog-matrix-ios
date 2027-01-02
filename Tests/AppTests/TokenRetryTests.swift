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

    private func run(answers: [Int], fresh: TokenRetry.Refreshed) async throws -> (status: Int, sent: [String], refreshes: Int) {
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
        let result = try await run(answers: [401, 200], fresh: .fresh("new"))
        XCTAssertEqual(result.status, 200)
        XCTAssertEqual(result.sent, ["old", "new"])
        XCTAssertEqual(result.refreshes, 1)
    }

    func testARefusedRefreshKeepsTheRefusal() async throws {
        let result = try await run(answers: [401], fresh: .refused)
        XCTAssertEqual(result.status, 401, "signed out, as before")
        XCTAssertEqual(result.sent, ["old"], "no second request without a fresh token")
    }

    /// ios#579: nobody said the sign-in no longer counts.
    func testNoAnswerToTheRefreshIsALostConnection() async throws {
        do {
            let result = try await run(answers: [401], fresh: .noAnswer)
            XCTFail("answered \(result.status)")
        } catch {
            XCTAssertTrue(ConnectionStatus.isNetwork(error), "\(error)")
        }
    }

    /// What AuthGuard's check says about the refresh (ChatSession.refreshedToken).
    func testTheCheckTellsRefusedFromNoAnswer() {
        func after(_ verdict: AuthGuard.Verdict, now: String?) -> TokenRetry.Refreshed {
            ChatSession.refreshed(after: "old", now: now, verdict: verdict)
        }
        XCTAssertEqual(after(.valid, now: "new"), .fresh("new"))
        XCTAssertEqual(after(.unreachable, now: "new"), .fresh("new"), "a new token counts whatever the check says")
        XCTAssertEqual(after(.invalid, now: "old"), .refused, "the sign-in server refused the refresh")
        XCTAssertEqual(after(.valid, now: "old"), .refused, "the token counts, and our route refuses it")
        XCTAssertEqual(after(.unreachable, now: "old"), .noAnswer)
        XCTAssertEqual(after(.refused, now: "old"), .noAnswer, "one such check is no proof")
        XCTAssertEqual(after(.unreachable, now: nil), .noAnswer)
    }

    func testTheSameTokenAgainIsNoFreshOne() async throws {
        let result = try await run(answers: [401], fresh: .fresh("old"))
        XCTAssertEqual(result.status, 401)
        XCTAssertEqual(result.sent, ["old"])
    }

    func testASecond401IsTheAnswerWithoutALoop() async throws {
        let result = try await run(answers: [401, 401], fresh: .fresh("new"))
        XCTAssertEqual(result.status, 401, "a real refusal stays signed out")
        XCTAssertEqual(result.sent, ["old", "new"])
        XCTAssertEqual(result.refreshes, 1)
    }

    func testAnAcceptedTokenAsksForNothing() async throws {
        let result = try await run(answers: [200], fresh: .fresh("new"))
        XCTAssertEqual(result.status, 200)
        XCTAssertEqual(result.refreshes, 0)
    }

    // MARK: The profile picture's upload

    /// The media store taking only the token "new"; every other gets `status`.
    @MainActor
    private func upload(_ status: Int = 401, refresh: TokenRetry.Refreshed) async throws -> String {
        ProgressStub.reset()
        ProgressStub.handler = { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer new"
                ? (200, Data(#"{"content_uri":"mxc://example/pic"}"#.utf8)) : (status, Data())
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProgressStub.self]
        return try await ChatSession.uploadAvatar(Data("jpeg".utf8), homeserver: "https://matrix.example", token: "old",
                                                  refresh: { _ in refresh }, http: URLSession(configuration: config), progress: { _ in })
    }

    @MainActor
    func testAnExpiredTokenIsRefreshedForThePicture() async throws {
        let uri = try await upload(refresh: .fresh("new"))
        XCTAssertEqual(uri, "mxc://example/pic")
        XCTAssertEqual(ProgressStub.requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer old", "Bearer new"])
        XCTAssertEqual(ProgressStub.bodies, [Data("jpeg".utf8), Data("jpeg".utf8)])
    }

    /// No answer says "Keine Verbindung", a refusal that it could not be saved. Neither, nor a
    /// server error, sends the picture again: the store may have it already.
    @MainActor
    func testWithoutAFreshTokenThePictureGoesOutOnce() async throws {
        let offline = "Keine Verbindung. Dein altes Profilbild bleibt."
        let failed = "Das Profilbild ließ sich nicht speichern. Dein altes bleibt."
        for (status, refresh, notice) in [(401, TokenRetry.Refreshed.noAnswer, offline), (401, .refused, failed), (502, .fresh("new"), failed)] {
            do {
                _ = try await upload(status, refresh: refresh)
                XCTFail("\(status) \(refresh) uploaded")
            } catch {
                XCTAssertEqual(MeView.uploadNotice(for: error), notice, "\(status) \(refresh)")
            }
            XCTAssertEqual(ProgressStub.requests.count, 1, "\(status) \(refresh)")
        }
    }

    func testOtherRefusalsAreNotRetried() async throws {
        let result = try await run(answers: [403], fresh: .fresh("new"))
        XCTAssertEqual(result.status, 403, "not a member: no refresh")
        XCTAssertEqual(result.refreshes, 0)
    }
}
