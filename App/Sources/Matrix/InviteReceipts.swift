//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation
import IBChatKit

/// **An invitation does not count as something new** (ios#571). It is a notification for Synapse. In
/// a room this account has no receipt in, the push's number holds it from the start, and the room's
/// own count does once Synapse has summed it together with a later post. Nobody can read it: no
/// timeline shows it, so the number went away only with the first reading of the room.
///
/// So such a room gets one private receipt on this account's join. That is where Synapse starts to
/// count in a room without a receipt, and where the marks start too, so nothing that came after the
/// join is read. One request per room, once: the next start finds the receipt. In a room with many
/// posts since the join the marks do not know what came before it; it is asked for first.
///
/// **A second one where posts were there first.** Synapse may have summed them with the invitation by
/// then. It works a receipt in with its next summing, but keeps the count it gave out until the
/// room's next post or receipt, hours in a quiet room. So a receipt of the room's own timeline goes
/// on the same join after that summing, and the count is made anew.
@MainActor
final class InviteReceipts {
    struct Join: Equatable, Sendable {
        let roomID: String
        let eventID: String
        let date: Date
    }

    private let rooms: @MainActor () -> [ChatNews.Room]
    /// Whether an invitation came before the join.
    private let wasInvited: @MainActor (Join) async throws -> Bool
    private let send: @MainActor (Join, ChatNews.Scope) async throws -> Void
    /// Until Synapse has summed again (every 30 s).
    private let summing: @MainActor () async -> Void
    /// Receipts went out: the server's counts are different now.
    private let changed: @MainActor () -> Void
    private let now: () -> Date
    private(set) var second: Task<Void, Never>?
    /// The joins that got theirs in this run: Synapse can leave one out without a word.
    private var done: Set<String> = []
    private var invited: [String: Bool] = [:]
    private var isBusy = false

    init(rooms: @escaping @MainActor () -> [ChatNews.Room], now: @escaping () -> Date = Date.init,
         summing: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(45)) },
         wasInvited: @escaping @MainActor (Join) async throws -> Bool,
         send: @escaping @MainActor (Join, ChatNews.Scope) async throws -> Void, changed: @escaping @MainActor () -> Void) {
        self.rooms = rooms
        self.summing = summing
        self.changed = changed
        self.now = now
        self.wasInvited = wasInvited
        self.send = send
    }

    /// One after the other. What fails is tried again the next time.
    func look() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        var sent: [Join] = [], late: [Join] = []
        for id in rooms().map(\.id).sorted() {
            // Looked at again after each request: the room may have been read meanwhile.
            guard let (asked, open) = due(id) else { continue }
            if asked.wasInvited == nil, invited[open.eventID] == nil { invited[open.eventID] = try? await wasInvited(open) }
            guard let (room, join) = due(id), room.wasInvited ?? invited[join.eventID] == true,
                  (try? await send(join, .unthreaded)) != nil else { continue }
            done.insert(join.eventID)
            sent.append(join)
            if room.posts.contains(where: { $0.date > join.date }) { late.append(join) }
        }
        if !sent.isEmpty { changed() }
        guard !late.isEmpty else { return }
        second = Task { [weak self, late, before = second] in
            await before?.value
            await self?.summing()
            await self?.sendSecond(late)
        }
    }

    private func due(_ id: String) -> (room: ChatNews.Room, join: Join)? {
        guard let room = rooms().first(where: { $0.id == id }), let join = Self.join(of: room, now: now()), !done.contains(join.eventID) else { return nil }
        return (room, join)
    }

    private func sendSecond(_ joins: [Join]) async {
        var hasSent = false
        for join in joins where !Task.isCancelled {
            // Read meanwhile: that receipt had the same effect.
            guard let room = rooms().first(where: { $0.id == join.roomID }), room.joinEvent == join.eventID,
                  !room.receipts.contains(where: { ($0.scope == .main || $0.scope == .unthreaded) && $0.time != join.date }),
                  (try? await send(join, .main)) != nil else { continue }
            hasSent = true
        }
        if hasSent { changed() }
    }

    func stop() { second?.cancel() }

    /// After a receipt Synapse counts a room anew from the notifications it still has, and it drops
    /// those without a highlight after a day. An hour less, for a clock that is off.
    nonisolated static let limit: TimeInterval = 23 * 3600

    /// The join that needs a receipt, if an invitation came before it.
    nonisolated static func join(of room: ChatNews.Room, now: Date) -> Join? {
        guard room.isMember, room.wasInvited != false, let eventID = room.joinEvent, let date = room.joined, now.timeIntervalSince(date) < limit,
              !room.receipts.contains(where: { $0.scope == .main || $0.scope == .unthreaded }) else { return nil }
        return Join(roomID: room.id, eventID: eventID, date: date)
    }
}
