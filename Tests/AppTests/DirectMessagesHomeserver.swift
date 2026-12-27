#if DIRECT_MESSAGES
import Foundation
@testable import iphoneblog

/// A chat server for the unit tests of direct messages (hub#234): rooms, invitations and account
/// data as Matrix gives them out, and the refusals a test sets.
@MainActor
final class DirectMessagesHomeserver {
    struct Member { var membership: String, sender: String, reason: String?, ts: Int }
    struct Room {
        var mark: Any?
        var madeTS = 1000
        var members: [String: Member]
        /// Membership from the room's beginning, as `/messages` has it.
        var past: [(who: String, membership: String, reason: String?)] = []
        /// Its messages, the oldest first: event ID and content.
        var messages: [(id: String, content: [String: Any])] = []
    }

    let me = "@ich:test"
    var offline = false
    /// What `createRoom` answers to an empty request, one with a person, and one with a text; nil: it goes through.
    var onAnswer: (Int, [String: Any]) = (400, ["errcode": "DE.IPHONEBLOG.DM_TEXT", "text": 140, "lapse_days": 14, "again_days": 30])
    var refusal: (Int, [String: Any])?
    var joinStatus = 200, leaveStatus = 200
    var rooms: [String: Room] = [:]
    var data: [String: [String: Any]] = [:]
    /// "METHOD path", without the query, and the bodies in the same order.
    private(set) var calls: [String] = []
    private(set) var bodies: [[String: Any]] = []

    var server: DirectMessagesServer { .init(userID: me) { [unowned self] in try answer($0, $1, $2) } }

    func bodies(_ end: String) -> [[String: Any]] { zip(calls, bodies).filter { $0.0.hasSuffix(end) }.map(\.1) }
    func count(_ end: String) -> Int { bodies(end).count }

    /// `person` asks this account.
    func ask(_ id: String, from person: String = "@rico:test", _ text: String = "Hallo") {
        rooms[id] = Room(mark: me, members: [person: .init(membership: "join", sender: person, reason: nil, ts: 1000),
                                             me: .init(membership: "invite", sender: person, reason: text, ts: 1100)])
    }

    /// This account asked; `membership` is the other one's now.
    func asked(_ id: String, _ person: String = "@rico:test", _ text: String = "Hallo", membership: String = "invite", hasJoined: Bool = false, madeTS: Int = 1000) {
        rooms[id] = Room(mark: person, madeTS: madeTS,
                         members: [me: .init(membership: "join", sender: me, reason: nil, ts: madeTS),
                                   person: .init(membership: membership, sender: membership == "invite" ? me : person,
                                                 reason: membership == "invite" ? text : nil, ts: madeTS + 100)],
                         past: [(me, "join", nil), (person, "invite", text)] + (hasJoined ? [(person, "join", nil)] : []) + (membership == "leave" ? [(person, "leave", nil)] : []))
    }

    private func answer(_ method: String, _ path: String, _ body: Data?) throws -> (Data, Int) {
        if offline { throw URLError(.notConnectedToInternet) }
        let wantsMessages = path.contains("m.room.message")
        let path = String(path.split(separator: "?")[0]).removingPercentEncoding ?? path
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        calls.append(method + " " + path)
        bodies.append(json)
        let (status, answer) = answer(method, path, json, wantsMessages: wantsMessages)
        return (try JSONSerialization.data(withJSONObject: answer), status)
    }

    private func answer(_ method: String, _ path: String, _ body: [String: Any], wantsMessages: Bool) -> (Int, [String: Any]) {
        let parts = path.split(separator: "/").map(String.init)
        if path.hasSuffix("/createRoom") {
            let request = body["de.iphoneblog.dm"] as? [String: Any] ?? [:]
            guard let to = request["to"] as? String else { return onAnswer }
            if let refusal { return refusal }
            guard let text = request["text"] as? String else { return (400, ["errcode": "DE.IPHONEBLOG.DM_TEXT"]) }
            asked("!new:test", to, text)
            return (200, ["room_id": "!new:test"])
        }
        if path.contains("/account_data/"), let type = parts.last {
            if method == "PUT" { data[type] = body; return (200, [:]) }
            return data[type].map { (200, $0) } ?? (404, ["errcode": "M_NOT_FOUND"])
        }
        if path.hasSuffix("/sync") { return (200, sync(body)) }
        if path.hasSuffix("/leave") {
            if leaveStatus == 200 { rooms[parts[parts.count - 2]]?.members[me]?.membership = "leave" }
            return (leaveStatus, [:])
        }
        if path.contains("/join/"), let id = parts.last {
            if joinStatus == 200 { rooms[id]?.members[me] = .init(membership: "join", sender: me, reason: nil, ts: 2000) }
            return (joinStatus, ["room_id": id])
        }
        if path.hasSuffix("/messages"), wantsMessages {
            return (200, ["chunk": rooms[parts[parts.count - 2]]?.messages.map { ["type": "m.room.message", "event_id": $0.id, "content": $0.content] } ?? []])
        }
        if path.hasSuffix("/messages") {
            return (200, ["chunk": rooms[parts[parts.count - 2]]?.past.map { event in
                ["type": "m.room.member", "state_key": event.who, "content": ["membership": event.membership, "reason": event.reason as Any? ?? NSNull()]]
            } ?? []])
        }
        return (404, [:])
    }

    /// Invitations always, stripped as Matrix does; joined rooms only as subscribed.
    private func sync(_ body: [String: Any]) -> [String: Any] {
        let wanted = Set((body["room_subscriptions"] as? [String: Any] ?? [:]).keys)
        var answer: [String: Any] = [:]
        for (id, room) in rooms {
            let invited = room.members[me]?.membership == "invite"
            guard invited || wanted.contains(id) else { continue }
            var create: [String: Any] = ["type": "m.room.create", "state_key": "", "sender": "@wer:test", "content": room.mark.map { ["de.iphoneblog.dm": $0] } ?? [:]]
            if !invited { create["origin_server_ts"] = room.madeTS }
            let members = room.members.map { who, member -> [String: Any] in
                var content: [String: Any] = ["membership": member.membership]
                content["reason"] = member.reason
                var event: [String: Any] = ["type": "m.room.member", "state_key": who, "sender": member.sender, "content": content]
                if !invited { event["origin_server_ts"] = member.ts }
                return event
            }
            answer[id] = [invited ? "invite_state" : "required_state": [create] + members]
        }
        return ["pos": "1", "rooms": answer,
                "extensions": ["account_data": ["global": data.map { ["type": $0.key, "content": $0.value] as [String: Any] }]]]
    }
}
#endif
