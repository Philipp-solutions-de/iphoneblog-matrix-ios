import Combine
import Foundation
import MatrixRustSDK
import OSLog

/// One room's or one thread's timeline for our own views, on the SDK's `Timeline`
/// (matrix-sdk-ui): it holds the items, loads older ones, sends, reacts and sends the read
/// receipts. One per room or thread, kept by `OwnChatScreens` while the screen may come back.
@MainActor
final class OwnTimeline: ObservableObject {
    let roomID: String
    /// Set for a thread: the timeline is focused on it and sends into it.
    let threadRootEventID: String?

    /// Oldest first, as the SDK keeps them.
    @Published private(set) var items: [OwnTimelineItem] = []
    @Published private(set) var isReady = false
    @Published private(set) var failed = false
    @Published private(set) var isLoadingOlder = false
    /// The room's (or thread's) first event is loaded; scrolling up loads nothing more.
    @Published private(set) var reachedStart = false
    /// The message to scroll to and mark (a search hit, a link), by event ID.
    @Published private(set) var focusedEventID: String?
    /// Counts up when the view should go to the newest message: after the reader sent one.
    @Published private(set) var scrollToNewest = 0
    /// Antworten or Bearbeiten, picked in a message's menu, for the composer.
    @Published private(set) var composerIntent: OwnComposerIntent?

    private weak var host: ChatHost?
    private var timeline: Timeline?
    private var listenerHandle: TaskHandle?
    private var paginationHandle: TaskHandle?
    private var updates: Task<Void, Never>?
    /// A focus asked for before the event was loaded: older pages load until it shows.
    private var pendingFocus: String?
    /// Replies whose original was asked for already, once each.
    private var requestedDetails: Set<String> = []
    /// The newest event this timeline sent a read receipt for, and the newest seen this visit.
    private var lastReceipt: String?
    private var seenThisVisit: String?
    private let log = Logger(subsystem: Brand.bundleID, category: "ownchat")

    init(roomID: String, threadRootEventID: String?, host: ChatHost) {
        self.roomID = roomID
        self.threadRootEventID = threadRootEventID
        self.host = host
    }

    // MARK: Start and stop

