//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import OrderedCollections
import SFSafeSymbols
import SwiftUI

struct TimelineItemMenuActions {
    let reactions: [TimelineItemMenuReaction]
    let actions: [TimelineItemMenuAction]
    let secondaryActions: [TimelineItemMenuAction]
    
    init?(isReactable: Bool,
          actions: [TimelineItemMenuAction],
          secondaryActions: [TimelineItemMenuAction],
          emojiProvider: EmojiProviderProtocol) {
        if !isReactable, actions.isEmpty, secondaryActions.isEmpty {
            return nil
        }
        
        self.actions = actions
        self.secondaryActions = secondaryActions
        
        // iphoneblog: the web chat's three quick reactions, fixed (Shim/QuickReactions.swift);
        // the full picker sits behind the add-reaction button next to them.
        reactions = if isReactable {
            QuickReactions.keys.map { TimelineItemMenuReaction(key: $0, symbol: $0 == "👍" ? .handThumbsup : .heart) }
        } else {
            []
        }
    }
}

struct TimelineItemMenuReaction: Hashable {
    let key: String
    let symbol: SFSymbol
    
    /// Frequently used emojis on the all use the same .heart SFSymbol.
    /// Override equatable so we can remove duplicates.
    static func == (lhs: TimelineItemMenuReaction, rhs: TimelineItemMenuReaction) -> Bool {
        lhs.key == rhs.key
    }
}

enum TimelineItemMenuAction: Identifiable, Hashable {
    case copy
    case translate
    /// iphoneblog: part of a message's text, selected in a sheet (ChatTextSelection).
    case selectText
    /// iphoneblog: the address or phone number in a message's text (ChatTextParts).
    case copyAddress(String)
    case copyPhoneNumber(String)
    case copyCaption
    case edit
    case addCaption
    case editCaption
    case removeCaption
    case editPoll
    case copyPermalink
    /// iphoneblog: the message's link in the system share sheet (ChatLinkShare).
    case sharePermalink
    case redact(isMedia: Bool)
    case reply(isThread: Bool)
    case replyInThread
    case forward(itemID: TimelineItemIdentifier)
    case viewSource
    case report
    case react
    case toggleReaction(key: String)
    case endPoll(pollStartID: String)
    case pin
    case unpin
    case viewInRoomTimeline
    case downloadMedia
    
    var id: Self {
        self
    }
    
    /// Whether the item should cancel a reply/edit occurring in the composer.
    var switchToDefaultComposer: Bool {
        switch self {
        case .reply, .edit, .addCaption, .editCaption, .editPoll:
            false
        default:
            true
        }
    }
    
    /// Whether the action should be shown for an item that failed to send.
    var canAppearInFailedEcho: Bool {
        switch self {
        case .copy, .edit, .redact, .viewSource, .editPoll:
            true
        default:
            false
        }
    }
    
    /// Whether the action should be shown for a redacted item.
    var canAppearInRedacted: Bool {
        switch self {
        case .viewSource, .unpin, .viewInRoomTimeline:
            true
        default:
            false
        }
    }
    
    /// Whether or not the action is destructive.
    var isDestructive: Bool {
        switch self {
        case .redact, .report, .removeCaption:
            true
        default:
            false
        }
    }
    
    var canAppearInPinnedEventsTimeline: Bool {
        switch self {
        case .viewInRoomTimeline, .pin, .unpin, .forward:
            true
        default:
            false
        }
    }
    
    var canAppearInMediaDetails: Bool {
        switch self {
        case .viewInRoomTimeline, .downloadMedia, .redact, .forward:
            true
        default:
            false
        }
    }
    
    /// The action's label.
    @ViewBuilder
    var label: some View {
        switch self {
        case .copy:
            Label(L10n.actionCopyText, icon: \.copy)
        case .translate:
            Label(L10n.actionTranslate, icon: \.translate)
        case .selectText:
            Label("Text auswählen", icon: \.textFormatting)
        case .copyAddress(let address):
            partLabel("Adresse kopieren", part: address, icon: \.locationPin)
        case .copyPhoneNumber(let number):
            partLabel("Telefonnummer kopieren", part: number, icon: \.voiceCall)
        case .copyCaption:
            Label(L10n.actionCopyCaption, icon: \.copy)
        case .edit:
            Label(L10n.actionEdit, icon: \.edit)
                .accessibilityIdentifier(A11yIdentifiers.roomScreen.timelineItemActionMenuAction.edit)
        case .addCaption:
            Label(L10n.actionAddCaption, icon: \.edit)
        case .editCaption:
            Label(L10n.actionEditCaption, icon: \.edit)
        case .removeCaption:
            Label(L10n.actionRemoveCaption, icon: \.close)
        case .editPoll:
            Label(L10n.actionEditPoll, icon: \.edit)
        case .copyPermalink:
            Label(L10n.actionCopyLinkToMessage, icon: \.link)
        case .sharePermalink:
            Label("Link teilen", icon: \.shareIos)
        case .reply:
            // iphoneblog: "Mit Zitat antworten", so it reads apart from "Im Thread antworten".
            Label(ChatKitStrings.quoteReply, icon: \.reply)
                .accessibilityIdentifier("menu-quote-reply")
        case .replyInThread:
            Label(L10n.actionReplyInThread, icon: \.threads)
        case .forward:
            Label(L10n.actionForward, icon: \.forward)
        case .redact(let isMedia):
            Label(isMedia ? L10n.actionDeleteFile : L10n.actionRemoveMessage, icon: \.delete)
        case .viewSource:
            Label(L10n.actionViewSource, icon: \.code)
        case .report:
            Label(L10n.actionReportContent, icon: \.chatProblem)
        case .react:
            Label(L10n.actionReact, icon: \.reactionAdd)
        case .toggleReaction:
            // Unused label - manually created in TimelineItemMacContextMenu.
            Label(L10n.actionReact, icon: \.reactionAdd)
        case .endPoll:
            Label(L10n.actionEndPoll, icon: \.pollsEnd)
        case .pin:
            Label(L10n.actionPin, icon: \.pin)
        case .unpin:
            Label(L10n.actionUnpin, icon: \.unpin)
        case .viewInRoomTimeline:
            Label(L10n.actionViewInTimeline, icon: \.visibilityOn)
        case .downloadMedia:
            Label(L10n.actionDownload, icon: \.downloadIos)
        }
    }
    
    /// iphoneblog: what is copied stands under the entry's name, on one line.
    private func partLabel(_ title: String, part: String, icon: KeyPath<CompoundIcons, Image>) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(part.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", "))
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textSecondary)
                    .lineLimit(1)
            }
        } icon: {
            CompoundIcon(icon)
        }
    }
}
