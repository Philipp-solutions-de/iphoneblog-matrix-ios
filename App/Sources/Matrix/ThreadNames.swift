import Foundation

/// Thread names (Thorsten, 2026-12-02 22:24, "Bau das mal"; the rule of 2026-12-04, "Gleiche Logik
/// in App und Web"). The shared rule: iphoneblog-wordpress docs/chat.md, Interfaces, Thread names.
///
/// A name is its own event in the room, not an edit of the start post:
///
///     type     de.iphoneblog.thread.name
///     content  { "name": "…", "m.relates_to": { "rel_type": "m.reference", "event_id": <start post> } }
///
/// Who may name a thread: an admin, always; the thread's owner (who wrote its start post), unless
/// an admin set the title; anyone who may write in the room, while the thread has no title. The
/// name events are read oldest first and each counts only if its sender was allowed then; the
/// others are skipped. An empty name takes the title away. Power levels are the room's current
/// ones. Stock Matrix clients do not know the type and show nothing.
///
/// The name is the thread's title in the thread screen, the Threads list and "Für dich".
@MainActor
final class ThreadNames: ObservableObject {
    static let eventType = "de.iphoneblog.thread.name"
    /// The power level from which a member is an admin (Element's "Admin").
    static let adminLevel = 100

    /// Names by `roomID|rootEventID`; a thread without a name has no key.
    @Published private(set) var names: [String: String] = [:]
    /// A tap on the thread's title asks the thread menu for its rename sheet (Thorsten,
    /// 2026-12-04: "Thread umbenennen soll auch bei Klick auf den Titel funktionieren").
    @Published var renameRequest: Router.ThreadRoute?

    private weak var session: ChatSession?
    private var creators: [String: String] = [:]
    /// The title and whether an admin set it, by key, as `resolve` left them.
    private var states: [String: Resolved] = [:]
    private var levels: [String: (power: Power, at: Date)] = [:]
    private var fetched: [String: Date] = [:]
    private var running: Set<String> = []

    static func key(_ roomID: String, _ rootEventID: String) -> String { roomID + "|" + rootEventID }

    func attach(to session: ChatSession) { self.session = session }

    func name(roomID: String, rootEventID: String) -> String? { names[Self.key(roomID, rootEventID)] }

    // MARK: Rules

    struct NameEvent: Equatable {
        let sender: String
        let name: String
    }

    /// What a room allows: its current power levels, and its creators (room version 12, who
    /// rank above every level).
    struct Power: Equatable {
        var users: [String: Int] = [:]
        var usersDefault = 0
        /// The level `m.room.message` needs (events, else events_default).
        var writeLevel = 0
        var creators: Set<String> = []

        func level(_ userID: String) -> Int { users[userID] ?? usersDefault }
        func isAdmin(_ userID: String) -> Bool { creators.contains(userID) || level(userID) >= ThreadNames.adminLevel }
        func canWrite(_ userID: String) -> Bool { isAdmin(userID) || level(userID) >= writeLevel }
    }

    /// A thread's title and whether an admin set it.
    struct Resolved: Equatable {
        var title: String?
        var byAdmin = false
    }

    /// Whether `userID` may set the title now.
    static func may(rename userID: String, owner: String?, state: Resolved, power: Power) -> Bool {
        power.isAdmin(userID) || (userID == owner && !state.byAdmin) || (state.title == nil && power.canWrite(userID))
    }

    /// The title from the name events, oldest first: each counts if its sender was allowed by
    /// the title the events before it left.
    static func resolve(_ oldestFirst: [NameEvent], owner: String?, power: Power) -> Resolved {
        var state = Resolved()
        for event in oldestFirst where may(rename: event.sender, owner: owner, state: state, power: power) {
            let name = clean(event.name)
            state.title = name.isEmpty ? nil : name
            state.byAdmin = power.isAdmin(event.sender) && state.title != nil
        }
        return state
    }

