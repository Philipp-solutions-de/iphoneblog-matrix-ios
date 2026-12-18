import XCTest
@testable import iphoneblog

/// Pins what ChatSession's helpers answer before its REST, badge and avatar parts move into their
/// own files (ios#402, a refactor: these must pass unchanged before and after).
final class ChatSessionPinTests: XCTestCase {
    // MARK: Thread senders (discussionParticipants' pages)

    func testThreadSendersCountMessagesOnlyAndSkipDeletedReplies() throws {
        let page: [String: Any] = [
            "chunk": [
                ["type": "m.room.message", "sender": "@a:x", "content": ["body": "hi"]],
                ["type": "m.room.message", "sender": "@b:x", "content": [:], "unsigned": ["redacted_because": [:]]],
                ["type": "m.room.message", "sender": "@c:x", "content": [:]],
                ["type": "m.reaction", "sender": "@d:x", "content": ["m.relates_to": [:]]],
                ["type": "m.room.message", "sender": "@a:x", "content": ["body": "again"]],
                ["type": "m.room.message", "sender": "@e:x"],
            ],
            "next_batch": "page2",
        ]
        let result = ChatSession.threadSenders(try JSONSerialization.data(withJSONObject: page))
        XCTAssertEqual(result.senders, ["@a:x", "@e:x"], "a reply with emptied content counts as deleted")
        XCTAssertEqual(result.next, "page2")
    }

    func testThreadSendersOfALastOrBrokenPage() throws {
        let last = ChatSession.threadSenders(try JSONSerialization.data(withJSONObject: ["chunk": []]))
        XCTAssertTrue(last.senders.isEmpty)
        XCTAssertNil(last.next)
        let broken = ChatSession.threadSenders(Data("not json".utf8))
        XCTAssertTrue(broken.senders.isEmpty)
        XCTAssertNil(broken.next)
    }

    // MARK: A task's value within a limit (issue 253)

    func testValueWithinTheLimit() async {
        let quick = Task<Int, Never> { 7 }
        let value = await ChatSession.value(of: quick, within: .seconds(5))
        XCTAssertEqual(value, 7)
    }

    func testNilWhenTheTaskTakesLonger() async {
        let slow = Task<Int, Never> {
            try? await Task.sleep(for: .seconds(5))
            return 7
        }
        let value = await ChatSession.value(of: slow, within: .milliseconds(100))
        XCTAssertNil(value)
        slow.cancel()
    }

    // MARK: The REST backoff's rule (MatrixREST answers included)

    func testOnlyServerAndNetworkFailuresPauseTheCalls() {
        XCTAssertFalse(ChatSession.countsAsOutage(MatrixREST.Answer(data: Data(), status: 429).failure.code, status: 429))
        XCTAssertFalse(ChatSession.countsAsOutage(MatrixREST.Answer(data: Data(), status: 403).failure.code, status: 403))
        XCTAssertTrue(ChatSession.countsAsOutage(MatrixREST.Answer(data: Data(), status: 500).failure.code, status: 500))
        XCTAssertTrue(ChatSession.countsAsOutage(.networkConnectionLost, status: 0))
    }
}
