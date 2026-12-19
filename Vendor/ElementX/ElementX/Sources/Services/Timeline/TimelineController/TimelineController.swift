//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import IntentsUI
import MatrixRustSDK
import UIKit

class TimelineController: TimelineControllerProtocol {
    private let roomProxy: JoinedRoomProxyProtocol
    private let liveTimeline: TimelineProxyProtocol
    private let liveTimelineItemProvider: TimelineItemProviderProtocol
    private let timelineItemFactory: RoomTimelineItemFactoryProtocol
    private let mediaProvider: MediaProviderProtocol
    private let userSettings: UserSettings
    
    let callbacks = PassthroughSubject<TimelineControllerCallback, Never>()
    
    private var activeTimeline: TimelineProxyProtocol
    private var activeTimelineItemProvider: TimelineItemProviderProtocol {
        didSet {
            configureActiveTimelineItemProvider()
        }
    }
    
    private(set) var timelineItems = [RoomTimelineItemProtocol]()
    
    private(set) var paginationState: TimelinePaginationState = .initial {
        didSet {
            callbacks.send(.paginationState(paginationState))
        }
    }
    
    var roomID: String {
        roomProxy.id
    }
    
    var timelineKind: TimelineKind {
        activeTimelineItemProvider.kind
    }
    
    let allowedGalleryItemTypes: [TimelineAllowedGalleryItemType]?
    
    init(roomProxy: JoinedRoomProxyProtocol,
         timelineProxy: TimelineProxyProtocol,
         initialFocussedEventID: String?,
         timelineItemFactory: RoomTimelineItemFactoryProtocol,
         mediaProvider: MediaProviderProtocol,
         userSettings: UserSettings,
         allowedGalleryItemTypes: [TimelineAllowedGalleryItemType]? = nil) {
        self.allowedGalleryItemTypes = allowedGalleryItemTypes
        self.roomProxy = roomProxy
        liveTimeline = timelineProxy
        liveTimelineItemProvider = timelineProxy.timelineItemProvider
        self.timelineItemFactory = timelineItemFactory
        self.mediaProvider = mediaProvider
        self.userSettings = userSettings
        
        activeTimeline = timelineProxy
        activeTimelineItemProvider = liveTimelineItemProvider
        
        // No need for a detached timeline when the live one has already loaded the event.
        guard let initialFocussedEventID, !liveTimelineItemProvider.containsEvent(initialFocussedEventID) else {
            configureActiveTimelineItemProvider()
            return
        }
        
        Task {
            paginationState = TimelinePaginationState(backward: .paginating, forward: .paginating)
            
            switch await focusOnEvent(initialFocussedEventID, timelineSize: 100) {
            case .success:
                break
            case .failure:
                // Setup the live timeline as a fallback.
                configureActiveTimelineItemProvider()
            }
        }
    }
    
    func focusOnEvent(_ eventID: String, timelineSize: UInt16) async -> Result<Void, TimelineControllerError> {
        switch await roomProxy.timelineFocusedOnEvent(eventID: eventID, numberOfEvents: timelineSize) {
        case .success(let timeline):
            await timeline.subscribeForUpdates()
            activeTimeline = timeline
            activeTimelineItemProvider = timeline.timelineItemProvider
            return .success(())
        case .failure(let error):
            if case .eventNotFound = error {
                return .failure(.eventNotFound)
            } else {
                return .failure(.generic)
            }
        }
    }
    
    func focusLive() {
        activeTimeline = liveTimeline
        activeTimelineItemProvider = liveTimelineItemProvider
    }
    
    func paginateBackwards(requestSize: UInt16) async -> Result<Void, TimelineControllerError> {
        MXLog.info("Started back pagination request")
        switch await activeTimeline.paginateBackwards(requestSize: requestSize) {
        case .success:
            MXLog.info("Finished back pagination request")
            return .success(())
        case .failure(let error):
            MXLog.error("Failed back pagination request with error: \(error)")
            return .failure(.generic)
        }
    }
    
    func paginateForwards(requestSize: UInt16) async -> Result<Void, TimelineControllerError> {
        MXLog.info("Started forward pagination request")
        switch await activeTimeline.paginateForwards(requestSize: requestSize) {
        case .success:
            MXLog.info("Finished forward pagination request")
            return .success(())
        case .failure(let error):
            MXLog.error("Failed forward pagination request with error: \(error)")
            return .failure(.generic)
        }
    }
    
    var fullyReadEventID: String? {
        activeTimeline.fullyReadEventID
    }
    
