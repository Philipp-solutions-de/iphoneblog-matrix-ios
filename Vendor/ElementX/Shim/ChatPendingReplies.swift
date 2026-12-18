import Combine
import Foundation
import MatrixRustSDK

/// **A reply shows the moment it is sent, in threads too.** The SDK's thread-focused timeline
/// (matrix-rust-sdk 26.11.12, `TimelineFocus.thread`) shows no local echo: a reply appeared only
/// once the server had it, about 20 s late on a busy server (measured 2026-11-29 against the test
/// server: local echo never, the event 0.2 s after the send; the room's live timeline echoes).
/// Upstream tracks threads in matrix-org/matrix-rust-sdk#4869 and has no issue for this yet;
/// once a release echoes in threads, this goes.
///
/// So ChatKit keeps its own book of the replies sent in a thread, from the send until the
/// thread's timeline holds the real event: `TimelineProxy.sendMessage` writes the reply, the
/// room's send queue says which transaction and then which event it became, or that it failed;
/// `TimelineController` shows each open reply as the room's local echo would ("sending", then
/// sent or "failed" with Erneut senden), and drops it in the same rebuild that brings the
/// event, so it never shows twice and never jumps. The book is per thread, not per screen: a
/// reply still sending is there again when the thread is reopened.

/// One reply on its way.
nonisolated struct PendingReply: Equatable, Identifiable {
    enum State: Equatable { case sending, sent(eventID: String), failed }

    let id: String
    let roomID: String
    let threadRootID: String
    let body: String
    let html: String?
    let createdAt: Date
    var transactionID: String?
    var state: State = .sending
    /// The message a quote-reply quotes (issue 430); its row shows the quote while it sends.
    var quotedEventID: String?

    var eventID: String? {
        if case .sent(let eventID) = state { return eventID }
        return nil
    }
}

/// The pure part, a value: what the send queue says, applied in order. Tested in AppTests
/// (ChatPendingRepliesTests).
nonisolated struct PendingReplyBook: Equatable {
    private(set) var replies: [PendingReply] = []

    /// A reply was just handed to the SDK.
    mutating func add(_ reply: PendingReply) { replies.append(reply) }

    /// The room's send queue took a new local event. Its queue sends in order, so the oldest
    /// reply of that room still without a transaction is the one.
    mutating func noteLocal(roomID: String, transactionID: String) {
        guard !replies.contains(where: { $0.transactionID == transactionID }),
              let index = replies.firstIndex(where: { $0.roomID == roomID && $0.transactionID == nil }) else { return }
        replies[index].transactionID = transactionID
    }

    mutating func noteSent(transactionID: String, eventID: String) {
        guard let index = replies.firstIndex(where: { $0.transactionID == transactionID }) else { return }
        replies[index].state = .sent(eventID: eventID)
    }

    mutating func noteFailed(transactionID: String) {
        guard let index = replies.firstIndex(where: { $0.transactionID == transactionID }) else { return }
        replies[index].state = .failed
    }

    /// Sent again after a failure: back to sending.
    mutating func noteRetry(transactionID: String) {
        guard let index = replies.firstIndex(where: { $0.transactionID == transactionID }) else { return }
        replies[index].state = .sending
    }

    mutating func remove(transactionID: String) { replies.removeAll { $0.transactionID == transactionID } }
    mutating func remove(id: String) { replies.removeAll { $0.id == id } }
    /// Deleted: the redaction strips the reply's thread relation, so the thread's timeline never
    /// brings the event that would take it off the book, and the reopened thread showed the
    /// deleted reply again, with its text (phlp, #bugs 2026-12-04).
    mutating func remove(eventID: String) { replies.removeAll { $0.eventID == eventID } }

    /// The replies a thread's screen shows now. Any whose event the timeline already holds is
    /// done and leaves the book: from here the real event is the row.
    /// One of your own messages the thread's timeline holds: its event, text and time.
    struct OwnMessage: Equatable {
        let eventID: String
        let body: String
        let date: Date
    }

    /// The replies a thread's screen shows now. Any whose event the timeline already holds is
    /// done and leaves the book: from here the real event is the row. The event often comes
    /// before the send queue names it (sync is quicker than the send's answer), so a reply also
    /// leaves when the thread holds one of your messages with its text, sent at or after it and
    /// not already another reply's: both stood there for a moment and the list jumped (Alex O.'s
    /// recording, 2026-12-05).
    mutating func open(roomID: String, threadRootID: String, timelineEventIDs: Set<String>,
                       ownMessages: [OwnMessage] = []) -> [PendingReply] {
        var claimed = Set<String>()
        replies.removeAll { reply in
            guard reply.roomID == roomID, reply.threadRootID == threadRootID,
                  let eventID = reply.eventID, timelineEventIDs.contains(eventID) else { return false }
            claimed.insert(eventID)
            return true
        }
        var arrived = Set<String>()
        for reply in replies.sorted(by: { $0.createdAt < $1.createdAt })
        where reply.roomID == roomID && reply.threadRootID == threadRootID && reply.state != .failed {
            let text = ComposerText.plainBody(reply.body).trimmingCharacters(in: .whitespacesAndNewlines)
            // Its own event if the queue named one, else the first unclaimed match in time.
            let match = ownMessages.first { message in
                !claimed.contains(message.eventID)
                    && (reply.eventID.map { $0 == message.eventID }
                        ?? (message.body.trimmingCharacters(in: .whitespacesAndNewlines) == text
                            && message.date >= reply.createdAt.addingTimeInterval(-10)))
            }
            if let match {
                claimed.insert(match.eventID)
                arrived.insert(reply.id)
            }
        }
        replies.removeAll { arrived.contains($0.id) }
        return replies.filter { $0.roomID == roomID && $0.threadRootID == threadRootID }
    }

    /// The replies to draw, given the transactions the timeline already shows as its own local
    /// echo: a reply whose transaction the SDK draws stays in the book (the real event still
    /// ends it) but gets no second row. The SDK's thread timeline started drawing local echoes,
    /// and for a moment both stood under the new message (Alex O., 2026-12-10, ios#342).
    static func drawn(_ replies: [PendingReply], echoedTransactions: Set<String>) -> [PendingReply] {
        replies.filter { reply in reply.transactionID.map { !echoedTransactions.contains($0) } ?? true }
    }

    /// Sent replies whose thread was never opened again are let go after a while.
    mutating func forgetSent(before date: Date) {
        replies.removeAll { $0.eventID != nil && $0.createdAt < date }
    }
}

