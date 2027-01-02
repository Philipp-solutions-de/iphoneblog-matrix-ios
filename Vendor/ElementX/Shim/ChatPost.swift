//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A post outside a timeline, drawn as in its room** ("Aufholen", hub#250, hub#238). The stack
// asks the server for events and shows them without a timeline, so that nothing on a card sends a
// receipt. The event's content goes the room's way from there on: the SDK's message types, the
// room's item factory and the room's own text and picture views. There is no second conversion.

import Compound
import MatrixRustSDK
import SwiftUI

/// One post, read from the event's JSON.
public nonisolated struct ChatPost: Identifiable, Equatable, @unchecked Sendable {
    /// What the app needs to know about it.
    public enum Kind: Equatable, Sendable {
        case text, picture
        /// A video, a file, a place: its word stands for it.
        case word(String)
    }

    public let id: String
    public let kind: Kind
    /// The post as VoiceOver reads it: the mentions as names, a picture as "Bild".
    public private(set) var spoken: String
    /// Its links to pages, for VoiceOver's actions.
    public let links: [URL]
    /// The people it mentions; the app gives their names to `ChatPosts.names` before it is drawn.
    public let mentioned: Set<String>
    public let senderID: String
    public let date: Date
    /// It answers one post in particular.
    public let isReply: Bool

    let content: EventBasedMessageTimelineItemContentType
    let isLargeEmoji: Bool
    private(set) var quote: TimelineItemReplyDetails?

    /// Nil: not a message.
    @MainActor
    public init?(event: [String: Any], senderName: String, ownUserID: String) {
        guard let id = event["event_id"] as? String, let sender = event["sender"] as? String,
              let raw = ChatPostContent.current(event) else { return nil }
        self.id = id
        senderID = sender
        date = Date(timeIntervalSince1970: (event["origin_server_ts"] as? Double ?? 0) / 1000)
        isReply = Self.quotedID(event) != nil
        let read = ChatPostContent.message(raw)
        kind = read.kind
        let factory = RoomTimelineItemFactory(userID: ownUserID, attributedStringBuilder: ChatPosts.builder,
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: ownUserID))
        content = factory.buildMessageTimelineItemContent(messageType: read.type, senderID: sender, senderDisplayName: senderName)
        let text = Self.text(of: content)
        isLargeEmoji = read.kind == .text && Self.isLargeEmoji(text.plain ?? "")
        let formatted = text.formatted
        links = formatted.map(Self.links) ?? []
        mentioned = formatted.map { Set($0.runs.compactMap(\.elementX.userID)) } ?? []
        spoken = Self.spoken(kind: read.kind, body: text.plain, html: read.html, ownUserID: ownUserID)
    }

    /// The post this one answers, above its text as in the room.
    public mutating func setQuote(_ quoted: ChatPost, senderName: String) {
        // A video or a file has its word there too: without a caption its text is empty.
        let content: EventBasedMessageTimelineItemContentType = if case .word = quoted.kind { .text(.init(body: quoted.spoken)) } else { quoted.content }
        quote = .loaded(sender: .init(id: quoted.senderID, displayName: senderName), eventID: quoted.id, eventContent: .message(content))
        spoken = "Antwort auf \(senderName): \(quoted.spoken)\n\(spoken)"
    }

    /// The event this one answers, if it says so itself (a thread's own fallback does not count).
    public static func quotedID(_ event: [String: Any]) -> String? {
        let relation = (event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any]
        guard relation?["is_falling_back"] as? Bool != true else { return nil }
        return (relation?["m.in_reply_to"] as? [String: Any])?["event_id"] as? String
    }

    // MARK: Reading

    /// The text of any kind of post: a message's, or the words under a picture.
    static func text(of content: EventBasedMessageTimelineItemContentType) -> (plain: String?, formatted: AttributedString?) {
        switch content {
        case .text(let text): (text.body, text.formattedBody)
        case .notice(let text): (text.body, text.formattedBody)
        case .emote(let text): (text.body, text.formattedBody)
        case .image(let image): (image.caption, image.formattedCaption)
        default: (nil, nil)
        }
    }

    /// As the SDK decides it for the room: a few emoji and nothing else.
    static func isLargeEmoji(_ text: String) -> Bool {
        let shown = text.filter { !$0.isWhitespace }
        return !shown.isEmpty && shown.count <= 5 && shown.allSatisfy { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation
                || (first.properties.isEmoji && character.unicodeScalars.dropFirst().contains { $0.value == 0xFE0F || $0.properties.isEmojiModifier })
        }
    }

    /// Pages only: a person, a room or a message is named in the text already.
    private static func links(_ text: AttributedString) -> [URL] {
        var links: [URL] = []
        for run in text.runs {
            guard let link = run.link, ["http", "https"].contains(link.scheme?.lowercased() ?? ""), link.host() != "matrix.to",
                  !links.contains(link) else { continue }
            links.append(link)
        }
        return links
    }

    @MainActor
    private static func spoken(kind: Kind, body: String?, html: String?, ownUserID: String) -> String {
        // A video or a file without words of its own has an empty text.
        let text = body.map {
            ChatPreviewText.make(body: $0, html: html, ownUserID: ownUserID) { ChatPosts.names[$0] }.text
        }.flatMap { $0.isEmpty ? nil : $0 }
        return switch kind {
        case .text: text ?? ""
        case .picture: [L10n.commonImage, text].compactMap(\.self).joined(separator: ", ")
        case .word(let word): [word, text].compactMap(\.self).joined(separator: ", ")
        }
    }

    /// An event's content as it stands now: an edit comes with the event, in its `unsigned`. Nil: no message,
    /// or a deleted one.
    public nonisolated static func currentContent(_ event: [String: Any]) -> [String: Any]? { ChatPostContent.current(event) }

    public static func == (one: ChatPost, other: ChatPost) -> Bool {
        one.id == other.id && one.kind == other.kind && one.spoken == other.spoken && one.content == other.content && one.quote == other.quote
    }
}

