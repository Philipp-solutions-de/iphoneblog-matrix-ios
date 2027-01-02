import IBChatKit
import XCTest
@testable import iphoneblog

/// An account's push rules as the test homeserver has them, asked past the app and its proxy. Not
/// the SDK's settings for a room: they call the Blog room muted for the silence under "Neue
/// Artikel" as well, whether its own rule is there or not (hub#279).
struct PushRulesOnServer {
    let server: String, token: String

    func list(_ kind: String) async throws -> [[String: Any]] {
        let answer = try await send("GET", "")
        guard answer.ok else { throw answer.failure }
        let rules = try JSONSerialization.jsonObject(with: answer.data) as? [String: Any]
        return try XCTUnwrap((rules?["global"] as? [String: Any])?[kind] as? [[String: Any]], "no \(kind) rules in the answer")
    }

    func ids(_ kind: String) async throws -> [String] { try await list(kind).compactMap { $0["rule_id"] as? String } }

    /// Whether the room's own rule is there, on, and says nothing.
    func isQuiet(_ roomID: String) async throws -> Bool {
        guard let rule = try await list("room").first(where: { $0["rule_id"] as? String == roomID }) else { return false }
        return rule["enabled"] as? Bool == true && (rule["actions"] as? [Any])?.isEmpty == true
    }

    /// A rule that is not there is gone as well.
    func delete(_ kind: String, _ id: String) async throws {
        let answer = try await send("DELETE", "global/\(kind)/\(MatrixREST.segment(id))")
        guard answer.ok || answer.status == 404 else { throw answer.failure }
    }

    private func send(_ method: String, _ path: String) async throws -> MatrixREST.Answer {
        let request = try XCTUnwrap(MatrixREST.request(method, homeserver: server, path: "/_matrix/client/v3/pushrules/\(path)", token: token))
        return try await MatrixREST.send(request)
    }
}
