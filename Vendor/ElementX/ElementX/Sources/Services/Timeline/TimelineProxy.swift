//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import MatrixRustSDK

final class TimelineProxy: TimelineProxyProtocol {
    private let timeline: Timeline
    
    private var backPaginationStateObservationToken: TaskHandle?
    private var fullyReadEventIDObservationToken: TaskHandle?
    
    private let fullyReadEventIDSubject = PassthroughSubject<String?, Never>()
    
    var fullyReadEventID: String? {
        timeline.fullyReadEventId()
    }
    
    var fullyReadEventIDPublisher: AnyPublisher<String?, Never> {
        fullyReadEventIDSubject.eraseToAnyPublisher()
    }
    
    // The default values shouldn't matter here as they will be updated when calling subscribeToPagination
    // but empirically we randomly see the timeline start virtual item when we shouldn't.
    // We believe there's a race condition between the default values the status publisher
    // so we're going to default the backwards one to .idle. Worst case it's going to do
    // one extra back pagination.
    private let backPaginationStateSubject = CurrentValueSubject<PaginationState, Never>(.idle)
    private let forwardPaginationStateSubject = CurrentValueSubject<PaginationState, Never>(.endReached)
    
    private let kind: TimelineKind
    /// iphoneblog: for the posting notice (Shim/ChatPostingNotice); nil where nothing is sent.
    private let roomID: String?
    
    /// iphoneblog: how often a thread's "start reached" was taken back because its root was
    /// missing (`isFalseThreadStart`); a few times at most, so a thread whose root never comes
    /// does not page forever.
    private var falseThreadStarts = 0
    /// iphoneblog: whether the thread's root was among the posts loaded (`checkThreadStart`).
    private var hadThreadRoot = false
    
    private var innerTimelineItemProvider: TimelineItemProviderProtocol!
    var timelineItemProvider: TimelineItemProviderProtocol {
        missingReplies ?? innerTimelineItemProvider
    }
    
    /// iphoneblog: a thread's replies the SDK's own copy lacks, among its items (Shim/ChatMissingReplies, hub#203).
    var missingReplies: ChatMissingReplies?
    
    /// iphoneblog: loads the posts again that the SDK forgot when the block list changed (`refill`).
    private var refilling: Task<Void, Never>?
    private var ownItemProvider: TimelineItemProvider? { innerTimelineItemProvider as? TimelineItemProvider }
    
    deinit {
        backPaginationStatusContinuation.finish()
        backPaginationStateObservationToken?.cancel()
        fullyReadEventIDObservationToken?.cancel()
        refilling?.cancel()
    }
    
    /// Bridge from the SDK's synchronous callback into Swift Concurrency. Yielding is safe from any
    /// thread; a single long-lived `for await` consumer (set up in `init`) applies the status updates
    /// on the main actor in FIFO order.
    private let backPaginationStatusContinuation: AsyncStream<PaginationStatus>.Continuation
    
    init(timeline: Timeline, kind: TimelineKind, roomID: String? = nil) {
        self.timeline = timeline
        self.kind = kind
        self.roomID = roomID
        
        let (backPaginationStatusStream, backPaginationStatusContinuation) = AsyncStream<PaginationStatus>.makeStream()
        self.backPaginationStatusContinuation = backPaginationStatusContinuation
        
        Task { [weak self] in
            for await status in backPaginationStatusStream {
                switch status {
                case .idle(let hitStartOfTimeline):
                    self?.backPaginationStateSubject.send(hitStartOfTimeline ? .endReached : .idle)
                case .paginating:
                    self?.backPaginationStateSubject.send(.paginating)
                }
            }
        }
    }
    
