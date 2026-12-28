import Foundation
import os

/// Accounts their owners deleted ("Konto löschen", option B; the contract between WordPress,
/// the bot, the website and this app is in the WordPress repository, docs/chat.md).
///
/// The bot keeps room state `de.iphoneblog.deleted` in every room it is in:
/// - state key "": `{"accounts": ["@a:iphoneblog.de", …]}`, every deleted account. Their
///   messages show "Gelöschtes Konto" as the sender, with the letter avatar, whatever name the
///   old member event still carries.
/// - state key = a thread's root: `{"replies": [{"event_id": "$…", "ts": …}, …]}`, the replies the
///   bot erased there. Synapse drops a redacted reply's thread relation, so the thread view puts
///   a row "Account wurde gelöscht" at each `ts` itself.
///
/// A message the bot erased is redacted with the reason "Account wurde gelöscht"; the server
/// refuses that reason from anyone else, so the reason alone marks it.
enum DeletedAccounts {
    /// The name shown for every deleted account.
    static let anonName = "Gelöschtes Konto"
    /// The redaction reason of an erased message, and the text shown in its place.
    static let placeholder = "Account wurde gelöscht"
    /// The bot's room state.
    static let stateType = "de.iphoneblog.deleted"

    /// An erased thread reply, at its original time.
    struct Tombstone: Equatable, Hashable, Sendable {
        let eventID: String
        let date: Date
    }

    /// True for the bot's redaction of an erased account's message.
    nonisolated static func isPlaceholder(reason: String?) -> Bool {
        reason == placeholder
    }

    /// The state event's content with state key "": the deleted accounts.
    nonisolated static func accounts(fromState data: Data) -> Set<String> {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["accounts"] as? [Any] else { return [] }
        return Set(list.compactMap { $0 as? String }.filter { $0.hasPrefix("@") })
    }

    /// The state event's content with a thread root as state key: its erased replies, oldest
    /// first. Entries without an event ID or a time are skipped.
    nonisolated static func tombstones(fromState data: Data) -> [Tombstone] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["replies"] as? [[String: Any]] else { return [] }
        let stones = list.compactMap { entry -> Tombstone? in
            guard let id = entry["event_id"] as? String, !id.isEmpty,
                  let ts = (entry["ts"] as? NSNumber)?.int64Value else { return nil }
            return Tombstone(eventID: id, date: Date(timeIntervalSince1970: TimeInterval(ts) / 1000))
        }
        return stones.sorted { $0.date < $1.date }
    }

    private static let current = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// The deleted accounts as last read (DeletedAccountsStore sets them), for code off the main
    /// actor and for every fallback that would otherwise show a user ID.
    nonisolated static var all: Set<String> {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    nonisolated static func isDeleted(_ userID: String) -> Bool {
        current.withLock { $0.contains(userID) }
    }

    /// What the app shows for a person, never a deleted account's ID (Thorsten, 2026-12-06):
    /// "Gelöschtes Konto" for a deleted account, whatever name is given (the bot redacts its old
    /// member events, so the SDK often has none and would fall back to the ID); else the name as
    /// `UserIDText.name` shows it ("@anna" without one).
    nonisolated static func shownName(_ userID: String, given: String?, deleted: Set<String>? = nil) -> String {
        if deleted?.contains(userID) ?? isDeleted(userID) { return anonName }
        return UserIDText.name(given, userID: userID)
    }

    /// The name to show for a sender: "Gelöschtes Konto" for a deleted account, else the name
    /// the SDK gave.
    nonisolated static func name(for userID: String, given: String?, deleted: Set<String>) -> String? {
        deleted.contains(userID) ? anonName : given
    }

    /// The tombstones to insert among a thread's messages, each with the index of the message
    /// it goes before (`messages.count` for after the last), in order. `dates` are the shown
    /// messages' times, oldest first; `shown` their event IDs. A tombstone whose event is shown
    /// is left out, and so is one older than the oldest shown message (the thread's start, or a
    /// page not loaded yet: it shows once that page is in).
    nonisolated static func placements(_ tombstones: [Tombstone], dates: [Date], shown: Set<String>) -> [(index: Int, tombstone: Tombstone)] {
        guard let oldest = dates.first else { return [] }
        var result: [(index: Int, tombstone: Tombstone)] = []
        for stone in tombstones.sorted(by: { $0.date < $1.date })
        where !shown.contains(stone.eventID) && stone.date >= oldest {
            // After every message at or before its time: a reply sent in the same millisecond
            // as the erased one stays above it.
            let index = dates.firstIndex { $0 > stone.date } ?? dates.count
            result.append((index, stone))
        }
        return result
    }
}

