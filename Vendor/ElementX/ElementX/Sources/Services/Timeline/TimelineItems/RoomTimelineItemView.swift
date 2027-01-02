//
import OrderedCollections

// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//
import SwiftUI

struct RoomTimelineItemView: View {
    @Environment(\.timelineContext) var context
    @ObservedObject var viewState: RoomTimelineItemViewState
    
    var body: some View {
        // iphoneblog: pictures sent together draw as one group (Shim/ChatPictureGroupView.swift, ios#480).
        Group {
            if let role = viewState.pictureGroup {
                ChatPictureGroupRow(role: role, type: viewState.type)
            } else {
                timelineView
            }
        }
            // iphoneblog: a reused cell shows another message without a fresh identity (ios#520):
            // that change is not animated, only changes to the same message are. The table sends
            // itemAppeared and itemDisappeared per cell (TimelineTableViewController).
            .transaction(value: viewState.identifier) {
                $0.animation = nil
                $0.disablesAnimations = true
            }
            .animation(.elementDefault, value: viewState.groupStyle)
            .animation(.elementDefault, value: viewState.type)
            .environment(\.timelineGroupStyle, viewState.groupStyle)
            .environment(\.timelineRowID, viewState.identifier)
    }
    
    @ViewBuilder private var timelineView: some View {
        switch viewState.type {
        case .text(let item):
            TextRoomTimelineView(timelineItem: item, linkMetadata: linkMetadataForItem(item))
        case .separator(let item):
            ChatSeparatorRow(timelineItem: item) // iphoneblog: also a renamed thread's line (hub#143)
        case .image(let item):
            ImageRoomTimelineView(timelineItem: item)
        case .video(let item):
            VideoRoomTimelineView(timelineItem: item)
        case .audio(let item):
            AudioRoomTimelineView(timelineItem: item)
        case .file(let item):
            FileRoomTimelineView(timelineItem: item)
        case .gallery(let item):
            GalleryRoomTimelineView(timelineItem: item)
        case .emote(let item):
            ChatEmoteRow(timelineItem: item) // iphoneblog: the yes to a request is a line (hub#234)
        case .notice(let item):
            NoticeRoomTimelineView(timelineItem: item)
        case .redacted(let item):
            RedactedRoomTimelineView(timelineItem: item)
        case .encrypted(let item):
            EncryptedRoomTimelineView(timelineItem: item)
        case .readMarker:
            ReadMarkerRoomTimelineView()
        case .paginationIndicator:
            PaginationIndicatorRoomTimelineView()
        case .sticker(let item):
            StickerRoomTimelineView(timelineItem: item)
        case .unsupported(let item):
            UnsupportedRoomTimelineView(timelineItem: item)
        case .timelineStart(let item):
            TimelineStartRoomTimelineView(timelineItem: item)
        case .state(let item):
            StateRoomTimelineView(timelineItem: item)
        case .group(let item):
            CollapsibleRoomTimelineView(timelineItem: item)
        case .location(let item):
            LocationRoomTimelineView(timelineItem: item)
        case .poll(let item):
            PollRoomTimelineView(timelineItem: item)
        case .voice(let item):
            let playerState = context?.viewState.audioPlayerStateProvider?(item.id) ?? AudioPlayerState(id: .timelineItemIdentifier(item.id),
                                                                                                        title: L10n.commonVoiceMessage,
                                                                                                        duration: 0)
            VoiceMessageRoomTimelineView(timelineItem: item, playerState: playerState)
        case .callInvite:
            CallInviteRoomTimelineView()
        case .callNotification(let item):
            CallNotificationRoomTimelineView(timelineItem: item)
        case .liveLocation(let item):
            LiveLocationRoomTimelineView(timelineItem: item, isStopped: context?.viewState.stoppedLiveLocationIDs.contains(item.id) ?? false)
        }
    }
    
    private func linkMetadataForItem(_ item: TextRoomTimelineItem) -> OrderedDictionary<URL, LinkMetadataProviderItem> {
        var linkMetadata = OrderedDictionary<URL, LinkMetadataProviderItem>()
        for url in item.links.prefix(TextRoomTimelineView.maxLinkPreviewsToRender) {
            if let item = context?.viewState.linkMetadataProvider?.metadataItems[url] {
                linkMetadata[url] = item
            } else {
                linkMetadata[url] = LinkMetadataProviderItem(metadata: nil)
            }
        }
        return linkMetadata
    }
}
