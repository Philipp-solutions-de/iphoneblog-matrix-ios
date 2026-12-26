//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Direct messages on the chat server (hub#234). Every call is Matrix's own: a request is a room
// made with our field and an invitation with the sentence as its reason, a yes joins it, and a
// withdrawal leaves it. The server decides who may ask whom.

#if DIRECT_MESSAGES
import Foundation

@MainActor
struct DirectMessagesServer {
    /// One call with this account's token: its answer with the HTTP status, whatever it is. Throws
    /// only what the transport throws.
    typealias Call = @MainActor (_ method: String, _ path: String, _ body: Data?) async throws -> (Data, Int)

    /// The field in `m.room.create` that only the server can set; its value is the one who was asked.
    nonisolated static let field = "de.iphoneblog.dm"
    static let settingsType = "de.iphoneblog.dm_settings"

    let userID: String
    let call: Call

    // MARK: Is it on, may I ask, ask

    enum Switch: Equatable {
        case on(DirectMessagesAnswer.Limits), off
        /// No network, the server is away, or an answer that says neither: what was known stays.
        case noAnswer
    }

    /// Asked with an empty request, which makes no room. Only the server's own word for "no text"
    /// is a yes; any other 400 is not.
    func isOn() async -> Switch {
        guard let (status, json) = try? await create([:]) else { return .noAnswer }
        switch (status, json["errcode"] as? String) {
        case (400, Self.noText):
            guard let data = try? JSONSerialization.data(withJSONObject: json),
                  let limits = try? JSONDecoder().decode(DirectMessagesAnswer.Limits.self, from: data) else { return .off }
            return .on(limits)
        case (403, _), (400, "M_UNSUPPORTED_ROOM_VERSION"): return .off
        default: return .noAnswer
        }
    }

    /// Whether this person may be asked now; throws why not. Costs one of the few rooms an account
    /// may create in a minute, so it is asked when someone taps the button, not before.
    func checkMayAsk(_ person: String) async throws(DirectMessagesFailure) {
        guard let (status, json) = try? await create(["to": person]) else { throw .noAnswer }
        if status == 400, json["errcode"] as? String == Self.noText { return }
        throw Self.failure(status, json)
    }

    /// The room of the request. One call makes it and the invitation.
    func ask(_ person: String, text: String) async throws(DirectMessagesFailure) -> String {
        guard let (status, json) = try? await create(["to": person, "text": text]) else { throw .noAnswer }
        guard status == 200, let room = json["room_id"] as? String else { throw Self.failure(status, json) }
        await markDirect(room, with: person)
        return room
    }

    /// **Every room made with our field goes through here.** A server that does not know the field
    /// would make an ordinary room, so the call names a room version no server has: that one refuses,
    /// ours checks the field first and ignores the version.
    private func create(_ request: [String: Any]) async throws -> (Int, [String: Any]) {
        try await send("POST", "/_matrix/client/v3/createRoom", [Self.field: request, "room_version": "none"])
    }

    private static let noText = "DE.IPHONEBLOG.DM_TEXT"

    static func failure(_ status: Int, _ json: [String: Any]) -> DirectMessagesFailure {
        let room = json["room_id"] as? String
        return switch json["errcode"] as? String {
        case noText: .tooLongOrEmpty
        case "DE.IPHONEBLOG.DM_LINK": .link
        case "DE.IPHONEBLOG.DM_OFF": .takesNone
        case "DE.IPHONEBLOG.DM_WAITING": .waiting
        case "DE.IPHONEBLOG.DM_ANSWER": .answerTheirs(roomID: room)
        case "DE.IPHONEBLOG.DM_CONVERSATION": .conversation(roomID: room)
        case "DE.IPHONEBLOG.DM_LATER": .later((json["again_ts"] as? NSNumber).map { Date(milliseconds: $0.int64Value) })
        case "M_LIMIT_EXCEEDED": .tooMany
        case "M_FORBIDDEN": .off
        case "M_NOT_FOUND": .notPossible
        default: .noAnswer
        }
    }

    // MARK: Answering, withdrawing, the switch

    func accept(_ request: DirectMessagesAnswer.Received) async throws(DirectMessagesFailure) {
        try await answer("/_matrix/client/v3/join/\(MatrixREST.segment(request.id))")
        await markDirect(request.id, with: request.from)
    }

    /// The server takes the invitation back.
    func withdraw(_ id: String) async throws(DirectMessagesFailure) {
        try await answer("/_matrix/client/v3/rooms/\(MatrixREST.segment(id))/leave")
    }

