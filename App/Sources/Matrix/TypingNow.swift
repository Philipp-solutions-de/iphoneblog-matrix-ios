import Foundation

/// Who types in a room at this moment. The SDK passes on only what changes while someone listens,
/// and the app listens to a room from its first opening on: whoever typed before that did not
/// show. Matrix has no call for the state either, but a sync that starts afresh (its own
/// `conn_id`, no `pos`) names everyone who types.
enum TypingNow {
    static let path = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync?timeout=0&set_presence=offline"

    static func body(roomID: String) -> Data? {
        try? JSONSerialization.data(withJSONObject: [
            "conn_id": "typing",
            "room_subscriptions": [roomID: ["timeline_limit": 0, "required_state": [[String]]()] as [String: Any]],
            "extensions": ["typing": ["enabled": true]],
        ])
    }

    /// A room the answer does not name has nobody typing. Nil: not an answer to this question.
    static func users(from data: Data, roomID: String) -> [String]? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], json["pos"] is String else { return nil }
        let typing = (json["extensions"] as? [String: Any])?["typing"] as? [String: Any]
        let room = (typing?["rooms"] as? [String: Any])?[roomID] as? [String: Any]
        return (room?["content"] as? [String: Any])?["user_ids"] as? [String] ?? []
    }
}

extension ChatSession {
    func typing(roomID: String) async -> [String]? {
        guard let (data, status) = try? await call("POST", TypingNow.path, body: TypingNow.body(roomID: roomID)),
              status == 200 else { return nil }
        return TypingNow.users(from: data, roomID: roomID)?.filter { $0 != userID }
    }
}
