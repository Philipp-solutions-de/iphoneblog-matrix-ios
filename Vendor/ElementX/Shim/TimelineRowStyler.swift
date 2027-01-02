//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Our message row, Slack's structure in Quill's calm (design proposal, screens 03 to 05):
// the sender's avatar and name once per group, the time beside the name, the message below
// without a bubble, reactions and "n Antworten" under it. Element X's TimelineStyler draws
// every message through this view instead of its bubbles (one patch in TimelineStyler.swift).
// The gestures, menus and accessibility are Element X's own modifiers, unchanged.

import Compound
import SwiftUI

struct TimelineItemRowStylerView<Content: View>: View {
    @EnvironmentObject private var context: TimelineViewModel.Context
    @Environment(\.timelineGroupStyle) private var timelineGroupStyle
    @Environment(\.focussedEventID) private var focussedEventID
    @ObservedObject private var uploads = ChatUploadProgress.shared
    @Environment(\.openURL) private var parentOpenURL
    /// A tap on a quote, a link or a mention in this message is not a thread tap.
    @State private var taps = ChatRowTaps()
    /// Where the reaction button is, for its popover (Shim/QuickReactions.swift).
    @State private var reactButtonFrame = CGRect.zero
    /// The message recognises the swipe, the row moves (Shim/MessageSwipe.swift).
    @State private var swipe = MessageSwipeLink()

    let timelineItem: EventBasedTimelineItemProtocol
    let adjustedDeliveryStatus: TimelineItemDeliveryStatus?
    @ViewBuilder let content: () -> Content

    private var style: ChatKitStyle { ChatKitStyle.current }

    /// The first reply under a thread's root always names its sender, even when the root's
    /// writer answers; otherwise it reads like a caption of the line above.
    private var showsSender: Bool { timelineGroupStyle.shouldShowSenderDetails || isFirstThreadReply }

    private var threadRootID: String? {
        if case .thread(let rootEventID) = context.viewState.timelineKind { return rootEventID }
        return nil
    }

    /// The thread's messages after the root, as the timeline holds them now (sent, sending and refused).
    private var threadReplies: [RoomTimelineItemViewState] {
        guard let threadRootID else { return [] }
        return context.viewState.timelineState.itemViewStates.filter { item in
            guard case .event = item.identifier, item.identifier.eventID != threadRootID else { return false }
            if case .state = item.type { return false }
            return true
        }
    }

    private var isFirstThreadReply: Bool {
        threadRootID != nil && threadReplies.first?.id == timelineItem.id.uniqueID
    }

    private var isFocussed: Bool {
        focussedEventID != nil && timelineItem.id.eventID == focussedEventID
    }

    /// In a thread, the first message heads the screen and the replies follow under a line.
    private var isThreadRoot: Bool {
        if case .thread(let rootEventID) = context.viewState.timelineKind {
            return timelineItem.id.eventID == rootEventID
        }
        return false
    }

    private var isMessageSelectionActive: Bool { context.viewState.messageSelection.isActive }

    /// Not inside a thread, and not in a conversation of two (ChatConversations).
    private var opensThreads: Bool { context.viewState.areThreadsEnabled && !context.viewState.timelineKind.isThread }

    /// Pictures and videos get rounded corners and a size limit; text uses the full width.
    private var isMedia: Bool {
        timelineItem is ImageRoomTimelineItem || timelineItem is VideoRoomTimelineItem || timelineItem is StickerRoomTimelineItem
    }

    /// A picture or video with a caption: the media view rounds the picture alone, so the
    /// caption below keeps its first letter (Philip, 2026-11-20).
    private var hasMediaCaption: Bool {
        (timelineItem as? ImageRoomTimelineItem)?.content.caption != nil || (timelineItem as? VideoRoomTimelineItem)?.content.caption != nil
    }

    @ObservedObject private var headerRoots = ChatHeaderRoots.shared
    @ObservedObject private var threadRoots = ChatThreadRoots.shared

