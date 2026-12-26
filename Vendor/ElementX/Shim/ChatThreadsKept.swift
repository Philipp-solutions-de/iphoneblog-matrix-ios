//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The rows of "Threads" as they last stood, kept on the device (ios#596). The SDK's list of threads
// comes from the server alone, so after a start without a connection the list had nothing to show,
// and the hub no tile. A room's kept rows stand in until its threads can be asked for; from then on
// the server's answer counts, and what it no longer names goes from here too.
//
// Text of messages, protected as the SDK's own store beside it: that one is not encrypted by the app
// either (MatrixClientFactory sets no key; the rooms are not end-to-end encrypted), and iOS locks
// both until the first unlock after a restart. No stricter class: a push can start the app while the
// phone is locked, and a list that cannot be read then would be written anew without its rows. In the
// caches folder, which no backup takes; gone with the sign-out (ios#378).

import Combine
import Foundation

@MainActor
public final class ChatThreadsKept: ObservableObject {
    public static let shared = ChatThreadsKept(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("thread-rows", isDirectory: true))

    nonisolated struct Person: Codable, Equatable, Sendable {
        var id: String
        var name: String?
        var picture: URL?
    }

    nonisolated struct Mention: Codable, Equatable, Sendable {
        var name: String
        var userID: String
        var isMe: Bool
    }

    nonisolated struct Row: Codable, Equatable, Sendable {
        var root: String
        var sender: Person
        var text: String
        var mentions: [Mention]
        /// The thread's own name, where it has one.
        var name: String?
        var replies: Int
        var latestSender: Person?
        var latestIsOwn: Bool
        var latestEvent: String?
        var last: Date
        var isMine: Bool
    }

    nonisolated struct Room: Codable, Equatable, Sendable {
        var name: String
        var rows: [Row]
    }

    /// The most rows of one room: four pages of the list.
    static let rowLimit = 100

    /// The rooms with a thread, as last known: the hub's tile stands before the server has answered.
    @Published public private(set) var roomsWithThreads: Set<String> = []

    private let folder: URL
    private var userID = ""
    private var rooms: [String: Room] = [:]
    private let disk = DispatchQueue(label: "thread-rows", qos: .utility)

    init(folder: URL) { self.folder = folder }

    /// The account's chat starts.
    func attach(userID: String) {
        guard self.userID != userID else { return }
        self.userID = userID
        disk.sync {} // what the last account's end still writes or removes
        #if DEBUG
        // UI tests: a device that knows no thread.
        if ProcessInfo.processInfo.environment["IPHONEBLOG_NO_KEPT_THREADS"] == "1" { try? FileManager.default.removeItem(at: file) }
        #endif
        rooms = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Room].self, from: $0) } ?? [:]
        publish()
    }

    /// Signed out: nothing of the account stays, in memory or on the device.
    func forget() {
        userID = ""
        rooms = [:]
        publish()
        disk.async { [folder] in try? FileManager.default.removeItem(at: folder) }
    }

    /// The list as it stands: `answered` are the rooms whose threads the server has named, with all
    /// their rows; the others keep what was known. `joined`: the rooms the reader is in, any other
    /// goes; nil while they are not all known.
    func keep(_ entries: [ChatThreadEntry], answered: Set<String>, joined: Set<String>?, name: (ChatThreadEntry) -> String?) {
        guard !userID.isEmpty else { return }
        var new = joined.map { joined in rooms.filter { joined.contains($0.key) } } ?? rooms
        let byRoom = Dictionary(grouping: entries, by: \.roomID)
        for roomID in answered {
            let entries = (byRoom[roomID] ?? []).sorted { $0.lastActivity > $1.lastActivity }.prefix(Self.rowLimit)
            new[roomID] = entries.first.map { first in
                Room(name: first.roomName, rows: entries.map { Row($0, name: name($0)) })
            }
        }
        write(new)
    }

    /// The reader is no longer in these rooms.
    func drop(_ roomIDs: Set<String>) {
        guard !userID.isEmpty else { return }
        write(rooms.filter { !roomIDs.contains($0.key) })
    }

    private func write(_ new: [String: Room]) {
        guard new != rooms else { return }
        rooms = new
        publish()
        let file = file
        disk.async {
            guard let data = try? JSONEncoder().encode(new) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// The rows that stand in for a room, without those the list has itself (`loaded`). `downTo`: how
    /// far back the list is loaded; nil while it has nothing. What it should have named by then and
    /// did not is gone.
    func entries(_ roomID: String, loaded: Set<String>, downTo: Date?) -> [ChatThreadEntry] {
        guard let room = rooms[roomID] else { return [] }
        return room.rows.filter { !loaded.contains($0.root) && $0.last < downTo ?? .distantFuture }.map { row in
            ChatThreadEntry(roomID: roomID, roomName: room.name, isDirect: false, rootEventID: row.root,
                            rootSender: row.sender.sender,
                            root: ChatPreviewText(text: row.text, mentions: row.mentions.map { .init(name: $0.name, userID: $0.userID, isMe: $0.isMe) }),
                            replies: row.replies, latestSender: row.latestSender?.sender, latest: nil,
                            latestIsOwn: row.latestIsOwn, lastActivity: row.last, isMine: row.isMine,
                            latestEventID: row.latestEvent, isKept: true, keptName: row.name)
        }
    }

    private func publish() {
        let now = Set(rooms.filter { !$0.value.rows.isEmpty }.keys)
        if now != roomsWithThreads { roomsWithThreads = now }
    }

    private var file: URL { folder.appendingPathComponent(MatrixREST.segment(userID) + ".json") }

    /// Waits until everything is on the device, for the tests.
    func flush() { disk.sync {} }
}

private extension ChatThreadsKept.Row {
    init(_ entry: ChatThreadEntry, name: String?) {
        self.init(root: entry.rootEventID, sender: .init(entry.rootSender), text: entry.root.text,
                  mentions: entry.root.mentions.map { .init(name: $0.name, userID: $0.userID, isMe: $0.isMe) },
                  name: name, replies: entry.replies, latestSender: entry.latestSender.map { .init($0) },
                  latestIsOwn: entry.latestIsOwn, latestEvent: entry.latestEventID, last: entry.lastActivity, isMine: entry.isMine)
    }
}

private extension ChatThreadsKept.Person {
    init(_ sender: TimelineItemSender) { self.init(id: sender.id, name: sender.displayName, picture: sender.avatarURL) }

    @MainActor var sender: TimelineItemSender {
        ChatKitDeletedAccounts.isDeleted(id) ? TimelineItemSender(id: id, displayName: ChatKitDeletedAccounts.anonName)
            : TimelineItemSender(id: id, displayName: name, avatarURL: picture)
    }
}
