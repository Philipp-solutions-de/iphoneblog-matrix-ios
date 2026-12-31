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
    /// Conversations of two (hub#234). On Folgen all of it counts; on Stumm nothing does, being
    /// named there neither (C124). A reply in a thread, sent from Element, counts as a message of
    /// the conversation, which has no threads.
    var conversations: Set<String> = []
    /// Those whose other one this account has blocked: nothing there counts, the messages from before
    /// the block included (C127). Only here: Matrix's ignore list is all that is written.
    var blocked: Set<String> = []

    /// The server's counts, each place's own.
    func counts(_ all: ReadPushCounts.Counts, highlights: ReadPushCounts.Counts) -> ReadPushCounts.Counts {
        var counts = all
        for place in all.threads.keys where conversations.contains(place.roomID) {
            counts.rooms[place.roomID, default: 0] += counts.threads.removeValue(forKey: place) ?? 0
        }
        for room in conversations where isMuted(room) && counts.rooms[room] != nil { counts.rooms[room] = 0 }
        for room in all.rooms.keys where !conversations.contains(room) && !countsAll(room, nil) { counts.rooms[room] = highlights.rooms[room] ?? 0 }
        for place in all.threads.keys where !conversations.contains(place.roomID) && !countsAll(place.roomID, place.root) { counts.threads[place] = highlights.threads[place] ?? 0 }
        return counts
    }

    /// What the server still counts in conversations with someone blocked: a block on a slow connection
    /// goes out before the reading does, and afterwards the server refuses it (ios#624).
    func blockedUnread(_ all: ReadPushCounts.Counts) -> Int {
        let inRooms = all.rooms.reduce(0) { $0 + (blocked.contains($1.key) ? $1.value : 0) }
        return all.threads.reduce(inRooms) { $0 + (blocked.contains($1.key.roomID) ? $1.value : 0) }
    }

    /// The notifications Für dich lists.
    func listed(_ notifications: [MentionsModel.Mention]) -> [MentionsModel.Mention] {
        notifications.filter {
            conversations.contains($0.roomID) ? !isMuted($0.roomID) : $0.highlight || countsAll($0.roomID, $0.threadRoot)
        }
    }

    /// Whether "Für dich" shows this conversation once it is read (ios#686). Not before the steps are
    /// read: it may be a muted one.
    func shows(conversation: String) -> Bool { settings != nil && !isMuted(conversation) }

    private func isMuted(_ conversation: String) -> Bool { blocked.contains(conversation) || settings?.room(conversation) == .muted }

    private func countsAll(_ roomID: String, _ root: String?) -> Bool {
        guard let settings else { return true }
        if let root {
            guard rooms.contains(roomID) || roomID == blog else { return true }
            return settings.thread(roomID: roomID, root: root).step == .followed
        }
        return !rooms.contains(roomID) || roomID == blog || settings.room(roomID) == .followed
    }
}