/// An event's content as the SDK's message type: what the SDK does with it before a room shows it.
nonisolated enum ChatPostContent {
    /// The content as it stands now: an edit comes with the event, in its `unsigned`.
    static func current(_ event: [String: Any]) -> [String: Any]? {
        guard event["type"] as? String == "m.room.message", let content = event["content"] as? [String: Any], !content.isEmpty else { return nil }
        return edit(event) ?? content
    }

    /// What the last edit made of it; nil: never edited.
    static func edit(_ event: [String: Any]) -> [String: Any]? {
        let relations = (event["unsigned"] as? [String: Any])?["m.relations"] as? [String: Any]
        let edit = (relations?["m.replace"] as? [String: Any])?["content"] as? [String: Any]
        return edit?["m.new_content"] as? [String: Any]
    }

    static func message(_ content: [String: Any]) -> (type: MessageType, kind: ChatPost.Kind, html: String?) {
        let body = content["body"] as? String ?? ""
        let html = content["format"] as? String == "org.matrix.custom.html"
            ? (content["formatted_body"] as? String).map(ChatPreviewText.withoutReply(html:)) : nil
        let formatted = html.map { FormattedBody(format: .html, body: $0) }
        let plain = ChatPreviewText.withoutReply(body: body)
        func text() -> MessageType { .text(content: .init(body: plain, formatted: formatted)) }

        let filename = content["filename"] as? String
        // Words of its own beside the file's name.
        let caption = filename != nil && filename != body && !body.isEmpty ? body : nil
        let captionHTML = caption == nil ? nil : html
        func word(_ word: String) -> (MessageType, ChatPost.Kind, String?) {
            (.text(content: .init(body: caption ?? "", formatted: caption == nil ? nil : formatted)), .word(word), captionHTML)
        }

        switch content["msgtype"] as? String {
        case "m.image":
            guard let source = source(content["url"]) else { return word("Bild") }
            return (.image(content: .init(filename: filename ?? body, caption: caption, formattedCaption: caption == nil ? nil : formatted,
                                          source: source, info: info(content["info"] as? [String: Any]))), .picture, captionHTML)
        case "m.video": return word("Video")
        case "m.audio": return word("Audio")
        case "m.file": return word("Datei")
        case "m.location": return word("Standort")
        case "m.notice": return (.notice(content: .init(body: plain, formatted: formatted)), .text, html)
        case "m.emote": return (.emote(content: .init(body: plain, formatted: formatted)), .text, html)
        default: return (text(), .text, html)
        }
    }

    private static func source(_ url: Any?) -> MediaSource? {
        guard let url = url as? String, url.hasPrefix("mxc://") else { return nil }
        return try? MediaSource.fromUrl(url: url)
    }

    private static func number(_ value: Any?) -> UInt64? {
        (value as? NSNumber).flatMap { $0.doubleValue > 0 && $0.doubleValue < 1e15 ? UInt64($0.doubleValue) : nil }
    }

    private static func info(_ info: [String: Any]?) -> ImageInfo? {
        guard let info else { return nil }
        let small = info["thumbnail_info"] as? [String: Any]
        return ImageInfo(height: number(info["h"]), width: number(info["w"]), mimetype: info["mimetype"] as? String, size: number(info["size"]),
                         thumbnailInfo: small.map {
                             ThumbnailInfo(height: number($0["h"]), width: number($0["w"]), mimetype: $0["mimetype"] as? String, size: number($0["size"]))
                         },
                         thumbnailSource: source(info["thumbnail_url"]),
                         blurhash: info["xyz.amorgan.blurhash"] as? String, isAnimated: info["org.matrix.msc4230.is_animated"] as? Bool)
    }
}

