//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Pinned and hidden threads: two lists of threads in the account's global account data, one
// generic list and one store (ios#400). Each kind names its event type, its keys and its limit.
//
// Pinned threads (Kyrios, 2026-12-05: "einen Thread anpinnen, so dass ich ihn nicht mehr
// verliere"). A swipe pins a thread in the Threads list; pinned threads stand on top, newest pin
// first. The pins are the account's, so the web shows the same ones (iphoneblog-wordpress
// docs/chat.md, Interfaces, Pinned threads):
//
//     type     de.iphoneblog.pinned_threads
//     content  { "pins": [ { "room_id": "!…", "event_id": "$root", "pinned_ts": 1764928000000 } ] }
//
// Threads hidden from the Threads list (Thorsten, 2026-12-06: "ein Hide …, falls man einen Thread
// nicht in der Threads-Ansicht sehen möchte"). They move to the section "Ausgeblendet" at the
// end. The account's, next to the pins, so every device of the account hides the same ones;
// stock Matrix, our own namespace:
//
//     type     de.iphoneblog.hidden_threads
//     content  { "hidden": [ { "room_id": "!…", "event_id": "$root", "hidden_ts": 1764928000000 } ] }
//
// (Threads marked "ungelesen" are another shape: a list of roots per room, in the room's account
// data, which the SDK cannot write. They stay ThreadMarks and ChatThreadMarks.)

import Foundation
import MatrixRustSDK

/// What tells one account-data thread list from another.
public nonisolated protocol ThreadAccountListKind {
    static var eventType: String { get }
    /// The content's key for the list ("pins", "hidden").
    static var listKey: String { get }
    /// Each entry's key for when it was added ("pinned_ts", "hidden_ts").
    static var timeKey: String { get }
    /// Beyond this many, the oldest entry drops off.
    static var limit: Int { get }
}

public nonisolated enum PinnedThreads: ThreadAccountListKind {
    public static var eventType: String { "de.iphoneblog.pinned_threads" }
    public static var listKey: String { "pins" }
    public static var timeKey: String { "pinned_ts" }
    public static var limit: Int { 50 }
}

public nonisolated enum HiddenThreads: ThreadAccountListKind {
    public static var eventType: String { "de.iphoneblog.hidden_threads" }
    public static var listKey: String { "hidden" }
    public static var timeKey: String { "hidden_ts" }
    /// Past it, the oldest hidden thread shows in the list again.
    public static var limit: Int { 500 }
}

/// The pins: tested in AppTests (ChatThreadPinsTests, ThreadAccountListPinTests).
typealias ThreadPinList = ThreadAccountList<PinnedThreads>
/// The hidden threads: tested in AppTests (ChatThreadHiddenTests, ThreadAccountListPinTests).
typealias ThreadHiddenList = ThreadAccountList<HiddenThreads>

