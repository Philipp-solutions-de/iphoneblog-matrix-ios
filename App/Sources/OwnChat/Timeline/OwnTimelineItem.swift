import Foundation
import MatrixRustSDK

/// One entry of a timeline as our own views draw it: a plain value, made from the SDK's
/// `TimelineItem` once, off the main thread (`OwnTimelineItem.make`). Its `id` is the SDK's
/// unique ID, not the event ID, so a local echo keeps its identity (and its cell) when the
/// server's echo turns it into a sent event.
struct OwnTimelineItem: Identifiable, Equatable {
    let id: String
    var kind: Kind

    enum Kind: Equatable {
        case message(OwnMessage)
        /// A quiet line for an event that is not a message. Unused while "one" hides them all.
        case state(String)
        /// An event the rows leave out, as "one" does: membership, name, topic, avatar and the
        /// room's other settings (the bot runs the rooms).
        case hidden
        case dateSeparator(Date)
        /// The reader's own read marker. Not drawn, as in "one".
        case readMarker
        /// The room's first event is loaded: nothing older exists.
        case timelineStart
    }

    var message: OwnMessage? {
        if case .message(let message) = kind { return message }
        return nil
    }
}

/// A message, with everything its row draws.
struct OwnMessage: Equatable {
    var eventID: String?
    /// Set while the message is a local echo: it names the send queue's entry.
    var transactionID: String?
    var senderID: String
    var senderName: String?
    var isOwn: Bool
    var date: Date
    var content: OwnMessageContent
    var isEdited: Bool
    var reactions: [OwnReaction]
    var sendState: OwnSendState
    /// The thread this message replies in (nil for a message of the room's own timeline).
    var threadRootEventID: String?
    /// The thread this message starts, when it has replies.
    var thread: OwnThreadLine?
    /// The message this one answers, quoted above it.
    var reply: OwnReplyQuote?

    /// Replies in the thread this message starts; 0 when it starts none.
    var threadReplies: Int { thread?.replies ?? 0 }

    /// What the SDK's send, retry, edit and reaction calls take.
    var itemID: EventOrTransactionId? {
        if let transactionID, eventID == nil { return .transactionId(transactionId: transactionID) }
        if let eventID { return .eventId(eventId: eventID) }
        return nil
    }

    /// A sent message from someone: it can be answered and reacted to.
    var canBeAnswered: Bool { eventID != nil && content != .deleted }
    /// One's own text, sent: "Bearbeiten".
    var canBeEdited: Bool { isOwn && eventID != nil && content.isText }
    /// One's own message, not already deleted: "Löschen".
    var canBeDeleted: Bool { isOwn && content != .deleted && itemID != nil }
}

enum OwnMessageContent: Equatable {
    /// m.text, m.notice and m.emote: the text as drawn and the plain body (copy, edit, quote).
    case text(OwnText, style: TextStyle)
    /// A picture, GIF, video or sticker.
    case media(OwnMedia)
    /// A file or a voice message: a line that opens it.
    case file(OwnFile)
    /// A shared place: a line that opens Apple Maps (as "one" does, Shim/LeftOut.swift).
    case location(description: String, url: URL?)
    /// A poll: its question, read-only (polls are left out in "one" too).
    case poll(String)
    /// A deleted (redacted) message.
    case deleted
    /// Anything else: a quiet line.
    case unsupported(String)

    enum TextStyle: Equatable { case normal, notice, emote }

    var isText: Bool {
        if case .text = self { return true }
        return false
    }

    /// One line of the message: a quote above a reply, the thread line, the composer's bar.
    var preview: String {
        switch self {
        case .text(let text, _): text.plain
        case .media(let media): media.caption?.plain ?? (media.kind == .video ? "Video" : "Bild")
        case .file(let file): file.caption?.plain ?? file.filename
        case .location(let description, _): description.isEmpty ? "Standort" : description
        case .poll(let question): "Umfrage: \(question)"
        case .deleted: "Nachricht gelöscht"
        case .unsupported(let what): what
        }
    }
}

/// A text as drawn (`rich`) and as typed (`plain`).
struct OwnText: Equatable {
    var rich: AttributedString
    var plain: String
}

struct OwnMedia: Equatable {
    enum Kind: Equatable { case image, video, sticker }
    var kind: Kind
    var source: MediaSource
    var thumbnail: MediaSource?
    var filename: String
    var mimeType: String?
    var width: Int?
    var height: Int?
    var isAnimated: Bool
    var duration: TimeInterval?
    var size: UInt64?
    var caption: OwnText?

    static func == (a: OwnMedia, b: OwnMedia) -> Bool {
        a.kind == b.kind && a.source.url() == b.source.url() && a.thumbnail?.url() == b.thumbnail?.url()
            && a.filename == b.filename && a.mimeType == b.mimeType && a.width == b.width && a.height == b.height
            && a.isAnimated == b.isAnimated && a.duration == b.duration && a.size == b.size && a.caption == b.caption
    }
}

