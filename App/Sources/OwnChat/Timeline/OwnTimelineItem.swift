// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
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
        /// A quiet line for an event that is not a message: someone joined, a name changed.
        case state(String)
        case dateSeparator(Date)
        /// The reader's own read marker. Rows draw it as "Neu" later (two-rows).
        case readMarker
        /// The room's first event is loaded: nothing older exists.
        case timelineStart
        /// A thread reply the bot erased for a deleted account: Synapse took it out of the
        /// thread, so the thread view puts this row at its time (DeletedAccounts). Display only.
        case tombstone(DeletedAccounts.Tombstone)
    }

    var message: OwnMessage? {
        if case .message(let message) = kind { return message }
        return nil
    }
}

/// A message, as far as our rows need it today. two-rows deepens it (formatted body, replies,
/// mentions, link previews); two-media fills `OwnImage`.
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
    /// Replies in the thread this message starts; 0 when it starts none.
    var threadReplies: Int
    /// The message this one quotes as a reply. Rows show the quote later (two-rows).
    var inReplyToEventID: String?

    /// What the SDK's send, retry and reaction calls take.
    var itemID: EventOrTransactionId? {
        if let transactionID, eventID == nil { return .transactionId(transactionId: transactionID) }
        if let eventID { return .eventId(eventId: eventID) }
        return nil
    }
}

enum OwnMessageContent: Equatable {
    /// m.text, m.notice and m.emote: the plain body; `html` is the formatted body for later.
    case text(body: String, html: String?, style: TextStyle)
    case image(OwnImage)
    /// A deleted (redacted) message.
    case deleted
    /// A message the bot erased with its account ("Account wurde gelöscht", DeletedAccounts).
    case deletedAccount
    /// Anything our rows do not draw yet (video, file, poll, sticker …): a quiet line.
    case unsupported(String)

    enum TextStyle: Equatable { case normal, notice, emote }
}

/// A picture's facts, without the picture: two-media loads it from `url`.
struct OwnImage: Equatable {
    var url: String
    var caption: String?
    var filename: String
    var width: Int?
    var height: Int?
    var isAnimated: Bool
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
    /// Our value for the SDK's item; kinds no row draws become a quiet state line.
    nonisolated static func make(_ item: TimelineItem, ownUserID: String) -> OwnTimelineItem {
        let id = item.uniqueId().id
        if let virtual = item.asVirtual() {
            switch virtual {
            case .dateDivider(let ts): return OwnTimelineItem(id: id, kind: .dateSeparator(date(ts)))
            case .readMarker: return OwnTimelineItem(id: id, kind: .readMarker)
            case .timelineStart: return OwnTimelineItem(id: id, kind: .timelineStart)
            }
        }
        guard let event = item.asEvent() else { return OwnTimelineItem(id: id, kind: .state("")) }
        return OwnTimelineItem(id: id, kind: kind(event, ownUserID: ownUserID))
    }

    private nonisolated static func date(_ ts: Timestamp) -> Date {
        Date(timeIntervalSince1970: TimeInterval(ts) / 1000)
    }

    private nonisolated static func kind(_ event: EventTimelineItem, ownUserID: String) -> Kind {
        let name: String?
        if case .ready(let displayName, _, _, _, _) = event.senderProfile { name = displayName } else { name = nil }
        switch event.content {
        case .msgLike(let like):
            var eventID: String?, transactionID: String?
            switch event.eventOrTransactionId {
            case .eventId(let id): eventID = id
            case .transactionId(let id): transactionID = id
            }
            let (content, edited) = Self.content(like.kind, redactionReason: event.redactionReason)
            let state: OwnSendState
            switch event.localSendState {
            case .sendingFailed?: state = .failed
            case .notSentYet?: state = .sending
            case .sent?, nil: state = .sent
            }
            let replies = like.threadSummary.map { Int($0.numReplies()) } ?? 0
            let replyTo = like.inReplyTo?.eventId()
            return .message(OwnMessage(
                eventID: eventID, transactionID: transactionID, senderID: event.sender, senderName: name,
                isOwn: event.isOwn, date: date(event.timestamp), content: content, isEdited: edited,
                reactions: event.reactions.map { reaction in
                    OwnReaction(key: reaction.key, count: reaction.senders.count,
                                isMine: reaction.senders.contains { $0.senderId == ownUserID })
                },
                sendState: state, threadRootEventID: like.threadRoot, threadReplies: replies, inReplyToEventID: replyTo))
        case .roomMembership(let userID, let displayName, let change, _):
            let who = DeletedAccounts.shownName(userID, given: displayName)
            switch change {
            case .joined?, .invitationAccepted?: return .state("\(who) ist beigetreten")
            case .left?: return .state("\(who) hat den Raum verlassen")
            default: return .state("\(who): Mitgliedschaft geändert")
            }
        case .profileChange:
            return .state("\(DeletedAccounts.shownName(event.sender, given: name)) hat das Profil geändert")
        default:
            return .state("Raumeinstellung geändert")
        }
    }

    nonisolated static func content(_ kind: MsgLikeKind, redactionReason: String? = nil) -> (OwnMessageContent, edited: Bool) {
        switch kind {
        case .message(let message):
            switch message.msgType {
            case .text(let text):
                return (.text(body: text.body, html: text.formatted?.body, style: .normal), message.isEdited)
            case .notice(let notice):
                return (.text(body: notice.body, html: notice.formatted?.body, style: .notice), message.isEdited)
            case .emote(let emote):
                return (.text(body: emote.body, html: emote.formatted?.body, style: .emote), message.isEdited)
            case .image(let image):
                return (.image(OwnImage(url: image.source.url(), caption: image.caption, filename: image.filename,
                                        width: image.info?.width.map(Int.init), height: image.info?.height.map(Int.init),
                                        isAnimated: image.info?.isAnimated ?? false)), message.isEdited)
            case .video: return (.unsupported("Video"), message.isEdited)
            case .audio: return (.unsupported("Audio"), message.isEdited)
            case .file: return (.unsupported("Datei"), message.isEdited)
            case .gallery: return (.unsupported("Galerie"), message.isEdited)
            case .location: return (.unsupported("Standort"), message.isEdited)
            case .other: return (.unsupported("Nachricht"), message.isEdited)
            }
        case .redacted:
            // The bot's reason for an erased account's message; the server lets no one else use it.
            return (DeletedAccounts.isPlaceholder(reason: redactionReason) ? .deletedAccount : .deleted, false)
        case .sticker: return (.unsupported("Sticker"), false)
        case .poll: return (.unsupported("Umfrage"), false)
        case .unableToDecrypt: return (.unsupported("Verschlüsselte Nachricht"), false)
        case .other, .liveLocation: return (.unsupported("Nachricht"), false)
        }
    }
}

#endif