/// What every post of the stack shares.
@MainActor
public enum ChatPosts {
    /// Names of the people the posts mention, asked for before a post is drawn: a pill whose name
    /// comes later would change the line.
    public static var names: [String: String] = [:] {
        didSet { model?.show(names: names) }
    }

    /// The room's builder, with its cache.
    static let builder = AttributedStringBuilder(mentionBuilder: MentionBuilder())

    private static var model: ChatPostModel?

    /// What the room's views read from their timeline, without one.
    static var context: TimelineViewModel.Context? {
        guard let session = ChatKitAccount.session else { return nil }
        if let model, model.session === session { return model.context }
        let made = ChatPostModel(session: session)
        model = made
        return made.context
    }

    /// Loads the pictures of a card that comes next, so it shows with them.
    public static func preload(_ posts: [ChatPost]) {
        guard let provider = context?.mediaProvider else { return }
        for post in posts {
            guard case .image(let image) = post.content, image.contentType != .gif else { continue }
            let picture = ChatPostPicture(image)
            _ = provider.loadImageRetryingOnReconnection(picture.source, size: picture.askedSize)
        }
    }
}

/// The context of the room's views where no timeline is: it draws and answers mentions, and it
/// does nothing with a view's actions, a receipt least of all.
final class ChatPostModel: TimelineViewModelType {
    /// Weak: a signed-out account's session must not stay for its cards.
    private(set) weak var session: ChatKitSession?