    /// The thread the server lists under this message (hub#198).
    private var reportedThread: TimelineItemThreadSummary? {
        #if DEBUG
        if ChatThreadRoots.comesLate { return nil }
        #endif
        return timelineItem.properties.threadSummary
    }

    private var listedThread: ChatThreadRoots.Thread? {
        guard let eventID = timelineItem.id.eventID else { return nil }
        return threadRoots.thread(roomID: context.viewState.roomID, rootEventID: eventID)
    }

    /// Tells the list of threads how far back the channel shows messages. Only in the channel as
    /// it runs on: a place jumped to comes from the server, with its threads.
    private func askForThreads() {
        guard context.viewState.timelineKind == .live, context.viewState.areThreadsEnabled, timelineItem.id.eventID != nil else { return }
        threadRoots.needs(roomID: context.viewState.roomID, since: timelineItem.timestamp)
    }

    /// The start post of a thread whose header the app draws (ChatHeaderRoots): not repeated,
    /// only its reply count under it.
    private var isShownInHeader: Bool {
        isThreadRoot && timelineItem.id.eventID.map(headerRoots.roots.contains) == true
    }

    var body: some View {
        #if DEBUG
        let _ = ChatRowTrace.built += 1
        #endif
        if isShownInHeader {
            if timelineItem.id.eventID.map(headerRoots.empty.contains) == true {
                // No replies yet: the screen's empty note under the header says so (#320).
                Color.clear.frame(height: 1).accessibilityHidden(true)
            } else {
                // The live reply count stays: members read it here, under the header.
                threadRootFooter
            }
        } else {
            row
                .onAppear(perform: askForThreads)
                // A reused cell shows another message without appearing again (ios#520).
                .onChange(of: timelineItem.id.eventID) { askForThreads() }
        }
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let threadRootID {
                ChatMissingRepliesLine(place: .init(roomID: context.viewState.roomID, root: threadRootID), eventID: timelineItem.id.eventID)
            }
            HStack(alignment: .top, spacing: style.metrics.avatarGap) {
                avatarColumn
                VStack(alignment: .leading, spacing: 4) {
                    if showsSender { header }
                    swipedMessage
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, style.metrics.page)
            .padding(.top, showsSender ? style.metrics.groupSpacing : style.metrics.messageSpacing)
            .padding(.bottom, 2)
            // Right: open the thread or quote (swipeActions); left: the message's menu with its
            // reaction bar (Alex's request). The whole row moves, so the buttons start at the edge of
            // the message column, as in Apple Mail (hub#210), and never lie over a reaction (hub#240).
            // MessageSwipe keeps the screen's left edge free for swipe-back.
            .messageSwipe(swipe, isEnabled: { isSwipeable }, rightActions: { swipeActions }) {
                CompoundIcon(\.reactionAdd)
                    .foregroundColor(style.colors.ink2)
                    .accessibilityHidden(true)
                    .padding(.trailing, style.metrics.page)
            } swipedLeft: {
                context.send(viewAction: .displayTimelineItemMenu(itemID: timelineItem.id))
            }
            // A message the reader jumped to, and each new one, lights up once (ChatJump, ChatVisit).
            // Element X's lasting green band read as a status.
            .modifier(ChatJumpFlash(eventID: timelineItem.id.eventID, list: ObjectIdentifier(context)))

            if isThreadRoot { threadRootFooter }
        }
        // An erased thread reply's row (ChatErasedReplies) is display only: no taps, no menu.
        .allowsHitTesting(!timelineItem.id.uniqueID.value.hasPrefix(ChatErasedReplies.prefix))
    }

    // MARK: - Parts

