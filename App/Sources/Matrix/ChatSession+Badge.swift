//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Für dich's badge, each room's mention count and the app icon's number (ios#402, moved out of
// ChatSession.swift unchanged). The numbers come from MentionsModel and ForYouModel; what was
// read is ReadState's, which this file does not touch.

import Foundation
import UserNotifications

extension ChatSession {
    /// Für dich's badge and the app icon: one number, its unread notifications, in messages
    /// (ios#413), counted as the server counts them (ForYouBadge, ios#485). The #one tab has no
    /// badge; each room's mention count follows the mentions.
    func watchBadge() {
        badgeWatch = mentions.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] items in
                guard let self else { return }
                self.rooms.serverMentions = Self.mentionsByRoom(items)
                self.showBadge(items)
                self.refreshServerCounts()
            }
    }

    private func showBadge(_ items: [MentionsModel.Mention]) {
        let unread = ForYouBadge.count(server: serverCounts, notifications: items, hidden: mentions.hiddenUnread)
        // The same numbers per conversation: the list leaves out the rooms not in them (ios#556).
        forYou.setCounted(serverCounts.map { ForYouBadge.perTimeline(server: $0, notifications: items, hidden: mentions.hiddenUnread) })
        if router.forYouBadge != unread { router.forYouBadge = unread }
        setIconBadge(unread)
    }

    /// Asks the server for its counts a moment after the list moved (a receipt sent here reaches
    /// it first), the newest request only. Without an answer the last counts stay.
    func refreshServerCounts() {
        serverCountsFetch?.cancel()
        serverCountsFetch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, let path = ReadPushCounts.syncPath(rooms: nil),
                  let data = try? await self.api("GET", path),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  !Task.isCancelled else { return }
            self.serverCounts = ReadPushCounts.counts(fromSync: json)
            self.showBadge(self.mentions.items)
            // The same answer names each room's newest event (hub#148).
            self.hiddenNews.look(fromSync: json)
        }
    }

    /// Each room's unread mentions of this account (highlights only), for the room list.
    nonisolated static func mentionsByRoom(_ items: [MentionsModel.Mention]) -> [String: Int] {
        items.filter { $0.unread && $0.highlight }.reduce(into: [String: Int]()) { $0[$1.roomID, default: 0] += 1 }
    }

    // MARK: The app icon's badge

    /// The app icon's number is Für dich's (ios#413; Thorsten 2026-12-15: "Für dich only"), not
    /// the sum of the tab badges, while the app runs. A push sets it to the
    /// server's unread count, and the app never set it back: with everything read, the icon
    /// kept its "1" (Thorsten, #bugs 2026-12-02, "In the App all is read."). Zero clears it.
    private func setIconBadge(_ count: Int) {
        writeIconBadge(iconBadge.update(count))
    }

    /// Back in front: a push may have set the icon while the app was away, so the app's count
    /// goes on it again, even when that count has not changed (ios#366).
    func iconMayHaveChanged() {
        writeIconBadge(iconBadge.iconMayHaveChanged())
        refreshServerCounts()
    }

    private func writeIconBadge(_ count: Int?) {
        guard let count else { return }
        router.iconBadge = count
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }
}