    func sendReadReceipt(for itemID: TimelineItemIdentifier) async {
        let receiptType: MatrixRustSDK.ReceiptType = userSettings.account.sharePresence ? .read : .readPrivate
        
        guard let eventID = itemID.eventID else {
            return
        }
        
        // iphoneblog: the room or thread reads as read up to this message at once, in @Mentions,
        // Für dich and the thread lists, before the sync brings the receipt back (the app's
        // ReadState, ios#412); a receipt that fails puts it back.
        var threadRootEventID: String?
        if case let .thread(rootEventID) = timelineKind { threadRootEventID = rootEventID }
        var undo: ChatReadUndo?
        if let item = timelineItems.firstUsingStableID(itemID) as? EventBasedTimelineItemProtocol {
            undo = ChatReads.sending(roomID: roomProxy.id, root: threadRootEventID, upTo: item.timestamp)
        }
        let result = await activeTimeline.sendReadReceipt(for: eventID, type: receiptType)
        // iphoneblog: tell the app what was seen (ChatKitReads).
        if case .success = result {
            ChatKitReads.seen?(roomProxy.id, threadRootEventID, eventID, receiptType == .readPrivate)
            ChatReadStart.shared.noteSeen(room: roomProxy.id, thread: threadRootEventID, event: eventID)
        } else if let undo {
            // Sent by scrolling, not asked for: put back without a notice; the next one retries.
            undo(nil)
        }
    }
    
    func processItemAppearance(_ itemID: TimelineItemIdentifier) async {
        guard let timelineItem = timelineItems.firstUsingStableID(itemID) else {
            return
        }
        
        if let messageTimelineItem = timelineItem as? EventBasedMessageTimelineItemProtocol {
            fetchEventDetails(for: messageTimelineItem,
                              refetchOnError: true,
                              activeTimeline: activeTimeline)
        }
    }
    
    func processItemDisappearance(_ itemID: TimelineItemIdentifier) { }
    
    func toggleReaction(_ reaction: String, to eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID) async {
        MXLog.info("Toggle reaction \(reaction) to \(eventOrTransactionID)")
        
        switch await activeTimeline.toggleReaction(reaction, to: eventOrTransactionID) {
        case .success:
            MXLog.info("Finished toggling reaction")
        case .failure(let error):
            MXLog.error("Failed toggling reaction with error: \(error)")
        }
    }
    
    func edit(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID,
              message: String,
              html: String?,
              intentionalMentions: IntentionalMentions) async {
        MXLog.info("Edit message in \(roomID)")
        MXLog.info("Editing timeline item: \(eventOrTransactionID)")
        
        let messageContent = activeTimeline.buildMessageContentFor(message,
                                                                   html: html,
                                                                   intentionalMentions: intentionalMentions.toRustMentions())
        
        switch await activeTimeline.edit(eventOrTransactionID, newContent: .roomMessage(content: messageContent)) {
        case .success:
            MXLog.info("Finished editing message by event")
            callbacks.send(.messageSentOrEdited)
        case let .failure(error):
            MXLog.error("Failed editing message by event with error: \(error)")
        }
    }
    
