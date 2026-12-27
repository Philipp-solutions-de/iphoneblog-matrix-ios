import IBChatKit
import XCTest
@testable import iphoneblog

/// The #one rooms at a start whose first list is empty (ios#607). The test server has no rooms
/// endpoint (404), so the space's children are the list.
@MainActor
final class OneRoomsAskAgainTests: XCTestCase {
    private static let endpoint = "GET /_iphoneblog/v1/rooms "

    /// The space's listing takes longer than the app waits: the member's list is empty, and it comes
    /// with a later look, although the endpoint has answered and nobody opens a tab.
    func testAMembersRoomsComeAfterASlowListing() async throws {
        let (proxy, model, store) = try await signIn("IPHONEBLOG_TEST_USER", "IPHONEBLOG_TEST_PASSWORD") { $0.delay("/hierarchy", by: 300) }
        defer { proxy.stop(); store.delete() }
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        let member = await holds(within: 60) { session.isOneMember }
        XCTAssertTrue(member, "the tester is no member: the test proves nothing")
        let asked = await holds(within: 20) { proxy.counts(of: Self.endpoint) >= 1 }
        XCTAssertTrue(asked, "the rooms were never asked for")
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(session.oneRooms, [], "the listing was not slow: the test proves nothing")

        // The listing answers now. This look fills the space's order, as a change in the room list does.
        proxy.restore()
        await session.refreshMembership()
        let rooms = await holds(within: 90) { !session.oneRooms.isEmpty }
        XCTAssertTrue(rooms, "the rooms were asked for \(proxy.counts(of: Self.endpoint)) times: #one keeps its spinner")
        await model.signOut()
    }

    /// Without #one the empty list is right: nobody asks on.
    func testWithoutOneNobodyAsksOn() async throws {
        let (proxy, model, store) = try await signIn("IPHONEBLOG_TEST_USER2", "IPHONEBLOG_TEST_PASSWORD2") { _ in }
        defer { proxy.stop(); store.delete() }
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        let known = await holds(within: 60) { session.router.membershipKnown && proxy.counts(of: Self.endpoint) >= 1 }
        XCTAssertTrue(known, "no answer about #one, or the rooms were never asked for")
        XCTAssertFalse(session.isOneMember, "a member of #one: the test proves nothing")
        try await Task.sleep(for: .seconds(5)) // the start's own loads are through
        XCTAssertEqual(session.oneRooms, [])
        let asked = proxy.counts(of: Self.endpoint)
        // The first repeat would come after 30 s, the second a minute later.
        try await Task.sleep(for: .seconds(40))
        XCTAssertEqual(proxy.counts(of: Self.endpoint), asked, "without #one the app keeps asking for its rooms")
        await model.signOut()
    }

    // MARK: -

    private func signIn(_ userKey: String, _ passwordKey: String, _ slow: (CuttableProxy) -> Void) async throws -> (CuttableProxy, AppModel, SessionStore) {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env[userKey], let password = env[passwordKey] else {
            throw XCTSkip("no test homeserver configured")
        }
        // The rooms an earlier test's launch kept would fill the list at once.
        WarmStart.forget(for: "@\(user):localhost")
        let proxy = try CuttableProxy(to: server)
        proxy.count(Self.endpoint)
        slow(proxy)
        let store = SessionStore(service: "one-rooms-tests.\(UUID().uuidString)")
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        return (proxy, model, store)
    }

    private func holds(within seconds: TimeInterval, _ condition: () async -> Bool) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return await condition()
    }
}
