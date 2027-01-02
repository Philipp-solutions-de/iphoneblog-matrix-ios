import XCTest
@testable import iphoneblog

/// The server's "no such alias" is an answer (ios#572): an account on a server without #one gets
/// "Kein Zugang zu #one" instead of a spinner that never ends. This needs the SDK to give nil
/// for the server's 404, not an error.
@MainActor
final class AliasLookupTests: XCTestCase {
    func testAnAliasTheServerDoesNotKnowIsMissingNotFailed() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else { throw XCTSkip("no test homeserver configured") }
        let store = SessionStore(service: "integration-tests.\(UUID().uuidString)")
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        defer { Task { await model.signOut() } }
        let domain = try XCTUnwrap(session.userID.split(separator: ":", maxSplits: 1).last)
        let result = await session.resolution("#no-such-room-\(UUID().uuidString.prefix(8).lowercased()):\(domain)")
        XCTAssertEqual(result, .missing, "an unknown alias did not come back as the server's no")
        // And a known one still resolves, so the test above proves the lookup, not a broken server.
        if let one = env["IPHONEBLOG_ONE_ALIAS"], !one.isEmpty {
            let known = await session.resolution(one)
            guard case .room = known else { return XCTFail("#one's own alias did not resolve: \(known)") }
        }
    }
}
