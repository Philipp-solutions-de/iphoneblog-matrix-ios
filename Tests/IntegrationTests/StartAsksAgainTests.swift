import IBChatKit
import XCTest
@testable import iphoneblog

/// A start whose first answers break (ios#607): the notification registration, the bot list, the
/// account's own name and picture, the Blog room's quiet rule, the deleted accounts and the video
/// list are asked again until the server answers, not left missing until the next start; at sign-out
/// the asking ends.
@MainActor
final class StartAsksAgainTests: XCTestCase {
    private static let pusher = "/pushers/set"
    private static let bots = "/_iphoneblog/v1/bots"
    private static let name = "/displayname"
    private static let picture = "/avatar_url"

    func testTheStartAsksAgainAfterBrokenAnswers() async throws {
        let (server, user, password) = try Self.testServer()
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        proxy.refuse([Self.pusher, Self.bots, Self.name, Self.picture])
        let store = SessionStore(service: "start-asks-again-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        // A made-up token: the registration never gets past the proxy, so the server keeps no pusher.
        await session.registerPusher(token: Data(repeating: 7, count: 32))

        for part in [Self.pusher, Self.bots, Self.name, Self.picture] {
            let again = await holds(within: 30) { proxy.refusals(of: part) >= 2 }
            XCTAssertTrue(again, "\(part) was asked \(proxy.refusals(of: part)) times: never again after the broken answer")
        }
        XCTAssertNil(session.displayName, "the name came past a proxy that broke its request")

        // Everything but the registration gets through again: the name follows without a new start.
        proxy.refuse([Self.pusher])
        let named = await holds(within: 30) { session.displayName != nil }
        XCTAssertTrue(named, "the account's own name stayed missing after the server answered again")

        // At sign-out the asking ends.
        await model.signOut()
        let asked = proxy.refusals(of: Self.pusher)
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(proxy.refusals(of: Self.pusher), asked, "the registration was asked again after sign-out")
    }

    /// The Blog room's quiet rule is a default the app writes: one broken write left every reply
    /// under an article ringing until the next start.
    func testTheBlogRoomsRuleIsWrittenAgain() async throws {
        let (server, user, password) = try Self.testServer()
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        let store = SessionStore(service: "start-asks-again-tests.\(UUID().uuidString)")
        defer { store.delete() }
        // The rule an earlier test left goes first, past the proxy, so that the app has to write it.
        let token = try await Self.signInDirectly(server, user: user, password: password)
        defer { Task { await Self.signOutDirectly(server, token: token) } }
        let blogID = try await Self.blogRoom(server, token: token)
        let rule = "/pushrules/global/room/"
        let onServer = PushRulesOnServer(server: server, token: token)
        try await onServer.delete("room", blogID)
        proxy.refuse([rule])

        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        let again = await holds(within: 60) { proxy.refusals(of: rule) >= 2 }
        XCTAssertTrue(again, "the rule was written \(proxy.refusals(of: rule)) times: never again after the broken write")
        let quietEarly = try await onServer.isQuiet(blogID)
        XCTAssertFalse(quietEarly, "the rule came past a proxy that broke its write")

        proxy.restore()
        let quiet = await holds(within: 45) { (try? await onServer.isQuiet(blogID)) == true }
        XCTAssertTrue(quiet, "every reply in the Blog room would ring until the next start")
        await model.signOut()
    }

    /// "Neue Artikel" is on for a new account, also when the first write of its rule breaks: it is
    /// written again. Until then no quiet rule either: the next start, and the web chat, would take
    /// that for "switched off", and the account would never hear of an article (hub#279).
    func testTheArticleRuleIsWrittenAgain() async throws {
        let (server, user, password) = try Self.testServer()
        let (token, blogID) = try await Self.newToArticles(server, user: user, password: password)
        defer { Task { await Self.signOutDirectly(server, token: token) } }
        let onServer = PushRulesOnServer(server: server, token: token)
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        let rule = "PUT /_matrix/client/v3/pushrules/global/override/\(NotificationPrefs.articleRuleID)"
        proxy.refuse([rule])
        let store = SessionStore(service: "start-asks-again-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        let again = await holds(within: 60) { proxy.refusals(of: rule) >= 2 }
        XCTAssertTrue(again, "the rule was written \(proxy.refusals(of: rule)) times: never again after the broken write")
        let early = try await onServer.ids("override")
        XCTAssertFalse(early.contains(NotificationPrefs.articleRuleID), "the rule came past a proxy that broke its write")
        XCTAssertFalse(early.contains(NotificationPrefs.articleSilenceID), "silent before the switch was ever on")
        let quietEarly = try await onServer.isQuiet(blogID)
        XCTAssertFalse(quietEarly, "the web chat reads the Blog room's rule without the article's as \"switched off\"")

        proxy.restore()
        try await ringsForArticles(onServer, session: session)
        await model.signOut()
    }

    /// A first sign-in looks the Blog room up while it reads the push rules: the room came in the
    /// middle, the silence was written before the article's rule, and that one never followed (hub#279).
    func testTheArticleRuleComesWithABlogRoomFoundInTheMiddle() async throws {
        let (server, user, password) = try Self.testServer()
        let (token, _) = try await Self.newToArticles(server, user: user, password: password)
        defer { Task { await Self.signOutDirectly(server, token: token) } }
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        proxy.delay("/directory/room/", by: 2)
        proxy.delay("GET /_matrix/client/v3/pushrules/ ", by: 6)
        let store = SessionStore(service: "start-asks-again-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        XCTAssertNil(session.blogRoomID, "the room was known at once: the test proves nothing")
        let found = await holds(within: 30) { session.blogRoomID != nil }
        XCTAssertTrue(found, "the Blog room never came")
        XCTAssertFalse(session.notificationPrefs.hasLoaded, "the rules were read before the room came: the test proves nothing")
        try await ringsForArticles(PushRulesOnServer(server: server, token: token), session: session)
        await model.signOut()
    }

    /// Both rules are there, the article's first: it decides while the switch is on.
    private func ringsForArticles(_ onServer: PushRulesOnServer, session: ChatSession) async throws {
        let wanted = [NotificationPrefs.articleRuleID, NotificationPrefs.articleSilenceID]
        let set = await holds(within: 60) { (try? await onServer.ids("override").filter(wanted.contains)) == wanted }
        let have = try await onServer.ids("override")
        XCTAssertTrue(set, "no push for a new article; the rules are \(have)")
        let on = await holds(within: 30) { session.notificationPrefs.hasLoaded && session.notificationPrefs.newArticles }
        XCTAssertTrue(on, "the switch says off")
    }

    /// Without the list of deleted accounts their messages show the old name.
    func testTheDeletedAccountsAreAskedForAgain() async throws {
        let (server, user, password) = try Self.testServer()
        let token = try await Self.signInDirectly(server, user: user, password: password)
        defer { Task { await Self.signOutDirectly(server, token: token) } }
        let blog = try await Self.blogRoom(server, token: token)
        let list = try XCTUnwrap(DeletedAccountsStore.statePath(room: blog, key: ""))
        let gone = "@gone-\(UUID().uuidString.lowercased()):test"
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        proxy.refuse([DeletedAccounts.stateType])
        let store = SessionStore(service: "start-asks-again-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        let broken = await holds(within: 30) { proxy.refusals(of: DeletedAccounts.stateType) >= 1 }
        XCTAssertTrue(broken, "the start did not ask for the deleted accounts: this proves nothing")
        // The first round is over: it asks every room, one after the other.
        try await Task.sleep(for: .seconds(1))

        proxy.answer(list) { _ in .init(json: ["accounts": [gone]]) }
        proxy.restore()
        let known = await holds(within: 45) { DeletedAccountsStore.shared.isDeleted(gone) }
        XCTAssertTrue(known, "a deleted account would show under its old name")
        await model.signOut()
    }

    /// The hub said "#one ist gerade nicht erreichbar." after one broken answer.
    func testTheVideoListIsAskedForAgain() async throws {
        let (server, user, password) = try Self.testServer()
        let route = "/wp-json/iphoneblog/v1/one/episodes"
        let proxy = try CuttableProxy(to: server)
        defer { proxy.stop() }
        proxy.refuse([route])
        // The proxy is the blog, too.
        setenv("IPHONEBLOG_BLOG_WEB", proxy.url, 1)
        defer { unsetenv("IPHONEBLOG_BLOG_WEB") }
        let store = SessionStore(service: "start-asks-again-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: proxy.url, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else { return XCTFail("not signed in: \(model.errorMessage ?? "no message")") }
        let failed = await holds(within: 30) { session.episodes.error != nil && proxy.refusals(of: route) >= 1 }
        XCTAssertTrue(failed, "the list came past a proxy that broke its request")

        proxy.answer(route) { _ in .init(json: ["total": 7, "episodes": [Any]()]) }
        proxy.restore()
        let loaded = await holds(within: 45) { session.episodes.error == nil && session.episodes.total == 7 }
        XCTAssertTrue(loaded, "the hub says that #one cannot be reached until the app comes back to the front")
        await model.signOut()
    }

    // MARK: -

    private static func testServer() throws -> (String, String, String) {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else { throw XCTSkip("no test homeserver configured") }
        return (server, user, password)
    }

    /// The account as before its first start: no rule about articles, and the phone has not set one.
    private static func newToArticles(_ server: String, user: String, password: String) async throws -> (token: String, blogID: String) {
        let token = try await signInDirectly(server, user: user, password: password)
        let blogID = try await blogRoom(server, token: token)
        let onServer = PushRulesOnServer(server: server, token: token)
        for rule in [NotificationPrefs.articleRuleID, NotificationPrefs.articleSilenceID] { try await onServer.delete("override", rule) }
        try await onServer.delete("room", blogID)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("articleRuleSeeded") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Nor does it know the Blog room from an earlier launch.
        WarmStart.forget(for: "@\(user):localhost")
        return (token, blogID)
    }

    /// A token of the test's own, beside the app's session.
    private static func signInDirectly(_ server: String, user: String, password: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user], "password": password,
            "initial_device_display_name": "StartAsksAgainTests",
        ])
        var login = URLRequest(url: try XCTUnwrap(URL(string: server + "/_matrix/client/v3/login")))
        login.httpMethod = "POST"
        login.httpBody = body
        login.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let answer = try JSONSerialization.jsonObject(with: try await MatrixREST.send(login).data) as? [String: Any]
        return try XCTUnwrap(answer?["access_token"] as? String)
    }

    /// Its device goes again.
    private static func signOutDirectly(_ server: String, token: String) async {
        guard let logout = MatrixREST.request("POST", homeserver: server, path: "/_matrix/client/v3/logout", token: token) else { return }
        _ = try? await MatrixREST.send(logout)
    }

    private static func blogRoom(_ server: String, token: String) async throws -> String {
        let alias = try XCTUnwrap(ProcessInfo.processInfo.environment["IPHONEBLOG_BLOG_ALIAS"])
        let ask = try XCTUnwrap(MatrixREST.request(homeserver: server, path: "/_matrix/client/v3/directory/room/\(MatrixREST.segment(alias))",
                                                   token: token))
        let answer = try JSONSerialization.jsonObject(with: try await MatrixREST.send(ask).data) as? [String: Any]
        return try XCTUnwrap(answer?["room_id"] as? String, "the server does not know \(alias)")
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