struct OwnFile: Equatable {
    var source: MediaSource
    var filename: String
    var mimeType: String?
    var size: UInt64?
    var isAudio: Bool
    var caption: OwnText?

    static func == (a: OwnFile, b: OwnFile) -> Bool {
        a.source.url() == b.source.url() && a.filename == b.filename && a.mimeType == b.mimeType
            && a.size == b.size && a.isAudio == b.isAudio && a.caption == b.caption
    }
}

/// The message a reply answers, as far as the timeline knows it.
struct OwnReplyQuote: Equatable {
    var eventID: String
    var state: State

    enum State: Equatable {
        /// Not loaded yet; the timeline asks the SDK for it.
        case loading
        case ready(senderID: String, senderName: String?, preview: String, isMedia: Bool)
        /// Deleted or out of reach.
        case unavailable
    }
}

/// The line under a thread's first message: how many replies, who answered last and when.
struct OwnThreadLine: Equatable {
    var replies: Int
    var lastSenderID: String?
    var lastSenderName: String?
    var lastPreview: String?
    var lastDate: Date?
}

struct OwnReaction: Equatable, Identifiable {
    var key: String
    var count: Int
    /// The reader reacted with this key.
    var isMine: Bool
    var id: String { key }
}

enum OwnSendState: Equatable {
    case sent
    case sending
    /// A tap sends it again.
    case failed
}

// MARK: - From the SDK

extension OwnTimelineItem {
    /// Our value for the SDK's item.
    nonisolated static func make(_ item: TimelineItem, ownUserID: String) -> OwnTimelineItem {
        let id = item.uniqueId().id
        if let virtual = item.asVirtual() {
            switch virtual {
            case .dateDivider(let ts): return OwnTimelineItem(id: id, kind: .dateSeparator(date(ts)))
            case .readMarker: return OwnTimelineItem(id: id, kind: .readMarker)
            case .timelineStart: return OwnTimelineItem(id: id, kind: .timelineStart)
            }
        }
        guard let event = item.asEvent() else { return OwnTimelineItem(id: id, kind: .hidden) }
        return OwnTimelineItem(id: id, kind: kind(event, ownUserID: ownUserID))
    }

    nonisolated static func date(_ ts: Timestamp) -> Date {
        Date(timeIntervalSince1970: TimeInterval(ts) / 1000)
    }

    private nonisolated static func kind(_ event: EventTimelineItem, ownUserID: String) -> Kind {
        guard case .msgLike(let like) = event.content else { return .hidden }
        var eventID: String?, transactionID: String?
        switch event.eventOrTransactionId {
        case .eventId(let id): eventID = id
        case .transactionId(let id): transactionID = id
        }
        let (content, edited) = Self.content(like.kind, me: ownUserID)
        let state: OwnSendState
        switch event.localSendState {
        case .sendingFailed?: state = .failed
        case .notSentYet?: state = .sending
        case .sent?, nil: state = .sent
        }
        return .message(OwnMessage(
            eventID: eventID, transactionID: transactionID, senderID: event.sender, senderName: name(event.senderProfile),
            isOwn: event.isOwn, date: date(event.timestamp), content: content, isEdited: edited,
            reactions: event.reactions.map { reaction in
                OwnReaction(key: reaction.key, count: reaction.senders.count,
                            isMine: reaction.senders.contains { $0.senderId == ownUserID })
            },
            sendState: state, threadRootEventID: like.threadRoot,
            thread: like.threadSummary.flatMap { threadLine($0, me: ownUserID) },
            reply: like.inReplyTo.map { replyQuote($0, me: ownUserID) }))
    }

    nonisolated static func name(_ profile: ProfileDetails) -> String? {
        if case .ready(let displayName, _, _, _, _) = profile { return displayName }
        return nil
    }

    nonisolated static func content(_ kind: MsgLikeKind, me: String) -> (OwnMessageContent, edited: Bool) {
        switch kind {
        case .message(let message):
            return (messageContent(message.msgType, me: me), message.isEdited)
        case .sticker(let body, let info, let source):
            return (.media(OwnMedia(kind: .sticker, source: source, thumbnail: info.thumbnailSource, filename: body,
                                    mimeType: info.mimetype, width: info.width.map(Int.init), height: info.height.map(Int.init),
                                    isAnimated: info.isAnimated ?? false, duration: nil, size: info.size, caption: nil)), false)
        case .poll(let question, _, _, _, _, _, _):
            return (.poll(question), false)
        case .redacted:
            return (.deleted, false)
        case .unableToDecrypt:
            return (.unsupported("Verschlüsselte Nachricht"), false)
        case .other, .liveLocation:
            return (.unsupported("Nachricht"), false)
        }
    }

