//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation
import IBChatKit

/// **Für dich counts each place by the step it has now** (C83, C110). The server goes on counting
/// what had notified while a place was on Folgen. Off it, the list, the tab and the icon take only
/// the notifications that mean the reader: `highlight_count` instead of `notification_count`, right
/// for posts too old for the list as well. Nothing is marked as read, so back on Folgen all are
/// there again.
struct ForYouSteps: Equatable {
    /// Nil until they are read: everything counts.
    let settings: ChatSteps.Settings?
    /// #one's rooms. Only they, their threads and the Blog's discussions have a step; articles and
    /// direct chats, which notify without a highlight, always count.
    let rooms: Set<String>
    let blog: String?

    /// The server's counts, each place's own.
    func counts(_ all: ReadPushCounts.Counts, highlights: ReadPushCounts.Counts) -> ReadPushCounts.Counts {
        var counts = all
        for room in all.rooms.keys where !countsAll(room, nil) { counts.rooms[room] = highlights.rooms[room] ?? 0 }
        for place in all.threads.keys where !countsAll(place.roomID, place.root) { counts.threads[place] = highlights.threads[place] ?? 0 }
        return counts
    }

    /// The notifications Für dich lists.
    func listed(_ notifications: [MentionsModel.Mention]) -> [MentionsModel.Mention] {
        notifications.filter { $0.highlight || countsAll($0.roomID, $0.threadRoot) }
    }

    private func countsAll(_ roomID: String, _ root: String?) -> Bool {
        guard let settings else { return true }
        if let root {
            guard rooms.contains(roomID) || roomID == blog else { return true }
            return settings.thread(roomID: roomID, root: root).step == .followed
        }
        return !rooms.contains(roomID) || roomID == blog || settings.room(roomID) == .followed
    }
}