    func start() async {
        guard timeline == nil, let host else { return }
        do {
            guard let room = try host.client.getRoom(roomId: roomID) else { throw OwnTimelineError.noRoom }
            let focus: TimelineFocus = threadRootEventID.map { .thread(rootEventId: $0) } ?? .live(hideThreadedEvents: true)
            let timeline = try await room.timelineWithConfiguration(configuration: TimelineConfiguration(
                focus: focus, filter: .all, internalIdPrefix: nil, dateDividerMode: .daily,
                trackReadReceipts: .disabled, reportUtds: false))
            self.timeline = timeline
            listen(to: timeline, ownUserID: host.userID)
            paginationHandle = try? await timeline.subscribeToBackPaginationStatus(listener: PaginationListener { [weak self] status in
                Task { @MainActor in self?.paginationChanged(status) }
            })
        } catch {
            log.error("timeline for \(self.roomID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            failed = true
        }
    }

    /// The SDK's diffs arrive on its thread, in order; one stream keeps that order onto the main
    /// actor, and the items are mapped before they get there.
    private func listen(to timeline: Timeline, ownUserID: String) {
        let (stream, continuation) = AsyncStream.makeStream(of: [OwnTimelineDiff<OwnTimelineItem>].self)
        updates = Task { [weak self] in
            for await diffs in stream {
                guard let self else { return }
                self.apply(diffs)
            }
        }
        Task {
            listenerHandle = await timeline.addListener(listener: DiffListener { diffs in
                continuation.yield(diffs.map { OwnTimelineDiff($0, ownUserID: ownUserID) })
            })
        }
    }

    func stop() {
        listenerHandle?.cancel()
        paginationHandle?.cancel()
        updates?.cancel()
        listenerHandle = nil
        paginationHandle = nil
        updates = nil
        timeline = nil
        requestedDetails = []
    }

    deinit {
        listenerHandle?.cancel()
        paginationHandle?.cancel()
        updates?.cancel()
    }

    func apply(_ diffs: [OwnTimelineDiff<OwnTimelineItem>]) {
        var next = items
        for diff in diffs { next.apply(diff) }
        items = next
        isReady = true
        if let pendingFocus { focus(eventID: pendingFocus) }
    }

    private func paginationChanged(_ status: PaginationStatus) {
        switch status {
        case .idle(let hitStart):
            isLoadingOlder = false
            reachedStart = hitStart
        case .paginating:
            isLoadingOlder = true
        }
    }

    // MARK: Older messages

    /// Loads an older page; the view asks when the reader nears the top.
    func loadOlder() async {
        guard let timeline, !isLoadingOlder, !reachedStart else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            reachedStart = try await timeline.paginateBackwards(numEvents: 30)
        } catch {
            log.error("older messages failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Focus

    /// Scrolls to a message and marks it. An event not loaded yet loads older pages until it
    /// shows or the start is reached (up to 20 pages); an event focus timeline comes later.
    func focus(eventID: String) {
        if items.contains(where: { $0.message?.eventID == eventID }) {
            pendingFocus = nil
            focusedEventID = eventID
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                if self?.focusedEventID == eventID { self?.focusedEventID = nil }
            }
            return
        }
        let first = pendingFocus == nil
        pendingFocus = eventID
        guard first else { return }
        Task { [weak self] in
            for _ in 0..<20 {
                guard let self, self.pendingFocus == eventID, !self.reachedStart else { return }
                if self.timeline == nil { try? await Task.sleep(for: .milliseconds(300)); continue }
                await self.loadOlder()
            }
            self?.pendingFocus = nil
        }
    }

    // MARK: Sending

    /// Sends text as markdown, as the composer in "one" does. The local echo shows at once with
    /// its send state; the view goes to the newest message. Mentions, replies and edits come
    /// with two-composer (`send(_ content:)` is the seam).
    func send(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        send(messageEventContentFromMarkdown(md: trimmed))
    }

    /// Sends prepared content into this room or thread (a thread-focused timeline adds the
    /// thread relation itself).
    func send(_ content: RoomMessageEventContentWithoutRelation) {
        guard let timeline else { return }
        scrollToNewest += 1
        Task {
            do { _ = try await timeline.send(msg: content) } catch {
                log.error("send failed: \(error.localizedDescription, privacy: .public)")
                host?.showMessage("Die Nachricht ließ sich nicht senden.")
            }
        }
    }

    /// The SDK's timeline, read-only: the composer's MediaSender sends pictures through the same
    /// one (no second timeline per room).
    var sdkTimeline: Timeline? { timeline }

    /// The composer's one send path: the built content goes out plain, or as the reply or edit
    /// `composerIntent` names; the intent is used up either way.
    func submit(_ content: RoomMessageEventContentWithoutRelation) {
        let intent = composerIntent
        composerIntent = nil
        guard let timeline else { return }
        guard let intent, !intent.eventID.isEmpty else { send(content); return }
        switch intent.kind {
        case .reply:
            scrollToNewest += 1
            Task {
                do { _ = try await timeline.sendReply(msg: content, eventId: intent.eventID) } catch {
                    log.error("reply failed: \(error.localizedDescription, privacy: .public)")
                    host?.showMessage("Die Antwort ließ sich nicht senden.")
                }
            }
        case .edit:
            Task {
                do {
                    try await timeline.edit(eventOrTransactionId: .eventId(eventId: intent.eventID),
                                            newContent: .roomMessage(content: content))
                } catch {
                    log.error("edit failed: \(error.localizedDescription, privacy: .public)")
                    host?.showMessage("Die Änderung ließ sich nicht speichern.")
                }
            }
        }
    }

    /// Text typed in the composer, as markdown, through `submit(_:)`.
    func submit(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        submit(messageEventContentFromMarkdown(md: trimmed))
    }

    /// Every way into a thread from our rows: the thread card, a tap on a message, the menu's
    /// "Im Thread antworten". The one line to switch to two-threads' `OwnChatScreens.openThread`.
    static func openThread(_ rootEventID: String, in timeline: OwnTimeline, host: ChatHost) {
        host.openThread(roomID: timeline.roomID, rootEventID: rootEventID)
    }

    /// Antworten or Bearbeiten from a message's menu.
    func compose(_ kind: OwnComposerIntent.Kind, to message: OwnMessage) {
        guard message.eventID != nil else { return }
        if kind == .edit, !message.canBeEdited { return }
        composerIntent = OwnComposerIntent(kind: kind, message: message)
    }

    /// The composer's ✕.
    func cancelComposerIntent() {
        composerIntent = nil
    }

    /// Löschen, after the reader confirmed it: the message is redacted for everyone.
    func delete(_ message: OwnMessage) {
        guard let timeline, let itemID = message.itemID, message.canBeDeleted else { return }
        if composerIntent?.eventID == message.eventID { composerIntent = nil }
        Task {
            do { try await timeline.redactEvent(eventOrTransactionId: itemID, reason: nil) } catch {
                log.error("delete failed: \(error.localizedDescription, privacy: .public)")
                host?.showMessage("Die Nachricht ließ sich nicht löschen.")
            }
        }
    }

    /// A reply whose original the timeline does not hold yet: ask the SDK once; the item
    /// updates through the diffs when it comes.
    func loadReplyDetails(for message: OwnMessage) {
        guard let timeline, let eventID = message.eventID, message.reply?.state == .loading,
              requestedDetails.insert(eventID).inserted else { return }
        Task { try? await timeline.fetchDetailsForEvent(eventId: eventID) }
    }

    /// A failed message, tapped: try again.
    func retry(_ message: OwnMessage) {
        guard let timeline, let itemID = message.itemID else { return }
        Task { _ = try? await timeline.retrySend(itemId: itemID, target: .event) }
    }

    func toggleReaction(_ key: String, on message: OwnMessage) {
        guard let timeline, let itemID = message.itemID else { return }
        Task {
            do { _ = try await timeline.toggleReaction(itemId: itemID, key: key) } catch {
                log.error("reaction failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Read receipts

    /// The newest message on screen, from the view. When this timeline is the screen on top, the
    /// receipt goes out ("read up to here") and the app hears of it (`ChatHost.didSee`), as in
    /// "one". Never backwards within a visit.
    func showed(newestEventID eventID: String) {
        guard let timeline, let host, eventID != lastReceipt,
              host.isOnScreen(roomID: roomID, threadRootEventID: threadRootEventID) else { return }
        if let last = lastReceipt, let lastIndex = index(of: last), let newIndex = index(of: eventID), newIndex <= lastIndex { return }
        lastReceipt = eventID
        seenThisVisit = eventID
        Task { [roomID, threadRootEventID, weak host] in
            do {
                try await timeline.sendReadReceipt(receiptType: .read, eventId: eventID)
                host?.didSee(roomID: roomID, threadRootEventID: threadRootEventID, eventID: eventID, isPrivate: false)
            } catch {
                Logger(subsystem: Brand.bundleID, category: "ownchat").error("receipt failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The reader left the room: "Neu" (m.fully_read) moves to the newest message seen on this
    /// visit, never backwards, as the room screen in "one" does on leaving.
    func left() {
        defer { seenThisVisit = nil; lastReceipt = nil }
        guard threadRootEventID == nil, let timeline, let host, let seen = seenThisVisit,
              let seenIndex = index(of: seen) else { return }
        Task { [roomID] in
            if let room = try? host.client.getRoom(roomId: roomID),
               let current = try? await room.roomInfo().fullyReadEventId,
               let currentIndex = await MainActor.run(body: { self.index(of: current) }),
               currentIndex >= seenIndex { return }
            try? await timeline.sendReadReceipt(receiptType: .fullyRead, eventId: seen)
        }
    }

    private func index(of eventID: String) -> Int? {
        items.lastIndex { $0.message?.eventID == eventID }
    }
}

enum OwnTimelineError: Error { case noRoom }

private final class DiffListener: TimelineListener {
    private let handler: @Sendable ([TimelineDiff]) -> Void
    init(_ handler: @escaping @Sendable ([TimelineDiff]) -> Void) { self.handler = handler }
    func onUpdate(diff: [TimelineDiff]) { handler(diff) }
}

private final class PaginationListener: PaginationStatusListener {
    private let handler: @Sendable (PaginationStatus) -> Void
    init(_ handler: @escaping @Sendable (PaginationStatus) -> Void) { self.handler = handler }
    func onUpdate(status: PaginationStatus) { handler(status) }
}
