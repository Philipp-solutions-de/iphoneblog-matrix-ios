import IBChatKit
import XCTest
@testable import iphoneblog

/// A first sign-in whose questions about the Blog room and #one fail or hang, while the server
/// answers all others (ios#578): the notification settings, the steps and Für dich come all the
/// same, and what needs the Blog room follows once the server names it.
@MainActor
final class SlowRoomLookupTests: XCTestCase {
    private static let aboutRooms = ["/directory/room/", "/joined_rooms"]

    func testTheLookupsAnswerWithAnError() async throws {
        try await check { $0.fail(Self.aboutRooms) }
    }

    func testTheLookupsHang() async throws {
        try await check { proxy in for part in Self.aboutRooms { proxy.delay(part, by: 120) } }
    }

    private func check(_ slow: (CuttableProxy) -> Void) async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else { throw XCTSkip("no test homeserver configured") }
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        slow(proxy)
        let store = SessionStore(service: "slow-lookup-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        // An earlier test left the Blog room's own rule on the account: gone, so that it says something
        // when it is back. The room's ID comes from the server itself, past the proxy.
        let blogID = try await Self.blogRoom(server, session: session)
        let delete = try XCTUnwrap(MatrixREST.request("DELETE", homeserver: server,
                                                      path: "/_matrix/client/v3/pushrules/global/room/\(MatrixREST.segment(blogID))",
                                                      token: session.client.session().accessToken))
        _ = try await MatrixREST.send(delete)
        // The SDK knows it with the next sync.
        let isLoud = await holds(within: 15) { await !Self.isQuiet(blogID, session: session) }
        XCTAssertTrue(isLoud, "the rule is still there: the last check would prove nothing")

        let steps = await holds(within: 15) { ChatSteps.shared.actions != nil && ChatSteps.shared.settings != nil }
        XCTAssertTrue(steps, "Stumm, Normal and Folgen wait for the rooms")
        let prefs = await holds(within: 15) { session.notificationPrefs.hasLoaded }
        XCTAssertTrue(prefs, "the notification settings wait for the rooms")
        // Für dich waits half a minute for the rooms, which say where a notification belongs.
        let list = await holds(within: 45) { session.mentions.hasLoaded }
        XCTAssertTrue(list, "Für dich waits for the rooms for good")
        // No answer about #one is no "no", and the lookup really had none.
        XCTAssertNil(session.blogRoomID, "the lookup answered: the test proves nothing")
        XCTAssertFalse(session.router.membershipKnown, "a server that did not answer said yes or no to #one")

        // No number and no dot that would go again, and no entry opens as the wrong place.
        XCTAssertEqual(session.router.forYouBadge, 0, "a number counted without knowing the rooms")
        XCTAssertNil(session.badgeWatch, "the badge counts without knowing the rooms")
        XCTAssertEqual(session.router.threadsMark, .none)
        session.router.tab = .forYou
        var hasOpened = false
        session.openOnceBlogIsKnown { hasOpened = true }
        XCTAssertFalse(hasOpened, "an entry opened before the Blog room was known")
        XCTAssertNotNil(session.router.notice, "the tap says nothing")

        proxy.restore()
        let known = await holds(within: 150) { session.blogRoomID != nil && session.router.membershipKnown }
        XCTAssertTrue(known, "the rooms never came after the server answered again")
        // The Blog room's own rule is set although the settings were read before the room was known.
        XCTAssertEqual(session.blogRoomID, blogID)
        let opens = await holds(within: 5) { hasOpened }
        XCTAssertTrue(opens, "the entry did not open once the Blog room was known")
        let counts = await holds(within: 30) { session.badgeWatch != nil }
        XCTAssertTrue(counts, "the badge never started")
        let quiet = await holds(within: 20) { await Self.isQuiet(blogID, session: session) }
        XCTAssertTrue(quiet, "every reply in the Blog room would ring")
        await model.signOut()
        XCTAssertNil(ChatSteps.shared.actions)
    }

    private static func blogRoom(_ server: String, session: ChatSession) async throws -> String {
        let alias = try XCTUnwrap(ProcessInfo.processInfo.environment["IPHONEBLOG_BLOG_ALIAS"])
        let ask = try XCTUnwrap(MatrixREST.request(homeserver: server, path: "/_matrix/client/v3/directory/room/\(MatrixREST.segment(alias))",
                                                   token: session.client.session().accessToken))
        let answer = try JSONSerialization.jsonObject(with: try await MatrixREST.send(ask).data) as? [String: Any]
        return try XCTUnwrap(answer?["room_id"] as? String, "the server does not know \(alias)")
    }

    private static func isQuiet(_ roomID: String, session: ChatSession) async -> Bool {
        let settings = await session.client.getNotificationSettings()
        let room = try? await settings.getRoomNotificationSettings(roomId: roomID, isEncrypted: false, isOneToOne: false)
        return room?.isDefault == false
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
