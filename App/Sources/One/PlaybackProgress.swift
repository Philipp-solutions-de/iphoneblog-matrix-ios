import Foundation

/// Where each episode stopped. The device keeps its own copy, which every screen reads, so
/// playback never waits for the network; signed in, ProgressSync carries it to the account's
/// progress service, so the web chat and another phone resume at the same place (infra
/// ADR-0001, §7; spec-ios.md "Progress"). Keyed by the episode's video_id, or
/// `podcast-<post_id>`. An article card's video (`card-…`) is not #one and stays here.
///
/// The #one places belong to the account (ios#594): another one on this device starts empty, and
/// one that comes back finds its own again (`use`).
///
/// One rule for every client (iphoneblog-wordpress docs/chat.md, "Playback progress"): a start
/// counts from 5 s, "Gesehen" from 95 %, a finished episode keeps position 0.
@MainActor
final class PlaybackProgress: ObservableObject {
    struct Entry: Codable, Equatable {
        var position: Double
        var duration: Double
        var finished: Bool
        /// When it changed, in ms since 1970: the newer side wins when two devices meet. Nil in
        /// an entry saved before sync existed.
        var at: Double?

        /// 0…1 for the bar.
        var fraction: Double { duration > 0 ? min(1, max(0, position / duration)) : 0 }
        var started: Bool { !finished && position >= PlaybackProgress.startSeconds }
    }

    /// A start counts from here; below it the episode is still "Ansehen".
    nonisolated static let startSeconds: Double = 5
    /// "Gesehen" from here.
    nonisolated static let finishedShare: Double = 0.95

    static let shared = PlaybackProgress()
    @Published private(set) var entries: [String: Entry]
    /// Keys changed here and not yet stored by the service.
    private(set) var pending: Set<String>
    /// ProgressSync listens here: false for a routine change (sent at most every 15 s), true
    /// for pause, seek, the end and closing (sent at once).
    var flushHook: ((Bool) -> Void)?
    /// The account the places belong to: the last one signed in, also after it signed out. Signed
    /// out, no #one episode can start; what a closing player still saves is that account's. Nil
    /// before the first sign-in, and at the first start with a version that knows owners.
    private(set) var owner: String?
    /// The other accounts' places, until they come back.
    private var others: [String: Kept]
    private struct Kept: Codable {
        var entries: [String: Entry] = [:]
        var pending: Set<String> = []
    }

    private let defaults: UserDefaults
    private let now: () -> Date
    private static let key = "one.playback"
    private static let ownerKey = "one.playback.owner"
    private static let othersKey = "one.playback.others"
    private static let pendingKey = "one.playback.pending"
    /// Set once every entry from before sync was marked pending, so the first sync uploads them.
    private static let seededKey = "one.playback.seeded"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        entries = (defaults.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        pending = Set(defaults.stringArray(forKey: Self.pendingKey) ?? [])
        owner = defaults.string(forKey: Self.ownerKey)
        others = (defaults.data(forKey: Self.othersKey)).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
        #if DEBUG
        if TestSwitches.isOn("IPHONEBLOG_PLAYBACK_RESET") {
            entries = [:]
            pending = []
            owner = nil
            others = [:]
            saveAccounts()
            save()
            // And the captions back to their default, off.
            defaults.removeObject(forKey: CaptionsSetting.key)
        }
        // UI tests: IPHONEBLOG_PLAYBACK_SEED="video_id=position/duration;…" sets progress before launch.
        if let seed = TestSwitches.value("IPHONEBLOG_PLAYBACK_SEED"), !seed.isEmpty {
            owner = nil // For whoever the test signs in as.
            saveAccounts()
            for item in seed.split(separator: ";") {
                let parts = item.split(separator: "=")
                guard parts.count == 2, case let numbers = parts[1].split(separator: "/"), numbers.count == 2,
                      let position = Double(numbers[0]), let duration = Double(numbers[1]) else { continue }
                record(String(parts[0]), position: position, duration: duration)
            }
        }
        #endif
        // The places kept before sync go up once, so nobody loses them (ADR-0001 §7).
        if !defaults.bool(forKey: Self.seededKey) {
            for (key, entry) in entries where Self.syncs(key) {
                if entry.at == nil { entries[key]?.at = Self.ms(now()) }
                pending.insert(key)
            }
            defaults.set(true, forKey: Self.seededKey)
            save()
        }
    }