    init(session: ChatKitSession) {
        self.session = session
        let settings = session.userSession.userSettings
        super.init(initialViewState: TimelineViewState(timelineKind: .detached,
                                                       allowedGalleryItemTypes: nil,
                                                       roomID: "",
                                                       timelineState: TimelineState(),
                                                       ownUserID: session.clientProxy.userID,
                                                       hideTimelineMedia: false,
                                                       isViewSourceEnabled: false,
                                                       areThreadsEnabled: false,
                                                       linkPreviewsEnabled: false,
                                                       jumpToReadMarkerEnabled: false,
                                                       hasPredecessor: false,
                                                       emojiProvider: session.emojiProvider,
                                                       mapTilerConfiguration: settings.account.mapTilerConfiguration.publisher.value,
                                                       bindings: .init(reactionsCollapsed: [:])),
                   mediaProvider: session.userSession.mediaProvider)
        state.pillContextUpdater = { [weak self] in self?.update($0) }
        state.roomNameForIDResolver = { [weak self] in self?.session?.clientProxy.roomSummaryForIdentifier($0)?.name }
        state.roomNameForAliasResolver = { [weak self] in self?.session?.clientProxy.roomSummaryForAlias($0)?.name }
        show(names: ChatPosts.names)
    }

    /// The quote above an answer writes a mention out by its name, from the room's members.
    func show(names: [String: String]) {
        state.members = Self.members(names)
    }

    static func members(_ names: [String: String]) -> [String: RoomMemberState] {
        names.reduce(into: [:]) { members, person in
            let name = ChatKitDeletedAccounts.isDeleted(person.key) ? ChatKitDeletedAccounts.anonName : person.value
            members[person.key] = RoomMemberState(displayName: name, avatarURL: nil, status: .init())
        }
    }

    /// As TimelineViewModel.pillContextUpdater, with the names asked for beforehand.
    private func update(_ pill: PillContext) {
        guard let client = session?.clientProxy else { return }
        switch pill.data.type {
        case .user(let id):
            let name = ChatKitDeletedAccounts.isDeleted(id) ? ChatKitDeletedAccounts.anonName : ChatPosts.names[id]
            let text = name.map { PillUtilities.userPillDisplayText(username: $0, userID: id) } ?? UserIDText.shownID(id)
            pill.viewState = .mention(isOwnMention: id == state.ownUserID, displayText: text, statusEmoji: nil)
        case .allUsers:
            pill.viewState = .mention(isOwnMention: true, displayText: PillUtilities.atRoom, statusEmoji: nil)
        case .event(let room):
            let (name, raw) = switch room {
            case .roomAlias(let alias): (client.roomSummaryForAlias(alias)?.name, alias)
            case .roomID(let id): (client.roomSummaryForIdentifier(id)?.name, id)
            }
            pill.viewState = .reference(displayText: PillUtilities.eventPillDisplayText(roomName: name, rawRoomText: raw))
        case .roomAlias(let alias):
            pill.viewState = .reference(displayText: PillUtilities.roomPillDisplayText(roomName: client.roomSummaryForAlias(alias)?.name, rawRoomText: alias))
        case .roomID(let id):
            pill.viewState = .reference(displayText: PillUtilities.roomPillDisplayText(roomName: client.roomSummaryForIdentifier(id)?.name, rawRoomText: id))
        }
    }
}

// MARK: - Drawing

/// Which source a picture loads and the place it takes, known before it loads.
struct ChatPostPicture {
    static let widest: CGFloat = 240, highest: CGFloat = 180
    let source: MediaSourceProxy
    let askedSize: CGSize?
    let place: CGSize

    init(_ image: ImageRoomTimelineItemContent) {
        // As ImageRoomTimelineView: a GIF from its original, so it moves.
        let info = image.contentType == .gif ? image.imageInfo : image.thumbnailInfo ?? image.imageInfo
        source = info.source
        askedSize = info.size
        place = Self.place(for: image.imageInfo.size ?? info.size)
    }

    /// The whole picture within 240 × 180 pt, never drawn larger than it is; a very long one is
    /// cut at a third. Without a size from the sender the room's 100 × 100.
    static func place(for size: CGSize?) -> CGSize {
        guard let size, size.width > 0, size.height > 0 else { return CGSize(width: 100, height: 100) }
        let ratio = min(3, max(1 / 3, size.width / size.height))
        let height = min(highest, widest / ratio, max(60, size.height))
        return CGSize(width: height * ratio, height: height)
    }
}