    /// One line, no surrounding space, at most 80 characters.
    static func clean(_ name: String) -> String {
        let line = name.components(separatedBy: .newlines).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespaces).prefix(80))
    }

    /// The event content for a new name.
    static func content(name: String, rootEventID: String) -> [String: Any] {
        ["name": clean(name), "m.relates_to": ["rel_type": "m.reference", "event_id": rootEventID]]
    }

    /// The events of a relations page (`/relations/{root}/m.reference/de.iphoneblog.thread.name`),
    /// in the page's order, and the token for the next page.
    static func page(_ data: Data) -> (events: [NameEvent], next: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chunk = json["chunk"] as? [[String: Any]] else { return ([], nil) }
        let events: [NameEvent] = chunk.compactMap { event in
            guard event["type"] as? String == eventType, let sender = event["sender"] as? String,
                  let content = event["content"] as? [String: Any], let name = content["name"] as? String else { return nil }
            return NameEvent(sender: sender, name: name)
        }
        return (events, json["next_batch"] as? String)
    }

    /// Room versions from 12 on rank their creators above every power level.
    static func isCreatorVersion(_ version: String?) -> Bool {
        guard let version, let number = Int(version) else { return false }
        return number >= 12
    }

    /// The power levels and creators from the room's state events.
    static func power(levels: [String: Any]?, create: [String: Any]?) -> Power {
        var power = Power()
        if let levels {
            power.users = (levels["users"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
            power.usersDefault = (levels["users_default"] as? NSNumber)?.intValue ?? 0
            let events = levels["events"] as? [String: Any] ?? [:]
            power.writeLevel = (events["m.room.message"] as? NSNumber)?.intValue
                ?? (levels["events_default"] as? NSNumber)?.intValue ?? 0
        }
        // Room version 12 and later: the creators stand above the power levels.
        if let create, isCreatorVersion(create["room_version"] as? String) {
            if let sender = create["sender"] as? String { power.creators.insert(sender) }
            for id in create["additional_creators"] as? [String] ?? [] { power.creators.insert(id) }
        }
        return power
    }

    // MARK: Server

    /// Loads a thread's name, at most once a minute unless `force`.
    func load(roomID: String, rootEventID: String, creator: String? = nil, force: Bool = false) async {
        let key = Self.key(roomID, rootEventID)
        if let creator { creators[key] = creator }
        if !force, let last = fetched[key], Date().timeIntervalSince(last) < 60 { return }
        guard running.insert(key).inserted, let session else { return }
        defer { running.remove(key) }
        guard let room = Self.encode(roomID), let root = Self.encode(rootEventID) else { return }
        // Oldest first, every page (at most 10 of 50).
        var events: [NameEvent] = []
        var from: String?
        for _ in 0..<10 {
            let token = from.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+"))) }
            let path = "/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.reference/\(Self.eventType)?dir=f&limit=50"
                + (token.map { "&from=\($0)" } ?? "")
            guard let data = try? await session.api("GET", path) else { return }
            let page = Self.page(data)
            events += page.events
            guard let next = page.next else { break }
            from = next
        }
        fetched[key] = Date()
        let state: Resolved
        if events.isEmpty {
            state = Resolved()
        } else {
            let owner = await self.creator(roomID: roomID, rootEventID: rootEventID)
            state = Self.resolve(events, owner: owner, power: await power(roomID: roomID))
        }
        states[key] = state
        if names[key] != state.title { names[key] = state.title }
    }

    /// Loads the names of many threads, one after another.
    func load(_ threads: [(roomID: String, rootEventID: String, creator: String?)]) async {
        for thread in threads {
            await load(roomID: thread.roomID, rootEventID: thread.rootEventID, creator: thread.creator)
        }
    }

    /// Finds the named threads of these rooms: the newest name events of each room, whose
    /// threads are then loaded by the rule (every named thread belongs in the Threads list).
    func discover(roomIDs: [String]) async {
        guard let session else { return }
        let filter = #"{"types":["\#(Self.eventType)"]}"#
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#")))!
        var threads: [(roomID: String, rootEventID: String, creator: String?)] = []
        for roomID in roomIDs {
            guard let room = Self.encode(roomID),
                  let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/messages?dir=b&limit=100&filter=\(filter)"),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            var seen = Set<String>()
            for event in json["chunk"] as? [[String: Any]] ?? [] {
                guard event["type"] as? String == Self.eventType,
                      let relation = (event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any],
                      relation["rel_type"] as? String == "m.reference", let root = relation["event_id"] as? String,
                      seen.insert(root).inserted else { continue }
                threads.append((roomID, root, nil))
            }
        }
        await load(threads)
    }

    /// Whether the signed-in person may name this thread now (the shared rule).
    func mayRename(roomID: String, rootEventID: String) async -> Bool {
        guard let session else { return false }
        let key = Self.key(roomID, rootEventID)
        if states[key] == nil { await load(roomID: roomID, rootEventID: rootEventID, force: true) }
        let owner = await self.creator(roomID: roomID, rootEventID: rootEventID)
        return Self.may(rename: session.userID, owner: owner, state: states[key] ?? Resolved(), power: await power(roomID: roomID))
    }

    /// Sends a new name (empty: no name) and shows it at once.
    func rename(roomID: String, rootEventID: String, to name: String) async throws {
        guard let session, let room = Self.encode(roomID) else { return }
        let body = try JSONSerialization.data(withJSONObject: Self.content(name: name, rootEventID: rootEventID))
        let txn = "tn\(UInt64(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 0..<1000))"
        _ = try await session.api("PUT", "/_matrix/client/v3/rooms/\(room)/send/\(Self.eventType)/\(txn)", body: body)
        let key = Self.key(roomID, rootEventID)
        let cleaned = Self.clean(name)
        let title = cleaned.isEmpty ? nil : cleaned
        states[key] = Resolved(title: title, byAdmin: await power(roomID: roomID).isAdmin(session.userID) && title != nil)
        names[key] = title
        fetched[key] = Date()
    }

    private func creator(roomID: String, rootEventID: String) async -> String? {
        let key = Self.key(roomID, rootEventID)
        if let known = creators[key] { return known }
        guard let session, let room = Self.encode(roomID), let root = Self.encode(rootEventID),
              let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(root)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sender = json["sender"] as? String else { return nil }
        creators[key] = sender
        return sender
    }

    /// The room's power levels and creators, kept five minutes. Without an answer nobody is an
    /// admin and everyone may write.
    private func power(roomID: String) async -> Power {
        if let known = levels[roomID], Date().timeIntervalSince(known.at) < 300 { return known.power }
        guard let session, let room = Self.encode(roomID) else { return Power() }
        func state(_ type: String) async -> [String: Any]? {
            guard let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/state/\(type)/") else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let levelsContent = await state("m.room.power_levels")
        // The create event's content lacks its sender: the full event has it.
        var create = await state("m.room.create")
        if Self.isCreatorVersion(create?["room_version"] as? String),
           let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/state/m.room.create/?format=event"),
           let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            create?["sender"] = event["sender"]
        }
        let power = Self.power(levels: levelsContent, create: create)
        if levelsContent != nil { levels[roomID] = (power, Date()) }
        return power
    }

    private static func encode(_ id: String) -> String? {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#")))
    }
}