/// The deleted accounts the bot lists, read from the rooms this account is in, and the
/// tombstones of the threads opened. One for the app; `ChatSession` fills it after sync starts.
@MainActor
final class DeletedAccountsStore: ObservableObject {
    static let shared = DeletedAccountsStore()

    @Published private(set) var accounts: Set<String> = []
    /// Told whenever `accounts` changes: the conversation views keep their own copy.
    var onChange: ((Set<String>) -> Void)?

    private var loadedAt: Date?
    private var loading: Task<Void, Never>?
    private var threads: [String: (stones: [DeletedAccounts.Tombstone], at: Date)] = [:]
    /// Read again after this long; the bot changes the state once a night.
    static let maxAge: TimeInterval = 10 * 60

    func isDeleted(_ userID: String) -> Bool { accounts.contains(userID) }

    func reset() {
        loading?.cancel()
        loading = nil
        loadedAt = nil
        threads = [:]
        set([])
    }

    /// Reads `de.iphoneblog.deleted` ("") from every joined room; the union is the list (the
    /// bot writes the same list into each). A room without it answers 404 and adds nothing.
    /// False when no room answered (ios#607): the start asks again.
    @discardableResult
    func load(session: ChatSession, force: Bool = false) async -> Bool {
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < Self.maxAge { return true }
        if let loading { await loading.value; return loadedAt != nil }
        let task = Task { [weak self] in
            guard let data = try? await session.api("GET", "/_matrix/client/v3/joined_rooms"),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rooms = json["joined_rooms"] as? [String] else { return }
            var found: Set<String> = []
            // In no room yet: nothing to read, which is an answer too.
            var answered = rooms.isEmpty
            for room in rooms.prefix(40) {
                guard let path = Self.statePath(room: room, key: "") else { continue }
                do {
                    let content = try await session.api("GET", path)
                    found.formUnion(DeletedAccounts.accounts(fromState: content))
                    answered = true
                } catch {
                    // 404: the bot is not in that room, or nobody was deleted yet.
                    if MatrixREST.status(of: error) == 404 { answered = true }
                }
            }
            guard let self, answered, !Task.isCancelled else { return }
            self.loadedAt = Date()
            self.set(found)
        }
        loading = task
        await task.value
        loading = nil
        return loadedAt != nil
    }

    /// The erased replies of a thread (`de.iphoneblog.deleted` with the root as state key),
    /// kept `maxAge`. No state event: none.
    func tombstones(roomID: String, rootEventID: String, session: ChatSession) async -> [DeletedAccounts.Tombstone] {
        let key = roomID + "|" + rootEventID
        if let kept = threads[key], Date().timeIntervalSince(kept.at) < Self.maxAge { return kept.stones }
        guard let path = Self.statePath(room: roomID, key: rootEventID) else { return [] }
        let stones: [DeletedAccounts.Tombstone]
        do {
            stones = DeletedAccounts.tombstones(fromState: try await session.api("GET", path))
        } catch {
            guard MatrixREST.status(of: error) == 404 else { return threads[key]?.stones ?? [] }
            stones = []
        }
        threads[key] = (stones, Date())
        return stones
    }

    private func set(_ new: Set<String>) {
        DeletedAccounts.all = new
        guard new != accounts else { return }
        accounts = new
        onChange?(new)
    }

    nonisolated static func statePath(room: String, key: String) -> String? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#$:@&=+,;"))
        guard let room = room.addingPercentEncoding(withAllowedCharacters: allowed),
              let key = key.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return "/_matrix/client/v3/rooms/\(room)/state/\(DeletedAccounts.stateType)/\(key)"
    }
}