    @ViewBuilder
    private var avatarColumn: some View {
        if showsSender {
            // A fixed frame: Element X scales its pictures with Dynamic Type, while the empty
            // column under a follow-up message does not, so the text wobbled (Philip, 2026-11-18).
            ChatAvatar(sender: timelineItem.sender, size: style.metrics.avatar, mediaProvider: context.mediaProvider)
                .frame(width: style.metrics.avatar, height: style.metrics.avatar)
                .activeDot(timelineItem.sender.id, size: style.metrics.avatar, on: style.colors.background)
                // The picture's top on the name's: the header row is as tall as the react
                // button (24), so the name sits 3 to 4 pt lower than the row's top (Thorsten,
                // 2026-12-06: "nicht mit dem Benutzernamen aligned").
                .padding(.top, 4)
                .onTapGesture { context.send(viewAction: .tappedOnSenderDetails(sender: timelineItem.sender)) }
                .highPriorityGesture(shareContactGesture)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: style.metrics.avatar, height: 1)
        }
    }

    /// A long press on a name or avatar: "Kontaktdaten teilen" with that person (ChatKitContacts);
    /// the rest of the row keeps the message's own long press.
    private var shareContactGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            ChatKitContacts.share?(timelineItem.sender.id)
        }
    }

    /// Listed by the chat server as a bot (ChatKitBots), never guessed from the name.
    private var isBot: Bool { ChatKitBots.isBot(timelineItem.sender.id) }

    @Environment(\.chatKitWide) private var wide

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // One line, never cross-faded when the name resolves (ChatSenderName, ios#456).
            ChatSenderName(UserIDText.name(timelineItem.sender.displayName, userID: timelineItem.sender.id))
                // iPad: the name as large as the post below it, the body's own font (Thorsten,
                // 2026-12-10); the iPhone keeps its 16 pt.
                .font(wide ? .compound.bodyLGSemibold : style.fonts.senderName)
                .foregroundStyle(isBot ? style.colors.bot : style.colors.ink)
                .lineLimit(1)
                .accessibilityHidden(true) // read by the accessibility modifier below
                .activeWord(timelineItem.sender.id, name: UserIDText.name(timelineItem.sender.displayName, userID: timelineItem.sender.id))
                #if DEBUG
                // For UI tests (ThreadHeaderUITests): where the name starts, to line the text up with it.
                .overlay {
                    Color.clear.accessibilityElement().accessibilityIdentifier("row.senderName")
                }
                #endif
                .onTapGesture { context.send(viewAction: .tappedOnSenderDetails(sender: timelineItem.sender)) }
                .highPriorityGesture(shareContactGesture)
            if isBot { ChatBotPill().alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 } }
            // Imported from Slack (ChatImported): the mark, then the time, then the channel.
            if ChatImported.marksSender(eventID: timelineItem.id.eventID, senderID: timelineItem.sender.id) {
                ChatSlackMark().alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            }
            Text(ChatTimeLabel.short(timelineItem.timestamp))
                .font(style.fonts.time)
                .foregroundStyle(style.colors.ink3)
                .accessibilityHidden(true)
            if let channel = ChatImported.channelLabel(eventID: timelineItem.id.eventID) {
                Text(channel)
                    .font(style.fonts.time)
                    .foregroundStyle(style.colors.ink3)
                    .lineLimit(1)
                    .accessibilityLabel("aus Slack, \(channel)")
                    .accessibilityIdentifier("slack-channel")
            }
            Spacer(minLength: 8)
            // A visible way to react (testers did not find reactions behind the long
            // press, which stays); next to existing reactions Element X has its own + button.
            // It offers the web's quick reactions first, 👍 👀 🙌, and the full picker behind
            // "Reaktion hinzufügen" (Shim/QuickReactions.swift).
            if timelineItem.canBeRepliedTo, !isMessageSelectionActive {
                Button {
                    let itemID = timelineItem.id
                    let given = Set(timelineItem.properties.reactions.filter(\.isHighlighted).map(\.key))
                    QuickReactionPopover.present(at: reactButtonFrame, hasReacted: { given.contains($0) }) { key in
                        context.send(viewAction: .toggleReaction(key: key, itemID: itemID))
                    } addReaction: {
                        context.send(viewAction: .displayEmojiPicker(itemID: itemID))
                    }
                } label: {
                    CompoundIcon(\.reactionAdd, size: .xSmall, relativeTo: .compound.bodySM)
                        .foregroundStyle(style.colors.ink3.opacity(0.7))
                        .frame(width: 32, height: 24, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.actionReact)
                .accessibilityIdentifier("row-react")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { reactButtonFrame = $0 }
            }
            // Reply in thread, as the web's hover bar: next to the reaction button, on the
            // sender's first message (architecture.md, "Threads work as in Slack"). It opens the
            // thread with the keyboard up; a tap on the message opens it to read.
            if timelineItem.canBeRepliedTo, !isMessageSelectionActive, opensThreads {
                Button {
                    if let eventID = timelineItem.id.eventID { ChatReplyRequests.shared.rootEventID = eventID }
                    context.send(viewAction: .displayThread(itemID: timelineItem.id))
                } label: {
                    CompoundIcon(\.threads, size: .xSmall, relativeTo: .compound.bodySM)
                        .foregroundStyle(style.colors.ink3.opacity(0.7))
                        .frame(width: 32, height: 24, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.actionReplyInThread)
                .accessibilityIdentifier("row-thread")
            }
        }
    }

    private var isSwipeable: Bool { !isMessageSelectionActive && timelineItem.canBeRepliedTo }

    /// The message with what hangs under it, its reactions and its thread's card: a swipe starts on each.
    private var swipedMessage: some View {
        VStack(alignment: .leading, spacing: 4) {
            messageWithActions
            supplements
        }
        .messageSwipePan(swipe, isEnabled: { isSwipeable })
    }

    private var messageWithActions: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replyDetails = timelineItem.properties.replyDetails {
                TimelineReplyView(placement: .timeline, timelineItemReplyDetails: replyDetails)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("row-quote")
                    .onTapGesture {
                        taps.linkTapped() // a jump to the quoted message, not this one's thread too
                        context.send(viewAction: .focusOnEventID(replyDetails.eventID))
                    }
            }
            if isMedia {
                content()
                    .frame(maxWidth: style.metrics.mediaWidth, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: hasMediaCaption ? 0 : style.metrics.corner, style: .continuous))
            } else {
                content()
            }
            // An edited message says so, small and grey under it, as the web does (Thorsten,
            // 2026-12-04, "Do it"; Element X's own "(bearbeitet)" sat in the bubble we replaced).
            if timelineItem.properties.isEdited {
                Text(L10n.commonEditedSuffix)
                    .font(style.fonts.time)
                    .foregroundStyle(style.colors.ink3)
                    .accessibilityIdentifier("row-edited")
            }
            // A photo, video or file on its way up: how far it is, from the SDK's send state.
            if let fraction = uploads.fraction(for: timelineItem.id) {
                ProgressView(value: fraction)
                    .tint(style.colors.accent)
                    .frame(maxWidth: style.metrics.mediaWidth)
                    .accessibilityLabel(ChatKitStrings.uploading)
                    .accessibilityValue("\(Int(fraction * 100)) %")
            }
        }
        .contentShape(Rectangle())
        .modifier(ChatRowAccessibility(timelineItem: timelineItem) {
            context.send(viewAction: .displayTimelineItemMenu(itemID: timelineItem.id))
        })
        .accessibilityActions {
            ForEach(swipeActions) { Button($0.title, action: $0.run) }
        }
        .onTapGesture { } // keeps the long press working, as in Element X's bubble view
        // A tap on a message opens its thread, as in Slack, also to start one; inside a thread it
        // does nothing. The text is a UITextView that keeps taps to itself, so the gesture runs
        // alongside it; a link or mention it opened (through openURL, recorded here) wins.
        // Pictures and videos keep their own tap (the preview).
        .environment(\.openURL, OpenURLAction { url in
            taps.linkTapped()
            parentOpenURL(url)
            taps.linkOpened()
            return .handled
        })
        .environment(\.chatRowTapTaken) { taps.linkTapped() }
        .simultaneousGesture(TapGesture().onEnded { openThreadUnlessLink() }, including: isMedia ? .subviews : .all)
        .longPressWithFeedback(isEnabled: !isMessageSelectionActive) {
            context.send(viewAction: .displayTimelineItemMenu(itemID: timelineItem.id))
        }
    }

    /// The right swipe's buttons and VoiceOver's actions (hub#145, Thorsten 2026-12-22); the first
    /// is the full swipe's: the thread, or inside a thread the quote. "Zitieren" is the menu's
    /// "Mit Zitat antworten", offered where the menu offers it (TimelineItemMenuActionProvider).
    private var swipeActions: [MessageSwipeAction] {
        guard timelineItem.canBeRepliedTo, !isMessageSelectionActive else { return [] }
        var actions: [MessageSwipeAction] = []
        if opensThreads {
            actions.append(MessageSwipeAction(id: "message.swipe.thread", title: ChatKitStrings.openThread, icon: \.threads,
                                              color: style.colors.accent, width: 92) {
                context.send(viewAction: .displayThread(itemID: timelineItem.id))
            })
        }
        if context.viewState.canCurrentUserSendMessage, !timelineItem.hasFailedToSend {
            actions.append(MessageSwipeAction(id: "message.swipe.quote", title: ChatKitStrings.quote, icon: \.reply,
                                              color: style.colors.send, width: 68) {
                context.send(viewAction: .handleTimelineItemMenuAction(itemID: timelineItem.id, action: .reply(isThread: false)))
            })
        }
        return actions
    }

    private func openThreadUnlessLink() {
        guard opensThreads, !isMessageSelectionActive,
              timelineItem.canBeRepliedTo else { return }
        // The text view reports a link on touch-up too; give it a moment to do so.
        let tapped = ContinuousClock.now
        Task {
            try? await Task.sleep(for: ChatRowTaps.wait)
            guard taps.opensThread(tappedAt: tapped) else { return }
            context.send(viewAction: .displayThread(itemID: timelineItem.id))
        }
    }

    @ViewBuilder
    private var supplements: some View {
        if !timelineItem.properties.reactions.isEmpty {
            TimelineReactionsView(context: context,
                                  itemID: timelineItem.id,
                                  reactions: timelineItem.properties.reactions,
                                  isLayoutRTL: false)
                .onTapGesture { } // stops the message's long press from taking the reaction's touch
        }

        // Every message with a thread gets its card, also while the SDK has not loaded the
        // thread's newest reply (.notLoaded, .loading, .error): the card then takes the count and
        // the repliers from the server. Before, only .loaded showed one, and a thread whose
        // replies came hours later had no card at all in the channel (#bugs, 2026-12-06).
        // A message from the device's store often comes without its thread: the server's list says
        // it then (ChatThreadRoots, hub#198). A deleted message keeps its card while others' replies are left.
        if context.viewState.areThreadsEnabled, !context.viewState.timelineKind.isThread {
            let summary = reportedThread
            let listed = listedThread
            if summary != nil || listed != nil {
                ChatThreadSummary(roomID: context.viewState.roomID,
                                  rootEventID: timelineItem.id.eventID ?? "",
                                  starter: timelineItem.sender,
                                  latestSender: summary?.latestSender,
                                  numberOfReplies: summary?.numberOfReplies ?? 0,
                                  isReported: summary != nil,
                                  listed: listed,
                                  listedRepliers: listed.map { $0.repliers.map(sender) } ?? [],
                                  mediaProvider: context.mediaProvider) {
                    context.send(viewAction: .displayThread(itemID: timelineItem.id))
                }
            }
        }

        // Refused by the server: the mark and the way to send it again (ChatSendFailure).
        // Else sending and read receipts on your last message, as Element X shows them.
        if timelineItem.isOutgoing, ChatSendFailure.isRefused(adjustedDeliveryStatus) {
            ChatSendFailedMark { context.send(viewAction: .itemSendInfoTapped(itemID: timelineItem.id)) }
                .disabled(isMessageSelectionActive)
        } else if timelineItem.isOutgoing {
            TimelineItemStatusView(timelineItem: timelineItem, adjustedDeliveryStatus: adjustedDeliveryStatus)
                .environmentObject(context)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// A member by ID, as the room knows them.
    private func sender(_ userID: String) -> TimelineItemSender {
        if ChatKitDeletedAccounts.isDeleted(userID) { return TimelineItemSender(id: userID, displayName: ChatKitDeletedAccounts.anonName) }
        let member = context.viewState.members[userID]
        return TimelineItemSender(id: userID, displayName: member?.displayName, avatarURL: member?.avatarURL)
    }

    private var threadRootFooter: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(style.colors.line).frame(height: 1).padding(.top, 12)
            ThreadRootCount(roomID: context.viewState.roomID, rootEventID: threadRootID ?? "",
                            loaded: ChatSendFailure.count(threadReplies.map(\.type)))
                .font(style.fonts.dayDivider)
                .foregroundStyle(style.colors.ink3)
                .padding(.horizontal, style.metrics.page)
                .padding(.top, 14)
        }
    }
}