    func editCaption(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID,
                     message: String,
                     html: String?,
                     intentionalMentions: IntentionalMentions) async {
        MXLog.info("Editing timeline item caption: \(eventOrTransactionID) in \(roomID)")
        
        // When formattedCaption is nil, caption will be parsed as markdown and generate the HTML for us.
        let newContent = createCaptionEdit(caption: message,
                                           formattedCaption: html.map { .init(format: .html, body: $0) },
                                           mentions: intentionalMentions.toRustMentions())
        switch await activeTimeline.edit(eventOrTransactionID, newContent: newContent) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            MXLog.info("Finished editing caption")
        case let .failure(error):
            MXLog.error("Failed editing caption with error: \(error)")
        }
    }
    
    func removeCaption(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID) async {
        // Set a `nil` caption to remove it from the event.
        let newContent = createCaptionEdit(caption: nil, formattedCaption: nil, mentions: nil)
        switch await activeTimeline.edit(eventOrTransactionID, newContent: newContent) {
        case .success:
            MXLog.info("Finished removing caption.")
        case let .failure(error):
            MXLog.error("Failed removing caption with error: \(error)")
        }
    }
    
    func redact(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, reason: String?) async {
        MXLog.info("Send redaction in \(roomID)")
        
        switch await activeTimeline.redact(eventOrTransactionID, reason: reason) {
        case .success:
            MXLog.info("Finished redacting message")
        case .failure(let error):
            MXLog.error("Failed redacting message with error: \(error)")
        }
    }
    
    func pin(eventID: String) async {
        MXLog.info("Pinning event \(eventID) in \(roomID)")
        
        switch await activeTimeline.pin(eventID: eventID) {
        case .success(let value):
            if value {
                MXLog.info("Finished pinning event \(eventID)")
            } else {
                MXLog.error("Failed pinning event \(eventID) because is already pinned")
            }
        case .failure(let error):
            MXLog.error("Failed pinning event \(eventID) with error: \(error)")
        }
    }
    
    func unpin(eventID: String) async {
        MXLog.info("Unpinning event \(eventID) in \(roomID)")
        
        switch await activeTimeline.unpin(eventID: eventID) {
        case .success(let value):
            if value {
                MXLog.info("Finished unpinning event \(eventID)")
            } else {
                MXLog.error("Failed unpinning event \(eventID) because is not pinned")
            }
        case .failure(let error):
            MXLog.error("Failed unpinning event \(eventID) with error: \(error)")
        }
    }
    
    func messageEventContent(for timelineItemID: TimelineItemIdentifier) async -> RoomMessageEventContentWithoutRelation? {
        await activeTimeline.messageEventContent(for: timelineItemID)
    }
    
    /// Handle this parallel to the timeline items so we're not forced
    /// to bundle the Rust side objects within them
    func debugInfo(for itemID: TimelineItemIdentifier) -> TimelineItemDebugInfo {
        for timelineItemProxy in activeTimelineItemProvider.itemProxies {
            switch timelineItemProxy {
            case .event(let item):
                if item.id == itemID {
                    return item.debugInfo
                }
            default:
                continue
            }
        }
        
        return .init(model: "Unknown item", originalJSON: nil, latestEditJSON: nil)
    }
    
    func sendHandle(for itemID: TimelineItemIdentifier) -> SendHandleProxy? {
        for timelineItemProxy in activeTimelineItemProvider.itemProxies {
            switch timelineItemProxy {
            case .event(let item):
                if item.id == itemID {
                    return item.sendHandle.map { .init(itemID: itemID, underlyingHandle: $0) }
                }
            default:
                continue
            }
        }
        
        return nil
    }
    
    func pendingSendTarget(for itemID: TimelineItemIdentifier) -> SendTarget? {
        // iphoneblog: a thread reply ChatKit shows itself (ChatPendingReplies).
        if Self.pendingTransactionID(itemID) != nil { return .event }
        for timelineItemProxy in activeTimelineItemProvider.itemProxies {
            switch timelineItemProxy {
            case .event(let item):
                if item.id == itemID {
                    return item.pendingSend?.target
                }
            default:
                continue
            }
        }
        
        return nil
    }
    
    func retrySend(_ itemID: TimelineItemIdentifier, target: SendTarget) async {
        if let transactionID = Self.pendingTransactionID(itemID) {
            await ChatPendingReplies.shared.retry(transactionID: transactionID)
            return
        }
        guard let eventOrTransactionID = itemID.eventOrTransactionID else {
            MXLog.error("Cannot retry sending on \(itemID).")
            return
        }
        
        MXLog.info("Retry \(target) send in \(roomID)")
        
        switch await activeTimeline.retrySend(eventOrTransactionID, target: target) {
        case .success(let hadPendingSend):
            MXLog.info("Finished retrying send, had one pending: \(hadPendingSend)")
        case .failure(let error):
            MXLog.error("Failed retrying send with error: \(error)")
        }
    }
    
    func abortSend(_ itemID: TimelineItemIdentifier, target: SendTarget) async {
        if let transactionID = Self.pendingTransactionID(itemID) {
            await ChatPendingReplies.shared.abort(transactionID: transactionID)
            return
        }
        guard let eventOrTransactionID = itemID.eventOrTransactionID else {
            MXLog.error("Cannot abort sending on \(itemID).")
            return
        }
        
        MXLog.info("Abort \(target) send in \(roomID)")
        
        switch await activeTimeline.abortSend(eventOrTransactionID, target: target) {
        case .success(let hadPendingSend):
            MXLog.info("Finished aborting send, had one pending: \(hadPendingSend)")
        case .failure(let error):
            MXLog.error("Failed aborting send with error: \(error)")
        }
    }
    
    // MARK: - Sending
    
    /// iphoneblog: sends content made elsewhere (a GIF from the library, by its mxc) on the
    /// timeline in front, so a thread's message goes into the thread.
    func sendMessageEventContent(_ content: RoomMessageEventContentWithoutRelation) async -> Result<Void, TimelineProxyError> {
        // The posting notice first, as for every other message (TimelineProxy).
        guard await ChatPostingNotice.shared.ensureAcknowledged() else { return .failure(.sdkError(CancellationError())) }
        return await activeTimeline.sendMessageEventContent(content)
    }
    
    func sendMessage(_ message: String,
                     html: String?,
                     inReplyToEventID: String?,
                     intentionalMentions: IntentionalMentions) async {
        MXLog.info("Send message in \(roomID)")
        
        // iphoneblog: a reply in a thread shows at once (Shim/ChatPendingReplies): the SDK's
        // thread timeline has no local echo.
        var pendingID: String?
        if case .thread(let rootEventID) = timelineKind {
            pendingID = ChatPendingReplies.shared.add(roomID: roomID, threadRootID: rootEventID, body: message, html: html,
                                                      quotedEventID: inReplyToEventID)
        }
        
        switch await activeTimeline.sendMessage(message,
                                                html: html,
                                                inReplyToEventID: inReplyToEventID,
                                                intentionalMentions: intentionalMentions) {
        case .success:
            MXLog.info("Finished sending message")
            callbacks.send(.messageSentOrEdited)
            await donateSendMessageIntent()
        case .failure(let error):
            MXLog.error("Failed sending message with error: \(error)")
            if let pendingID { ChatPendingReplies.shared.discard(id: pendingID) }
        }
    }
    
    func sendAudio(url: URL,
                   audioInfo: MatrixRustSDK.AudioInfo,
                   caption: String?,
                   requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.sendAudio(url: url,
                                              audioInfo: audioInfo,
                                              caption: caption,
                                              requestHandle: requestHandle).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func sendFile(url: URL,
                  fileInfo: MatrixRustSDK.FileInfo,
                  caption: String?,
                  requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.sendFile(url: url,
                                             fileInfo: fileInfo,
                                             caption: caption,
                                             requestHandle: requestHandle).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func sendImage(url: URL,
                   thumbnailURL: URL,
                   imageInfo: MatrixRustSDK.ImageInfo,
                   caption: String?,
                   requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.sendImage(url: url,
                                              thumbnailURL: thumbnailURL,
                                              imageInfo: imageInfo,
                                              caption: caption,
                                              requestHandle: requestHandle).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func sendVideo(url: URL,
                   thumbnailURL: URL,
                   videoInfo: MatrixRustSDK.VideoInfo,
                   caption: String?,
                   requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.sendVideo(url: url,
                                              thumbnailURL: thumbnailURL,
                                              videoInfo: videoInfo,
                                              caption: caption,
                                              requestHandle: requestHandle).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func sendLocation(body: String,
                      geoURI: GeoURI,
                      description: String?,
                      zoomLevel: UInt8?,
                      assetType: AssetType?) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.sendLocation(body: body, geoURI: geoURI, description: description, zoomLevel: zoomLevel, assetType: assetType).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func sendVoiceMessage(url: URL,
                          audioInfo: MatrixRustSDK.AudioInfo,
                          waveform: [Float],
                          inReplyToEventID: String?,
                          requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.sendVoiceMessage(url: url,
                                                     audioInfo: audioInfo,
                                                     waveform: waveform,
                                                     inReplyToEventID: inReplyToEventID,
                                                     requestHandle: requestHandle).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func sendGallery(itemInfos: [GalleryItemInfo],
                     caption: String?,
                     inReplyToEventID: String?) async -> Result<Void, TimelineControllerError> {
        await activeTimeline.sendGallery(itemInfos: itemInfos,
                                         caption: caption,
                                         inReplyToEventID: inReplyToEventID).mapError(TimelineControllerError.timelineProxyError)
    }
    
    // MARK: - Polls
    
    func createPoll(question: String, answers: [String], maxSelections: Int, pollKind: Poll.Kind) async -> Result<Void, TimelineControllerError> {
        switch await activeTimeline.createPoll(question: question, answers: answers, maxSelections: maxSelections, pollKind: pollKind).mapError(TimelineControllerError.timelineProxyError) {
        case .success:
            callbacks.send(.messageSentOrEdited)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }
    
    func editPoll(original eventID: String, question: String, answers: [String], maxSelections: Int, pollKind: Poll.Kind) async -> Result<Void, TimelineControllerError> {
        await activeTimeline.editPoll(original: eventID, question: question, answers: answers, maxSelections: maxSelections, pollKind: pollKind).mapError(TimelineControllerError.timelineProxyError)
    }
    
    func sendPollResponse(pollStartID: String, answers: [String]) async -> Result<Void, TimelineControllerError> {
        await activeTimeline.sendPollResponse(pollStartID: pollStartID, answers: answers).mapError(TimelineControllerError.timelineProxyError)
    }
    
    func endPoll(pollStartID: String, text: String) async -> Result<Void, TimelineControllerError> {
        await activeTimeline.endPoll(pollStartID: pollStartID, text: text).mapError(TimelineControllerError.timelineProxyError)
    }
    
    // MARK: - Private
    
    /// The cancellable used to update the timeline items.
    private var updateTimelineItemsCancellable: AnyCancellable?
    private var fullyReadEventIDCancellable: AnyCancellable?
    private var pendingRepliesCancellable: AnyCancellable?
    private var erasedRepliesCancellable: AnyCancellable?
    /// The controller is switching the `activeTimelineItemProvider`.
    private var isSwitchingTimelines = false
    
    /// Configures the controller to listen to `activeTimeline` for events.
    /// - Parameter clearExistingItems: Whether or not to clear any existing items before loading the timeline's contents.
    private func configureActiveTimelineItemProvider() {
        updateTimelineItemsCancellable = nil
        
        fullyReadEventIDCancellable = activeTimeline.fullyReadEventIDPublisher
            .prepend(activeTimeline.fullyReadEventID)
            .removeDuplicates()
            .sink { [weak self] eventID in
                self?.callbacks.send(.fullyReadEventID(eventID))
            }
        
        isSwitchingTimelines = true
        
        // Inform the world that the initial items are loading from the store
        paginationState = TimelinePaginationState(backward: .paginating, forward: .paginating)
        callbacks.send(.isLive(activeTimelineItemProvider.kind == liveTimelineItemProvider.kind))
        
        let contentSizeChangePublisher = NotificationCenter.default.publisher(for: UIContentSizeCategory.didChangeNotification)
        let timelineUpdates = activeTimelineItemProvider.updatePublisher.merge(with: contentSizeChangePublisher.compactMap { [weak self] _ in
            guard let activeTimelineProvider = self?.activeTimelineItemProvider else {
                return nil
            }
            
            return (activeTimelineProvider.itemProxies, activeTimelineProvider.paginationState)
        }, activeTimeline.fullyReadEventIDPublisher.removeDuplicates().compactMap { [weak self] _ in
            // iphoneblog: the read position can arrive after the items; place the Neu divider then.
            // Not before the first items: SDK 26.12's marker comes at once, and a rebuild then
            // took the new timeline's first update with no items, so a room focused on its first
            // unread message opened at the end (ReadPositionUITests).
            guard let self, !self.isSwitchingTimelines else { return nil }
            return (self.activeTimelineItemProvider.itemProxies, self.activeTimelineItemProvider.paginationState)
        })
        
        // iphoneblog: a thread's pending replies changed (sending, sent, failed): only a thread's
        // timeline listens, and it refreshes those rows on the items it already built. Fed into
        // the update stream above, each change carried an item snapshot from its own moment and
        // could put an older list back over a newer one: sent messages vanished (#88's CI).
        pendingRepliesCancellable = nil
        erasedRepliesCancellable = nil
        if case .thread(let rootEventID) = activeTimelineItemProvider.kind {
            pendingRepliesCancellable = ChatPendingReplies.shared.changes
                .filter { [roomID] in $0 == roomID }
                .sink { [weak self] _ in self?.refreshPendingReplies() }
            // iphoneblog: the thread's replies the bot erased (Shim/ChatDeletedAccounts), placed
            // on the items already built when they arrive.
            erasedRepliesCancellable = ChatErasedReplies.shared.changes
                .filter { [roomID] in $0 == ChatErasedReplies.key(roomID, rootEventID) }
                .sink { [weak self] _ in self?.refreshErasedReplies() }
            ChatErasedReplies.shared.request(roomID: roomID, rootEventID: rootEventID)
        }
        
        updateTimelineItemsCancellable = Task { [weak self] in
            for await (items, paginationState) in timelineUpdates.values {
                await self?.updateTimelineItems(itemProxies: items, paginationState: paginationState)
            }
        }.asCancellable()
    }
    
    /// iphoneblog: the thread's replies still on their way, as the room's local echo would show
    /// them (Shim/ChatPendingReplies). Each one leaves the book in the rebuild that brings its
    /// event, so it is never shown twice and the real row takes its place at the end.
    /// iphoneblog: an article discussion whose start post the app shows in its own header
    /// (ChatHeaderRoots) and that has no replies yet (#320). Its timeline would hold only the
    /// hidden start post and that post's date divider, at the bottom above the composer; the
    /// divider goes, and the screen shows its empty note under the header instead.
    private func markEmptyHeaderThread(in items: inout [RoomTimelineItemProtocol]) {
        guard case .thread(let rootEventID) = timelineKind, ChatHeaderRoots.shared.roots.contains(rootEventID) else { return }
        let events = items.compactMap { $0 as? EventBasedTimelineItemProtocol }
        // The start post is the thread's oldest event: once it is here, the timeline is complete.
        let empty = events.contains { $0.id.eventID == rootEventID } && events.allSatisfy { $0.id.eventID == rootEventID }
        ChatHeaderRoots.shared.setEmpty(rootEventID, empty)
        if empty { items.removeAll { $0 is SeparatorRoomTimelineItem } }
    }

    private func appendPendingReplies(into items: inout [RoomTimelineItemProtocol]) {
        guard case .thread(let rootEventID) = timelineKind else { return }
        let eventIDs = Set(items.compactMap { ($0 as? EventBasedTimelineItemProtocol)?.id.eventID })
        // Your own messages, so a reply whose event came before the send queue named it leaves too.
        let own: [PendingReplyBook.OwnMessage] = items.compactMap { item in
            guard let event = item as? EventBasedTimelineItemProtocol, event.isOutgoing, let eventID = event.id.eventID else { return nil }
            return .init(eventID: eventID, body: event.body, date: event.timestamp)
        }
        // The SDK's own local echoes, by transaction: those replies have their row already.
        let echoed = Set(items.compactMap { item -> String? in
            guard !item.id.uniqueID.value.hasPrefix(Self.pendingPrefix) else { return nil }
            return item.id.transactionID
        })
        let replies = PendingReplyBook.drawn(ChatPendingReplies.shared.open(roomID: roomID, threadRootID: rootEventID,
                                                                            timelineEventIDs: eventIDs, ownMessages: own),
                                             echoedTransactions: echoed)
        guard !replies.isEmpty else { return }
        let ownID = roomProxy.ownUserID
        // The writer as their own rows show them (name, picture), else by the account's own name:
        // a first comment has no own row yet (ios#456).
        let sender = items.lazy.compactMap { ($0 as? EventBasedTimelineItemProtocol)?.sender }.last { $0.id == ownID }
            ?? .own(ownID)
        for reply in replies {
            var properties = RoomTimelineItemProperties()
            properties.isThreaded = true
            switch reply.state {
            case .sending: properties.deliveryStatus = .sending
            case .sent: properties.deliveryStatus = .sent
            case .failed: properties.deliveryStatus = .sendingFailed(.unknown(reason: nil))
            }
            // A quote-reply shows its quote while it is on its way too (issue 430).
            if let quoted = reply.quotedEventID {
                properties.replyDetails = Self.replyDetails(quoting: quoted, in: items)
            }
            let id = TimelineItemIdentifier.event(uniqueID: .init(Self.pendingPrefix + reply.id),
                                                  eventOrTransactionID: .transactionID(reply.transactionID ?? reply.id))
            items.append(TextRoomTimelineItem(id: id, timestamp: reply.createdAt, isOutgoing: true, isEditable: false,
                                              canBeRepliedTo: false, sender: sender,
                                              content: .init(body: reply.body), properties: properties))
        }
    }

    /// The quote of a pending reply: the quoted message as the thread shows it, else loading.
    private static func replyDetails(quoting eventID: String, in items: [RoomTimelineItemProtocol]) -> TimelineItemReplyDetails {
        guard let item = items.first(where: { ($0 as? EventBasedTimelineItemProtocol)?.id.eventID == eventID }) as? EventBasedTimelineItemProtocol else {
            return .loading(eventID: eventID)
        }
        let content: TimelineEventContent = if let message = item as? EventBasedMessageTimelineItemProtocol {
            .message(message.contentType)
        } else {
            .message(.text(.init(body: item.body)))
        }
        return .loaded(sender: item.sender, eventID: eventID, eventContent: content)
    }

    /// The unique IDs of ChatKit's own rows for pending thread replies start so
    /// (TimelineTableViewController swaps such a row for its event without animating).
    static let pendingPrefix = "iphoneblog-pending-"

    /// The pending rows again, on the list as last built: the rest stays exactly as it is.
    private func refreshPendingReplies() {
        var items = timelineItems.filter { !$0.id.uniqueID.value.hasPrefix(Self.pendingPrefix) }
        var indicator: RoomTimelineItemProtocol?
        if let last = items.last as? PaginationIndicatorRoomTimelineItem,
           last.id.uniqueID.value == PaginationIndicatorRoomTimelineItem.Position.end.id {
            indicator = items.removeLast()
        }
        appendPendingReplies(into: &items)
        if let indicator { items.append(indicator) }
        timelineItems = items
        callbacks.send(.updatedTimelineItems(timelineItems: items, isSwitchingTimelines: false))
    }

    /// iphoneblog: rows for the thread's erased replies (Shim/ChatDeletedAccounts).
    private func insertErasedReplies(into items: inout [RoomTimelineItemProtocol]) {
        guard case .thread(let rootEventID) = timelineKind else { return }
        ChatErasedReplies.shared.insert(into: &items, roomID: roomID, rootEventID: rootEventID)
    }

    private func refreshErasedReplies() {
        var items = timelineItems
        insertErasedReplies(into: &items)
        timelineItems = items
        callbacks.send(.updatedTimelineItems(timelineItems: items, isSwitchingTimelines: false))
    }

    /// The transaction behind a row ChatKit drew for a pending thread reply, once the send queue
    /// named it.
    private static func pendingTransactionID(_ itemID: TimelineItemIdentifier) -> String? {
        guard itemID.uniqueID.value.hasPrefix(pendingPrefix), let transactionID = itemID.transactionID else { return nil }
        return ChatPendingReplies.shared.reply(transactionID: transactionID) == nil ? nil : transactionID
    }

    /// iphoneblog: the Neu divider when the SDK placed none. The SDK draws its read marker only
    /// when `m.fully_read` came with the room's first events; with more unread than that first
    /// batch, or a room the app had cached before opening, it drew nothing (architecture.md,
    /// "The Neu divider"). Here it goes after the read-position event whenever that event is
    /// loaded and a message from someone else follows it, which is the SDK's own rule.
    private func insertReadMarkerIfMissing(into items: inout [RoomTimelineItemProtocol]) {
        switch timelineKind {
        case .live, .detached: break
        default: return
        }
        guard !items.contains(where: { $0 is ReadMarkerRoomTimelineItem }),
              // SDK 26.12: the timeline's marker, the closest visible event at or before m.fully_read.
              let fullyRead = activeTimeline.fullyReadEventID,
              let index = items.firstIndex(where: { $0.id.eventID == fullyRead }) else {
            return
        }
        let later = items[(index + 1)...]
        guard later.contains(where: { ($0 as? EventBasedTimelineItemProtocol)?.isOutgoing == false }) else { return }
        items.insert(ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("iphoneblog-read-marker"))), at: index + 1)
    }
    
    private func updateTimelineItems(itemProxies: [TimelineItemProxy], paginationState: TimelinePaginationState) async {
        let isNewTimeline = isSwitchingTimelines
        isSwitchingTimelines = false
        
        let isDM = roomProxy.infoPublisher.value.isDM
        let displayName = roomProxy.infoPublisher.value.displayName
        let hasPredecessor = roomProxy.predecessorRoom != nil
        
        var newTimelineItems = await Task.detached { [timelineItemFactory, activeTimeline] in
            var newTimelineItems = [RoomTimelineItemProtocol]()
            
            let collapsibleChunks = itemProxies.groupBy { $0.isItemCollapsible }
            
            for (index, collapsibleChunk) in collapsibleChunks.enumerated() {
                let isLastItem = index == collapsibleChunks.indices.last
                
                let items = collapsibleChunk.compactMap { itemProxy in
                    self.buildTimelineItem(for: itemProxy,
                                           isDM: isDM,
                                           hasPredecessor: hasPredecessor,
                                           roomDisplayName: displayName,
                                           timelineItemFactory: timelineItemFactory,
                                           activeTimeline: activeTimeline)
                }
                
                if items.isEmpty {
                    continue
                }
                
                if items.count == 1, let timelineItem = items.first {
                    // Don't show the read marker if it's the last item in the timeline
                    // https://github.com/matrix-org/matrix-rust-sdk/issues/1546
                    guard !(timelineItem is ReadMarkerRoomTimelineItem && isLastItem) else {
                        continue
                    }
                    
                    newTimelineItems.append(timelineItem)
                } else {
                    newTimelineItems.append(CollapsibleTimelineItem(items: items))
                }
            }
            
            return newTimelineItems
        }.value
        
        insertReadMarkerIfMissing(into: &newTimelineItems)
        appendPendingReplies(into: &newTimelineItems)
        insertErasedReplies(into: &newTimelineItems)
        markEmptyHeaderThread(in: &newTimelineItems)
        
        // Check if we need to add anything to the top of the timeline.
        switch paginationState.backward {
        case .paginating:
            newTimelineItems.insert(PaginationIndicatorRoomTimelineItem(position: .start), at: 0)
        case .idle, .endReached:
            break
        }
        
        switch paginationState.forward {
        case .paginating:
            newTimelineItems.insert(PaginationIndicatorRoomTimelineItem(position: .end), at: newTimelineItems.count)
        case .idle, .endReached:
            break
        }
        
        timelineItems = newTimelineItems
        
        callbacks.send(.updatedTimelineItems(timelineItems: newTimelineItems, isSwitchingTimelines: isNewTimeline))
        self.paginationState = paginationState
    }
    
    private nonisolated func buildTimelineItem(for itemProxy: TimelineItemProxy,
                                               isDM: Bool,
                                               hasPredecessor: Bool,
                                               roomDisplayName: String?,
                                               timelineItemFactory: RoomTimelineItemFactoryProtocol,
                                               activeTimeline: TimelineProxyProtocol) -> RoomTimelineItemProtocol? {
        switch itemProxy {
        case .event(let eventTimelineItem):
            let timelineItem = timelineItemFactory.buildTimelineItem(for: eventTimelineItem, isDM: isDM)
            
            if let messageTimelineItem = timelineItem as? EventBasedMessageTimelineItemProtocol {
                // iphoneblog: whether Slack's importer wrote this message (Shim/ChatImported), read
                // once per event from its JSON before the row is drawn.
                if let eventID = eventTimelineItem.id.eventID, !ChatImported.isKnown(eventID) {
                    ChatImported.record(eventID: eventID, json: eventTimelineItem.debugInfo.originalJSON)
                }
                // Avoid fetching this over and over again as it changes states if it keeps failing to load
                // Errors will be handled again on appearance
                fetchEventDetails(for: messageTimelineItem,
                                  refetchOnError: false,
                                  activeTimeline: activeTimeline)
            }
            
            return timelineItem
        case .virtual(let virtualItem, let uniqueID):
            switch virtualItem {
            case .dateDivider(let timestamp):
                let date = Date(timeIntervalSince1970: TimeInterval(timestamp / 1000))
                return SeparatorRoomTimelineItem(id: .virtual(uniqueID: uniqueID), timestamp: date)
            case .readMarker:
                return ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: uniqueID))
            case .timelineStart:
                // We always display the timeline start item, if there is a predecessor room.
                guard !hasPredecessor else {
                    return TimelineStartRoomTimelineItem(name: roomDisplayName)
                }
                // If not we only display the timeline start item if this is not a DM.
                return isDM ? nil : TimelineStartRoomTimelineItem(name: roomDisplayName)
            }
        case .unknown:
            return nil
        }
    }
    
    private nonisolated func fetchEventDetails(for timelineItem: EventBasedMessageTimelineItemProtocol,
                                               refetchOnError: Bool,
                                               activeTimeline: TimelineProxyProtocol) {
        guard let eventID = timelineItem.id.eventID else {
            return
        }
        
        switch timelineItem.properties.replyDetails {
        case .notLoaded:
            Task { @MainActor in
                activeTimeline.fetchDetails(for: eventID)
            }
        case .error:
            if refetchOnError {
                Task { @MainActor in
                    activeTimeline.fetchDetails(for: eventID)
                }
            }
        default:
            break
        }
    }
    
    func eventTimestamp(for itemID: TimelineItemIdentifier) -> Date? {
        for itemProxy in activeTimelineItemProvider.itemProxies {
            switch itemProxy {
            case .event(let eventTimelineItemProxy):
                if eventTimelineItemProxy.id == itemID {
                    return eventTimelineItemProxy.timestamp
                }
            case .virtual:
                break
            case .unknown:
                break
            }
        }
        return nil
    }
    
    private func donateSendMessageIntent() async {
        guard let displayName = roomProxy.details.name ?? roomProxy.details.canonicalAlias, !displayName.isEmpty else {
            MXLog.error("Failed donating send message intent, room missing name or alias.")
            return
        }
        
        let groupName = INSpeakableString(spokenPhrase: displayName)
        
        let sendMessageIntent = INSendMessageIntent(recipients: nil,
                                                    outgoingMessageType: .outgoingMessageText,
                                                    content: nil,
                                                    speakableGroupName: groupName,
                                                    conversationIdentifier: roomProxy.id,
                                                    serviceName: nil,
                                                    sender: nil,
                                                    attachments: nil)
        
        let avatarURL: URL? = switch roomProxy.details.avatar {
        case .room(_, _, let avatarURL),
             .space(_, _, let avatarURL):
            avatarURL
        case .heroes(let userProfiles):
            userProfiles.first?.avatarURL
        case .tombstoned:
            nil
        }
        
        func addPlacehoder() {
            if let imageData = Avatars.generatePlaceholderAvatarImageData(name: displayName, id: roomProxy.id, size: .init(width: 100, height: 100)) {
                sendMessageIntent.setImage(INImage(imageData: imageData), forParameterNamed: \.speakableGroupName)
            }
        }
        
        if let avatarURL, let mediaSource = try? MediaSourceProxy(url: avatarURL, mimeType: nil) {
            // Request a generous size so the square crop of a non-square avatar keeps enough resolution.
            if case let .success(avatarData) = await mediaProvider.loadThumbnailForSource(source: mediaSource, size: .init(width: 256, height: 256)) {
                if let squareAvatarData = Self.squareAvatarImageData(from: avatarData) {
                    sendMessageIntent.setImage(INImage(imageData: squareAvatarData), forParameterNamed: \.speakableGroupName)
                } else {
                    MXLog.error("Failed processing the room avatar for the send message intent, using a placeholder.")
                    addPlacehoder()
                }
            } else {
                addPlacehoder()
            }
        } else {
            addPlacehoder()
        }
        
        let interaction = INInteraction(intent: sendMessageIntent, response: nil)
        
        do {
            try await interaction.donate()
        } catch {
            MXLog.error("Failed donating send message intent with error: \(error)")
        }
    }
}

private extension TimelineController {
    /// Media repo thumbnails are scaled, not cropped, so they keep the source's aspect
    /// ratio. The share sheet's conversation suggestions stretch the donated image to fill
    /// their circle, so centre-crop it to a square first.
    static func squareAvatarImageData(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        
        if image.size.width == image.size.height {
            return data
        }
        
        let format = UIGraphicsImageRendererFormat()
        // UIImage(data:) decodes at scale 1; pin the renderer to that so the
        // output isn't silently multiplied by the device's screen scale.
        format.scale = image.scale
        
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            .pngData { _ in
                // Round the offsets to pixel boundaries so the crop is a straight
                // copy rather than resampling (and softening) the whole image.
                image.draw(at: CGPoint(x: ((side - image.size.width) / 2).rounded(),
                                       y: ((side - image.size.height) / 2).rounded()))
            }
    }
}

private nonisolated extension TimelineItemProxy {
    var isItemCollapsible: Bool {
        if case let .event(eventItem) = self {
            switch eventItem.content {
            case .profileChange, .roomMembership, .state:
                return true
            default:
                return false
            }
        }
        
        return false
    }
}

private extension TimelineItemProviderProtocol {
    func containsEvent(_ eventID: String) -> Bool {
        itemProxies.contains { item in
            guard case let .event(eventItem) = item else { return false }
            return eventItem.id.eventID == eventID
        }
    }
}
