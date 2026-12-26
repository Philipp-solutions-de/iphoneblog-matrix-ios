//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// **Für dich's number is the server's** (ios#485; infra#383, decision (a), 2026-12-19). The push
/// puts Synapse's count on the icon: every room's unread notifications plus its threads'
/// (`group_unread_count_by_room: false`, infra#382). Für dich's list comes from
/// `GET /notifications`, and Synapse drops a notification without a highlight from that list about
/// a day after it was summed (`_remove_old_push_actions_that_have_rotated`), while its count keeps
/// it. Counted from the list, an unread message of a room on "Alle", a followed thread's reply or
/// a new article left Für dich's number after a day and stayed on the icon. So the tab and the
/// icon show the server's per-room and per-thread counts (`unread_notifications`,
/// `unread_thread_notifications`), the numbers the push sums. The list still shows what
/// `/notifications` has.
///
/// The list corrects the server's counts while they are older than it, per conversation (a room's
/// own timeline or one thread):
/// - the newest notification the list knows there is read: 0. A receipt reads everything before
///   it, so the counts the server had before the receipt are gone (Synapse counts after the
///   newest receipt).
/// - otherwise at least the list's own unread ones there, so a new notification counts before
///   the next answer.
///
/// A room the account has left is not in the answer, which names every joined room. The list can
/// still hold its unread notifications (`GET /notifications` keeps them), but the push leaves such
/// a room out, and nobody can open it to read them: nothing of it counts (hub#102, infra#383).
///
/// Not counted, unlike Synapse's badge: pending invitations (`auto_accept_invites` takes ours at
/// once).
enum ForYouBadge {
    /// The number on Für dich's tab and on the app icon. Without the server's counts yet, the
    /// list's own count (ForYouModel.count).
    /// `hidden`: unread notifications the list leaves out (blocked senders, ios#492); the server
    /// still counts them, so each conversation's count loses them.
    static func count(server: ReadPushCounts.Counts?, notifications: [MentionsModel.Mention],
                      hidden: [MentionsModel.Mention] = []) -> Int {
        guard let server else { return ForYouModel.count(notifications) }
        return perTimeline(server: server, notifications: notifications, hidden: hidden).values.reduce(0, +)
    }

    /// The same number per timeline, each at least 0: what the list's rows show, so they add up to
    /// the tab (hub#205). Every room the server answered for has its own timeline here, at 0 too, so
    /// a room without one is a room the account has left.
    static func perTimeline(server: ReadPushCounts.Counts, notifications: [MentionsModel.Mention],
                            hidden: [MentionsModel.Mention] = []) -> [ReadPushCounts.Timeline: Int] {
        var hiddenUnread: [ReadPushCounts.Timeline: Int] = [:]
        for note in hidden where note.unread {
            hiddenUnread[ReadPushCounts.Timeline(roomID: note.roomID, root: note.threadRoot), default: 0] += 1
        }
        var newest: [ReadPushCounts.Timeline: MentionsModel.Mention] = [:]
        var listUnread: [ReadPushCounts.Timeline: Int] = [:]
        for note in notifications where server.rooms[note.roomID] != nil {
            let timeline = ReadPushCounts.Timeline(roomID: note.roomID, root: note.threadRoot)
            if let known = newest[timeline], known.date >= note.date {} else { newest[timeline] = note }
            if note.unread { listUnread[timeline, default: 0] += 1 }
        }
        var counts: [ReadPushCounts.Timeline: Int] = [:]
        for (room, count) in server.rooms { counts[.init(roomID: room, root: nil)] = count }
        for (timeline, count) in server.threads { counts[timeline] = count }
        for timeline in Set(counts.keys).union(newest.keys) {
            if let latest = newest[timeline], !latest.unread {
                counts[timeline] = 0
            } else {
                counts[timeline] = max((counts[timeline] ?? 0) - (hiddenUnread[timeline] ?? 0), listUnread[timeline] ?? 0)
            }
        }
        return counts.mapValues { max($0, 0) }
    }
}
