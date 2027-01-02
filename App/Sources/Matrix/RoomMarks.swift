//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Rooms marked "ungelesen"** (ios#551, #415), Matrix's m.marked_unread: what the sync tells, and on
// top of it what this device has set and the sync has not told yet. A mark shows at once (C40),
// goes again when the server did not take it (C41), and a sync that is behind changes nothing.

import Combine
import Foundation

@MainActor
final class RoomMarks: ObservableObject {
    typealias Send = @MainActor (_ roomID: String, _ marked: Bool) async throws -> Void

    /// The rooms marked, this device's own changes included.
    @Published private(set) var marked: Set<String> = []

    /// One room, from the first change here until the sync has told of the last one.
    private struct Own {
        /// The newest change still on its way.
        var wanted: (number: Int, marked: Bool)?
        /// The last change the server took.
        var taken: Bool?
        /// An earlier, opposite change was taken as well and the sync has not told of it: it still may.
        var awaitsOpposite = false
        var last: Task<Void, any Error>?
    }

    private var own: [String: Own] = [:]
    /// What the room list said last of each room; one it has not named is not known.
    private var synced: [String: Bool] = [:]
    private var count = 0
    private let patience: Duration
    private let send: Send

    /// `patience`: how long a change taken by the server stands against the sync. Another device can
    /// take a mark away before the sync has told of it, and then it never does.
    init(patience: Duration = .seconds(30), send: @escaping Send) {
        self.patience = patience
        self.send = send
    }

    func isMarked(_ roomID: String) -> Bool { marked.contains(roomID) }

    /// Throws when the server did not take it; the mark is then as before.
    func set(_ roomID: String, marked flag: Bool) async throws {
        count += 1
        let number = count, before = own[roomID]?.last
        // One after the other, so that the last change is the server's last as well.
        let write = Task {
            _ = await before?.result
            do {
                try await send(roomID, flag)
                finish(roomID, number, taken: flag)
            } catch {
                finish(roomID, number, taken: nil)
                throw error
            }
        }
        own[roomID, default: Own()].wanted = (number, flag)
        own[roomID]?.last = write
        show()
        try await write.value
    }

    /// Opening a room takes its mark away. `isMarked`: the room's own flag, since a room from a push
    /// or a link can open before the room list has said anything. A change made here knows better.
    func open(_ roomID: String, isMarked: Bool) async {
        guard current(own[roomID]) ?? (isMarked || self.isMarked(roomID)) else { return }
        try? await set(roomID, marked: false)
    }

    /// What the room list says now of the rooms it holds. That can be a part of them (a first page,
    /// a reset): it says nothing about the others.
    func sync(_ rooms: [String: Bool]) {
        synced.merge(rooms) { $1 }
        for roomID in Array(own.keys) { settle(roomID) }
        show()
    }

    private func finish(_ roomID: String, _ number: Int, taken flag: Bool?) {
        guard var state = own[roomID] else { return }
        if let flag {
            if state.taken != flag { state.awaitsOpposite = state.taken != nil }
            state.taken = flag
        }
        if state.wanted?.number == number { state.wanted = nil }
        own[roomID] = state
        settle(roomID)
        show()
        guard flag != nil, state.wanted == nil else { return }
        Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            guard let self, own[roomID]?.last == state.last else { return }
            own[roomID] = nil
            show()
        }
    }

    /// The sync has caught up with what the server took: from here on it speaks for the room again.
    private func settle(_ roomID: String) {
        guard var state = own[roomID] else { return }
        if let taken = state.taken, let told = synced[roomID] {
            if told != taken {
                state.awaitsOpposite = false
            } else if !state.awaitsOpposite {
                state.taken = nil
            }
        }
        own[roomID] = state.taken == nil && state.wanted == nil ? nil : state
    }

    private func current(_ state: Own?) -> Bool? { state?.wanted?.marked ?? state?.taken }

    private func show() {
        var rooms = Set(synced.filter(\.value).keys)
        for (roomID, state) in own {
            guard let flag = current(state) else { continue }
            if flag { rooms.insert(roomID) } else { rooms.remove(roomID) }
        }
        if rooms != marked { marked = rooms }
    }
}
