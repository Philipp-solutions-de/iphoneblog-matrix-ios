import XCTest
@testable import iphoneblog

/// ios#565: the account's push defaults entry. Only the server's "not found" is a new account,
/// and a write keeps the keys already there (the web chat writes the same entry).
final class PushDefaultsTests: XCTestCase {
    func testOnlyNotFoundIsMissing() async {
        let missing = await PushDefaults.read { throw MatrixREST.Answer(data: Data(), status: 404).failure }
        XCTAssertEqual(missing, .missing)
    }

    func testANetworkErrorOrARefusalSaysNothing() async {
        let offline = await PushDefaults.read { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offline, .unknown)
        let timeout = await PushDefaults.read { throw URLError(.timedOut) }
        XCTAssertEqual(timeout, .unknown)
        let busy = await PushDefaults.read { throw MatrixREST.Answer(data: Data(), status: 502).failure }
        XCTAssertEqual(busy, .unknown)
    }

    func testAnEntryIsReadWithItsKeys() async {
        let read = await PushDefaults.read { Data(#"{"messages_quiet":true,"muted_rooms":1}"#.utf8) }
        XCTAssertEqual(read, .present(["messages_quiet": 1, "muted_rooms": 1]))
    }

    func testAWriteKeepsTheKeysAlreadyThere() throws {
        let body = PushDefaults.body(["messages_quiet": 1, "steps": 1], adding: "muted_rooms")
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(entry["messages_quiet"] as? Bool, true)
        XCTAssertEqual(entry["steps"] as? Int, 1)
        XCTAssertEqual(entry["muted_rooms"] as? Int, 1)
    }

    func testTheFirstWriteIsWhatTheFirstVersionWrote() throws {
        let body = PushDefaults.body([:], adding: "messages_quiet")
        XCTAssertEqual(String(data: body, encoding: .utf8), #"{"messages_quiet":true}"#)
    }
}