// MARK: - Avatar

/// A person's picture, or their initials on a colour that stays the same for them.
struct ChatAvatar: View {
    let sender: TimelineItemSender
    let size: CGFloat
    let mediaProvider: MediaProviderProtocol?

    private var style: ChatKitStyle { ChatKitStyle.current }

    /// A squircle, as every person's picture in the app (ChatKitStyle.Metrics.avatarCornerFraction).
    static func shape(_ size: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: size * ChatKitStyle.current.metrics.avatarCornerFraction, style: .continuous)
    }

    var body: some View {
        if sender.avatarURL != nil {
            LoadableAvatarImage(url: sender.avatarURL, name: sender.displayName, contentID: sender.id,
                                shape: .squircle, avatarSize: .custom(size), mediaProvider: mediaProvider)
        } else {
            Text(initials)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Self.shape(size).fill(color))
                // An author imported from Slack: black and white with a Slack badge (hub#51);
                // LoadableAvatarImage does the same for a picture.
                .importedAuthorAvatar(sender.id, size: size)
        }
    }

    private var initials: String {
        let name = sender.displayName ?? UserIDText.localpart(sender.id)
        let words = name.split(separator: " ").prefix(2)
        let letters = words.count > 1 ? words.compactMap(\.first) : Array(name.prefix(1))
        return String(letters).uppercased()
    }

    /// The same colour for the same person on every device: a stable hash of the user ID.
    private var color: Color {
        let colors = style.colors.avatars
        guard !colors.isEmpty else { return style.colors.accent }
        let sum = sender.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        return colors[sum % colors.count]
    }
}

