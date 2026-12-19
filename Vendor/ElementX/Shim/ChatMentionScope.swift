//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Who the composer's ＠ list offers in an article discussion (Beitragsdiskussion). Those are
// public to read, so a mention there must not pull in members who never took part, or invite
// spam (Thorsten, 2026-12-07, #236; the web chat does the same, iphoneblog-chat-web#79): only
// people who already replied in that discussion, and the iPhoneBlog team; never a bot, at most
// six, those who replied first. No "@room" there.
// #one rooms and their threads are unchanged. A ＠name typed in full stays plain text, since
// only a name picked from the list becomes a mention (ComposerToolbarViewModel).

import Foundation

public enum ChatMentionScope {
    /// The account's answer: whether a room's threads are article discussions (the Blog room).
    public static func isDiscussionRoom(_ roomID: String) -> Bool {
        ChatKitAccount.host?.isDiscussionRoom(roomID: roomID) ?? false
    }
    /// Everyone who replied in a discussion (not the bot's start post, not a deleted reply).
    public static func participants(_ roomID: String, _ rootEventID: String) async -> Set<String> {
        await ChatKitAccount.host?.discussionParticipants(roomID: roomID, rootEventID: rootEventID) ?? []
    }

    /// The team: members of the Blog room with at least this power level (moderators and
    /// admins), bots left out, as the web chat counts them.
    nonisolated public static let teamPowerLevel = 50

    /// The hint above the ＠ list in an article discussion: it offers only the people there
    /// (ios#450, Thorsten 2026-12-18: "Keep it, add a hint").
    public static let listHint = "Nur Leute aus diesen Kommentaren"

    /// Whether a thread's composer limits its ＠ list.
    public static func limits(roomID: String, threadRootEventID: String?) -> Bool {
        threadRootEventID != nil && isDiscussionRoom(roomID)
    }

    /// The team among the room's members, from their power levels.
    nonisolated public static func team(powerLevels: [String: Int], bots: Set<String>) -> Set<String> {
        Set(powerLevels.filter { $0.value >= teamPowerLevel && !bots.contains($0.key) }.keys)
    }

    /// A user ID as the ＠ list shows it: the localpart with its at sign, without the server
    /// (#356). The mention it sends keeps the full ID.
    nonisolated public static func shownID(_ userID: String) -> String {
        UserIDText.shownID(userID)
    }

    /// The most the ＠ list shows in a discussion.
    nonisolated public static let discussionLimit = 6

    /// The order of the ＠ list in a discussion: those who replied first, then the team, each in
    /// the order given, at most `discussionLimit`. Outside a discussion as given.
    nonisolated public static func ordered(_ userIDs: [String], participants: Set<String>?) -> [String] {
        guard let participants else { return userIDs }
        let first = userIDs.filter { participants.contains($0) }
        let rest = userIDs.filter { !participants.contains($0) }
        return Array((first + rest).prefix(discussionLimit))
    }

    /// Whether the ＠ list may offer this person. `participants` nil: not a discussion, anyone
    /// except an author imported from Slack.
    nonisolated public static func mayMention(_ userID: String, participants: Set<String>?, team: Set<String>,
                                              bots: Set<String> = []) -> Bool {
        // An author imported from Slack is never offered, and a pill of one goes out as plain
        // text: a reply would never reach the real person (hub#51).
        if ImportedAuthor.isImported(userID) { return false }
        guard let participants else { return true }
        return !bots.contains(userID) && (participants.contains(userID) || team.contains(userID))
    }

    /// What a picked person becomes in the sent text: the markdown link that makes a mention, or,
    /// for someone outside the discussion's set (a pill pasted in or kept in a draft), just the
    /// name, with no m.mentions entry. Checked at sending, as the web chat does.
    nonisolated public static func sentText(name: String, link: String, allowed: Bool) -> String {
        allowed ? "[\(name)](\(link))" : name
    }

    /// Whether the ＠ list may offer "@room" (everyone in the room): never in a discussion.
    nonisolated public static func mayMentionEveryone(participants: Set<String>?) -> Bool {
        participants == nil
    }
}
