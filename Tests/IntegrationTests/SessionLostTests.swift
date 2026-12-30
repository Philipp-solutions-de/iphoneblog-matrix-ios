#if DIRECT_MESSAGES
import XCTest
@testable import iphoneblog

/// The server ends a session (revoked in the sign-in service) and takes its time over the rest: from
/// the moment the app shows the sign-in, nothing of the account may be written to the device again.
@MainActor
final class SessionLostTests: XCTestCase {
    func testNothingOfTheAccountIsWrittenAfterASessionWasLost() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let store = SessionStore(service: "session-lost-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else {
            return XCTFail("not signed in: \(model.errorMessage ?? "no message")")
        }
        let account = session.userID
        // Direct messages as a server with them answers, looking every 50 ms.
        let limits: [String: Any] = ["errcode": "DE.IPHONEBLOG.DM_TEXT", "text": 140, "lapse_days": 14, "again_days": 30]
        session.directMessages.attach(.init(
            server: DirectMessagesServer(userID: account) { _, path, _ in
                let isSwitch = path.contains("createRoom")
                return (try JSONSerialization.data(withJSONObject: isSwitch ? limits : [:]), isSwitch ? 400 : 200)
            },
            isMember: { true }, otherRooms: { [] }, revision: { 0 }, marks: { .init() }, name: { _ in "" }, pause: .milliseconds(50)))
        session.directMessages.setInFront(true)
        for _ in 0..<200 where !session.directMessages.isOn { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(session.directMessages.isOn, "never on: the test proves nothing")
        func kept() -> [String] {
            UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.contains(account) && !$0.hasPrefix("articleRuleSeeded") }.sorted()
        }
        XCTAssertTrue(kept().contains { $0.hasPrefix("directMessages.") }, "nothing was kept: the test proves nothing")

        var whileWaiting: [String] = []
        model.detachPush = {
            try? await Task.sleep(for: .seconds(2))
            whileWaiting = kept()
        }
        await model.sessionLost(session)
        XCTAssertEqual(whileWaiting, [], "written while the server took its time")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(kept(), [], "written after the end")
    }
}
#endif
