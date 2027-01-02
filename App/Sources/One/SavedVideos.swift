import Foundation
import os
import SwiftUI

// "Gespeichert" (hub#153): #one videos and Wochenrückblicke a member keeps for later, a bookmark,
// no download. The account's, so the member's other devices show the same list: global account data of
// our own namespace (docs/architecture.md, "Saved videos"). The app alone reads and writes it: the web
// chat has no videos area (Thorsten, 2026-12-22).
//
//     type     de.iphoneblog.saved_videos
//     content  { "version": 1,
//                "videos": { "65744": { "saved": true, "ts": 1766400000000,
//                                       "published": "2026-10-15T13:31:08Z" } } }
//
// The key is the WordPress post ID. Per video the newest `ts` wins, saved or not, so a removed
// video stays as `"saved": false` and an older save on another device cannot bring it back.

/// The list as a value: read from and written to the account data's content.
nonisolated struct SavedVideoList: Equatable {
    struct Entry: Equatable {
        var saved: Bool
        /// When it was saved or removed, in milliseconds since 1970.
        var ts: Int64
        /// The post's time as the episode route writes it: it finds an episode behind the loaded pages.
        var published: String?
    }

    static let eventType = "de.iphoneblog.saved_videos"
    static let version = 1
    /// Past these the oldest go; saving a 301st is refused.
    static let maxSaved = 300
    static let maxRemoved = 100

    var entries: [Int: Entry] = [:]

    init(_ entries: [Int: Entry] = [:]) { self.entries = entries }

    /// The list in a content; no content is an empty list. Nil: there is something this version
    /// cannot read, so it is never written over. A bad entry is left out.
    init?(content: [String: Any]?) {
        guard let content, !content.isEmpty else { return }
        guard let version = Self.whole(content["version"]), version <= Self.version,
              let videos = content["videos"] as? [String: Any] else { return nil }
        for (key, raw) in videos {
            guard key.count <= 15, let id = Int(key), id > 0, String(id) == key, let entry = raw as? [String: Any],
                  let flag = entry["saved"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(),
                  let ts = Self.whole(entry["ts"]), ts >= 0 else { continue }
            entries[id] = Entry(saved: flag.boolValue, ts: ts, published: (entry["published"] as? String).flatMap { Self.isRouteTime($0) ? $0 : nil })
        }
    }

    /// The content to write; the old one's other keys stay.
    func content(base: [String: Any]) -> [String: Any] {
        var content = base
        content["version"] = Self.version
        content["videos"] = Dictionary(uniqueKeysWithValues: entries.map { id, entry in
            var raw: [String: Any] = ["saved": entry.saved, "ts": entry.ts]
            raw["published"] = entry.published
            return (String(id), raw)
        })
        return content
    }

    /// What goes to the server; the keys sorted, so the tests can hold the text.
    static func data(_ content: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])
    }

    /// A whole number, not a Bool and not a fraction.
    private static func whole(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == number.doubleValue.rounded(), abs(number.doubleValue) < 9e15 else { return nil }
        return number.int64Value
    }

    static func isRouteTime(_ text: String) -> Bool {
        text.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$"#, options: .regularExpression) != nil
    }

    /// Two lists as one, within the limits; the order of the two does not matter. The newer entry
    /// wins; the same time twice: removed wins.
    func merged(with other: SavedVideoList) -> SavedVideoList {
        var all = entries
        for (id, entry) in other.entries {
            if let have = all[id], !(entry.ts > have.ts || (entry.ts == have.ts && !entry.saved && have.saved)) { continue }
            all[id] = entry
        }
        // Newest first; the same time: the higher post ID first, so every device agrees.
        let sorted = all.sorted { ($0.value.ts, $0.key) > ($1.value.ts, $1.key) }
        let kept = sorted.filter(\.value.saved).prefix(Self.maxSaved) + sorted.filter { !$0.value.saved }.prefix(Self.maxRemoved)
        return SavedVideoList(Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) }))
    }

    /// The saved ones, last saved first.
    var saved: [(postID: Int, published: String?)] {
        entries.filter(\.value.saved).sorted { ($0.value.ts, $0.key) > ($1.value.ts, $1.key) }.map { ($0.key, $0.value.published) }
    }

    func isSaved(_ postID: Int) -> Bool { entries[postID]?.saved == true }

    /// Whether both hold the same videos with the same times (`published` only helps to find one).
    func agrees(with other: SavedVideoList) -> Bool {
        entries.count == other.entries.count && entries.allSatisfy { id, entry in
            other.entries[id].map { $0.saved == entry.saved && $0.ts == entry.ts } ?? false
        }
    }
}

/// The session's saved videos. Read from the SDK's store, which the sync fills, when a list or a
/// player shows: no request, and nothing at the app's start. A change shows at once, then reads the
/// server's list, merges and writes.
///
/// Matrix has no "write only if unchanged": two devices can write over each other between the read
/// and the write. So each keeps what it changed while the app runs, and when the synced list lacks
/// it and holds nothing newer for that video, it writes again.
@MainActor
final class SavedVideos: ObservableObject {
    static let shared = SavedVideos()

    /// The server calls, passed in so the tests run without a server.
    struct IO {
        /// The content in the SDK's store, nil when there is none.
        var stored: () async -> [String: Any]?
        /// The content from the server, empty when there is none; throws when the call failed.
        var fetch: () async throws -> [String: Any]
        var put: ([String: Any]) async throws -> Void
        var now: () -> Date = { .now }
    }

