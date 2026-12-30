//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Pictures sent together drawn as one group, the text below (ios#480; the rule is
// PictureGroupRule). Every event keeps its own row and identity: the first picture's row draws
// the whole group, the others draw only what is theirs alone (reactions, a thread, the sending
// state of your own message) or nothing. Three hooks in upstream files call this:
// RoomTimelineItemViewState (`pictureGroup`), RoomTimelineItemView (draws the role) and
// TimelineViewModel.buildTimelineViews (`ChatPictureGroupLayout.apply`).

import Compound
import OrderedCollections
import SwiftUI

/// A row's part in a group of pictures.
enum ChatPictureGroupRole: Equatable {
    /// The first picture: draws every picture and the text.
    case lead(pictures: [ImageRoomTimelineItem], text: TextRoomTimelineItem?)
    /// Another picture, or the text before the pictures: drawn in the lead's row.
    case member
}

@MainActor
enum ChatPictureGroupLayout {
    /// Marks the rows of every group, and clears the mark of rows no longer in one. The lead
    /// takes the sender style of the whole group, so the name shows once, above the pictures.
    static func apply(to rows: OrderedDictionary<TimelineItemIdentifier.UniqueID, RoomTimelineItemViewState>,
                      items: [RoomTimelineItemProtocol], enabled: Bool) {
        var roles: [TimelineItemIdentifier.UniqueID: ChatPictureGroupRole] = [:]
        var styles: [TimelineItemIdentifier.UniqueID: TimelineGroupStyle] = [:]
        if enabled {
            let byID = Dictionary(items.map { ($0.id.uniqueID.value, $0) }, uniquingKeysWith: { first, _ in first })
            for group in PictureGroupRule.groups(items.map(entry)) {
                let pictures = group.pictures.compactMap { byID[$0] as? ImageRoomTimelineItem }
                guard pictures.count == group.pictures.count, let lead = pictures.first else { continue }
                let text = group.text.flatMap { byID[$0] as? TextRoomTimelineItem }
                roles[lead.id.uniqueID] = .lead(pictures: pictures, text: text)
                for other in group.others { roles[.init(other)] = .member }
                let first = rows[.init(group.text ?? group.lead)]?.groupStyle ?? .single
                let last = rows[.init(group.pictures[group.pictures.count - 1])]?.groupStyle ?? .single
                styles[lead.id.uniqueID] = merged(first: first, last: last)
            }
        }
        for (id, row) in rows {
            let role = roles[id]
            if row.pictureGroup != role { row.pictureGroup = role }
            if let style = styles[id], row.groupStyle != style { row.groupStyle = style }
        }
    }

    /// What the rule reads of an item.
    static func entry(_ item: RoomTimelineItemProtocol) -> PictureGroupRule.Entry {
        guard let message = item as? EventBasedMessageTimelineItemProtocol else {
            return .init(id: item.id.uniqueID.value, sender: "", time: .distantPast, kind: .other)
        }
        let kind: PictureGroupRule.Entry.Kind = switch item {
        case is ImageRoomTimelineItem: .picture
        case is TextRoomTimelineItem: .text
        default: .other
        }
        return .init(id: item.id.uniqueID.value, sender: message.sender.id, time: message.timestamp, kind: kind,
                     isReply: message.properties.replyDetails != nil)
    }

    /// The group's style from its first member's and its last's: the sender's name shows when
    /// the first member would have shown it.
    static func merged(first: TimelineGroupStyle, last: TimelineGroupStyle) -> TimelineGroupStyle {
        let starts = first == .single || first == .first
        let ends = last == .single || last == .last
        switch (starts, ends) {
        case (true, true): return .single
        case (true, false): return .first
        case (false, true): return .last
        case (false, false): return .middle
        }
    }
}

/// Draws a row by its role in a group.
struct ChatPictureGroupRow: View {
    @Environment(\.timelineContext) private var context
    @ObservedObject private var threadRoots = ChatThreadRoots.shared
    let role: ChatPictureGroupRole
    let type: RoomTimelineItemType