// MARK: - Thread root count

/// "90 Antworten" under a thread's first message: the server's count, since the thread timeline
/// loads replies page by page (it said 20 for a thread of 90 in the perf tests); the loaded
/// count until the server has answered. Its own view, so only it follows ChatThreadActivity.
struct ThreadRootCount: View {
    let roomID: String
    let rootEventID: String
    let loaded: Int
    @ObservedObject private var activity = ChatThreadActivity.shared
    private var style: ChatKitStyle { ChatKitStyle.current }

    var body: some View {
        Text(ChatKitStrings.replies(max(loaded, activity.thread(roomID: roomID, rootEventID: rootEventID)?.serverReplies ?? 0)))
            .onAppear { activity.loadRepliers(roomID: roomID, rootEventID: rootEventID, hint: -1) }
            // A reused cell shows another thread without appearing again (ios#520).
            .onChange(of: rootEventID) { activity.loadRepliers(roomID: roomID, rootEventID: rootEventID, hint: -1) }
    }
}

// MARK: - Thread summary

/// Every thread as a card under its start post (design C+, Thorsten 2026-12-04; the web's
/// `.thread-card`, chat-web PR #41): on top the thread icon and the thread's name, up to two
/// lines, or a grey "Thread" when it has none; below Slack's line: up to three repliers, the
/// count in teal, when the last reply came in grey, a dot for unread replies, a chevron. The
/// whole card opens the thread.
struct ChatThreadSummary: View {
    let roomID: String
    let rootEventID: String
    /// Who wrote the start post (ChatThreadFaces).
    let starter: TimelineItemSender
    /// The newest reply's sender, when the SDK has it loaded.
    let latestSender: TimelineItemSender?
    /// The timeline's count; 0 while the SDK has not loaded the thread.
    let numberOfReplies: Int
    /// The SDK reports the thread. Else only the server's list does (`listed`), which names the newest
    /// replier alone: the card asks for the others once it has stood on screen for a moment, and the
    /// device keeps the answer until the count changes. A channel can show many of them.
    let isReported: Bool
    /// The thread in the server's list (ChatThreadRoots), and its repliers.
    let listed: ChatThreadRoots.Thread?
    let listedRepliers: [TimelineItemSender]
    let mediaProvider: MediaProviderProtocol?
    let action: () -> Void

