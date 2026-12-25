import Foundation
import IBChatKit

/// Thread names (Thorsten, 2026-12-02 22:24, "Bau das mal"; the rule of 2026-12-04, "Gleiche Logik
/// in App und Web"). The shared rule: iphoneblog-wordpress docs/chat.md, Interfaces, Thread names.
///
/// A name is its own event in the room, not an edit of the start post:
///
///     type     de.iphoneblog.thread.name
///     content  { "name": "…", "m.relates_to": { "rel_type": "m.reference", "event_id": <start post> } }
///
/// Who may name a thread (#256, Thorsten 2026-12-09): an admin, always; the thread's owner (who
/// wrote its start post), unless an admin set the title. Nobody else, not even while the thread has
/// no title; names other members set earlier are skipped. The name events are read oldest first and each counts only if its sender was allowed then; the
/// others are skipped. An empty name takes the title away. Power levels are the room's current
/// ones. Stock Matrix clients do not know the type and show nothing.
///
/// The name is the thread's title in the thread screen, the Threads list and "Für dich". Each
/// change of it is a line in the thread, where it happened (hub#143, `renames`).
@MainActor
final class ThreadNames: ObservableObject {
    static let eventType = "de.iphoneblog.thread.name"
    /// The power level from which a member is an admin (Element's "Admin").
    static let adminLevel = 100

    /// Names by `roomID|rootEventID`; a thread without a name has no key.
    @Published private(set) var names: [String: String] = [:]

    /// The changes of each thread's name as lines for the thread, by the same key, oldest first.
    @Published private(set) var lines: [String: [Line]] = [:]

    private weak var session: ChatSession?
    private var creators: [String: String] = [:]
    /// When a thread's start post was written, by key.
    private var started: [String: Date] = [:]
    /// The title and whether an admin set it, by key, as `resolve` left them.
    private var states: [String: Resolved] = [:]
    private var levels: [String: (power: Power, at: Date)] = [:]
    private var fetched: [String: Date] = [:]
    private var running: Set<String> = []
    /// Threads renamed here while their names were loading: that answer may miss the new name.
    private var stale: Set<String> = []

    /// Whether a thread has or had a name, by key; not there: not known.
    private var wasNamed: [String: Bool] = [:]
    /// Pins a thread in the reader's list.
    var pin: (_ roomID: String, _ rootEventID: String) async -> Void = {
        await ChatThreadPins.shared.pinNamed(roomID: $0, rootEventID: $1)
    }

    static func key(_ roomID: String, _ rootEventID: String) -> String { roomID + "|" + rootEventID }

    func attach(to session: ChatSession) { self.session = session }

    func name(roomID: String, rootEventID: String) -> String? { names[Self.key(roomID, rootEventID)] }

    // MARK: Rules

    struct NameEvent: Equatable {
        let sender: String
        let name: String
        /// The event and when it was sent, where the server's page gave them.
        var id: String?
        var date: Date?
    }

    /// One change of a thread's name; no name: it was taken away.
    struct Rename: Equatable {
        let id: String
        let sender: String
        let name: String?
        let date: Date
    }

    /// A change as the thread shows it.
    struct Line: Equatable {
        let eventID: String
        let date: Date
        let text: String
    }

    /// What a room allows: its current power levels, and its creators (room version 12, who
    /// rank above every level).
    struct Power: Equatable {
        var users: [String: Int] = [:]
        var usersDefault = 0
        var creators: Set<String> = []

        func level(_ userID: String) -> Int { users[userID] ?? usersDefault }
        func isAdmin(_ userID: String) -> Bool { creators.contains(userID) || level(userID) >= ThreadNames.adminLevel }
    }

    /// A thread's title and whether an admin set it.
    struct Resolved: Equatable {
        var title: String?
        var byAdmin = false
    }

    /// Whether `userID` may set the title now.
    static func may(rename userID: String, owner: String?, state: Resolved, power: Power) -> Bool {
        power.isAdmin(userID) || (userID == owner && !state.byAdmin)
    }

    /// The title from the name events, oldest first: each counts if its sender was allowed by
    /// the title the events before it left.
    static func resolve(_ oldestFirst: [NameEvent], owner: String?, power: Power) -> Resolved {
        oldestFirst.reduce(Resolved()) { apply($1, to: $0, owner: owner, power: power) }
    }

    private static func apply(_ event: NameEvent, to state: Resolved, owner: String?, power: Power) -> Resolved {
        guard may(rename: event.sender, owner: owner, state: state, power: power) else { return state }
        let name = clean(event.name)
        return Resolved(title: name.isEmpty ? nil : name, byAdmin: power.isAdmin(event.sender) && !name.isEmpty)
    }

    /// Naming one's own thread pins it (C72), the first name only: after a rename or a name taken
    /// away and set again, the pin is the reader's to set. An admin who names another member's thread
    /// gets no pin. `wasNamed` nil: not known, so no pin.
    static func pins(naming name: String, by userID: String, owner: String?, wasNamed: Bool?) -> Bool {
        !clean(name).isEmpty && userID == owner && wasNamed == false
    }

    /// Whether the thread ever had a name that counted.
    static func wasNamed(_ oldestFirst: [NameEvent], owner: String?, power: Power) -> Bool {
        oldestFirst.indices.contains { resolve(Array(oldestFirst[...$0]), owner: owner, power: power).title != nil }
    }