    /// Refused: it has lapsed, was withdrawn, or one of the two is no longer in #one.
    private func answer(_ path: String) async throws(DirectMessagesFailure) {
        guard let (status, _) = try? await send("POST", path, [:]) else { throw .noAnswer }
        guard status != 200 else { return }
        throw status == 403 || status == 404 ? .gone : .noAnswer
    }

    /// Whether others may send this account requests; the server reads it before it lets one through.
    func setReceive(_ on: Bool) async throws(DirectMessagesFailure) {
        guard await put(Self.settingsType, ["receive": on]) else { throw .noAnswer }
    }

    // MARK: Seen and declined

    /// Adds to the newest value on the server and takes out what is no longer open. False: it did
    /// not arrive, and goes out again later.
    func write(_ marks: DirectMessagesMarks) async -> Bool {
        guard let now = await look(at: [], known: [], lapseDays: 0) else { return false }
        var new = now.marks.adding(marks).only(Set(now.received.map(\.id)))
        // The invitation of someone just blocked is no longer in the sync, and declined all the same.
        new.hidden.formUnion(marks.hidden)
        return new == now.marks ? true : await put(DirectMessagesMarks.type, new.content)
    }

    // MARK: What there is

    struct Look: Equatable {
        var received: [DirectMessagesAnswer.Received] = []
        var sent: [DirectMessagesAnswer.Sent] = []
        var conversations: [DirectMessagesAnswer.Conversation] = []
        var marks = DirectMessagesMarks()
        var receive = true
    }

    /// All open invitations, `rooms` (joined ones that may be ours) and this account's own data, in
    /// one request on a connection of its own. `known`: the rooms that were conversations before.
    /// Nil without an answer.
    func look(at rooms: Set<String>, known: Set<String>, lapseDays: Int) async -> Look? {
        let state = [["m.room.create", ""], ["m.room.member", "*"]]
        let body: [String: Any] = [
            "conn_id": "direct",
            "lists": ["asked": ["ranges": [[0, 99]], "filters": ["is_invite": true], "timeline_limit": 0, "required_state": [[String]]()]],
            "room_subscriptions": Dictionary(uniqueKeysWithValues: rooms.map { ($0, ["timeline_limit": 0, "required_state": state] as [String: Any]) }),
            "extensions": ["account_data": ["enabled": true]],
        ]
        guard let (status, json) = try? await send("POST", Self.syncPath, body), status == 200 else { return nil }
        var look = Look()
        let data = ((json["extensions"] as? [String: Any])?["account_data"] as? [String: Any])?["global"] as? [[String: Any]] ?? []
        func own(_ type: String) -> [String: Any]? { data.last { $0["type"] as? String == type }?["content"] as? [String: Any] }
        look.marks = .init(content: own(DirectMessagesMarks.type))
        look.receive = own(Self.settingsType)?["receive"] as? Bool ?? true

        for (id, value) in json["rooms"] as? [String: [String: Any]] ?? [:] {
            if let invitation = value["invite_state"] as? [[String: Any]] ?? value["stripped_state"] as? [[String: Any]] {
                if let request = received(id, invitation) { look.received.append(request) }
                continue
            }
            guard let room = Room(value["required_state"] as? [[String: Any]] ?? [], me: userID) else { continue }
            switch room.other?.membership {
            case "join"?: look.conversations.append(room.conversation(id, writable: true))
            case "invite"?: look.sent.append(room.request(id, text: room.other?.reason, lapseDays: lapseDays))
            default:
                // Gone from it: after a conversation, or without ever having been in it. The latter is
                // a no given in another client, which is not shown: it waits until it lapses.
                if room.wasAsked || known.contains(id) { look.conversations.append(room.conversation(id, writable: false)); continue }
                guard let past = await past(of: room.person, in: id) else { return nil }
                if past.hasJoined {
                    look.conversations.append(room.conversation(id, writable: false))
                } else {
                    look.sent.append(room.request(id, text: past.reason, lapseDays: lapseDays))
                }
            }
        }
        look.received.sort { $0.id < $1.id }
        look.sent.sort { ($0.sentTS, $0.id) > ($1.sentTS, $1.id) }
        look.conversations.sort { $0.roomID < $1.roomID }
        return look
    }

    private static let syncPath = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync?timeout=0&set_presence=offline"

    /// Who asks is the sender of this account's own membership, the sentence its reason.
    private func received(_ id: String, _ state: [[String: Any]]) -> DirectMessagesAnswer.Received? {
        guard Self.asked(state) == userID, let mine = Member.all(state)[userID], !mine.sender.isEmpty else { return nil }
        return .init(id: id, from: mine.sender, text: mine.reason ?? "")
    }