    enum Outcome: Equatable {
        case done, full, failed
    }

    @Published private(set) var list = SavedVideoList()
    private var io: IO?
    private weak var owner: ChatSession?
    /// Counts the accounts: a write that waited while the account changed writes nothing.
    private var account = 0
    /// The synced list, and what this device changed since the app started.
    private var synced = SavedVideoList()
    private var mine = SavedVideoList()
    private var writing: Task<Bool, Never>?
    private var watch: Task<Void, Never>?
    private let log = Logger(subsystem: Brand.bundleID, category: "savedvideos")

    init(io: IO? = nil) { self.io = io }

    /// Signed in: another account starts with an empty list.
    func attach(to session: ChatSession) {
        owner = session
        let user = MatrixREST.segment(session.userID)
        let path = "/_matrix/client/v3/user/\(user)/account_data/\(SavedVideoList.eventType)"
        reset(IO(stored: { [weak session] in
            guard let json = try? await session?.client.accountData(eventType: SavedVideoList.eventType) else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        }, fetch: { [weak session] in
            guard let session else { throw URLError(.cancelled) }
            do {
                let data = try await session.api("GET", path)
                guard let content = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
                return content
            } catch where MatrixREST.status(of: error) == 404 {
                return [:]
            }
        }, put: { [weak session] content in
            guard let session else { throw URLError(.cancelled) }
            _ = try await session.api("PUT", path, body: SavedVideoList.data(content))
        }))
    }

    /// Signed out.
    func detach(from session: ChatSession) {
        // The next session may have attached already.
        if owner === session { reset(nil) }
    }

    private func reset(_ io: IO?) {
        watch?.cancel()
        account += 1
        self.io = io
        synced = SavedVideoList()
        mine = SavedVideoList()
        publish()
    }

    private func publish() {
        let next = synced.merged(with: mine)
        if next != list { list = next }
    }

    /// The synced list, and a change of ours that another device's write lost goes up again.
    func load() async {
        guard let io else { return }
        let account = account
        guard let stored = SavedVideoList(content: await io.stored()), account == self.account else { return }
        synced = stored
        publish()
        if !mine.entries.isEmpty, !stored.merged(with: mine).agrees(with: stored.merged(with: SavedVideoList())) { _ = await write() }
    }

    /// Saves or removes one: at once on screen, taken back when the server cannot be asked.
    func set(_ saved: Bool, postID: Int, published: String) async -> Outcome {
        guard let io else { return .failed }
        let before = list.entries[postID]
        guard list.isSaved(postID) != saved else { return .done }
        if saved, list.saved.count >= SavedVideoList.maxSaved { return .full }
        // Never older than what is there, whatever this device's clock says.
        let ts = max(Int64(io.now().timeIntervalSince1970 * 1000), (before?.ts ?? 0) + 1)
        let entry = SavedVideoList.Entry(saved: saved, ts: ts, published: SavedVideoList.isRouteTime(published) ? published : before?.published)
        let undo = mine.entries[postID]
        mine.entries[postID] = entry
        publish()
        if await write() {
            lookAgain()
            return .done
        }
        if mine.entries[postID] == entry {
            mine.entries[postID] = undo
            publish()
        }
        return .failed
    }

    /// Reads, merges, writes; one at a time.
    private func write() async -> Bool {
        let last = writing
        let account = account
        let task = Task { [self] in
            _ = await last?.value
            guard let io, account == self.account else { return false }
            do {
                let content = try await io.fetch()
                guard account == self.account else { return false }
                // From a later version, or no such list: never ours to replace.
                guard let server = SavedVideoList(content: content) else { return false }
                let next = server.merged(with: mine)
                if !next.agrees(with: server) { try await io.put(next.content(base: content)) }
                return true
            } catch {
                log.error("saved videos: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        writing = task
        return await task.value
    }

    /// After a write: the sync brings it back within seconds, and with it whether another device
    /// wrote over it.
    private func lookAgain() {
        watch?.cancel()
        watch = Task { [weak self] in
            for wait in [3, 7, 20] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                await self?.load()
            }
        }
    }

    /// Saved or not, from a button; what went wrong is said in the app's notice.
    func toggle(_ episode: Episode, router: Router) {
        let save = !list.isSaved(episode.postID)
        Task {
            switch await set(save, postID: episode.postID, published: episode.published) {
            case .done: break
            case .full: router.notice = "Mehr als \(SavedVideoList.maxSaved) gehen nicht. Entferne zuerst etwas aus „Gespeichert“."
            case .failed: router.notice = save ? "Das ließ sich gerade nicht speichern." : "Das ließ sich gerade nicht entfernen."
            }
        }
    }

    static func label(saved: Bool) -> String { saved ? "Aus Gespeichert entfernen" : "Für später speichern" }
}

/// The bookmark in a player: filled once saved.
struct SaveVideoButton: View {
    let episode: Episode
    let router: Router
    @ObservedObject private var saved = SavedVideos.shared

    var body: some View {
        let on = saved.list.isSaved(episode.postID)
        Button { saved.toggle(episode, router: router) } label: {
            Image(systemName: on ? "bookmark.fill" : "bookmark")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(on ? Theme.teal : Theme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SavedVideos.label(saved: on))
        .accessibilityIdentifier("episode.save")
        .task { await saved.load() }
    }
}