    @ObservedObject private var activity = ChatThreadActivity.shared
    @ObservedObject private var names = ChatKitThreadNames.shared
    @ObservedObject private var news = ChatNewsStore.shared
    @ObservedObject private var steps = ChatSteps.shared
    @ObservedObject private var blocked = ChatKitBlocked.shared
    private var style: ChatKitStyle { ChatKitStyle.current }
    @Environment(\.chatKitWide) private var wide

    private var step: ChatSteps.ThreadStep? { steps.thread(roomID: roomID, root: rootEventID) }
    private var thread: ChatThreadActivity.Thread? { activity.thread(roomID: roomID, rootEventID: rootEventID) }
    /// The server's count once fetched; the timeline's summary and the thread list can be off.
    private var count: Int { ChatThreadCount.replies(server: thread?.serverReplies, timeline: numberOfReplies, listed: listed?.count, repliers: thread?.repliers.count ?? 0) }
    private var mark: ChatNews.Mark {
        news.mark(roomID: roomID, root: rootEventID)
            ?? (activity.isUnread(roomID: roomID, rootEventID: rootEventID) ? .dot : .none)
    }
    private var lastReply: Date? { thread?.lastReply ?? listed?.last }
    private var repliers: [TimelineItemSender] {
        let known = thread?.repliers ?? []
        // The SDK's thread list knows only the last one; the server's list may know more.
        let all = known.count > 1 || listedRepliers.isEmpty ? (known.isEmpty ? (latestSender.map { [$0] } ?? []) : known) : listedRepliers
        return ChatThreadFaces.shown(all, starter: starter, blocked: blocked.ids)
    }
    /// The thread's name (ThreadNames, the same the thread screen and "Für dich" show).
    private var name: String? { names.name(roomID: roomID, rootEventID: rootEventID) }

