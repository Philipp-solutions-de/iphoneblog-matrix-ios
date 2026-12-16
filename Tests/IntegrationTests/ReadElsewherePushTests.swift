import Combine
import XCTest
@testable import iphoneblog

/// A push read elsewhere leaves the lock screen (ios#417), against a real Synapse: the app runs
/// signed in, a second device of the same account (as the web chat does) reads a room message and
/// a thread reply, the sync brings its receipts, and the session's sweep removes the two pushes.
/// Notification Center is a shelf here; everything before it is the app's own code.
@MainActor
final class ReadElsewherePushTests: XCTestCase {
    @MainActor
    final class Shelf: PushShelf {
        var pushes: [(id: String, userInfo: [AnyHashable: Any])] = []
        func delivered() async -> [(id: String, userInfo: [AnyHashable: Any])] { pushes }
        func remove(_ ids: [String]) { pushes.removeAll { ids.contains($0.id) } }
    }

    func testAReceiptFromAnotherDeviceRemovesThePush() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let store = SessionStore(service: "read-elsewhere-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else {
            return XCTFail("not signed in: \(model.errorMessage ?? "no message")")
        }

        guard let other = env["IPHONEBLOG_TEST_USER2"], let otherPassword = env["IPHONEBLOG_TEST_PASSWORD2"] else {
            throw XCTSkip("no second test user configured")
        }
        // The other device: the same account, its own login, as the web chat. The messages come
        // from a second account.
        let web = try await Self.login(server: server, user: user, password: password)
        let writer = try await Self.login(server: server, user: other, password: otherPassword)
        let me = session.userID
        func webCall(_ method: String, _ path: String, _ body: [String: Any], as token: String? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: server.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)))
            request.httpMethod = method
            request.setValue("Bearer \(token ?? web)", forHTTPHeaderField: "Authorization")
            if method != "GET" { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(method) \(path)")
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }

        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let created = try await webCall("POST", "/_matrix/client/v3/createRoom",
                                        ["name": "Gelesen woanders", "preset": "private_chat", "invite": [me]], as: writer)
        let roomID = try XCTUnwrap(created["room_id"] as? String)
        let room = try XCTUnwrap(roomID.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        _ = try await webCall("POST", "/_matrix/client/v3/rooms/\(room)/join", [:])
        func send(_ body: String, root: String? = nil, _ n: Int) async throws -> (id: String, ts: Double) {
            var content: [String: Any] = ["msgtype": "m.text", "body": body]
            if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": root] }
            let sent = try await webCall("PUT", "/_matrix/client/v3/rooms/\(room)/send/m.room.message/r\(stamp)-\(n)", content, as: writer)
            let id = try XCTUnwrap(sent["event_id"] as? String)
            let event = try await webCall("GET", "/_matrix/client/v3/rooms/\(room)/event/\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)", [:])
            return (id, try XCTUnwrap(event["origin_server_ts"] as? Double))
        }
        let message = try await send("Im Raum", 1)
        let reply = try await send("Im Thread", root: message.id, 2)

        // Two pushes as the extension leaves them: room, event, thread root and the event's time.
        let shelf = Shelf()
        shelf.pushes = [
            ("room", ["room_id": roomID, "event_id": message.id, PushActions.eventTimeKey: NSNumber(value: message.ts)]),
            ("thread", ["room_id": roomID, "event_id": reply.id, PushActions.threadRootKey: message.id,
                        PushActions.eventTimeKey: NSNumber(value: reply.ts)]),
        ]
        let sweeper = ReadPushSweeper(state: .shared, shelf: shelf, interval: .seconds(3))
        sweeper.attach(roomsChanged: session.rooms.$rooms.map { _ in () }.eraseToAnyPublisher())
        defer { sweeper.detach() }

        // Wait until the app's sync knows the room; nothing is read yet, both pushes stay.
        let joined = Date().addingTimeInterval(30)
        while Date() < joined, (try? session.client.getRoom(roomId: roomID)) == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        let early = await ReadPushes.sweep(state: .shared, shelf: shelf, refresh: true)
        XCTAssertEqual(early, [], "removed before anything was read")

        // The other device reads the room's timeline: the room's push goes, the thread's stays.
        _ = try await webCall("POST", "/_matrix/client/v3/rooms/\(room)/receipt/m.read/\(message.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")",
                              ["thread_id": "main"])
        let roomGone = await waitFor(30) { !shelf.pushes.contains { $0.id == "room" } }
        XCTAssertTrue(roomGone, "the room's push stayed after the other device read the room")
        XCTAssertTrue(shelf.pushes.contains { $0.id == "thread" }, "the main receipt removed the thread's push")

        // It reads the thread: that push goes too. A thread's receipt changes no room in the
        // room list, so the sweep while in front finds it.
        _ = try await webCall("POST", "/_matrix/client/v3/rooms/\(room)/receipt/m.read/\(reply.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")",
                              ["thread_id": message.id])
        let threadGone = await waitFor(30) { shelf.pushes.isEmpty }
        XCTAssertTrue(threadGone, "the thread's push stayed after the other device read the thread")

        _ = try? await webCall("POST", "/_matrix/client/v3/rooms/\(room)/leave", [:])
        _ = try? await webCall("POST", "/_matrix/client/v3/rooms/\(room)/leave", [:], as: writer)
        _ = try? await webCall("POST", "/_matrix/client/v3/logout", [:])
        _ = try? await webCall("POST", "/_matrix/client/v3/logout", [:], as: writer)
        await model.signOut()
    }

    private func waitFor(_ seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return condition()
    }

    private static func login(server: String, user: String, password: String) async throws -> String {
        var request = URLRequest(url: try XCTUnwrap(URL(string: server.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/_matrix/client/v3/login")))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user], "password": password,
            "initial_device_display_name": "read-elsewhere test",
        ])
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(json["access_token"] as? String, "login: \(json)")
    }
}
