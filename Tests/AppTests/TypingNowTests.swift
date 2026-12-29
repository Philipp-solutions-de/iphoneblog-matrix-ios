@testable import iphoneblog
import XCTest

final class TypingNowTests: XCTestCase {
    func testReadsWhoTypes() {
        let answer = #"{"pos":"1","rooms":{},"extensions":{"typing":{"rooms":{"!a:x":{"type":"m.typing","content":{"user_ids":["@anna:x"]}}}}}}"#
        XCTAssertEqual(TypingNow.users(from: Data(answer.utf8), roomID: "!a:x"), ["@anna:x"])
        XCTAssertEqual(TypingNow.users(from: Data(answer.utf8), roomID: "!b:x"), [])
    }

    func testAnAnswerWithoutASyncIsNone() {
        XCTAssertNil(TypingNow.users(from: Data("{}".utf8), roomID: "!a:x"))
        XCTAssertNil(TypingNow.users(from: Data("<html>".utf8), roomID: "!a:x"))
    }

    func testAsksAfreshForOneRoomOnly() throws {
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(TypingNow.body(roomID: "!a:x"))) as? [String: Any])
        XCTAssertEqual((body["room_subscriptions"] as? [String: Any])?.keys.map { $0 }, ["!a:x"])
        XCTAssertNil(body["lists"])
        XCTAssertFalse(TypingNow.path.contains("pos="))
    }
}