    func entry(_ videoID: String) -> Entry? { entries[videoID] }

    func record(_ videoID: String, position: Double, duration: Double) {
        guard duration > 0, position.isFinite else { return }
        let finished = position / duration >= Self.finishedShare
        var entry = Entry(position: finished ? 0 : position, duration: duration,
                          finished: finished || entries[videoID]?.finished == true && position < Self.startSeconds,
                          at: entries[videoID]?.at)
        guard entries[videoID] != entry else { return }
        entry.at = Self.ms(now())
        entries[videoID] = entry
        let syncs = Self.syncs(videoID)
        if syncs { pending.insert(videoID) }
        save()
        if syncs { flushHook?(false) }
    }

    /// Pause, seek, the end, closing the page: send the pending places now.
    func flush() { flushHook?(true) }

    /// "Weiter ab 6:12", "Gesehen", or nil before the first five seconds.
    func label(_ videoID: String) -> String? {
        guard let entry = entries[videoID] else { return nil }
        if entry.finished { return "Gesehen" }
        return entry.resumeLabel
    }

    // MARK: - Accounts

    /// `user` signed in. Another account's places go aside with what is unsent, and `user` gets
    /// their own back. Places without an owner become `user`'s; of two for one episode the newer stays.
    func use(_ user: String) {
        guard user != owner else { return }
        let here = Kept(entries: entries.filter { Self.syncs($0.key) }, pending: pending)
        var theirs = others.removeValue(forKey: user) ?? Kept()
        if let owner {
            others[owner] = here
        } else {
            for (key, entry) in here.entries where entry.at ?? 0 > theirs.entries[key]?.at ?? -1 {
                theirs.entries[key] = entry
                if here.pending.contains(key) { theirs.pending.insert(key) } else { theirs.pending.remove(key) }
            }
        }
        entries = entries.filter { !Self.syncs($0.key) }.merging(theirs.entries) { _, new in new }
        pending = theirs.pending
        owner = user
        saveAccounts()
        save()
    }

    // MARK: - Sync

    /// Takes the service's entries where they are newer than this device's. A key whose
    /// service copy is at least as new as ours is no longer pending.
    func merge(_ remote: [String: Entry]) {
        var changed = false
        for (key, theirs) in remote where Self.syncs(key) {
            let ours = entries[key]
            let theirAt = theirs.at ?? 0
            let ourAt = ours?.at ?? -1
            if theirAt > ourAt, ours != theirs {
                entries[key] = theirs
                changed = true
            }
            if theirAt >= ourAt, pending.remove(key) != nil { changed = true }
        }
        if changed { save() }
    }

    /// The pending entries, for one PUT.
    func pendingEntries() -> [String: Entry] {
        pending.reduce(into: [:]) { result, key in if let entry = entries[key] { result[key] = entry } }
    }

    /// The service stored these: no longer pending, unless the key changed again meanwhile.
    func markSent(_ sent: [String: Entry]) {
        var changed = false
        for (key, entry) in sent where entries[key] == entry {
            if pending.remove(key) != nil { changed = true }
        }
        if changed { save() }
    }

    /// "Wiedergabeverlauf löschen": forgets every #one place on this device. Card videos stay.
    func clearSynced() {
        for key in entries.keys where Self.syncs(key) { entries[key] = nil }
        pending = []
        save()
    }

    /// The service's key pattern, `^[A-Za-z0-9_-]{1,96}$` (ADR-0001 §3); card videos are not #one.
    nonisolated static func syncs(_ key: String) -> Bool {
        !key.hasPrefix("card-") && (1...96).contains(key.count)
            && key.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "_" || $0 == "-" }
    }

    nonisolated static func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.key) }
        defaults.set(pending.sorted(), forKey: Self.pendingKey)
    }

    private func saveAccounts() {
        defaults.set(owner, forKey: Self.ownerKey)
        if others.isEmpty { defaults.removeObject(forKey: Self.othersKey) }
        else if let data = try? JSONEncoder().encode(others) { defaults.set(data, forKey: Self.othersKey) }
    }
}