    var body: some View {
        switch role {
        case .lead(let pictures, let text):
            if let lead = pictures.first {
                TimelineStyler(timelineItem: lead) {
                    ChatPictureGroupView(pictures: pictures, text: text)
                }
            }
        case .member:
            if let item = memberItem, hasOwnParts(item) {
                // Its reactions, thread and sending state, where its own row would show them.
                TimelineStyler(timelineItem: item) { EmptyView() }
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
    }

    private var memberItem: EventBasedTimelineItemProtocol? {
        switch type {
        case .image(let item): item
        case .text(let item): item
        default: nil
        }
    }

    private func hasOwnParts(_ item: EventBasedTimelineItemProtocol) -> Bool {
        let properties = item.properties
        if !properties.reactions.isEmpty || properties.threadSummary != nil { return true }
        // A thread only the server's list knows (hub#198).
        if let context, let eventID = item.id.eventID,
           threadRoots.thread(roomID: context.viewState.roomID, rootEventID: eventID) != nil { return true }
        guard item.isOutgoing else { return false }
        switch properties.deliveryStatus {
        case .sending?, .sendingFailed?: return true
        default: return !properties.orderedReadReceipts.isEmpty
        }
    }
}

/// The pictures small and square, side by side (at most PictureGroupRule.maxPerRow in a row), the
/// text below: the text message's, then the pictures' captions in order.
struct ChatPictureGroupView: View {
    @Environment(\.timelineContext) private var context
    let pictures: [ImageRoomTimelineItem]
    let text: TextRoomTimelineItem?

    /// All pictures side by side; "Aufholen" has less room.
    var width: CGFloat = 264
    static let spacing: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                ForEach(PictureGroupRule.rows(pictures.count), id: \.self) { row in
                    HStack(spacing: Self.spacing) {
                        let side = (width - CGFloat(PictureGroupRule.maxPerRow - 1) * Self.spacing) / CGFloat(PictureGroupRule.maxPerRow)
                        ForEach(row, id: \.self) { index in
                            tile(index).frame(width: side, height: side)
                        }
                    }
                }
            }
            // Its own element that contains the tiles, so each tile keeps its identifier.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("chat.pictureGroup")
            if let text {
                textView(text)
                    .onLongPressGesture { context?.send(viewAction: .displayTimelineItemMenu(itemID: text.id)) }
            }
            ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                caption(picture)
            }
        }
    }

    private func tile(_ index: Int) -> some View {
        let picture = pictures[index]
        let content = picture.content
        let source = content.contentType == .gif ? content.imageInfo.source : (content.thumbnailInfo?.source ?? content.imageInfo.source)
        return Color.compound.bgSubtleSecondary
            .overlay {
                LoadableImage(mediaSource: source,
                              mediaType: .timelineItem(uniqueID: picture.id.uniqueID),
                              blurhash: content.blurhash,
                              size: content.thumbnailInfo?.size ?? content.imageInfo.size,
                              mediaProvider: context?.mediaProvider) { image in
                    image.scaledToFill()
                } placeholder: {
                    Color.compound.bgSubtleSecondary
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: ChatKitStyle.current.metrics.corner, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { context?.send(viewAction: .mediaTapped(itemID: picture.id)) }
            .onLongPressGesture { context?.send(viewAction: .displayTimelineItemMenu(itemID: picture.id)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bild \(index + 1) von \(pictures.count)")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("chat.pictureGroup.picture")
    }

    @ViewBuilder
    private func textView(_ text: TextRoomTimelineItem) -> some View {
        if let formatted = text.content.formattedBody {
            FormattedBodyText(attributedString: formatted, boostFontSize: text.shouldBoost)
        } else {
            FormattedBodyText(text: text.body, boostFontSize: text.shouldBoost)
        }
    }

    @ViewBuilder
    private func caption(_ picture: ImageRoomTimelineItem) -> some View {
        if let formatted = picture.content.formattedCaption {
            FormattedBodyText(attributedString: formatted)
                .onLongPressGesture { context?.send(viewAction: .displayTimelineItemMenu(itemID: picture.id)) }
        } else if let caption = picture.content.caption {
            FormattedBodyText(text: caption)
                .onLongPressGesture { context?.send(viewAction: .displayTimelineItemMenu(itemID: picture.id)) }
        }
    }
}
