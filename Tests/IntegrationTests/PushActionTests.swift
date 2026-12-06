import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// The buttons under a push against a real Synapse: an answer, 👍 and "Gelesen", once through the
/// running session's client and once through the short-lived client a background launch opens
/// from the keychain, while the app's client runs beside it.
@MainActor
final class PushActionTests: XCTestCase {
    func testActionsReachTheServer() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let store = SessionStore(service: "push-action-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else {
            return XCTFail("not signed in: \(model.errorMessage ?? "no message")")
        }

        let created = try await session.api("POST", "/_matrix/client/v3/createRoom",
                                            body: Data(#"{"name":"Push-Aktionen","preset":"private_chat"}"#.utf8))
        let roomID = try XCTUnwrap((JSONSerialization.jsonObject(with: created) as? [String: Any])?["room_id"] as? String)
        let encoded = try XCTUnwrap(roomID.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        let sent = try await session.api("PUT", "/_matrix/client/v3/rooms/\(encoded)/send/m.room.message/p\(Int(Date().timeIntervalSince1970))",
                                         body: try JSONSerialization.data(withJSONObject: ["msgtype": "m.text", "body": "Gepusht"]))
        let eventID = try XCTUnwrap((JSONSerialization.jsonObject(with: sent) as? [String: Any])?["event_id"] as? String)
        let joined = Date().addingTimeInterval(30)
        while Date() < joined, (try? session.client.getRoom(roomId: roomID)) == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        let target = PushActions.Target(roomID: roomID, eventID: eventID)

        // The running app.
        try await PushActionHandler.perform(.reply("Antwort aus der Mitteilung"), on: target, port: SessionPort(session: session))
        try await PushActionHandler.perform(.react, on: target, port: SessionPort(session: session))
        // A background launch: its own client from the stored session.
        let standalone = try await StandalonePort.open(roomID: roomID, store: store)
        try await PushActionHandler.perform(.reply("Antwort aus dem Hintergrund"), on: target, port: standalone)
        try await PushActionHandler.perform(.markRead, on: target, port: standalone)

        let page = try await session.api("GET", "/_matrix/client/v3/rooms/\(encoded)/messages?dir=b&limit=20")
        let chunk = try XCTUnwrap((JSONSerialization.jsonObject(with: page) as? [String: Any])?["chunk"] as? [[String: Any]])
        func content(_ event: [String: Any]) -> [String: Any] { event["content"] as? [String: Any] ?? [:] }
        let replies = chunk.filter {
            (content($0)["m.relates_to"] as? [String: Any])?["m.in_reply_to"].flatMap { ($0 as? [String: Any])?["event_id"] as? String } == eventID
        }.compactMap { content($0)["body"] as? String }
        XCTAssertEqual(Set(replies), ["Antwort aus der Mitteilung", "Antwort aus dem Hintergrund"])
        let reaction = chunk.first { $0["type"] as? String == "m.reaction" }
        XCTAssertEqual((reaction.map(content)?["m.relates_to"] as? [String: Any])?["key"] as? String, "👍")

        _ = try? await session.api("POST", "/_matrix/client/v3/rooms/\(encoded)/leave", body: Data("{}".utf8))
        _ = try? await session.api("POST", "/_matrix/client/v3/rooms/\(encoded)/forget", body: Data("{}".utf8))
        await model.signOut()
    }
}
