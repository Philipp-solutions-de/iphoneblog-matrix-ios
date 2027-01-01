import IBChatKit
import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// What the web chat or the website changes while the app sits in front and nobody touches it
/// (hub#212, hub#149), against a real Synapse. The other device is plain requests, the same the web
/// chat sends (chat-web e2e/stepset.spec.ts and e2e/chat.ts).
@MainActor
final class StepsAndNameElsewhereTests: XCTestCase {
    /// A room and a thread set to Stumm, Folgen and Normal elsewhere.
    func testStepsSetElsewhereReachTheIdleApp() async throws {
        let web = try await Device()
        let (model, session, store) = try await signIn(web)
        defer { store.delete() }
        let listed = await holds(within: 90) { !session.oneRooms.isEmpty && ChatSteps.shared.settings != nil }
        XCTAssertTrue(listed, "no #one rooms, or the steps were never read")
        let room = try XCTUnwrap(session.oneRooms.first?.id)
        let id = MatrixREST.segment(room)
        let roomRule = "/pushrules/global/room/\(id)", data = "/user/\(MatrixREST.segment(web.userID))/account_data/"
        addTeardownBlock {
            _ = try? await web.call("DELETE", roomRule)
            _ = try? await web.call("PUT", data + "de.iphoneblog.steps", ["v": 1])
            _ = try? await web.call("PUT", data + "de.iphoneblog.hidden_threads", ["hidden": [Any]()])
            await web.signOut()
        }
        func step() -> ChatStep? { ChatSteps.shared.settings?.room(room) }
        XCTAssertEqual(step(), .normal, "an earlier test left a step: this proves nothing")
        try await Task.sleep(for: .seconds(5)) // what the start brought has settled

        // The room: the entry first, then the silent rule; off Stumm the other way round.
        _ = try await web.call("PUT", data + "de.iphoneblog.steps", ["v": 1, "rooms": [room: "stumm"], "lifted": [String]()])
        _ = try await web.call("PUT", roomRule, ["actions": [Any]()])
        let muted = await holds(within: 15) { step() == .muted }
        XCTAssertTrue(muted, "the room set to Stumm elsewhere is not on Stumm here")
        _ = try await web.call("DELETE", roomRule)
        _ = try await web.call("PUT", data + "de.iphoneblog.steps", ["v": 1, "rooms": [String: String](), "lifted": [String]()])
        let normal = await holds(within: 15) { step() == .normal }
        XCTAssertTrue(normal, "the room set back to Normal elsewhere is not on Normal here")

        // A thread on Folgen is a rule, one on Stumm an entry of the hidden list.
        let sent = try await web.call("PUT", "/rooms/\(id)/send/m.room.message/s\(UUID().uuidString)", ["msgtype": "m.text", "body": "Stufen von woanders"])
        let root = try XCTUnwrap(sent["event_id"] as? String)
        func thread() -> ChatStep? { ChatSteps.shared.settings?.thread(roomID: room, root: root).step }
        let threadRule = "/pushrules/global/underride/\(MatrixREST.segment("de.iphoneblog.thread.\(room).\(root)"))"
        _ = try await web.call("PUT", threadRule, [
            "conditions": [["kind": "event_match", "key": "room_id", "pattern": room],
                           ["kind": "event_match", "key": "content.m\\.relates_to.rel_type", "pattern": "m.thread"],
                           ["kind": "event_match", "key": "content.m\\.relates_to.event_id", "pattern": root]],
            "actions": ["notify", ["set_tweak": "sound", "value": "default"]],
        ])
        let followed = await holds(within: 15) { thread() == .followed }
        XCTAssertTrue(followed, "the thread set to Folgen elsewhere is not on Folgen here")
        _ = try await web.call("PUT", data + "de.iphoneblog.hidden_threads", ["hidden": [["room_id": room, "event_id": root, "hidden_ts": 1]]])
        _ = try? await web.call("DELETE", threadRule) // the app takes it away by itself, too
        let threadMuted = await holds(within: 15) { thread() == .muted }
        XCTAssertTrue(threadMuted, "the thread set to Stumm elsewhere is not on Stumm here")
        // Back to Normal changes the list alone, no rule. "Threads" reads it while it is on screen.
        _ = try await web.call("PUT", data + "de.iphoneblog.hidden_threads", ["hidden": [Any]()])
        let threadNormal = await holds(within: 15) {
            await ChatThreadHidden.shared.reload()
            return thread() == .normal
        }
        XCTAssertTrue(threadNormal, "the thread set back to Normal elsewhere is not on Normal here")
        await model.signOut()
    }

