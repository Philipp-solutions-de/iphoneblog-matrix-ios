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

    init(pins: [Pin] = []) { self.pins = pins }

    /// The account data's content (nil: none yet). An entry without string IDs or a numeric
    /// pinned_ts is skipped; the first entry per thread wins.
    init(json: String?) {
        guard let json else { return }
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["pins"] as? [Any] else { isReadable = false; return }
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
        let data = (try? JSONSerialization.data(withJSONObject: ["pins": list], options: [.sortedKeys])) ?? Data()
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

/// The session's pins: loaded from the account data when the Threads list shows, written on
/// each change. Another device's change shows the next time the list appears.
@MainActor
public final class ChatThreadPins: ObservableObject {
    public static let shared = ChatThreadPins()
    @Published private(set) var list = ThreadPinList()
    /// #one's rooms, the ones the Threads list shows (the app sets them): only their threads
    /// can be pinned; a pin elsewhere (a Blog discussion) is ignored.
    @Published public var pinnableRooms: Set<String> = []
    private weak var client: Client?

    func attach(_ client: Client) { self.client = client }

    func load() async {
        guard let client else { return }
        let json = try? await client.accountData(eventType: ThreadPinList.eventType)
        let loaded = ThreadPinList(json: json)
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
        // The newest server copy first: the web may have pinned something meanwhile.
        if let json = try? await client.accountData(eventType: ThreadPinList.eventType) { list = ThreadPinList(json: json) }
        // A content we cannot read is someone else's to fix, never ours to replace.
        guard list.isReadable else { return }
        let before = list
        list = list.toggled(roomID: roomID, rootEventID: rootEventID)
        do {
            try await client.setAccountData(eventType: ThreadPinList.eventType, content: list.json)
        } catch {
            list = before
        }
    }
}
