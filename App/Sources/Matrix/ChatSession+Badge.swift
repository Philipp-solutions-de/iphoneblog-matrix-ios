//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Für dich's badge, each room's mention count and the app icon's number (ios#402, moved out of
// ChatSession.swift unchanged). The numbers come from MentionsModel and ForYouModel; what was
// read is ReadState's, which this file does not touch.

import Combine
import Foundation
import IBChatKit
import UserNotifications

extension ChatSession {
    /// Für dich's badge and the app icon: one number, its unread notifications, in messages
    /// (ios#413), counted as the server counts them (ForYouBadge, ios#485), each place by its step
    /// (ForYouSteps). The #one tab has no badge; each room's mention count follows the mentions.
    func watchBadge() {
        var before: Set<String>?
        badgeWatch = mentions.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] items in
                guard let self else { return }
                self.rooms.serverMentions = Self.mentionsByRoom(items)
                self.showBadge(items)
                let unread = Set(items.filter(\.unread).map(\.id))
                self.countsAsk.listMoved(from: before, to: unread)
                before = unread
            }
        // @Published tells before the new value is in place; the next turn has it.
        stepsWatch = Publishers.CombineLatest4(ChatSteps.shared.$settings, rooms.$channelIDs, $blogRoomID, directMessages.$conversationIDs)
            .combineLatest(mentions.$blocked)
            .receive(on: RunLoop.main)
            .compactMap { [weak self] _ in self?.forYouSteps }
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, !self.stopped else { return }
                self.mentions.stepsChanged()
                self.showBadge(self.mentions.items)
            }
    }

    var forYouSteps: ForYouSteps {
        .init(settings: ChatSteps.shared.settings, rooms: rooms.channelIDs, blog: blogRoomID, conversations: directMessages.conversationIDs,
              blocked: directMessages.conversations(with: mentions.blocked))
    }

    private func showBadge(_ items: [MentionsModel.Mention]) {
        let steps = forYouSteps
        let server = serverCounts.map { steps.counts($0, highlights: serverHighlights) }
        if let blockedUnread = serverCounts.map(steps.blockedUnread), SharedStorage.blockedUnread != blockedUnread {
            SharedStorage.blockedUnread = blockedUnread
        }
        let unread = ForYouBadge.count(server: server, notifications: items, hidden: mentions.hiddenUnread)
        // The same numbers per conversation, for the list's rows (hub#205); a room not in them has
        // none (ios#556).
        forYou.setCounted(server.map { ForYouBadge.perTimeline(server: $0, notifications: items, hidden: mentions.hiddenUnread) })
        if router.forYouBadge != unread { router.forYouBadge = unread }
        setIconBadge(unread)
    }

    /// The server's counts of every room and thread, in one request (CountsAsk says when). A failed
    /// one tries again, up to `serverCountsTries` times: when the only request failed (a refused call
    /// before it pauses every call, `api`), the tab and the rows kept the list's numbers until the
    /// list moved again (hub#205).
    func askServerCounts() async -> [String: Any]? {
        guard let path = ReadPushCounts.syncPath(rooms: nil) else { return nil }
        async let blockedIsKnown: Void = mentions.knowBlocked()
        var wait: TimeInterval = 1
        for round in 1...Self.serverCountsTries {
            if let data = try? await api("GET", path) {
                await blockedIsKnown
                return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
            guard round < Self.serverCountsTries, !Task.isCancelled, !stopped else { return nil }
            wait = Self.serverCountsRetry(after: apiPause.end(for: RequestPause.address("GET", path)).timeIntervalSinceNow, previous: wait)
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return nil }
        }
        return nil
    }

    func takeServerCounts(fromSync json: [String: Any]) {
        serverCounts = ReadPushCounts.counts(fromSync: json)
        serverHighlights = ReadPushCounts.counts(fromSync: json, of: "highlight_count")
        showBadge(mentions.items)
        // The numbers in places on Folgen.
        ChatNewsStore.shared.refresh()
        // The same answer names each room's newest event (hub#148).
        hiddenNews.look(fromSync: json)
    }

    nonisolated static let serverCountsTries = 6

    /// The wait before the next try: past the calls' pause, and at least twice the last wait,
    /// at most a minute.
    nonisolated static func serverCountsRetry(after paused: TimeInterval, previous: TimeInterval) -> TimeInterval {
        min(60, max(paused + 0.5, previous * 2))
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
        countsAsk.moved()
    }

    private func writeIconBadge(_ count: Int?) {
        guard let count else { return }
        router.iconBadge = count
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }
}