    /// A name its author sets this soon after the start post came with the new thread ("Neuer
    /// Thread" on the web): no renaming.
    static let creation: TimeInterval = 60

    /// The changes of the name that counted, oldest first (hub#143, the web's `renamesOf`): by the
    /// same rule as the title, so an event the rule skips is no change, and neither is a name that
    /// stayed the same or the title a new thread starts with.
    static func renames(_ oldestFirst: [NameEvent], owner: String?, started: Date?, power: Power) -> [Rename] {
        var renames: [Rename] = []
        var state = Resolved()
        for event in oldestFirst {
            let next = apply(event, to: state, owner: owner, power: power)
            defer { state = next }
            guard next.title != state.title, let id = event.id, let date = event.date else { continue }
            if state == Resolved(), event.sender == owner, let started, date.timeIntervalSince(started) < creation { continue }
            renames.append(Rename(id: id, sender: event.sender, name: next.title, date: date))
        }
        return renames
    }

    /// The line's words, the same on the web; `who`: the person's name, if known.
    static func text(_ name: String?, by who: String?) -> String {
        guard let name else { return who.map { "\($0) hat den Namen des Threads entfernt" } ?? "Name des Threads entfernt" }
        return (who.map { "\($0) hat den Thread umbenannt in" } ?? "Thread umbenannt in") + " „\(name)“"
    }

    /// One line, no surrounding space, at most 80 characters (the rename alert cleans the same way).
    static func clean(_ name: String) -> String { ThreadRename.clean(name) }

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
            return NameEvent(sender: sender, name: name, id: event["event_id"] as? String, date: date(event))
        }
        return (events, json["next_batch"] as? String)
    }

    private static func date(_ event: [String: Any]) -> Date? {
        (event["origin_server_ts"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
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
        guard let session, running.insert(key).inserted else { return }
        defer {
            running.remove(key)
            if stale.remove(key) != nil { reload(roomID: roomID, rootEventID: rootEventID) }
        }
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
        guard !stale.contains(key) else { return }
        guard !events.isEmpty else {
            show(Resolved(), key)
            wasNamed[key] = false
            if lines[key] != nil { lines[key] = nil }
            return
        }
        let owner = await self.creator(roomID: roomID, rootEventID: rootEventID)
        let power = await power(roomID: roomID)
        guard !stale.contains(key) else { return }
        show(Self.resolve(events, owner: owner, power: power), key)
        wasNamed[key] = Self.wasNamed(events, owner: owner, power: power)
        // The title first; its lines ask the server for the start post's time and people's names.
        // Without that time a new thread's own title would pass for a renaming: no lines then.
        if started[key] == nil { await readRoot(roomID: roomID, rootEventID: rootEventID) }
        guard let start = started[key] else { return }
        var new: [Line] = []
        for rename in Self.renames(events, owner: owner, started: start, power: power) {
            let who = await session.mentions.name(of: rename.sender, session: session)
            new.append(Line(eventID: rename.id, date: rename.date, text: Self.text(rename.name, by: who == MentionsModel.shownID(rename.sender) ? nil : who)))
        }
        if lines[key] ?? [] != new { lines[key] = new.isEmpty ? nil : new }
    }

    private func reload(roomID: String, rootEventID: String) {
        Task { await load(roomID: roomID, rootEventID: rootEventID, force: true) }
    }

    private func show(_ state: Resolved, _ key: String) {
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
        let key = Self.key(roomID, rootEventID)
        if wasNamed[key] == nil { await load(roomID: roomID, rootEventID: rootEventID, force: true) }
        let owner = await creator(roomID: roomID, rootEventID: rootEventID)
        let pins = Self.pins(naming: name, by: session.userID, owner: owner, wasNamed: wasNamed[key])
        let body = try JSONSerialization.data(withJSONObject: Self.content(name: name, rootEventID: rootEventID))
        let txn = "tn\(UInt64(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 0..<1000))"
        _ = try await session.api("PUT", "/_matrix/client/v3/rooms/\(room)/send/\(Self.eventType)/\(txn)", body: body)
        let cleaned = Self.clean(name)
        let title = cleaned.isEmpty ? nil : cleaned
        if title != nil { wasNamed[key] = true }
        if pins { Task { await pin(roomID, rootEventID) } }
        states[key] = Resolved(title: title, byAdmin: await power(roomID: roomID).isAdmin(session.userID) && title != nil)
        names[key] = title
        fetched[key] = Date()
        // Its line comes with the event, at the server's time.
        if running.contains(key) { stale.insert(key) } else { reload(roomID: roomID, rootEventID: rootEventID) }
    }

    private func creator(roomID: String, rootEventID: String) async -> String? {
        let key = Self.key(roomID, rootEventID)
        if creators[key] == nil { await readRoot(roomID: roomID, rootEventID: rootEventID) }
        return creators[key]
    }

    /// Who wrote the thread's start post, and when.
    private func readRoot(roomID: String, rootEventID: String) async {
        guard let session, let room = Self.encode(roomID), let root = Self.encode(rootEventID),
              let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(root)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sender = json["sender"] as? String else { return }
        let key = Self.key(roomID, rootEventID)
        creators[key] = sender
        started[key] = Self.date(json)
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

    private static func encode(_ id: String) -> String? { MatrixREST.segment(id) }
}