/// One post, or pictures sent together with their words, as the room draws them.
public struct ChatPostView: View {
    let posts: [ChatPost]

    /// - Parameter posts: more than one: pictures sent together, and the text before them (PictureGroupRule).
    public init(posts: [ChatPost]) {
        self.posts = posts
    }

    public var body: some View {
        if let context = ChatPosts.context {
            // Both ways the room's views ask for their timeline. A view that reads the object and
            // does not find it stops the app: the quote does (TimelineReplyView).
            rows(quotes: true)
                .environment(\.timelineContext, context)
                .environmentObject(context)
        } else {
            // Signed out while the stack is still up.
            rows(quotes: false)
        }
    }

    private func rows(quotes: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if posts.count > 1 {
                ChatPictureGroupView(pictures: posts.compactMap(\.pictureItem), text: posts.lazy.compactMap(\.textItem).first, width: 216)
            } else if let post = posts.first {
                if quotes, let quote = post.quote {
                    TimelineReplyView(placement: .timeline, timelineItemReplyDetails: quote)
                }
                single(post)
            }
        }
    }

    @ViewBuilder
    private func single(_ post: ChatPost) -> some View {
        switch post.kind {
        case .text:
            if case .notice = post.content {
                // As NoticeRoomTimelineView.
                Label { text(post) } icon: {
                    CompoundIcon(\.info, size: .small, relativeTo: .compound.bodyLG).foregroundColor(.compound.iconSecondary)
                }
                .labelStyle(.custom(spacing: 6, alignment: .top))
            } else {
                text(post)
            }
        case .picture:
            if case .image(let image) = post.content { picture(image, id: post.id) }
            text(post)
        case .word(let word):
            FormattedBodyText(text: word)
            text(post)
        }
    }

    @ViewBuilder
    private func text(_ post: ChatPost) -> some View {
        let text = ChatPost.text(of: post.content)
        if let formatted = text.formatted, !formatted.characters.isEmpty {
            FormattedBodyText(attributedString: formatted, boostFontSize: post.isLargeEmoji)
        } else if let plain = text.plain, !plain.isEmpty {
            FormattedBodyText(text: plain, boostFontSize: post.isLargeEmoji)
        }
    }

    private func picture(_ image: ImageRoomTimelineItemContent, id: String) -> some View {
        let picture = ChatPostPicture(image)
        return Color.compound.bgSubtleSecondary
            .overlay {
                LoadableImage(mediaSource: picture.source, mediaType: .timelineItem(uniqueID: .init(id)), blurhash: image.blurhash,
                              size: picture.askedSize, mediaProvider: ChatPosts.context?.mediaProvider) { loaded in
                    loaded.scaledToFill()
                } placeholder: {
                    Color.compound.bgSubtleSecondary
                }
            }
            .aspectRatio(picture.place.width / picture.place.height, contentMode: .fit)
            .frame(maxWidth: picture.place.width, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: ChatKitStyle.current.metrics.corner, style: .continuous))
    }
}

/// The room's items, for the view of pictures sent together.
private extension ChatPost {
    private var itemID: TimelineItemIdentifier { .event(uniqueID: .init(id), eventOrTransactionID: .eventID(id)) }

    var pictureItem: ImageRoomTimelineItem? {
        guard case .image(let image) = content else { return nil }
        return ImageRoomTimelineItem(id: itemID, timestamp: date, isOutgoing: false, isEditable: false, canBeRepliedTo: false,
                                     sender: .init(id: senderID), content: image)
    }

    var textItem: TextRoomTimelineItem? {
        guard case .text(let text) = content else { return nil }
        return TextRoomTimelineItem(id: itemID, timestamp: date, isOutgoing: false, isEditable: false, canBeRepliedTo: false,
                                    shouldBoost: isLargeEmoji, sender: .init(id: senderID), content: text)
    }
}
