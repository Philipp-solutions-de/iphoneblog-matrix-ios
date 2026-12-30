import Foundation

#if DIRECT_MESSAGES
/// What a push for a request says (hub#234, ios#659): who asks, nothing of the request's text. The push
/// itself names nobody. The device reads the name from its open invitations; without an answer the
/// push's own words stay. Shared with the notification extension, so it holds no SDK code.
enum RequestPush {
    static let title = "Neue Anfrage"
    static let anonymousBody = "Jemand möchte mit dir schreiben."
    static func body(name: String) -> String { "\(name) möchte mit dir schreiben." }

    /// In this device's pusher: the app here opens a push for a request. Without it the server names no
    /// room in one, because versions before 1.2.2 open another room then. Each start registers the pusher
    /// again, so the server knows after the first start of a new version. It comes back in every push
    /// and means nothing there.
    static let understoodKey = "de.iphoneblog.requests"

    /// The field in `m.room.create` that makes an invitation a request; its value is who was asked.
    static let field = "de.iphoneblog.dm"

    /// This account's open invitations, on a connection of its own.
    static let path = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync?timeout=0&set_presence=offline"
    static var body: [String: Any] {
        ["conn_id": "request-push",
         "lists": ["asked": ["ranges": [[0, 99]], "filters": ["is_invite": true], "timeline_limit": 0, "required_state": [[String]]()] as [String: Any]]]
    }

    /// Who asks `me` in `roomID`, by name. Nil: no open request there.
    static func name(in answer: [String: Any], roomID: String, me: String) -> String? {
        guard let room = (answer["rooms"] as? [String: Any])?[roomID] as? [String: Any],
              let state = room["invite_state"] as? [[String: Any]] ?? room["stripped_state"] as? [[String: Any]] else { return nil }
        func content(_ type: String, _ key: String) -> [String: Any]? {
            state.first { $0["type"] as? String == type && $0["state_key"] as? String == key }?["content"] as? [String: Any]
        }
        guard content("m.room.create", "")?[field] as? String == me,
              let sender = state.first(where: { $0["type"] as? String == "m.room.member" && $0["state_key"] as? String == me })?["sender"] as? String,
              sender != me else { return nil }
        return PushText.senderName(content("m.room.member", sender)?["displayname"] as? String, userID: sender)
    }
}
#endif