    private static func asked(_ state: [[String: Any]]) -> String? {
        let create = state.first { $0["type"] as? String == "m.room.create" }
        return (create?["content"] as? [String: Any])?[field] as? String
    }

    private struct Member {
        let membership: String, sender: String, reason: String?, ts: Int

        static func all(_ state: [[String: Any]]) -> [String: Member] {
            state.reduce(into: [:]) { members, event in
                guard event["type"] as? String == "m.room.member", let who = event["state_key"] as? String,
                      let content = event["content"] as? [String: Any] else { return }
                members[who] = Member(membership: content["membership"] as? String ?? "", sender: event["sender"] as? String ?? "",
                                      reason: content["reason"] as? String, ts: (event["origin_server_ts"] as? NSNumber)?.intValue ?? 0)
            }
        }
    }

    /// A room this account is in, with our field.
    @MainActor
    private struct Room {
        let person: String
        let other: Member?
        /// They asked, this account said yes: a conversation since then.
        let wasAsked: Bool
        private let madeTS: Int
        private let openedTS: Int

        init?(_ state: [[String: Any]], me: String) {
            let members = Member.all(state)
            // A room just left can still be asked for: the device learns of it a moment later.
            guard let asked = DirectMessagesServer.asked(state), members[me]?.membership == "join" else { return nil }
            let create = state.first { $0["type"] as? String == "m.room.create" }
            wasAsked = asked == me
            person = wasAsked ? members.keys.filter { $0 != me }.min() ?? create?["sender"] as? String ?? "" : asked
            other = members[person]
            madeTS = (create?["origin_server_ts"] as? NSNumber)?.intValue ?? 0
            openedTS = members.values.map(\.ts).max() ?? 0
        }

        func conversation(_ id: String, writable: Bool) -> DirectMessagesAnswer.Conversation {
            .init(roomID: id, with: person, openedTS: openedTS, writable: writable)
        }

        func request(_ id: String, text: String?, lapseDays: Int) -> DirectMessagesAnswer.Sent {
            .init(id: id, to: person, text: text ?? "", sentTS: madeTS, lapsesTS: madeTS + lapseDays * 86_400_000)
        }
    }

    /// Whether this person was ever in the room, and the sentence they were invited with, from the
    /// room's beginning. Nil without an answer.
    private func past(of person: String, in room: String) async -> (hasJoined: Bool, reason: String?)? {
        let filter = MatrixREST.segment(#"{"types":["m.room.member"]}"#)
        guard let (status, json) = try? await send("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(room))/messages?dir=f&limit=50&filter=\(filter)", nil),
              status == 200 else { return nil }
        let events = (json["chunk"] as? [[String: Any]] ?? []).filter { $0["state_key"] as? String == person }.compactMap { $0["content"] as? [String: Any] }
        return (events.contains { $0["membership"] as? String == "join" },
                events.first { $0["membership"] as? String == "invite" }?["reason"] as? String)
    }

    /// The event of the yes in a conversation: the first one with its field, from the room's
    /// beginning. A later one is somebody's own text. Nil: not there yet, or no answer.
    func yes(in room: String) async -> String? {
        let filter = MatrixREST.segment(#"{"types":["m.room.message"]}"#)
        guard let (status, json) = try? await send("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(room))/messages?dir=f&limit=20&filter=\(filter)", nil),
              status == 200 else { return nil }
        return (json["chunk"] as? [[String: Any]] ?? []).first {
            (($0["content"] as? [String: Any])?["de.iphoneblog.dm_accepted"] as? NSNumber)?.boolValue == true
        }?["event_id"] as? String
    }

    // MARK: This account's data

    /// `m.direct`, as for any room of two, for the clients that sort by it. Nothing here reads it.
    private func markDirect(_ room: String, with person: String) async {
        guard let (status, json) = try? await send("GET", dataPath("m.direct"), nil), status == 200 || status == 404 else { return }
        var direct = status == 200 ? json : [:]
        let rooms = direct[person] as? [String] ?? []
        guard !rooms.contains(room) else { return }
        direct[person] = rooms + [room]
        _ = await put("m.direct", direct)
    }

    private func dataPath(_ type: String) -> String {
        "/_matrix/client/v3/user/\(MatrixREST.segment(userID))/account_data/\(type)"
    }

    private func put(_ type: String, _ content: [String: Any]) async -> Bool {
        (try? await send("PUT", dataPath(type), content))?.0 == 200
    }

    private func send(_ method: String, _ path: String, _ body: [String: Any]?) async throws -> (Int, [String: Any]) {
        let (data, status) = try await call(method, path, try body.map { try JSONSerialization.data(withJSONObject: $0) })
        return (status, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }
}
#endif