    nonisolated static func messageContent(_ type: MessageType, me: String) -> OwnMessageContent {
        switch type {
        case .text(let text): return .text(Self.text(text.body, text.formatted, me: me), style: .normal)
        case .notice(let notice): return .text(Self.text(notice.body, notice.formatted, me: me), style: .notice)
        case .emote(let emote): return .text(Self.text(emote.body, emote.formatted, me: me), style: .emote)
        case .image(let image):
            return .media(OwnMedia(kind: .image, source: image.source, thumbnail: image.info?.thumbnailSource,
                                   filename: image.filename, mimeType: image.info?.mimetype,
                                   width: image.info?.width.map(Int.init), height: image.info?.height.map(Int.init),
                                   isAnimated: image.info?.isAnimated ?? false, duration: nil, size: image.info?.size,
                                   caption: caption(image.caption, image.formattedCaption, me: me)))
        case .video(let video):
            return .media(OwnMedia(kind: .video, source: video.source, thumbnail: video.info?.thumbnailSource,
                                   filename: video.filename, mimeType: video.info?.mimetype,
                                   width: video.info?.width.map(Int.init), height: video.info?.height.map(Int.init),
                                   isAnimated: false, duration: video.info?.duration, size: video.info?.size,
                                   caption: caption(video.caption, video.formattedCaption, me: me)))
        case .file(let file):
            return .file(OwnFile(source: file.source, filename: file.filename, mimeType: file.info?.mimetype,
                                 size: file.info?.size, isAudio: false,
                                 caption: caption(file.caption, file.formattedCaption, me: me)))
        case .audio(let audio):
            return .file(OwnFile(source: audio.source, filename: audio.filename, mimeType: audio.info?.mimetype,
                                 size: audio.info?.size, isAudio: true,
                                 caption: caption(audio.caption, audio.formattedCaption, me: me)))
        case .location(let location):
            return .location(description: location.description ?? location.body, url: mapsURL(location.geoUri))
        case .gallery(let gallery):
            return .text(Self.text(gallery.body, gallery.formatted, me: me), style: .normal)
        case .other(_, let body):
            return .text(Self.text(body, nil, me: me), style: .normal)
        }
    }

    /// The formatted body when there is one in HTML, else the plain body.
    nonisolated static func text(_ body: String, _ formatted: FormattedBody?, me: String) -> OwnText {
        let plain = OwnRichText.stripReplyFallback(body)
        if let formatted, formatted.format == .html {
            let rich = OwnRichText.html(formatted.body, me: me)
            if !rich.characters.isEmpty { return OwnText(rich: rich, plain: plain) }
        }
        return OwnText(rich: OwnRichText.plain(body), plain: plain)
    }

    private nonisolated static func caption(_ caption: String?, _ formatted: FormattedBody?, me: String) -> OwnText? {
        guard let caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text(caption, formatted, me: me)
    }

    /// `geo:52.52,13.40;u=10` as an Apple Maps link.
    nonisolated static func mapsURL(_ geoURI: String) -> URL? {
        guard geoURI.hasPrefix("geo:") else { return nil }
        let coordinates = geoURI.dropFirst(4).prefix { $0 != ";" && $0 != "?" }
        let parts = coordinates.split(separator: ",")
        guard parts.count >= 2, Double(parts[0]) != nil, Double(parts[1]) != nil else { return nil }
        return URL(string: "https://maps.apple.com/?ll=\(parts[0]),\(parts[1])")
    }

    nonisolated static func replyQuote(_ details: InReplyToDetails, me: String) -> OwnReplyQuote {
        let eventID = details.eventId()
        switch details.event() {
        case .ready(let content, let sender, let profile, _, _):
            guard case .msgLike(let like) = content else { return OwnReplyQuote(eventID: eventID, state: .unavailable) }
            let (body, _) = Self.content(like.kind, me: me)
            if body == .deleted { return OwnReplyQuote(eventID: eventID, state: .unavailable) }
            let isMedia: Bool
            if case .media = body { isMedia = true } else { isMedia = false }
            return OwnReplyQuote(eventID: eventID, state: .ready(senderID: sender, senderName: name(profile),
                                                                 preview: body.preview, isMedia: isMedia))
        case .pending, .unavailable:
            return OwnReplyQuote(eventID: eventID, state: .loading)
        case .error:
            return OwnReplyQuote(eventID: eventID, state: .unavailable)
        }
    }

    nonisolated static func threadLine(_ summary: ThreadSummary, me: String) -> OwnThreadLine? {
        let replies = Int(summary.numReplies())
        guard replies > 0 else { return nil }
        var line = OwnThreadLine(replies: replies)
        if case .ready(let content, let sender, let profile, let timestamp, _) = summary.latestEvent() {
            line.lastSenderID = sender
            line.lastSenderName = name(profile)
            line.lastDate = date(timestamp)
            if case .msgLike(let like) = content { line.lastPreview = Self.content(like.kind, me: me).0.preview }
        }
        return line
    }
}