/// A list of threads, a value: read from and written to the account data's JSON.
nonisolated struct ThreadAccountList<Kind: ThreadAccountListKind>: Equatable {
    struct Entry: Equatable {
        let roomID: String
        let rootEventID: String
        /// When it was added, in milliseconds since 1970.
        let ts: Int64
    }

    static var eventType: String { Kind.eventType }
    static var limit: Int { Kind.limit }

    private(set) var entries: [Entry] = []
    /// False for a content that is there but not this list: it is shown as an empty list and
    /// never overwritten (agreed with the web, chat.md).
    private(set) var isReadable = true
    /// The content's other keys: a write keeps them, as the web's does (ios#461).
    private var others: NSDictionary = [:]

    init(entries: [Entry] = []) { self.entries = entries }

    /// The account data's content (nil: none yet). An entry without string IDs or a numeric
    /// time is skipped; the first entry per thread wins.
    init(json: String?) {
        guard let json else { return }
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object[Kind.listKey] as? [Any] else { isReadable = false; return }
        others = object.filter { $0.key != Kind.listKey } as NSDictionary
        var seen = Set<String>()
        for case let entry as [String: Any] in list {
            guard let room = entry["room_id"] as? String, let root = entry["event_id"] as? String,
                  let ts = entry[Kind.timeKey] as? NSNumber, CFGetTypeID(ts) != CFBooleanGetTypeID(),
                  seen.insert(room + "|" + root).inserted else { continue }
            entries.append(Entry(roomID: room, rootEventID: root, ts: ts.int64Value))
        }
    }

    var json: String {
        let list: [[String: Any]] = entries.map { ["room_id": $0.roomID, "event_id": $0.rootEventID, Kind.timeKey: $0.ts] }
        var content = others as? [String: Any] ?? [:]
        content[Kind.listKey] = list
        let data = (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func contains(roomID: String, rootEventID: String) -> Bool {
        entries.contains { $0.roomID == roomID && $0.rootEventID == rootEventID }
    }

    /// In the list or not; an entry added again is the newest. Past the limit the oldest drop off.
    func setting(_ on: Bool, roomID: String, rootEventID: String, now: Date = .now) -> ThreadAccountList {
        var next = self
        next.entries.removeAll { $0.roomID == roomID && $0.rootEventID == rootEventID }
        if on {
            next.entries.append(Entry(roomID: roomID, rootEventID: rootEventID, ts: Int64(now.timeIntervalSince1970 * 1000)))
            if next.entries.count > Self.limit {
                next.entries = Array(next.entries.sorted { $0.ts > $1.ts }.prefix(Self.limit))
            }
        }
        return next
    }

    /// Where a thread stands in the list: 0 for the newest; nil when not in it.
    func rank(roomID: String, rootEventID: String) -> Int? {
        entries.sorted { $0.ts > $1.ts }.firstIndex { $0.roomID == roomID && $0.rootEventID == rootEventID }
    }
}

// MARK: The pins' and the hidden threads' own words

nonisolated extension ThreadAccountList where Kind == PinnedThreads {
    typealias Pin = Entry
    var pins: [Pin] { entries }

    func isPinned(roomID: String, rootEventID: String) -> Bool { contains(roomID: roomID, rootEventID: rootEventID) }

    /// Pinned or not any more; a new pin is the newest.
    func toggled(roomID: String, rootEventID: String, now: Date = .now) -> ThreadPinList {
        setting(!isPinned(roomID: roomID, rootEventID: rootEventID), roomID: roomID, rootEventID: rootEventID, now: now)
    }

    /// Pinned because it got its first name; nil: it stays as it is.
    func named(roomID: String, rootEventID: String, now: Date = .now) -> ThreadPinList? {
        guard !isPinned(roomID: roomID, rootEventID: rootEventID), entries.count < Self.limit else { return nil }
        return setting(true, roomID: roomID, rootEventID: rootEventID, now: now)
    }

    /// The pin as it was, at its old place; nil when it is there.
    func restoring(_ pin: Pin) -> ThreadPinList? {
        guard !isPinned(roomID: pin.roomID, rootEventID: pin.rootEventID) else { return nil }
        return setting(true, roomID: pin.roomID, rootEventID: pin.rootEventID, now: Date(timeIntervalSince1970: Double(pin.ts) / 1000))
    }
}

nonisolated extension ThreadAccountList.Entry where Kind == PinnedThreads {
    init(roomID: String, rootEventID: String, pinnedTS: Int64) { self.init(roomID: roomID, rootEventID: rootEventID, ts: pinnedTS) }
    var pinnedTS: Int64 { ts }
}

nonisolated extension ThreadAccountList where Kind == HiddenThreads {
    func isHidden(roomID: String, rootEventID: String) -> Bool { contains(roomID: roomID, rootEventID: rootEventID) }
}

nonisolated extension ThreadAccountList.Entry where Kind == HiddenThreads {
    init(roomID: String, rootEventID: String, hiddenTS: Int64) { self.init(roomID: roomID, rootEventID: rootEventID, ts: hiddenTS) }
    var hiddenTS: Int64 { ts }
}

// MARK: - The stores

/// A session's list: read from the account data when the Threads list shows and every few seconds
/// while it is on screen, written on each change. The SDK keeps the account data the sync brings
/// in its store, so a read costs no request and another device's change shows within seconds
/// (ios#461).
@MainActor
public class ThreadAccountListStore<Kind: ThreadAccountListKind>: ObservableObject {
    @Published private(set) var list = ThreadAccountList<Kind>()
    private weak var client: Client?
    private var stored = StoredAccountData<ThreadAccountList<Kind>>()

    func attach(_ client: Client) { self.client = client }

    func load() async {
        guard let client else { return }
        let json = try? await client.accountData(eventType: Kind.eventType)
        guard let loaded = stored.read(ThreadAccountList<Kind>(json: json)) else { return }
        if loaded != list { list = loaded }
    }

    /// Changes the list at once on screen; the server follows. On failure the old list comes
    /// back. `next` gives the new list from the newest copy, or nil for no change.
    func change(_ next: (ThreadAccountList<Kind>) -> ThreadAccountList<Kind>?) async {
        guard let client else { return }
        // The newest copy first: the web may have changed something meanwhile.
        if let json = try? await client.accountData(eventType: Kind.eventType),
           let loaded = stored.read(ThreadAccountList<Kind>(json: json)) { list = loaded }
        // A content we cannot read is someone else's to fix, never ours to replace.
        guard list.isReadable, let changed = next(list) else { return }
        let before = list
        list = changed
        stored.wrote(list)
        do {
            try await client.setAccountData(eventType: Kind.eventType, content: list.json)
        } catch {
            stored.failed()
            list = before
        }
    }
}

/// The session's pins.
@MainActor
public final class ChatThreadPins: ThreadAccountListStore<PinnedThreads> {
    public static let shared = ChatThreadPins()
    /// #one's rooms, the ones the Threads list shows (the app sets them): only their threads
    /// can be pinned; a pin elsewhere (a Blog discussion) is ignored.
    @Published public var pinnableRooms: Set<String> = []

    func canPin(roomID: String) -> Bool { pinnableRooms.contains(roomID) }

    func isPinned(roomID: String, rootEventID: String) -> Bool {
        canPin(roomID: roomID) && list.isPinned(roomID: roomID, rootEventID: rootEventID)
    }

    func rank(roomID: String, rootEventID: String) -> Int? {
        canPin(roomID: roomID) ? list.rank(roomID: roomID, rootEventID: rootEventID) : nil
    }

    /// Pins or unpins at once on screen; the server follows. On failure the old pins come back.
    func toggle(roomID: String, rootEventID: String) async {
        guard canPin(roomID: roomID) else { return }
        await change { $0.toggled(roomID: roomID, rootEventID: rootEventID) }
    }

    /// The reader gave their thread its first name: it is pinned for them (Thorsten, 2026-12-24; C72
    /// in the hub's docs/read-state.md). Not a muted one, and not when the list is full: the oldest
    /// pin, set by hand, would drop out.
    public func pinNamed(roomID: String, rootEventID: String) async {
        guard canPin(roomID: roomID), ChatSteps.shared.thread(roomID: roomID, root: rootEventID)?.step != .muted else { return }
        await change { $0.named(roomID: roomID, rootEventID: rootEventID) }
    }

    /// A thread set to Stumm loses its pin; what "Rückgängig" calls puts it back where it was. Nil:
    /// it had none.
    func drop(roomID: String, rootEventID: String) -> (() -> Void)? {
        guard isPinned(roomID: roomID, rootEventID: rootEventID),
              let pin = list.pins.first(where: { $0.roomID == roomID && $0.rootEventID == rootEventID }) else { return nil }
        let dropping = Task { await change { $0.setting(false, roomID: roomID, rootEventID: rootEventID) } }
        return { Task { await dropping.value; await self.change { $0.restoring(pin) } } }
    }
}

/// The session's hidden threads: loaded with the pins when the Threads list shows, written on
/// each change.
@MainActor
public final class ChatThreadHidden: ThreadAccountListStore<HiddenThreads> {
    public static let shared = ChatThreadHidden()

    public func isHidden(roomID: String, rootEventID: String) -> Bool {
        list.isHidden(roomID: roomID, rootEventID: rootEventID)
    }

    /// Hides or shows at once on screen; the server follows. On failure the old list comes back.
    func set(_ hidden: Bool, roomID: String, rootEventID: String) async {
        await change { list in
            list.isHidden(roomID: roomID, rootEventID: rootEventID) == hidden
                ? nil : list.setting(hidden, roomID: roomID, rootEventID: rootEventID)
        }
    }
}

// MARK: - The store's copy

/// The SDK's store has an account data entry only once the sync brings it back, a moment after
/// this device wrote it. Until then a read gives the content from before the write and must not
/// undo the change on screen (ios#461: the Threads list now reads every few seconds). Tested in
/// AppTests (StoredAccountDataTests).
nonisolated struct StoredAccountData<Value: Equatable> {
    /// How long a write may take to come back; after that the store's copy counts again.
    static var patience: TimeInterval { 20 }

    private var pending: (value: Value, at: Date)?

    mutating func wrote(_ value: Value, now: Date = .now) { pending = (value, now) }

    mutating func failed() { pending = nil }

    /// The store's copy to show, or nil while it still lacks this device's last write.
    mutating func read(_ value: Value, now: Date = .now) -> Value? {
        guard let pending else { return value }
        if value == pending.value || now.timeIntervalSince(pending.at) > Self.patience {
            self.pending = nil
            return value
        }
        return nil
    }
}