/// The book for the session, fed by the send queue, with the SDK's handles for Erneut senden.
@MainActor
final class ChatPendingReplies {
    static let shared = ChatPendingReplies()

    private(set) var book = PendingReplyBook()
    /// A room whose open replies changed; its thread screens rebuild their rows.
    let changes = PassthroughSubject<String, Never>()
    private var handles: [String: SendHandle] = [:]
    private var queueHandle: TaskHandle?

    /// Listens to every room's send queue, for this session's account (ChatKitSession): a new
    /// account starts an empty book.
    func start(client: ClientProtocol) async {
        queueHandle?.cancel()
        book = PendingReplyBook()
        handles = [:]
        queueHandle = try? await client.subscribeToSendQueueUpdates(listener: QueueListener { [weak self] roomID, update in
            Task { @MainActor in self?.apply(roomID: roomID, update: update) }
        })
    }

    func add(roomID: String, threadRootID: String, body: String, html: String?, quotedEventID: String? = nil) -> String {
        let id = UUID().uuidString
        book.add(PendingReply(id: id, roomID: roomID, threadRootID: threadRootID, body: body, html: html, createdAt: .now,
                              quotedEventID: quotedEventID))
        changes.send(roomID)
        return id
    }

    /// The SDK's handle for the newest reply of that thread with that text and none yet: the
    /// one just sent (TimelineProxy.sendMessage), kept for Erneut senden and Entfernen.
    func attachLatest(_ handle: SendHandle, threadRootID: String, body: String) {
        guard let reply = book.replies.last(where: { $0.threadRootID == threadRootID && $0.body == body && handles[$0.id] == nil }) else { return }
        handles[reply.id] = handle
    }

    /// The send failed before the queue took it: the reply goes, as the composer keeps nothing.
    func discard(id: String) {
        guard let roomID = book.replies.first(where: { $0.id == id })?.roomID else { return }
        book.remove(id: id)
        handles[id] = nil
        changes.send(roomID)
    }

    func open(roomID: String, threadRootID: String, timelineEventIDs: Set<String>,
              ownMessages: [PendingReplyBook.OwnMessage] = []) -> [PendingReply] {
        book.forgetSent(before: Date.now.addingTimeInterval(-120))
        return book.open(roomID: roomID, threadRootID: threadRootID, timelineEventIDs: timelineEventIDs, ownMessages: ownMessages)
    }

    /// A message was deleted (TimelineProxy.redact): a reply of ours with that event or
    /// transaction leaves the book at once.
    func forget(eventID: String? = nil, transactionID: String? = nil) {
        guard let reply = book.replies.first(where: { ($0.eventID != nil && $0.eventID == eventID) || ($0.transactionID != nil && $0.transactionID == transactionID) })
        else { return }
        if let eventID { book.remove(eventID: eventID) }
        if let transactionID { book.remove(transactionID: transactionID) }
        handles[reply.id] = nil
        changes.send(reply.roomID)
    }

    func reply(transactionID: String) -> PendingReply? { book.replies.first { $0.transactionID == transactionID } }

    /// Erneut senden.
    func retry(transactionID: String) async {
        guard let reply = reply(transactionID: transactionID), let handle = handles[reply.id] else { return }
        book.noteRetry(transactionID: transactionID)
        changes.send(reply.roomID)
        do {
            try await handle.tryResend()
        } catch {
            book.noteFailed(transactionID: transactionID)
            changes.send(reply.roomID)
        }
    }

    /// Entfernen: the queued event is dropped and the row goes.
    func abort(transactionID: String) async {
        guard let reply = reply(transactionID: transactionID) else { return }
        if let handle = handles[reply.id] { _ = try? await handle.abort(reason: nil) }
        handles[reply.id] = nil
        book.remove(transactionID: transactionID)
        changes.send(reply.roomID)
    }

    func apply(roomID: String, update: RoomSendQueueUpdate) {
        switch update {
        case .newLocalEvent(let transactionID):
            book.noteLocal(roomID: roomID, transactionID: transactionID)
        case .sentEvent(let transactionID, let eventID):
            book.noteSent(transactionID: transactionID, eventID: eventID)
        case .sendError(let transactionID, _, _):
            book.noteFailed(transactionID: transactionID)
        case .retryEvent(let transactionID):
            book.noteRetry(transactionID: transactionID)
        case .cancelledLocalEvent(let transactionID):
            if let id = reply(transactionID: transactionID)?.id { handles[id] = nil }
            book.remove(transactionID: transactionID)
        case .replacedLocalEvent, .mediaUpload:
            return
        }
        changes.send(roomID)
    }
}

private final class QueueListener: SendQueueRoomUpdateListener, @unchecked Sendable {
    let onUpdate: (String, RoomSendQueueUpdate) -> Void
    init(_ onUpdate: @escaping (String, RoomSendQueueUpdate) -> Void) { self.onUpdate = onUpdate }
    func onUpdate(roomId: String, update: RoomSendQueueUpdate) { onUpdate(roomId, update) }
}
