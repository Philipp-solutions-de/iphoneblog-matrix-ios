import Foundation

/// Thread names (Thorsten, 2026-12-02 22:24, "Bau das mal"; spec by Brain, the web uses the same).
///
/// A name is its own event in the room, not an edit of the start post:
///
///     type     de.iphoneblog.thread.name
///     content  { "name": "…", "m.relates_to": { "rel_type": "m.reference", "event_id": <start post> } }
///
/// The newest such event from the thread's creator or a moderator counts; one from anybody else
/// is ignored. An empty name takes the name away. Stock Matrix clients do not know the type and
/// show nothing, so the chat stays usable with them.
///
/// The name is the thread's title in the thread screen, the Threads list and "Für dich".
@MainActor
final class ThreadNames: ObservableObject {
    static let eventType = "de.iphoneblog.thread.name"
    /// The power level from which a member is a moderator (Element's "Moderator").
    static let moderatorLevel = 50

    /// Names by `roomID|rootEventID`; a thread without a name has no key.
    @Published private(set) var names: [String: String] = [:]
    /// A tap on the thread's title asks the thread menu for its rename sheet (Thorsten,
    /// 2026-12-04: "Thread umbenennen soll auch bei Klick auf den Titel funktionieren").
    @Published var renameRequest: Router.ThreadRoute?

    private weak var session: ChatSession?
    private var creators: [String: String] = [:]
    private var levels: [String: (users: [String: Int], defaultLevel: Int, at: Date)] = [:]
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

    /// The name that counts among events newest first: the first from the creator or a
    /// moderator. nil when there is none or it was emptied.
    static func pick(_ newestFirst: [NameEvent], creator: String?, levels: [String: Int], defaultLevel: Int) -> String? {
        guard let event = newestFirst.first(where: { may(rename: $0.sender, creator: creator, levels: levels, defaultLevel: defaultLevel) }) else {
            return nil
        }
        let name = clean(event.name)
        return name.isEmpty ? nil : name
    }

    static func may(rename userID: String, creator: String?, levels: [String: Int], defaultLevel: Int) -> Bool {
        userID == creator || (levels[userID] ?? defaultLevel) >= moderatorLevel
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

    /// The events of a relations page (`/relations/{root}/m.reference/de.iphoneblog.thread.name`).
    static func events(fromRelationsPage data: Data) -> [NameEvent] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chunk = json["chunk"] as? [[String: Any]] else { return [] }
        return chunk.compactMap { event in
            guard event["type"] as? String == eventType, let sender = event["sender"] as? String,
                  let content = event["content"] as? [String: Any], let name = content["name"] as? String else { return nil }
            return NameEvent(sender: sender, name: name)
        }
    }

    // MARK: Server

    /// Loads a thread's name, at most once a minute unless `force`.
    func load(roomID: String, rootEventID: String, creator: String? = nil, force: Bool = false) async {
        let key = Self.key(roomID, rootEventID)
        if let creator { creators[key] = creator }
        if !force, let last = fetched[key], Date().timeIntervalSince(last) < 60 { return }
        guard running.insert(key).inserted, let session else { return }
        defer { running.remove(key) }
        guard let room = Self.encode(roomID), let root = Self.encode(rootEventID),
              let data = try? await session.api("GET", "/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.reference/\(Self.eventType)?dir=b&limit=50") else { return }
        fetched[key] = Date()
        let events = Self.events(fromRelationsPage: data)
        guard !events.isEmpty else {
            if names[key] != nil { names[key] = nil }
            return
        }
        let creator = await self.creator(roomID: roomID, rootEventID: rootEventID)
        let power = await powerLevels(roomID: roomID)
        let name = Self.pick(events, creator: creator, levels: power.users, defaultLevel: power.defaultLevel)
        if names[key] != name { names[key] = name }
    }

    /// Loads the names of many threads, one after another.
    func load(_ threads: [(roomID: String, rootEventID: String, creator: String?)]) async {
        for thread in threads {
            await load(roomID: thread.roomID, rootEventID: thread.rootEventID, creator: thread.creator)
        }
    }

    /// Whether the signed-in person may name this thread: its creator or a moderator.
    func mayRename(roomID: String, rootEventID: String) async -> Bool {
        guard let session else { return false }
        let creator = await self.creator(roomID: roomID, rootEventID: rootEventID)
        let power = await powerLevels(roomID: roomID)
        return Self.may(rename: session.userID, creator: creator, levels: power.users, defaultLevel: power.defaultLevel)
    }

    /// Sends a new name (empty: no name) and shows it at once.
    func rename(roomID: String, rootEventID: String, to name: String) async throws {
        guard let session, let room = Self.encode(roomID) else { return }
        let body = try JSONSerialization.data(withJSONObject: Self.content(name: name, rootEventID: rootEventID))
        let txn = "tn\(UInt64(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 0..<1000))"
        _ = try await session.api("PUT", "/_matrix/client/v3/rooms/\(room)/send/\(Self.eventType)/\(txn)", body: body)
        let key = Self.key(roomID, rootEventID)
        let cleaned = Self.clean(name)
        names[key] = cleaned.isEmpty ? nil : cleaned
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

    /// The room's power levels, kept five minutes. Without an answer nobody counts as moderator.
    private func powerLevels(roomID: String) async -> (users: [String: Int], defaultLevel: Int) {
        if let known = levels[roomID], Date().timeIntervalSince(known.at) < 300 { return (known.users, known.defaultLevel) }
        guard let session, let room = Self.encode(roomID),
              let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/state/m.room.power_levels/"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([:], 0)
        }
        let users = (json["users"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
        let defaultLevel = (json["users_default"] as? NSNumber)?.intValue ?? 0
        levels[roomID] = (users, defaultLevel, Date())
        return (users, defaultLevel)
    }

    private static func encode(_ id: String) -> String? {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#")))
    }
}