    /// No card for a summary the server says has no thread (ChatThreadCount.hasThread).
    private var hasThread: Bool {
        ChatThreadCount.hasThread(server: thread?.serverReplies, timeline: numberOfReplies,
                                  repliers: thread?.repliers.count ?? 0, latestReplyKnown: latestSender != nil)
            && (isReported || thread?.serverReplies != 0)
    }

    var body: some View {
        // The card shows until the server has answered, so its onAppear asks it; a card the
        // answer takes away comes back with the first reply (a new count or newest reply).
        if hasThread {
            if wide {
                // iPad: as wide as its content, not the whole timeline (Thorsten, 2026-12-10).
                card.fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                card
            }
        }
    }

    private var card: some View {
        // The thread card (ChatThreadCard, design A2 2026-12-06): name and footer; without a
        // name one line, since the start post above is the content.
        Button(action: action) {
            ChatThreadCard(density: .inline, time: lastReply.map { ChatKitStrings.lastReply($0) }, name: name,
                           count: count, countText: countText, mark: mark, step: step?.step) {
                ForEach(repliers, id: \.id) { sender in
                    ChatAvatar(sender: sender, size: style.metrics.summaryAvatar, mediaProvider: mediaProvider)
                        .overlay(ChatAvatar.shape(style.metrics.summaryAvatar).stroke(style.colors.surface, lineWidth: 1.5))
                }
            }
        }
        .buttonStyle(.plain)
        // The thread's step. A muted room's threads are not in "Threads", so here and in the open
        // thread is where one is let back in (concept "Punkt, Zahl, Stumm", 2026-12-24).
        .contextMenu {
            if steps.actions != nil {
                ChatStepPicker(thread: step) { steps.choose($0, roomID: roomID, root: rootEventID) }
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityActions {
            if steps.actions != nil, let current = step?.step {
                ForEach(ChatStep.swipeOrder(from: current), id: \.self) { choice in
                    Button(choice.title) { steps.choose(choice, roomID: roomID, root: rootEventID) }
                }
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("thread-row")
        .onAppear(perform: load)
        // A new reply, or a reused cell that shows another thread without appearing again (ios#520).
        .onChange(of: numberOfReplies) { load() }
        .onChange(of: rootEventID) { load() }
        // The first reply since the app started: the SDK knows the thread from here on.
        .onChange(of: isReported) { load() }
        // Blocked or unblocked, here or on another device: the server's answer is another one.
        .onChange(of: blocked.ids) { load() }
        // By the thread too: a reused cell can show another one with the same count.
        .task(id: listedToAsk.map { [rootEventID, "\($0)"] }) {
            guard let count = listedToAsk else { return }
            // Not for the cards a fling runs past.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            activity.loadRepliers(roomID: roomID, rootEventID: rootEventID, hint: count)
        }
    }

    /// The count to ask the repliers for, of a thread only the server's list knows.
    private var listedToAsk: Int? {
        guard !isReported, let listed, listed.lacksRepliers else { return nil }
        return listed.count
    }

    private func load() {
        guard isReported else { return }
        activity.loadRepliers(roomID: roomID, rootEventID: rootEventID, hint: numberOfReplies)
        names.load?(roomID, rootEventID)
    }

    /// "4 Antworten"; while the SDK has not loaded the thread and the server has not answered
    /// yet, no "Noch keine Antworten" for a thread that has replies: only "Antworten".
    private var countText: String {
        count == 0 && latestSender == nil && thread?.serverReplies == nil ? ChatKitStrings.repliesUnknown : ChatKitStrings.replies(count)
    }

    /// VoiceOver: "Push kommt doppelt, Thread, 12 Antworten, mit Alex und Bea, neu, Letzte Antwort vor 5 Min."
    private var accessibilityText: String {
        var parts = [name.map { "\($0), \(ChatKitStrings.unnamedThread)" } ?? ChatKitStrings.unnamedThread,
                     countText]
        if let names = ChatThreadFaces.spoken(repliers) { parts.append(names) }
        if let spoken = mark.spoken { parts.append(spoken) }
        if let spoken = ChatStepSign.spoken(step?.step, throughRoom: step?.throughRoom == true) { parts.append(spoken) }
        if let last = lastReply { parts.append(ChatKitStrings.lastReply(last)) }
        return parts.joined(separator: ", ")
    }
}

/// "14:02" for a message row, formatted once per time: SwiftUI re-renders rows on every view
/// state change, and Date.formatted builds a formatter each time (perf review, 2026-11-16).
@MainActor
enum ChatTimeLabel {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
    private static var cache: [TimeInterval: String] = [:]

    static func short(_ date: Date) -> String {
        let key = date.timeIntervalSinceReferenceDate.rounded(.down)
        if let known = cache[key] { return known }
        if cache.count > 2_000 { cache.removeAll(keepingCapacity: true) }
        let label = formatter.string(from: date)
        cache[key] = label
        return label
    }
}

private extension TimelineItemThreadSummary {
    var latestSender: TimelineItemSender? {
        if case let .loaded(_, sender, _, _) = self { return sender }
        return nil
    }

    var numberOfReplies: Int {
        if case let .loaded(_, _, _, count) = self { return count }
        return 0
    }
}
