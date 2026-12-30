//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Reading, on its way to the server** (ios#551). Whatever reads something, a post on screen, a
// menu, "Alles gelesen", goes through here: ChatNews says which receipts that is, ReadState shows
// it read at once, and this sends them and deals with what the server did not take.

import Foundation
#if canImport(IBChatKit)
import IBChatKit
#endif

@MainActor
final class ReadSender {
    typealias Send = @MainActor (_ roomID: String, _ receipt: ChatNews.Receipt, _ isPrivate: Bool) async throws -> Void

    private let store: ChatNewsStore
    private let state: ReadState
    private let defaults: UserDefaults
    private let key: String
    private let send: Send
    private let isRefused: (Error) -> Bool
    private let clearRoomMark: @MainActor (String) async throws -> Void
    private let clearThreadMark: @MainActor (String, String) async -> Void
    private var isSendingWaiting = false
    /// First posts seen in their threads while nobody could say whether an older new post stands before
    /// them in the room (ios#668). Asked again when that room's marks change, never on a timer.
    private var starts: [ChatNewsStore.Place: (date: Date?, isPrivate: Bool, room: ChatNews.Room?)] = [:]
    /// Wraps a whole reading, so that the marks it clears are told to other devices once (C43).
    var during: @MainActor (_ work: @MainActor () async -> Void) async -> Void = { await $0() }
    /// A reading could not go out and waits. Nothing else may make the app look again: a quiet chat,
    /// and a server that was away while iOS kept its network (ios#563).
    var leftWaiting: @MainActor () -> Void = { }

    init(userID: String, store: ChatNewsStore, state: ReadState, defaults: UserDefaults = .standard, send: @escaping Send,
         isRefused: @escaping (Error) -> Bool, clearRoomMark: @escaping @MainActor (_ roomID: String) async throws -> Void,
         clearThreadMark: @escaping @MainActor (_ roomID: String, _ root: String) async -> Void) {
        self.store = store
        self.state = state
        self.defaults = defaults
        key = Self.prefix + userID
        self.send = send
        self.isRefused = isRefused
        self.clearRoomMark = clearRoomMark
        self.clearThreadMark = clearThreadMark
    }

    /// `date`: the time of the post seen; `newest`: a thread's latest reply where a list shows it.
    /// The receipts go out one after the other; here all of it is read before the first one leaves.
    func read(_ reading: ChatNews.Reading, roomID: String, date: Date? = nil, newest: (eventID: String, date: Date)? = nil,
              isPrivate: Bool = false) async {
        await during { await carryOut(reading, roomID: roomID, date: date, newest: newest, isPrivate: isPrivate) }
    }

    /// The marks changed: the first posts that wait are asked about again, each only when its own room
    /// is another one than last time.
    func marksChanged() async {
        for (place, start) in starts where store.rooms[place.roomID] != start.room {
            guard let root = place.root else { continue }
            await read(.seen(root, root: root), roomID: place.roomID, date: start.date, isPrivate: start.isPrivate)
        }
    }

    /// Sign-out.
    func forgetStarts() { starts = [:] }

    /// Kept until it is read or an older new post is certain. The room's missing posts are asked for once.
    private func keep(_ reading: ChatNews.Reading, roomID: String, date: Date?, isPrivate: Bool, waits: Bool) {
        guard case .seen(let id, let root) = reading, id == root else { return }
        let place = ChatNewsStore.Place(roomID: roomID, root: root)
        guard waits else { return starts[place] = nil }
        let isNew = starts.updateValue((date, isPrivate, store.rooms[roomID]), forKey: place) == nil
        if isNew { store.complete(.init(roomID: roomID, root: nil)) }
    }

    /// What only the server counts (hub#205): a receipt on the newest message of a room's own (`root`
    /// nil) or of a thread. The server says which one that is. The store can be behind the count
    /// (ios#636): the newest it knows is then read already, or is an older one, and the number stays.
    /// - Parameter newest: asks the server; nil when it does not answer, or there is no message.
    /// - Returns: false when nobody could say what to read up to.
    func readCounted(roomID: String, root: String?, newest: () async -> (eventID: String, date: Date)?) async -> Bool {
        guard let newest = await newest() else { return false }
        if let root {
            await read(.thread(root), roomID: roomID, newest: newest)
        } else {
            await read(.seen(newest.eventID, root: nil), roomID: roomID, date: newest.date)
        }
        return true
    }

