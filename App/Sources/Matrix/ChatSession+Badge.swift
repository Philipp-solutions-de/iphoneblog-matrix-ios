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
    /// (ios#413). The #one tab has no badge; each room's mention count follows the mentions.
    func watchBadge() {
        badgeWatch = mentions.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] items in
                guard let self else { return }
                self.rooms.serverMentions = Self.mentionsByRoom(items)
                let unread = ForYouModel.count(items)
                if router.forYouBadge != unread { router.forYouBadge = unread }
                self.setIconBadge(unread)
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
    }

    private func writeIconBadge(_ count: Int?) {
        guard let count else { return }
        router.iconBadge = count
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }
}
