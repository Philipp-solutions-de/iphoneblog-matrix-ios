//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Pinned threads (Kyrios, 2026-12-05: "einen Thread anpinnen, so dass ich ihn nicht mehr
// verliere"). A swipe pins a thread in the Threads list; pinned threads stand on top, newest pin
// first. The pins are the account's, in global account data, so the web shows the same ones
// (iphoneblog-wordpress docs/chat.md, Interfaces, Pinned threads):
//
//     type     de.iphoneblog.pinned_threads
//     content  { "pins": [ { "room_id": "!…", "event_id": "$root", "pinned_ts": 1764928000000 } ] }

import Foundation
import MatrixRustSDK

/// The pins, a value: read from and written to the account data's JSON. Tested in AppTests
/// (ChatThreadPinsTests).
nonisolated struct ThreadPinList: Equatable {
    struct Pin: Equatable {
        let roomID: String
        let rootEventID: String
        let pinnedTS: Int64
    }

    static let eventType = "de.iphoneblog.pinned_threads"
    /// Beyond this many, the oldest pin drops off.
    static let limit = 50

    private(set) var pins: [Pin] = []
    /// False for a content that is there but not a pin list: it is shown as no pins and never
    /// overwritten (agreed with the web, chat.md).
    private(set) var isReadable = true
    /// The content's other keys: a write keeps them, as the web's does (ios#461).
    private var others: NSDictionary = [:]

    init(pins: [Pin] = []) { self.pins = pins }

    /// The account data's content (nil: none yet). An entry without string IDs or a numeric
    /// pinned_ts is skipped; the first entry per thread wins.
    init(json: String?) {
        guard let json else { return }
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["pins"] as? [Any] else { isReadable = false; return }
        others = object.filter { $0.key != "pins" } as NSDictionary
        var seen = Set<String>()
        for case let entry as [String: Any] in list {
            guard let room = entry["room_id"] as? String, let root = entry["event_id"] as? String,
                  let ts = entry["pinned_ts"] as? NSNumber, CFGetTypeID(ts) != CFBooleanGetTypeID(),
                  seen.insert(room + "|" + root).inserted else { continue }
            pins.append(Pin(roomID: room, rootEventID: root, pinnedTS: ts.int64Value))
        }
    }

    var json: String {
        let list: [[String: Any]] = pins.map { ["room_id": $0.roomID, "event_id": $0.rootEventID, "pinned_ts": $0.pinnedTS] }
        var content = others as? [String: Any] ?? [:]
        content["pins"] = list
        let data = (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func isPinned(roomID: String, rootEventID: String) -> Bool {
        pins.contains { $0.roomID == roomID && $0.rootEventID == rootEventID }
    }

    /// Pinned or not any more; a new pin is the newest.
    func toggled(roomID: String, rootEventID: String, now: Date = .now) -> ThreadPinList {
        var next = self
        if isPinned(roomID: roomID, rootEventID: rootEventID) {
            next.pins.removeAll { $0.roomID == roomID && $0.rootEventID == rootEventID }
        } else {
            next.pins.append(Pin(roomID: roomID, rootEventID: rootEventID, pinnedTS: Int64(now.timeIntervalSince1970 * 1000)))
            if next.pins.count > Self.limit {
                next.pins = Array(next.pins.sorted { $0.pinnedTS > $1.pinnedTS }.prefix(Self.limit))
            }
        }
        return next
    }

    /// Where a thread stands among the pins: 0 for the newest pin; nil when not pinned.
    func rank(roomID: String, rootEventID: String) -> Int? {
        pins.sorted { $0.pinnedTS > $1.pinnedTS }.firstIndex { $0.roomID == roomID && $0.rootEventID == rootEventID }
    }
}

/// The session's pins: read from the account data when the Threads list shows and every few
/// seconds while it is on screen, written on each change. The SDK keeps the account data the sync
/// brings in its store, so a read costs no request and another device's pin shows within
/// seconds (ios#461).
@MainActor
public final class ChatThreadPins: ObservableObject {
    public static let shared = ChatThreadPins()
    @Published private(set) var list = ThreadPinList()
    /// #one's rooms, the ones the Threads list shows (the app sets them): only their threads
    /// can be pinned; a pin elsewhere (a Blog discussion) is ignored.
    @Published public var pinnableRooms: Set<String> = []
    private weak var client: Client?
    private var stored = StoredAccountData<ThreadPinList>()

    func attach(_ client: Client) { self.client = client }

    func load() async {
        guard let client else { return }
        let json = try? await client.accountData(eventType: ThreadPinList.eventType)
        guard let loaded = stored.read(ThreadPinList(json: json)) else { return }
        if loaded != list { list = loaded }
    }

    func canPin(roomID: String) -> Bool { pinnableRooms.contains(roomID) }

    func isPinned(roomID: String, rootEventID: String) -> Bool {
        canPin(roomID: roomID) && list.isPinned(roomID: roomID, rootEventID: rootEventID)
    }

    func rank(roomID: String, rootEventID: String) -> Int? {
        canPin(roomID: roomID) ? list.rank(roomID: roomID, rootEventID: rootEventID) : nil
    }

    /// Pins or unpins at once on screen; the server follows. On failure the old pins come back.
    func toggle(roomID: String, rootEventID: String) async {
        guard let client, canPin(roomID: roomID) else { return }
        // The newest copy first: the web may have pinned something meanwhile.
        if let json = try? await client.accountData(eventType: ThreadPinList.eventType),
           let loaded = stored.read(ThreadPinList(json: json)) { list = loaded }
        // A content we cannot read is someone else's to fix, never ours to replace.
        guard list.isReadable else { return }
        let before = list
        list = list.toggled(roomID: roomID, rootEventID: rootEventID)
        stored.wrote(list)
        do {
            try await client.setAccountData(eventType: ThreadPinList.eventType, content: list.json)
        } catch {
            stored.failed()
            list = before
        }
    }
}

// MARK: - Hidden threads
//
// Threads hidden from the Threads list (Thorsten, 2026-12-06: "ein Hide …, falls man einen Thread
// nicht in der Threads-Ansicht sehen möchte"). They move to the section "Ausgeblendet" at the
// end. The account's, in global account data next to the pins, so every device of the account
// hides the same ones; stock Matrix, our own namespace:
//
//     type     de.iphoneblog.hidden_threads
//     content  { "hidden": [ { "room_id": "!…", "event_id": "$root", "hidden_ts": 1764928000000 } ] }

/// The hidden threads, a value: read from and written to the account data's JSON. Tested in
/// AppTests (ChatThreadHiddenTests).
nonisolated struct ThreadHiddenList: Equatable {
    struct Entry: Equatable {
        let roomID: String
        let rootEventID: String
        let hiddenTS: Int64
    }

    static let eventType = "de.iphoneblog.hidden_threads"
    /// Beyond this many, the oldest drops off (and shows in the list again).
    static let limit = 500

    private(set) var entries: [Entry] = []
    /// False for a content that is there but not this list: shown as nothing hidden, never overwritten.
    private(set) var isReadable = true
    /// The content's other keys: a write keeps them, as the web's does (ios#461).
    private var others: NSDictionary = [:]

    init(entries: [Entry] = []) { self.entries = entries }

    /// The account data's content (nil: none yet). An entry without string IDs or a numeric
    /// hidden_ts is skipped; the first entry per thread wins.
    init(json: String?) {
        guard let json else { return }
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["hidden"] as? [Any] else { isReadable = false; return }
        others = object.filter { $0.key != "hidden" } as NSDictionary
        var seen = Set<String>()
        for case let entry as [String: Any] in list {
            guard let room = entry["room_id"] as? String, let root = entry["event_id"] as? String,
                  let ts = entry["hidden_ts"] as? NSNumber, CFGetTypeID(ts) != CFBooleanGetTypeID(),
                  seen.insert(room + "|" + root).inserted else { continue }
            entries.append(Entry(roomID: room, rootEventID: root, hiddenTS: ts.int64Value))
        }
    }

    var json: String {
        let list: [[String: Any]] = entries.map { ["room_id": $0.roomID, "event_id": $0.rootEventID, "hidden_ts": $0.hiddenTS] }
        var content = others as? [String: Any] ?? [:]
        content["hidden"] = list
        let data = (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func isHidden(roomID: String, rootEventID: String) -> Bool {
        entries.contains { $0.roomID == roomID && $0.rootEventID == rootEventID }
    }

    /// Hidden or shown again.
    func setting(_ hidden: Bool, roomID: String, rootEventID: String, now: Date = .now) -> ThreadHiddenList {
        var next = self
        next.entries.removeAll { $0.roomID == roomID && $0.rootEventID == rootEventID }
        if hidden {
            next.entries.append(Entry(roomID: roomID, rootEventID: rootEventID, hiddenTS: Int64(now.timeIntervalSince1970 * 1000)))
            if next.entries.count > Self.limit {
                next.entries = Array(next.entries.sorted { $0.hiddenTS > $1.hiddenTS }.prefix(Self.limit))
            }
        }
        return next
    }
}

/// The session's hidden threads: loaded with the pins when the Threads list shows, written on
/// each change. Hiding a pinned thread unpins it; pinning a hidden one shows it again.
@MainActor
public final class ChatThreadHidden: ObservableObject {
    public static let shared = ChatThreadHidden()
    @Published private(set) var list = ThreadHiddenList()
    private weak var client: Client?
    private var stored = StoredAccountData<ThreadHiddenList>()

    func attach(_ client: Client) { self.client = client }

    func load() async {
        guard let client else { return }
        let json = try? await client.accountData(eventType: ThreadHiddenList.eventType)
        guard let loaded = stored.read(ThreadHiddenList(json: json)) else { return }
        if loaded != list { list = loaded }
    }

    func isHidden(roomID: String, rootEventID: String) -> Bool {
        list.isHidden(roomID: roomID, rootEventID: rootEventID)
    }

    /// Hides or shows at once on screen; the server follows. On failure the old list comes back.
    func set(_ hidden: Bool, roomID: String, rootEventID: String) async {
        guard let client else { return }
        if let json = try? await client.accountData(eventType: ThreadHiddenList.eventType),
           let loaded = stored.read(ThreadHiddenList(json: json)) { list = loaded }
        guard list.isReadable, list.isHidden(roomID: roomID, rootEventID: rootEventID) != hidden else { return }
        let before = list
        list = list.setting(hidden, roomID: roomID, rootEventID: rootEventID)
        stored.wrote(list)
        do {
            try await client.setAccountData(eventType: ThreadHiddenList.eventType, content: list.json)
        } catch {
            stored.failed()
            list = before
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
