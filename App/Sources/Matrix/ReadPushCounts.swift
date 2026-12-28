import Foundation

/// **Pushes read elsewhere leave the lock screen while the app is closed** (ios#471, after #417).
///
/// When another device reads, Synapse sends only a badge push, and Sygnal sends it as a bare
/// `aps.badge`: it wakes neither the app nor the notification extension, so the app's own sweep
/// (ReadPushes) cannot run until the app is opened. The next message push does wake the
/// extension. It then asks the server once for the unread counts of the rooms that have pushes on
/// the lock screen and removes the pushes those counts show as read.
///
/// **The server's counts, not receipts.** One stateless `/sync` (no `since`, no stored filter, so
/// the app's own sync position is untouched): only those rooms, one timeline event, no state, no
/// receipts, with `unread_thread_notifications`, so the room's count is its own timeline's and
/// each thread has its own. Those are the notifications after this account's newest receipt, any
/// device's.
///
/// **The rule never removes an unread push.** The unread notifications of a timeline are its newest
/// N notified events, and every push is one of them. So of the pushes delivered for that timeline,
/// the newest N stay and the older ones go; with a count of 0, all go. The push arriving now is
/// one of the N when it is in that timeline and is not delivered yet, so it is taken off N. Pushes
/// whose event time is unknown cannot be ordered: they go only when the count is 0.
enum ReadPushCounts {
    /// A delivered push: its id, where it belongs, and its event's server time when known.
    struct Push: Equatable {
        let id: String
        let roomID: String
        let threadRoot: String?
        let date: Date?
        /// Only news of a followed place (RingsOnce).
        let followed: Bool

        init(id: String, roomID: String, threadRoot: String?, date: Date?, followed: Bool = false) {
            self.id = id
            self.roomID = roomID
            self.threadRoot = threadRoot
            self.date = date
            self.followed = followed
        }

        /// From a delivered push's userInfo as the extension left it; nil when it is not a
        /// message push (no room or event).
        init?(id: String, userInfo: [AnyHashable: Any]) {
            guard let target = PushActions.Target(userInfo: userInfo) else { return nil }
            self.init(id: id, roomID: target.roomID, threadRoot: target.threadRoot, date: Self.date(from: userInfo),
                      followed: userInfo[PushActions.followedKey] as? Bool ?? false)
        }

        /// The event's server time the extension stored (`PushActions.eventTimeKey`, ms).
        static func date(from userInfo: [AnyHashable: Any]) -> Date? {
            let millis: Double? = switch userInfo[PushActions.eventTimeKey] {
            case let number as NSNumber: number.doubleValue
            case let text as String: Double(text)
            default: nil
            }
            guard let millis, millis > 0 else { return nil }
            return Date(timeIntervalSince1970: millis / 1000)
        }
    }

    /// One timeline: a room's own (`root` nil) or a thread.
    struct Timeline: Hashable {
        let roomID: String
        let root: String?
    }

    /// The server's unread notifications per timeline, for the rooms it answered for. A room it
    /// answered for and a thread missing from its answer have none.
    struct Counts: Equatable {
        var rooms: [String: Int] = [:]
        var threads: [Timeline: Int] = [:]

        /// nil: the server said nothing about this room, so nothing of it goes.
        func unread(_ timeline: Timeline) -> Int? {
            guard rooms[timeline.roomID] != nil else { return nil }
            if timeline.root == nil { return rooms[timeline.roomID] }
            return threads[timeline] ?? 0
        }
    }

    /// The pushes to remove. `arriving`: the timeline of the push the extension is filling now,
    /// counted by the server but not delivered yet.
    static func read(_ pushes: [Push], counts: Counts, arriving: Timeline?) -> [String] {
        var byTimeline: [Timeline: [Push]] = [:]
        for push in pushes { byTimeline[Timeline(roomID: push.roomID, root: push.threadRoot), default: []].append(push) }
        var read: [String] = []
        for (timeline, group) in byTimeline {
            guard var unread = counts.unread(timeline) else { continue }
            if timeline == arriving { unread -= 1 }
            unread = max(unread, 0)
            if unread == 0 {
                read += group.map(\.id)
                continue
            }
            // Unknown times cannot be ranked: such a group waits for a count of 0.
            guard group.allSatisfy({ $0.date != nil }) else { continue }
            let newestFirst = group.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            read += newestFirst.dropFirst(unread).map(\.id)
        }
        return read.sorted()
    }

    /// The `/sync` path: these rooms only (nil: every room of the account, for Für dich's number,
    /// ForYouBadge), the counts and nothing else; `timeout=0` answers at once.
    /// Each request differs (`nonce` in `not_rooms`, which names no room): Synapse answers an
    /// identical /sync from its cache for about two minutes, and the second push in that time got
    /// the counts from before the read (ReadElsewherePushTests).
    /// `set_presence=offline`: without a word Synapse takes a `/sync` for somebody who is active, and
    /// this one goes out with the phone in the pocket (hub#237).
    /// `posts`: with each room's newest posts, that many, instead of its newest event (RingsOnce).
    static func syncPath(rooms: [String]?, posts: Int? = nil, nonce: String = UUID().uuidString) -> String? {
        var timeline: [String: Any] = ["limit": posts ?? 1, "unread_thread_notifications": true]
        if posts != nil {
            timeline["types"] = ["m.room.message", "m.sticker", "m.poll.start", "org.matrix.msc3381.poll.start"]
        }
        var room: [String: Any] = [
            "not_rooms": ["!\(nonce):nonce.invalid"],
            "timeline": timeline,
            "state": ["types": [String]()],
            "ephemeral": ["types": [String]()],
            "account_data": ["types": [String]()],
        ]
        if let rooms { room["rooms"] = rooms.sorted() }
        let filter: [String: Any] = [
            "room": room,
            "presence": ["types": [String]()],
            "account_data": ["types": [String]()],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: filter, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8),
              let query = json.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return "/_matrix/client/v3/sync?timeout=0&set_presence=offline&filter=" + query
    }

    /// The server's counts for these rooms, with the account's token; nil without an answer.
    static func fetch(homeserver: String, token: String, rooms: [String], timeout: TimeInterval = 7) async -> Counts? {
        guard !rooms.isEmpty, let path = syncPath(rooms: rooms),
              let request = MatrixREST.request(homeserver: homeserver, path: path, token: token, timeout: timeout),
              let answer = try? await MatrixREST.send(request), answer.status == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else { return nil }
        return counts(fromSync: json)
    }

    /// The counts from the `/sync` answer; `highlight_count` for the ones that mean me.
    static func counts(fromSync json: [String: Any], of key: String = "notification_count") -> Counts {
        var counts = Counts()
        let joined = (json["rooms"] as? [String: Any])?["join"] as? [String: Any] ?? [:]
        for (roomID, value) in joined {
            guard let room = value as? [String: Any] else { continue }
            let notifications = room["unread_notifications"] as? [String: Any]
            counts.rooms[roomID] = Self.int(notifications?[key]) ?? 0
            for (root, thread) in room["unread_thread_notifications"] as? [String: Any] ?? [:] {
                let count = Self.int((thread as? [String: Any])?[key]) ?? 0
                counts.threads[Timeline(roomID: roomID, root: root)] = count
            }
        }
        return counts
    }

    private static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let int as Int: int
        default: nil
        }
    }
}