    func subscribeForUpdates() async {
        guard innerTimelineItemProvider == nil else {
            MXLog.warning("Timeline already subscribed for updates")
            return
        }
        
        let paginationStatePublisher = backPaginationStateSubject
            .combineLatest(forwardPaginationStateSubject)
            .map { TimelinePaginationState(backward: $0.0, forward: $0.1) }
            .eraseToAnyPublisher()
        
        await subscribeToPagination()
        
        fullyReadEventIDObservationToken = timeline.subscribeToFullyReadEventId(listener: SDKListener.onMainActor { [weak self] eventID in
            self?.fullyReadEventIDSubject.send(eventID)
        })
        
        let provider = TimelineItemProvider(timeline: timeline, kind: kind, paginationStatePublisher: paginationStatePublisher)
        
        innerTimelineItemProvider = provider
        
        provider.onEmptied = { [weak self] in self?.refill() } // iphoneblog
        provider.onChanged = { [weak self] in self?.checkThreadStart() } // iphoneblog
        
        Task {
            await timeline.fetchMembers()
        }
    }
    
    /// iphoneblog: the SDK forgot this timeline's posts (Shim/ChatRefill). As many as the list had are asked for
    /// again: one that ends early, or whose start and end still count as reached, would never ask itself.
    private func refill() {
        falseThreadStarts = 0
        if kind != .live { backPaginationStateSubject.send(.idle) }
        if kind == .detached { forwardPaginationStateSubject.send(.idle) }
        guard refilling == nil else { return }
        MXLog.info("The timeline was emptied; asking for its posts again")
        refilling = Task { [weak self] in
            var failures = 0, emptyPages = 0
            while let self, let provider = ownItemProvider, provider.refill.isHolding, provider.watchers > 0, !Task.isCancelled {
                let refill = provider.refill, count = refill.loaded.count, isBack = refill.lacksOlder
                switch await page(isBack ? .backwards : .forwards, size: UInt16(min(max(refill.count, 20), 100))) {
                case .failure:
                    failures += 1
                    try? await Task.sleep(for: .seconds(min(2 * failures, 30)))
                case .success(let isAtEnd):
                    failures = 0
                    // The answer is here; its rows are in a moment.
                    for _ in 0..<25 where refill.isHolding && refill.loaded.count == count { try? await Task.sleep(for: .milliseconds(20)) }
                    guard refill.loaded.count == count else { emptyPages = 0; continue }
                    emptyPages += 1
                    if isAtEnd, refill.hasPosts || emptyPages > 2 {
                        provider.refillReached(start: isBack)
                        emptyPages = 0
                    } else if emptyPages > 10 {
                        provider.refillReached(start: nil)
                    }
                }
            }
            guard let self, !Task.isCancelled else { return }
            if let provider = ownItemProvider, provider.refill.isHolding { provider.refillReached(start: nil) }
            refilling = nil
        }
    }
    
    /// - Returns: whether there is no more in this direction.
    private func page(_ direction: PaginationDirection, size: UInt16) async -> Result<Bool, TimelineProxyError> {
        if kind == .live {
            do { return try await .success(timeline.paginateBackwards(numEvents: size)) } catch { return .failure(.sdkError(error)) }
        }
        let subject = direction == .backwards ? backPaginationStateSubject : forwardPaginationStateSubject
        // The list asks too, when the reader is near its end.
        while subject.value == .paginating, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        return await focussedPaginate(direction, requestSize: size).map { subject.value == .endReached }
    }
    
    func fetchDetails(for eventID: String) {
        if let other = missingReplies?.timeline(holding: .eventID(eventID)) { return other.fetchDetails(for: eventID) } // iphoneblog
        Task {
            do {
                MXLog.info("Fetching event details for \(eventID)")
                try await self.timeline.fetchDetailsForEvent(eventId: eventID)
                MXLog.info("Finished fetching event details for eventID: \(eventID)")
            } catch {
                MXLog.error("Failed fetching event details for eventID: \(eventID) with error: \(error)")
            }
        }
    }
    
    func messageEventContent(for timelineItemID: TimelineItemIdentifier) async -> RoomMessageEventContentWithoutRelation? {
        guard let content = timelineItemProvider.itemProxies.firstEventTimelineItem(matching: timelineItemID)?.content,
              case let .msgLike(messageLikeContent) = content,
              case let .message(messageContent) = messageLikeContent.kind else {
            return nil
        }
        
        do {
            return try contentWithoutRelationFromMessage(message: messageContent)
        } catch {
            MXLog.error("Failed retrieving message event content for timelineItemID=\(timelineItemID)")
            return nil
        }
    }
    
