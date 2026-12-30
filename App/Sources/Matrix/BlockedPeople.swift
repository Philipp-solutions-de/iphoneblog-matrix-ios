//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Whom this account has blocked, known before anything is counted (ios#625).

import Foundation
import MatrixRustSDK

/// **The first word after a start is the server's.** The device's own list is from the last sync: who
/// was blocked on another device since then is not in it, and their unread messages would be a number
/// until the next sync. So the list and the counts of "Für dich" both wait for this one question. From
/// then on the sync tells each change. Without an answer the device's list holds, and the next one asks
/// again.
@MainActor
final class BlockedPeople {
    private let server: () async -> Set<String>?
    private let device: () async -> Set<String>?
    private(set) var isKnown = false
    private var asking: Task<Set<String>?, Never>?
    private var changes = 0

    init(server: @escaping () async -> Set<String>?, device: @escaping () async -> Set<String>?) {
        self.server = server
        self.device = device
    }

    /// The people to take over; nil: what the app has is right. Those who ask meanwhile share the answer.
    func ask() async -> Set<String>? {
        while !isKnown {
            let before = changes
            let task = asking ?? Task { await server() }
            asking = task
            let answer = await task.value
            if asking == task { asking = nil }
            // Blocked or unblocked here meanwhile: the answer may be from before that.
            guard changes == before else { continue }
            guard !isKnown else { return nil }
            guard let answer else { return changes == 0 ? await device() : nil }
            isKnown = true
            return answer
        }
        return nil
    }

    /// Blocked or unblocked on this device.
    func changedHere() { changes += 1 }

    /// The sync named the whole list.
    func synced() { isKnown = true }
}

extension ChatSession {
    func watchBlocked() {
        ignoredHandle = client.subscribeToIgnoredUsers(listener: IgnoredListener { [weak self] users in
            Task { @MainActor in self?.mentions.setBlocked(Set(users)) }
        })
    }

    /// Nil without an answer.
    func blockedOnTheServer() async -> Set<String>? {
        do {
            let data = try await api("GET", "/_matrix/client/v3/user/\(MatrixREST.segment(userID))/account_data/m.ignored_user_list")
            let content = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return Set((content?["ignored_users"] as? [String: Any] ?? [:]).keys)
        } catch where MatrixREST.status(of: error) == 404 {
            return [] // nobody was ever blocked
        } catch {
            return nil
        }
    }
}

private final class IgnoredListener: IgnoredUsersListener, @unchecked Sendable {
    let onChange: ([String]) -> Void
    init(_ onChange: @escaping ([String]) -> Void) { self.onChange = onChange }
    func call(ignoredUserIds: [String]) { onChange(ignoredUserIds) }
}