    /// The room (`root` nil) or a thread is about to come off Stumm (C61). Returns once it is read
    /// here; the receipts go out meanwhile.
    func offStumm(roomID: String, root: String?) async {
        await withCheckedContinuation { shown in
            Task { await during { await carryOut(.offStumm(root: root), roomID: roomID, date: nil, newest: nil, isPrivate: false) { shown.resume() } } }
        }
    }

    private func carryOut(_ reading: ChatNews.Reading, roomID: String, date: Date?, newest: (eventID: String, date: Date)?,
                          isPrivate: Bool, shown: () -> Void = {}) async {
        let changes = store.changes(for: reading, roomID: roomID, date: date, newest: newest)
        keep(reading, roomID: roomID, date: date, isPrivate: isPrivate, waits: changes.waits)
        // Written down first: the app can end any moment, and what it showed as read must reach the
        // server all the same.
        let entries = changes.receipts.map { ChatReceiptQueue.Entry(roomID: roomID, receipt: $0, isPrivate: isPrivate) }
        let undo = entries.map { entry in
            entry.receipt.time.map { state.sending(roomID: roomID, thread: ReadThread(entry.receipt.scope), upTo: $0) }
        }
        queue { for entry in entries { $0.add(entry) } }
        store.refresh()
        shown()
        // The marks go at once, not when the receipts are through.
        let roomMark = changes.clearsRoomMark ? Task { try await clearRoomMark(roomID) } : nil
        let threadMarks = Task { for root in changes.clearsThreadMarks.sorted() { await clearThreadMark(roomID, root) } }

        var notice = false, waits = false
        for (entry, undo) in zip(entries, undo) {
            do {
                try await send(roomID, entry.receipt, isPrivate)
                queue { $0.sent(entry) }
            } catch {
                switch ChatNews.afterFailure(of: reading, refused: isRefused(error)) {
                case .sendLater: waits = true
                case .putBack(let tell):
                    queue { $0.sent(entry) }
                    undo?(nil)
                    notice = notice || tell
                }
            }
        }
        do { try await roomMark?.value } catch { notice = true }
        await threadMarks.value
        if notice { state.failureNotice?("Das ließ sich gerade nicht als gelesen markieren.") }
        if waits { leftWaiting() }
        store.refresh()
    }

    /// The network is back, or the app has started: what could not go out goes now, until the first
    /// that cannot. One the server refuses is dropped, and the server's own answer counts again.
    /// - Returns: whether one could not go out and still waits.
    @discardableResult
    func sendWaiting() async -> Bool {
        guard !isSendingWaiting else { return true } // the first try has not heard back yet
        isSendingWaiting = true
        defer { isSendingWaiting = false }
        for entry in Self.stored(key, in: defaults).waiting {
            do {
                try await send(entry.roomID, entry.receipt, entry.isPrivate)
            } catch {
                guard isRefused(error) else { return true }
                state.forget(roomID: entry.roomID, thread: ReadThread(entry.receipt.scope))
                store.refresh()
            }
            queue { $0.sent(entry) }
        }
        return false
    }

    // MARK: On disk, per account

    private static let prefix = "chatkit.receiptQueue."

    static func stored(for userID: String, in defaults: UserDefaults) -> ChatReceiptQueue { stored(prefix + userID, in: defaults) }

    private static func stored(_ key: String, in defaults: UserDefaults) -> ChatReceiptQueue {
        defaults.data(forKey: key).map(ChatReceiptQueue.init(stored:)) ?? ChatReceiptQueue()
    }

    private func queue(_ change: (inout ChatReceiptQueue) -> Void) {
        let before = Self.stored(key, in: defaults)
        var queue = before
        change(&queue)
        guard queue != before else { return }
        defaults.set(queue.waiting.isEmpty ? nil : queue.stored, forKey: key)
    }

    /// Sign-out.
    static func forgetAll(in defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) { defaults.removeObject(forKey: key) }
    }
}