    func paginateBackwards(requestSize: UInt16) async -> Result<Void, TimelineProxyError> {
        // We can't subscribe to back pagination on detached timelines and as live timelines
        // can be shared between multiple instances of the same room on the stack, it is
        // safer to still use the subscription logic for back pagination when live.
        switch kind {
        case .live:
            return await paginateBackwardsOnLive(requestSize: requestSize)
        case .detached, .media, .thread:
            return await focussedPaginate(.backwards, requestSize: requestSize)
        case .pinned:
            return .success(())
        }
    }
    
    func paginateForwards(requestSize: UInt16) async -> Result<Void, TimelineProxyError> {
        guard kind != .pinned else {
            return .success(())
        }
        return await focussedPaginate(.forwards, requestSize: requestSize)
    }
    
    /// Paginate backwards using the subscription from Rust to drive the pagination state.
    private func paginateBackwardsOnLive(requestSize: UInt16) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Paginating backwards")
        ChatOpenTrace.mark("paginate \(requestSize) start") // iphoneblog: room-open timing
        
        do {
            let _ = try await timeline.paginateBackwards(numEvents: requestSize)
            MXLog.info("Finished paginating backwards")
            ChatOpenTrace.mark("paginate end") // iphoneblog
            
            return .success(())
        } catch {
            MXLog.error("Failed paginating backwards with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    /// Paginate forward or backwards using our own logic to drive the pagination state as the
    /// Rust subscription isn't allowed on focussed/detached timelines.
    private func focussedPaginate(_ direction: PaginationDirection, requestSize: UInt16) async -> Result<Void, TimelineProxyError> {
        let subject = switch direction {
        case .backwards: backPaginationStateSubject
        case .forwards: forwardPaginationStateSubject
        }
        
        // This extra check is necessary as detached timelines don't support subscribing to pagination status.
        guard subject.value == .idle else {
            return .success(())
        }
        
        MXLog.info("Paginating \(direction.rawValue)")
        subject.send(.paginating)
        
        do {
            let timelineEndReached = switch direction {
            case .backwards: try await timeline.paginateBackwards(numEvents: requestSize)
            case .forwards: try await timeline.paginateForwards(numEvents: requestSize)
            }
            MXLog.info("Finished paginating \(direction.rawValue)")
            
            if timelineEndReached, direction == .backwards, isFalseThreadStart() {
                // iphoneblog: not the start yet; the next page asks the server (isFalseThreadStart).
                MXLog.warning("Thread start reached without its root; paginating again")
                subject.send(.idle)
                return .success(())
            }
            subject.send(timelineEndReached ? .endReached : .idle)
            return .success(())
        } catch {
            MXLog.error("Failed paginating \(direction.rawValue) with error: \(error)")
            subject.send(.idle)
            return .failure(.sdkError(error))
        }
    }
    
    /// iphoneblog: a thread starts with its root, so "start reached" without the root is wrong.
    /// The SDK says so when a page back loads an older chunk of the thread from its disk cache
    /// and that chunk has no chunk before it (matrix-rust-sdk 139b466,
    /// event_cache/caches/thread/pagination.rs, `reached_start = new_first_chunk.previous.is_none()`),
    /// though the chunk holds only replies that came by sync. It happens after a few launches,
    /// once the cache has several such chunks: the Diskussion then showed its newest one or two
    /// replies and never more (RichMessagesUITests.testDiscussionShowsRichMessages on CI,
    /// 2026-11-28 to 12-01). Taken back as idle, the next page finds nothing older on disk, sees
    /// no root and asks the server from the thread's end, which brings the rest.
    private func isFalseThreadStart() -> Bool {
        guard case .thread(let rootEventID) = kind, falseThreadStarts < 5, !isLoaded(rootEventID) else { return false }
        falseThreadStarts += 1
        return true
    }
    
    /// iphoneblog: "start reached" holds only while the thread's root is loaded. After a sync that left a gap
    /// (the app was away for a few minutes) the SDK drops all of an open thread but what came after the gap, and
    /// tells nobody that its start is gone: the list never asked again, and the thread stayed empty, or as short
    /// as its newest replies (hub#142). A post on its way stays through it, so a `clear` need not come.
    private func checkThreadStart() {
        guard case .thread(let rootEventID) = kind else { return }
        let hasRoot = isLoaded(rootEventID)
        defer { hadThreadRoot = hasRoot }
        guard hadThreadRoot, !hasRoot else { return }
        falseThreadStarts = 0
        guard backPaginationStateSubject.value == .endReached else { return }
        MXLog.info("The thread's start is no longer loaded; it can be asked for again")
        backPaginationStateSubject.send(.idle)
    }
    
    private func isLoaded(_ eventID: String) -> Bool {
        ownItemProvider?.refill.loaded.contains { item in
            if case .event(let event) = item { event.id.eventID == eventID } else { false }
        } ?? false
    }
    
    func retryDecryption(sessionIDs: [String]?) {
        let sessionIDs = sessionIDs ?? []
        
        MXLog.info("Retrying decryption for sessionIDs: \(sessionIDs)")
        
        timeline.retryDecryption(sessionIds: sessionIDs)
        MXLog.info("Finished retrying decryption for sessionID: \(sessionIDs)")
    }
    
    func edit(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, newContent: EditedContent) async -> Result<Void, TimelineProxyError> {
        if let other = missingReplies?.timeline(holding: eventOrTransactionID) { return await other.edit(eventOrTransactionID, newContent: newContent) } // iphoneblog
        do {
            try await timeline.edit(eventOrTransactionId: eventOrTransactionID.rustValue, newContent: newContent)
            
            MXLog.info("Finished editing timeline item: \(eventOrTransactionID)")
            
            return .success(())
        } catch {
            MXLog.error("Failed editing timeline item: \(eventOrTransactionID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func redact(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, reason: String?) async -> Result<Void, TimelineProxyError> {
        if let other = missingReplies?.timeline(holding: eventOrTransactionID) { return await other.redact(eventOrTransactionID, reason: reason) } // iphoneblog
        MXLog.info("Redacting timeline item: \(eventOrTransactionID)")
        
        do {
            // iphoneblog: remembered, because the SDK can forget it in a thread (ios#577).
            var deleted: String?
            if case .eventID(let eventID) = eventOrTransactionID { deleted = eventID }
            try await ChatDeletedReplies.delete(deleted) {
                try await timeline.redactEvent(eventOrTransactionId: eventOrTransactionID.rustValue, reason: reason)
            }
            
            // iphoneblog: the app hears of the deleted event: a Blog thread's public file still
            // holds it for up to a minute (ios#476). A message still being sent has no event yet.
            if case .eventID(let eventID) = eventOrTransactionID {
                await MainActor.run {
                    NotificationCenter.default.post(name: ChatKitEvents.messageDeleted, object: nil, userInfo: ["eventID": eventID])
                }
            }
            
            MXLog.info("Redacted timeline item: \(eventOrTransactionID)")
            
            return .success(())
        } catch {
            MXLog.error("Failed redacting timeline item: \(eventOrTransactionID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func retrySend(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, target: SendTarget) async -> Result<Bool, TimelineProxyError> {
        MXLog.info("Retrying \(target) send on timeline item: \(eventOrTransactionID)")
        
        do {
            let hadPendingSend = try await timeline.retrySend(itemId: eventOrTransactionID.rustValue, target: target)
            
            MXLog.info("Retried \(target) send on timeline item: \(eventOrTransactionID), had one pending: \(hadPendingSend)")
            
            return .success(hadPendingSend)
        } catch {
            MXLog.error("Failed retrying \(target) send on timeline item: \(eventOrTransactionID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func abortSend(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, target: SendTarget) async -> Result<Bool, TimelineProxyError> {
        MXLog.info("Aborting \(target) send on timeline item: \(eventOrTransactionID)")
        
        do {
            let hadPendingSend = try await timeline.abortSend(itemId: eventOrTransactionID.rustValue, target: target)
            
            MXLog.info("Aborted \(target) send on timeline item: \(eventOrTransactionID), had one pending: \(hadPendingSend)")
            
            return .success(hadPendingSend)
        } catch {
            MXLog.error("Failed aborting \(target) send on timeline item: \(eventOrTransactionID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func getLoadedReplyDetails(eventID: String) async -> Result<InReplyToDetails, TimelineProxyError> {
        do {
            return try await .success(timeline.loadReplyDetails(eventIdStr: eventID))
        } catch {
            MXLog.error("Failed getting reply details for event \(eventID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func pin(eventID: String) async -> Result<Bool, TimelineProxyError> {
        do {
            return try await .success(timeline.pinEvent(eventId: eventID))
        } catch {
            MXLog.error("Failed to pin the event \(eventID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func unpin(eventID: String) async -> Result<Bool, TimelineProxyError> {
        do {
            return try await .success(timeline.unpinEvent(eventId: eventID))
        } catch {
            MXLog.error("Failed to unpin the event \(eventID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    // MARK: - Sending
    
    func sendAudio(url: URL,
                   audioInfo: AudioInfo,
                   caption: String?,
                   requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        MXLog.info("Sending audio")
        
        do {
            let handle = try timeline.sendAttachment(params: .init(source: .file(filename: url.path(percentEncoded: false)),
                                                                   caption: ComposerText.caption(caption)?.body,
                                                                   formattedCaption: ComposerText.caption(caption)?.html.map { FormattedBody(format: .html, body: $0) },
                                                                   mentions: ComposerText.caption(caption).flatMap { $0.userIDs.isEmpty ? nil : Mentions(userIds: $0.userIDs, room: false) },
                                                                   inReplyTo: nil),
                                                     attachment: .audio(audioInfo: audioInfo))
            
            requestHandle(handle)
            
            try await handle.join()
            MXLog.info("Finished sending audio")
        } catch {
            MXLog.error("Failed sending audio with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendFile(url: URL,
                  fileInfo: FileInfo,
                  caption: String?,
                  requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        MXLog.info("Sending file")
        
        do {
            let handle = try timeline.sendAttachment(params: .init(source: .file(filename: url.path(percentEncoded: false)),
                                                                   caption: ComposerText.caption(caption)?.body,
                                                                   formattedCaption: ComposerText.caption(caption)?.html.map { FormattedBody(format: .html, body: $0) },
                                                                   mentions: ComposerText.caption(caption).flatMap { $0.userIDs.isEmpty ? nil : Mentions(userIds: $0.userIDs, room: false) },
                                                                   inReplyTo: nil),
                                                     attachment: .file(fileInfo: fileInfo))
            
            requestHandle(handle)
            
            try await handle.join()
            MXLog.info("Finished sending file")
        } catch {
            MXLog.error("Failed sending file with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendImage(url: URL,
                   thumbnailURL: URL,
                   imageInfo: ImageInfo,
                   caption: String?,
                   requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        MXLog.info("Sending image")
        
        do {
            let handle = try timeline.sendAttachment(params: .init(source: .file(filename: url.path(percentEncoded: false)),
                                                                   caption: ComposerText.caption(caption)?.body,
                                                                   formattedCaption: ComposerText.caption(caption)?.html.map { FormattedBody(format: .html, body: $0) },
                                                                   mentions: ComposerText.caption(caption).flatMap { $0.userIDs.isEmpty ? nil : Mentions(userIds: $0.userIDs, room: false) },
                                                                   inReplyTo: nil),
                                                     attachment: .image(imageInfo: imageInfo, thumbnailSource: .file(filename: thumbnailURL.path(percentEncoded: false))))
            
            requestHandle(handle)
            
            try await handle.join()
            MXLog.info("Finished sending image")
        } catch {
            MXLog.error("Failed sending image with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendLocation(body: String,
                      geoURI: GeoURI,
                      description: String?,
                      zoomLevel: UInt8?,
                      assetType: AssetType?) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Sending location")
        
        do {
            try await timeline.sendLocation(body: body,
                                            geoUri: geoURI.string,
                                            description: description,
                                            zoomLevel: zoomLevel,
                                            assetType: assetType,
                                            repliedToEventId: nil)
            
            MXLog.info("Finished sending location")
        } catch {
            MXLog.error("Failed sending location with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendVideo(url: URL,
                   thumbnailURL: URL,
                   videoInfo: VideoInfo,
                   caption: String?,
                   requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        MXLog.info("Sending video")
        
        do {
            let handle = try timeline.sendAttachment(params: .init(source: .file(filename: url.path(percentEncoded: false)),
                                                                   caption: ComposerText.caption(caption)?.body,
                                                                   formattedCaption: ComposerText.caption(caption)?.html.map { FormattedBody(format: .html, body: $0) },
                                                                   mentions: ComposerText.caption(caption).flatMap { $0.userIDs.isEmpty ? nil : Mentions(userIds: $0.userIDs, room: false) },
                                                                   inReplyTo: nil),
                                                     attachment: .video(videoInfo: videoInfo, thumbnailSource: .file(filename: thumbnailURL.path(percentEncoded: false))))
            
            requestHandle(handle)
            
            try await handle.join()
            MXLog.info("Finished sending video")
        } catch {
            MXLog.error("Failed sending video with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendGallery(itemInfos: [GalleryItemInfo],
                     caption: String?,
                     inReplyToEventID: String?) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        MXLog.info("Sending gallery with \(itemInfos.count) items")
        
        do {
            let handle = try timeline.sendGallery(params: .init(caption: ComposerText.caption(caption)?.body,
                                                                formattedCaption: ComposerText.caption(caption)?.html.map { FormattedBody(format: .html, body: $0) },
                                                                mentions: ComposerText.caption(caption).flatMap { $0.userIDs.isEmpty ? nil : Mentions(userIds: $0.userIDs, room: false) },
                                                                inReplyTo: inReplyToEventID),
                                                  itemInfos: itemInfos)
            try await handle.join()
            MXLog.info("Finished sending gallery")
        } catch {
            MXLog.error("Failed sending gallery with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendVoiceMessage(url: URL,
                          audioInfo: AudioInfo,
                          waveform: [Float],
                          inReplyToEventID: String?,
                          requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        MXLog.info("Sending voice message")
        
        do {
            let handle = try timeline.sendAttachment(params: .init(source: .file(filename: url.path(percentEncoded: false)),
                                                                   caption: nil,
                                                                   formattedCaption: nil,
                                                                   mentions: nil,
                                                                   inReplyTo: inReplyToEventID),
                                                     attachment: .voice(audioInfo: audioInfo, waveform: waveform))
            
            requestHandle(handle)
            
            try await handle.join()
            MXLog.info("Finished sending voice message")
        } catch {
            MXLog.error("Failed sending vocie message with error: \(error)")
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    /// Send a message within a room. If `inReplyToEventID` is specified then it will be sent as a reply
    /// to that particular message. This works for both normal and threaded timelines with the relation and
    /// fallback logic being handled SDK side based on the timeline instance focus mode.
    func sendMessage(_ message: String,
                     html: String?,
                     inReplyToEventID: String? = nil,
                     intentionalMentions: IntentionalMentions) async -> Result<Void, TimelineProxyError> {
        // iphoneblog: the posting notice before someone's first post (Shim/ChatPostingNotice).
        guard await ChatPostingNotice.shared.ensureAcknowledged(in: roomID) else { return .failure(.sdkError(CancellationError())) }
        if let inReplyToEventID {
            MXLog.info("Sending reply to eventID: \(inReplyToEventID)")
        } else {
            MXLog.info("Sending message")
        }
        
        let messageContent = buildMessageContentFor(message,
                                                    html: html,
                                                    intentionalMentions: intentionalMentions.toRustMentions())
        
        do {
            if let inReplyToEventID {
                _ = try await timeline.sendReply(msg: messageContent, eventId: inReplyToEventID)
                MXLog.info("Finished sending reply to eventID: \(inReplyToEventID)")
            } else {
                _ = try await timeline.send(msg: messageContent)
                MXLog.info("Finished sending message")
            }
        } catch {
            if let inReplyToEventID {
                MXLog.error("Failed sending reply to eventID: \(inReplyToEventID) with error: \(error)")
            } else {
                MXLog.error("Failed sending message with error: \(error)")
            }
            
            return .failure(.sdkError(error))
        }
        
        return .success(())
    }
    
    func sendMessageEventContent(_ messageContent: RoomMessageEventContentWithoutRelation) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Sending message content")
        
        do {
            _ = try await timeline.send(msg: messageContent)
        } catch {
            MXLog.error("Failed sending message with error: \(error)")
        }
        
        MXLog.info("Finished sending message content")
        
        return .success(())
    }
    
    func sendReadReceipt(for eventID: String, type: ReceiptType) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Sending read receipt for eventID: \(eventID)")
        
        do {
            try await timeline.sendReadReceipt(receiptType: type, eventId: eventID)
            MXLog.info("Finished sending read receipt for eventID: \(eventID)")
            return .success(())
        } catch {
            MXLog.error("Failed sending read receipt for eventID: \(eventID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func markAsRead(receiptType: ReceiptType) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Marking as \(receiptType)")
        
        do {
            try await timeline.markAsRead(receiptType: receiptType)
            MXLog.info("Finished marking as read")
            return .success(())
        } catch {
            MXLog.error("Failed marking as \(receiptType) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func toggleReaction(_ reaction: String, to eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID) async -> Result<Void, TimelineProxyError> {
        if let other = missingReplies?.timeline(holding: eventOrTransactionID) { return await other.toggleReaction(reaction, to: eventOrTransactionID) } // iphoneblog
        MXLog.info("Toggling reaction \(reaction) for event: \(eventOrTransactionID)")
        
        do {
            _ = try await timeline.toggleReaction(itemId: eventOrTransactionID.rustValue, key: reaction)
            MXLog.info("Finished toggling reaction for event: \(eventOrTransactionID)")
            return .success(())
        } catch {
            MXLog.error("Failed toggling reaction for event: \(eventOrTransactionID)")
            return .failure(.sdkError(error))
        }
    }
    
    // MARK: - Polls
    
    func createPoll(question: String, answers: [String], maxSelections: Int,
                    pollKind: Poll.Kind) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Creating poll")
        
        do {
            try await timeline.createPoll(question: question,
                                          answers: answers,
                                          maxSelections: UInt8(max(1, min(maxSelections, answers.count))),
                                          pollKind: .init(pollKind: pollKind))
            
            MXLog.info("Finished creating poll")
            
            return .success(())
        } catch {
            MXLog.error("Failed creating poll with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func editPoll(original eventID: String,
                  question: String,
                  answers: [String],
                  maxSelections: Int,
                  pollKind: Poll.Kind) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Editing poll with eventID: \(eventID)")
        
        do {
            let originalEvent = try await timeline.getEventTimelineItemByEventId(eventId: eventID)
            
            try await timeline.edit(eventOrTransactionId: originalEvent.eventOrTransactionId,
                                    newContent: .pollStart(pollData: .init(question: question,
                                                                           answers: answers,
                                                                           maxSelections: UInt8(max(1, min(maxSelections, answers.count))),
                                                                           pollKind: .init(pollKind: pollKind))))
            
            MXLog.info("Finished editing poll with eventID: \(eventID)")
            
            return .success(())
        } catch {
            MXLog.error("Failed editing poll with eventID: \(eventID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func endPoll(pollStartID: String, text: String) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Ending poll with eventID: \(pollStartID)")
        
        do {
            try await timeline.endPoll(pollStartEventId: pollStartID, text: text)
            
            MXLog.info("Finished ending poll with eventID: \(pollStartID)")
            
            return .success(())
        } catch {
            MXLog.error("Failed ending poll with eventID: \(pollStartID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func sendPollResponse(pollStartID: String, answers: [String]) async -> Result<Void, TimelineProxyError> {
        MXLog.info("Sending response for poll with eventID: \(pollStartID)")
        
        do {
            try await timeline.sendPollResponse(pollStartEventId: pollStartID, answers: answers)
            
            MXLog.info("Finished sending response for poll with eventID: \(pollStartID)")
            
            return .success(())
        } catch {
            MXLog.error("Failed sending response for poll with eventID: \(pollStartID) with error: \(error)")
            return .failure(.sdkError(error))
        }
    }
    
    func buildMessageContentFor(_ message: String,
                                html: String?,
                                intentionalMentions: Mentions) -> RoomMessageEventContentWithoutRelation {
        let emoteSlashCommand = "/me "
        let isEmote: Bool = message.starts(with: emoteSlashCommand)
        
        let content: RoomMessageEventContentWithoutRelation
        if isEmote {
            let emoteMessage = String(message.dropFirst(emoteSlashCommand.count))
            
            var emoteHtml: String?
            if let html {
                emoteHtml = String(html.dropFirst(emoteSlashCommand.count))
            }
            content = buildEmoteMessageContentFor(emoteMessage, html: emoteHtml)
        } else {
            // iphoneblog: a mention goes as plain text in `body`, its link only in formatted_body
            // (Shim/ComposerText.swift).
            if let html {
                content = messageEventContentFromHtml(body: ComposerText.plainBody(message), htmlBody: html)
            } else if ComposerText.hasMention(message) {
                content = messageEventContentFromHtml(body: ComposerText.plainBody(message), htmlBody: ComposerText.html(message))
            } else {
                content = messageEventContentFromMarkdown(md: message)
            }
        }
        return content.withMentions(mentions: intentionalMentions)
    }
    
    // MARK: - Private
    
    private func buildEmoteMessageContentFor(_ message: String, html: String?) -> RoomMessageEventContentWithoutRelation {
        if let html {
            return messageEventContentFromHtmlAsEmote(body: message, htmlBody: html)
        } else {
            return messageEventContentFromMarkdownAsEmote(md: message)
        }
    }
    
    private func subscribeToPagination() async {
        switch kind {
        case .live:
            let backPaginationListener = SDKListener<PaginationStatus> { [backPaginationStatusContinuation] status in
                backPaginationStatusContinuation.yield(status)
            }
            
            do {
                backPaginationStateObservationToken = try await timeline.subscribeToBackPaginationStatus(listener: backPaginationListener)
            } catch {
                MXLog.error("Failed to subscribe to back pagination status with error: \(error)")
            }
            forwardPaginationStateSubject.send(.endReached)
        case .detached, .thread:
            // Detached timelines don't support observation, set the initial state ourself.
            backPaginationStateSubject.send(.idle)
            forwardPaginationStateSubject.send(.idle)
        case .media(let presentation):
            backPaginationStateSubject.send(presentation == .pinnedEventsScreen ? .endReached : .idle)
            forwardPaginationStateSubject.send(presentation == .roomScreenDetached ? .idle : .endReached)
        case .pinned:
            backPaginationStateSubject.send(.endReached)
            forwardPaginationStateSubject.send(.endReached)
        }
    }
}

private extension MatrixRustSDK.PollKind {
    init(pollKind: Poll.Kind) {
        switch pollKind {
        case .disclosed:
            self = .disclosed
        case .undisclosed:
            self = .undisclosed
        }
    }
}

extension Array where Element == TimelineItemProxy {
    /// The event matching the given identifier, found by the event itself as that is the only part of
    /// the identifier that can be compared across timelines. Identifiers that don't represent an event
    /// fall back to the unique ID.
    func firstEventTimelineItem(matching id: TimelineItemIdentifier) -> EventTimelineItem? {
        let eventTimelineItems = compactMap { item -> EventTimelineItemProxy? in
            guard case let .event(eventTimelineItem) = item else { return nil }
            return eventTimelineItem
        }
        
        guard let eventOrTransactionID = id.eventOrTransactionID else {
            return eventTimelineItems.first { $0.id.uniqueID == id.uniqueID }?.item
        }
        
        return eventTimelineItems.first { $0.id.eventOrTransactionID == eventOrTransactionID }?.item
    }
}
