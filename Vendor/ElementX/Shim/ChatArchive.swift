//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Imported archive rooms: read only. A room is one when the app says so (`label`), which it
// decides from the room's state event `de.iphoneblog.archive` with `frozen` true, never from a
// user ID or a name. In such a room the views offer no composer (a banner instead), no
// reactions to add, no reply, thread reply, edit or delete; existing reactions and threads stay
// readable. Every sender except the listed bots gets a small grey "Slack" mark, and a name or
// avatar opens nothing.

import SwiftUI

public enum ChatArchive {
    /// Set by the app: the archive's label for a room ("" when the marker has none), nil for a
    /// room that is not an archive.
    public static var label: (String) -> String? = { _ in nil }

    /// The banner's words without a label of the room's own.
    public static let fallbackLabel = "Slack-Archiv 2014–2026"

    public static func isArchive(_ roomID: String) -> Bool { label(roomID) != nil }

    /// "<label> · nur lesen", for the place where the composer would be.
    public static func banner(label: String?) -> String {
        let given = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (given.isEmpty ? fallbackLabel : given) + " · nur lesen"
    }

    public static func banner(roomID: String) -> String { banner(label: label(roomID)) }

    /// The grey "Slack" mark beside a sender: in an archive room, for everyone but the bots.
    public static func marksSender(roomID: String, senderID: String) -> Bool {
        isArchive(roomID) && !ChatKitBots.isBot(senderID)
    }

    /// A message menu's entries an archive room keeps: reading, copying, linking, reporting.
    static func allows(_ action: TimelineItemMenuAction) -> Bool {
        switch action {
        case .copy, .selectText, .copyCaption, .copyPermalink, .sharePermalink, .viewSource, .report,
             .viewInRoomTimeline, .downloadMedia, .translate:
            return true
        case .edit, .addCaption, .editCaption, .removeCaption, .editPoll, .redact, .reply, .replyInThread,
             .forward, .react, .toggleReaction, .endPoll, .pin, .unpin:
            return false
        }
    }
}

extension TimelineItemMenuActions {
    /// The same menu for an archive room: no reaction bar, only the entries `ChatArchive` allows.
    func readOnly(emojiProvider: EmojiProviderProtocol) -> TimelineItemMenuActions? {
        TimelineItemMenuActions(isReactable: false,
                                actions: actions.filter(ChatArchive.allows),
                                secondaryActions: secondaryActions.filter(ChatArchive.allows),
                                emojiProvider: emojiProvider)
    }
}

/// Where the composer would be: "Slack-Archiv 2014–2026 · nur lesen", grey, centred.
struct ChatArchiveBanner: View {
    let roomID: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "archivebox")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Text(ChatArchive.banner(roomID: roomID))
                .font(.system(size: 14, weight: .semibold))
        }
        .foregroundStyle(ChatKitStyle.current.colors.ink2)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(ChatKitStyle.current.colors.ink3.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("archive-banner")
    }
}

/// "Slack", small and grey, beside a sender's name in an archive room; like the "Bot" pill but
/// neutral.
public struct ChatSlackMark: View {
    public init() {}

    public var body: some View {
        Text("Slack")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(ChatKitStyle.current.colors.ink2)
            .padding(.horizontal, 6)
            .frame(minHeight: 17)
            .background(ChatKitStyle.current.colors.ink3.opacity(0.18), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Slack")
            .accessibilityIdentifier("slack-mark")
    }
}