    /// The server takes a new display name; a message written before it shows it here.
    func testANameChangedElsewhereStandsAtMyMessages() async throws {
        let web = try await Device()
        let profile = "/profile/\(MatrixREST.segment(web.userID))/displayname"
        let before = try await web.call("GET", profile)["displayname"] as? String
        let (model, session, store) = try await signIn(web)
        defer { store.delete() }
        let created = try await web.call("POST", "/createRoom", ["name": "Neuer Name", "preset": "private_chat"])
        let room = try XCTUnwrap(created["room_id"] as? String)
        let id = MatrixREST.segment(room)
        addTeardownBlock {
            _ = try? await web.call("PUT", profile, ["displayname": before ?? ""])
            _ = try? await web.call("POST", "/rooms/\(id)/leave", [:])
            await web.signOut()
        }
        let sent = try await web.call("PUT", "/rooms/\(id)/send/m.room.message/n\(UUID().uuidString)", ["msgtype": "m.text", "body": "Vor dem neuen Namen"])
        let message = try XCTUnwrap(sent["event_id"] as? String)
        let synced = await holds(within: 30) { (try? session.client.getRoom(roomId: room)) != nil }
        XCTAssertTrue(synced, "the room did not sync")
        let timeline = try await XCTUnwrap(try session.client.getRoom(roomId: room)).timeline()
        func name() async -> String? {
            guard case .ready(let name, _, _, _, _)? = try? await timeline.getEventTimelineItemByEventId(eventId: message).senderProfile else { return nil }
            return name
        }
        let shown = await holds(within: 30) { await name() != nil }
        XCTAssertTrue(shown, "the message has no name to start with")

        let new = "Neuer Name \(Int(Date().timeIntervalSince1970))"
        _ = try await web.call("PUT", profile, ["displayname": new])
        let renamed = await holds(within: 15) { await name() == new }
        let now = await name()
        XCTAssertTrue(renamed, "the message still shows \(now ?? "no name")")
        XCTAssertEqual(session.userID, web.userID, "the handle stays")
        await model.signOut()
    }

    // MARK: -

    private func signIn(_ device: Device) async throws -> (AppModel, ChatSession, SessionStore) {
        let store = SessionStore(service: "steps-and-name-tests.\(UUID().uuidString)")
        let model = AppModel(homeserverURL: device.server, store: store)
        await model.signIn(username: device.user, password: device.password)
        guard case .signedIn(let session) = model.state else {
            XCTFail("not signed in: \(model.errorMessage ?? "no message")")
            throw URLError(.userAuthenticationRequired)
        }
        return (model, session, store)
    }

    private func holds(within seconds: TimeInterval, _ condition: () async -> Bool) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return await condition()
    }

    /// The same account on another device, as plain requests.
    @MainActor
    private final class Device {
        let server: String, user: String, password: String
        private(set) var userID = ""
        private var token = ""

        init() async throws {
            let env = ProcessInfo.processInfo.environment
            guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
                  let password = env["IPHONEBLOG_TEST_PASSWORD"] else { throw XCTSkip("no test homeserver configured") }
            (self.server, self.user, self.password) = (server, user, password)
            let answer = try await call("POST", "/login", ["type": "m.login.password", "identifier": ["type": "m.id.user", "user": user],
                                                           "password": password])
            token = try XCTUnwrap(answer["access_token"] as? String)
            userID = try XCTUnwrap(answer["user_id"] as? String)
        }

        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            let data = try body.map { try JSONSerialization.data(withJSONObject: $0) }
            let request = try XCTUnwrap(MatrixREST.request(method, homeserver: server, path: "/_matrix/client/v3" + path, token: token, body: data))
            let answer = try await MatrixREST.send(request)
            guard answer.ok else { throw answer.failure }
            return (try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any]) ?? [:]
        }

        func signOut() async { _ = try? await call("POST", "/logout", [:]) }
    }
}
