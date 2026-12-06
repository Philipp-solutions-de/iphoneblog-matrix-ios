// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// Sends one prepared attachment through an SDK timeline, with progress and cancel.
//
// The SDK's send queue does the upload: the local echo shows at once and the queue retries
// when the network comes back. Progress comes from that echo's send state (the session turns
// it on with `client.enableSendQueueUploadProgress(enable: true)`); MediaSender listens to the
// timeline and follows the echo whose file name it sent. Without that report the progress
// stays nil (indeterminate) until the send is done.

import Combine
import Foundation
import MatrixRustSDK

@MainActor
final class MediaSender: ObservableObject {
    enum State: Equatable {
        case idle
        /// Uploading; the fraction is nil until the SDK reports one.
        case sending(Double?)
        case sent
        case failed(String)
        case cancelled
    }

    @Published private(set) var state: State = .idle

    /// The upload's fraction, 0...1, nil while unknown. Ends at 1 once sent.
    var progress: AnyPublisher<Double?, Never> {
        $state.compactMap { state -> Double?? in
            switch state {
            case .sending(let fraction): fraction
            case .sent: 1
            default: nil
            }
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    private var handle: SendAttachmentJoinHandle?
    private var listener: TaskHandle?
    private var echoSeen = false
    private var echoTransactionID: String?
    private weak var timeline: Timeline?

    init() {}

    /// Sends `prepared` with `caption` on `timeline` and returns once it is sent.
    /// Cancelling the calling task does not stop the upload (the SDK's send queue goes on, and
    /// so does `state`); only `cancel()` stops it.
    /// - Parameter inThread: the thread root, when `timeline` is the room's live timeline and the
    ///   attachment belongs in that thread. Leave it nil on a thread's own timeline
    ///   (`TimelineFocus.thread`): the SDK relates it there itself.
    func send(_ prepared: PreparedMedia, caption: String?, on timeline: Timeline, inThread: String? = nil) async throws {
        guard beginSending() else { throw MediaSenderError.busy }
        let caption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        let params = UploadParameters(source: .file(filename: prepared.fileURL.path),
                                      caption: caption?.isEmpty == false ? caption : nil,
                                      formattedCaption: nil, mentions: nil, inReplyTo: nil,
                                      extraContentJson: inThread.map(Self.threadRelationJSON))
        let (events, continuation) = AsyncStream.makeStream(of: EchoEvent.self)
        echoSeen = false
        echoTransactionID = nil
        self.timeline = timeline
        listener = await timeline.addListener(listener: EchoProgressListener(fileName: prepared.fileName, events: continuation))
        // The echo's events arrive while the upload runs.
        let follow = Task { @MainActor [weak self] in
            for await event in events {
                guard let self, case .sending = self.state else { return }
                switch event {
                case .seen(let id): self.echoSeen = true; self.echoTransactionID = id
                case .progress(let fraction): self.state = .sending(fraction)
                case .sent: self.state = .sent
                case .failed(let reason): self.state = .failed(reason)
                }
            }
        }
        defer {
            follow.cancel()
            continuation.finish()
            stopListening()
        }
        do {
            let handle = try timeline.sendAttachment(params: params, attachment: Self.attachment(for: prepared))
            self.handle = handle
            try await handle.join()
            // `join` may return once the send queue holds the attachment: wait for the echo to
            // be sent. If no echo of ours showed up within 5 s, the join is the end; a seen echo
            // gets 15 minutes, after which the queue goes on alone.
            let deadline = Date.now.addingTimeInterval(5)
            let cap = Date.now.addingTimeInterval(15 * 60)
            while case .sending = state, echoSeen ? Date.now < cap : Date.now < deadline {
                // Unstructured, so a cancelled caller does not end the wait (see above).
                await Task.detached { try? await Task.sleep(for: .milliseconds(100)) }.value
            }
        } catch {
            if case .sending = state { state = .failed(error.localizedDescription) }
            throw error
        }
        switch state {
        case .failed(let reason): throw MediaSenderError.failed(reason)
        case .cancelled: throw CancellationError()
        default: state = .sent
        }
    }

    /// Marks the start of a send; false while one is already under way, so the same sender
    /// never puts a second attachment into the queue before the first is through.
    func beginSending() -> Bool {
        if case .sending = state { return false }
        state = .sending(nil)
        return true
    }

    /// Stops the upload: the join handle, and the local echo once the send queue holds it.
    /// `send` then throws `CancellationError`.
    func cancel() {
        handle?.cancel()
        state = .cancelled
        if let id = echoTransactionID, let timeline {
            Task { try? await timeline.redactEvent(eventOrTransactionId: .transactionId(transactionId: id), reason: nil) }
        }
        stopListening()
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
    }

    /// What the SDK needs to know about the attachment.
    nonisolated static func attachment(for prepared: PreparedMedia) -> AttachmentKind {
        let thumbnailInfo = prepared.thumbnail.map {
            ThumbnailInfo(height: UInt64($0.height), width: UInt64($0.width), mimetype: $0.mimeType, size: UInt64($0.size))
        }
        let thumbnailSource = prepared.thumbnail.map { UploadSource.file(filename: $0.fileURL.path) }
        switch prepared.kind {
        case .image:
            return .image(imageInfo: ImageInfo(height: prepared.height.map(UInt64.init), width: prepared.width.map(UInt64.init),
                                               mimetype: prepared.mimeType, size: UInt64(prepared.size),
                                               thumbnailInfo: thumbnailInfo, thumbnailSource: nil,
                                               blurhash: prepared.blurhash, isAnimated: prepared.isAnimated),
                          thumbnailSource: thumbnailSource)
        case .video:
            return .video(videoInfo: VideoInfo(duration: prepared.duration, height: prepared.height.map(UInt64.init),
                                               width: prepared.width.map(UInt64.init), mimetype: prepared.mimeType,
                                               size: UInt64(prepared.size), thumbnailInfo: thumbnailInfo, thumbnailSource: nil,
                                               blurhash: prepared.blurhash, circle: false),
                          thumbnailSource: thumbnailSource)
        case .file:
            return .file(fileInfo: FileInfo(mimetype: prepared.mimeType, size: UInt64(prepared.size),
                                            thumbnailInfo: nil, thumbnailSource: nil))
        }
    }

    /// `m.relates_to` for a thread (MSC3440), with the fallback reply to the root for clients
    /// without threads.
    nonisolated static func threadRelationJSON(root: String) -> String {
        let relation: [String: Any] = [
            "m.relates_to": [
                "rel_type": "m.thread",
                "event_id": root,
                "is_falling_back": true,
                "m.in_reply_to": ["event_id": root]
            ]
        ]
        let data = (try? JSONSerialization.data(withJSONObject: relation, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

enum MediaSenderError: Error, LocalizedError {
    case failed(String)
    /// `send` was called while this sender was still sending.
    case busy

    var errorDescription: String? {
        switch self {
        case .failed(let reason): "Senden fehlgeschlagen: \(reason)"
        case .busy: "Es wird schon gesendet."
        }
    }
}

/// What the timeline says about our upload's local echo.
enum EchoEvent: Sendable {
    case seen(transactionID: String)
    case progress(Double)
    case sent
    case failed(String)
}

/// Watches a timeline for the local echo of one upload and reports on it.
/// It locks onto the first echo, not yet sent, whose media file has our file name.
private final class EchoProgressListener: TimelineListener, @unchecked Sendable {
    private let fileName: String
    private let events: AsyncStream<EchoEvent>.Continuation
    private let lock = NSLock()
    private var transactionID: String?

    init(fileName: String, events: AsyncStream<EchoEvent>.Continuation) {
        self.fileName = fileName
        self.events = events
    }

    func onUpdate(diff: [TimelineDiff]) {
        for change in diff {
            switch change {
            case .append(let values), .reset(let values): values.forEach(inspect)
            case .pushBack(let value), .pushFront(let value), .insert(_, let value), .set(_, let value): inspect(value)
            default: break
            }
        }
    }

    private func inspect(_ item: TimelineItem) {
        guard let event = item.asEvent(), let state = event.localSendState else { return }
        lock.lock()
        defer { lock.unlock() }
        if let transactionID {
            // A sent echo keeps its transaction ID until the remote event replaces it.
            guard case .transactionId(let id) = event.eventOrTransactionId, id == transactionID else {
                if case .sent = state, Self.fileName(of: event.content) == fileName, case .eventId = event.eventOrTransactionId {
                    events.yield(.sent)
                }
                return
            }
        } else {
            guard case .transactionId(let id) = event.eventOrTransactionId, case .notSentYet = state,
                  Self.fileName(of: event.content) == fileName else { return }
            transactionID = id
            events.yield(.seen(transactionID: id))
        }
        switch state {
        case .notSentYet(let progress):
            if let progress, progress.progress.total > 0 {
                events.yield(.progress(min(1, Double(progress.progress.current) / Double(progress.progress.total))))
            }
        case .sent:
            events.yield(.sent)
        case .sendingFailed(let error, let isRecoverable):
            // A recoverable failure is retried by the queue: keep waiting.
            if !isRecoverable { events.yield(.failed(String(describing: error))) }
        }
    }

    static func fileName(of content: TimelineItemContent) -> String? {
        guard case .msgLike(let like) = content, case .message(let message) = like.kind else { return nil }
        switch message.msgType {
        case .image(let image): return image.filename
        case .video(let video): return video.filename
        case .file(let file): return file.filename
        default: return nil
        }
    }
}

#endif
