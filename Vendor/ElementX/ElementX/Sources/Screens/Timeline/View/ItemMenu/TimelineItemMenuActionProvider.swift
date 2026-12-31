//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

struct TimelineItemMenuActionProvider {
    let timelineItem: RoomTimelineItemProtocol
    let canCurrentUserSendMessage: Bool
    let canCurrentUserRedactSelf: Bool
    let canCurrentUserRedactOthers: Bool
    let canCurrentUserPin: Bool
    let pinnedEventIDs: Set<String>
    let isViewSourceEnabled: Bool
    let areThreadsEnabled: Bool
    let timelineKind: TimelineKind
    let emojiProvider: EmojiProviderProtocol
    
    // swiftlint:disable:next cyclomatic_complexity
    func makeActions() -> TimelineItemMenuActions? {
        guard let item = timelineItem as? EventBasedTimelineItemProtocol else {
            // Don't show a context menu for non-event based items.
            return nil
        }
        
        if timelineItem is StateRoomTimelineItem {
            // Don't show a context menu for state events.
            return nil
        }
        
        // iphoneblog: the row for an erased thread reply is display only (Shim/ChatDeletedAccounts).
        if item.id.uniqueID.value.hasPrefix(ChatErasedReplies.prefix) {
            return nil
        }
        
        if timelineItem is EncryptedRoomTimelineItem {
            return makeEncryptedItemActions()
        }
        
        var actions: [TimelineItemMenuAction] = []
        var secondaryActions: [TimelineItemMenuAction] = []
        
        if timelineKind == .pinned || timelineKind == .media(.mediaFilesScreen) || timelineKind == .media(.pinnedEventsScreen) {
            actions.append(.viewInRoomTimeline)
        }
        
        if canRedactItem(item), let poll = item.pollIfAvailable, !poll.hasEnded, let eventID = item.id.eventID {
            actions.append(.endPoll(pollStartID: eventID))
        }
        
        if item.canBeRepliedTo, canCurrentUserSendMessage {
            // iphoneblog: "Im Thread antworten" comes first, as in Slack.
            if areThreadsEnabled, !timelineKind.isThread {
                actions.append(.replyInThread)
            }
            
            // iphoneblog: a reply with the message quoted above it, as the web chat shows one
            // (issue 430, Thorsten 2026-12-16: "Yes, quote-reply should go in the app"). In a
            // thread too: the reply stays in the thread and quotes the message.
            actions.append(.reply(isThread: false))
        }
        
        // iphoneblog: no forwarding and no pinned messages.
        
        // iphoneblog: part of the text comes right after the replies (hub#260); at the end of the
        // menu it was off screen. A picture's text has it too.
        if item.isCopyable || item.hasMediaCaption, let message = item as? EventBasedMessageTimelineItemProtocol {
            let text = message.mediaCaption ?? message.body
            let parts = ChatTextParts.find(in: text)
            if let address = parts.address { actions.append(.copyAddress(address)) }
            if let number = parts.phoneNumber { actions.append(.copyPhoneNumber(number)) }
            actions.append(.selectText)
        }
        
        if item.isEditable, canCurrentUserSendMessage {
            if item.supportsMediaCaption {
                // iphoneblog: no "Bildunterschrift hinzufügen / bearbeiten" (#233, 2026-12-07: a
                // picture's text is what was typed with it, in one post).
            } else if item is PollRoomTimelineItem {
                actions.append(.editPoll)
            } else if !(item is VoiceMessageRoomTimelineItem) {
                actions.append(.edit)
            }
        }
        
        // iphoneblog: no "Translate"; copying comes before the link's entries.
        if item.isCopyable {
            actions.append(.copy)
        } else if item.hasMediaCaption {
            actions.append(.copyCaption)
        }
        
        if item.isRemoteMessage {
            actions.append(.copyPermalink)
            actions.append(.sharePermalink)
        }
        
        // iphoneblog: no "Bildunterschrift entfernen" (#233).
        
        if isViewSourceEnabled {
            actions.append(.viewSource)
        }
        
        if !item.isOutgoing {
            secondaryActions.append(.report)
        }
        
        if canRedactItem(item) {
            let isMedia = if case .media = timelineKind {
                true
            } else {
                false
            }
            secondaryActions.append(.redact(isMedia: isMedia))
        }
        
        switch timelineKind {
        case .pinned:
            actions = actions.filter(\.canAppearInPinnedEventsTimeline)
            secondaryActions = secondaryActions.filter(\.canAppearInPinnedEventsTimeline)
        case .media:
            actions.append(.downloadMedia)
            actions = actions.filter(\.canAppearInMediaDetails)
            secondaryActions = secondaryActions.filter(\.canAppearInMediaDetails)
        case .live, .detached, .thread:
            break // viewInRoomTimeline is the only non-room item and was added conditionally.
        }
        
        if item.hasFailedToSend {
            actions = actions.filter(\.canAppearInFailedEcho)
            secondaryActions = secondaryActions.filter(\.canAppearInFailedEcho)
        }
        
        if item.isRedacted {
            actions = actions.filter(\.canAppearInRedacted)
            secondaryActions = secondaryActions.filter(\.canAppearInRedacted)
        }
        
        let isReactable = timelineKind == .live || timelineKind == .detached || timelineKind.isThread ? item.isReactable : false
        
        return .init(isReactable: isReactable, actions: actions, secondaryActions: secondaryActions, emojiProvider: emojiProvider)
    }
    
    private func makeEncryptedItemActions() -> TimelineItemMenuActions? {
        var actions: [TimelineItemMenuAction] = [.copyPermalink, .sharePermalink]
        
        if isViewSourceEnabled {
            actions.append(.viewSource)
        }
        
        return .init(isReactable: false,
                     actions: actions,
                     secondaryActions: [],
                     emojiProvider: emojiProvider)
    }
    
    private func canRedactItem(_ item: EventBasedTimelineItemProtocol) -> Bool {
        item.isOutgoing ? canCurrentUserRedactSelf : canCurrentUserRedactOthers
    }
}
