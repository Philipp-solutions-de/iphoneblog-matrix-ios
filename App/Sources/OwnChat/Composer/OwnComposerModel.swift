// The composer's state for one room or thread: the text and its mention pills, the reply or
// edit it works on, the draft the SDK keeps for it, the members for the "@" picker, and the
// uploads under way. The view (OwnComposerBar) draws it; sending goes through the SDK timeline
// of the screen's OwnTimeline (ComposerTarget), so a thread's composer sends into the thread.

import Combine
import MatrixRustSDK
import OSLog
import SwiftUI

@MainActor
final class OwnComposerModel: ObservableObject {
    @Published var text = ""
    @Published var mentions: [ComposerMention] = []
    /// What the next send does; set by the timeline's long-press menu (reply, edit).
    @Published private(set) var action: ComposerAction = .send
    /// The quote bar: who and what is answered or edited.
    @Published private(set) var context: ComposerContext?
    /// The "@" being typed and the members that fit it.
    @Published private(set) var query: MentionQuery?
    @Published private(set) var suggestions: [ComposerMember] = []
    /// Attachments in flight, oldest first.
    @Published private(set) var uploads: [ComposerUpload] = []
    /// Counts up when the field should take the focus (a reply or an edit began).
    @Published private(set) var focusRequest = 0
    /// Counts up when the text view must take `text` and `mentions` from here (edit, draft, sent).
    @Published private(set) var textReset = 0

    let target: ComposerTarget
    private weak var host: ChatHost?
    private var members: [ComposerMember]?
    private var draftLoaded = false
    private var draftSave: Task<Void, Never>?
    private let log = Logger(subsystem: Brand.bundleID, category: "ownchat")

    init(target: ComposerTarget, host: ChatHost) {
        self.target = target
        self.host = host
    }

    var canSend: Bool { ComposerMessage(text: text, mentions: mentions) != nil }
    var isEditing: Bool { if case .edit = action { true } else { false } }

    // MARK: Text

    /// The text view changed the text, the pills or the caret.
    func edited(text: String, mentions: [ComposerMention], caret: Int) {
        self.text = text
        self.mentions = mentions
        updateQuery(caret: caret)
        scheduleDraftSave()
    }

    private func updateQuery(caret: Int) {
        let found = MentionQuery(text: text, caret: caret)
        // A pill is not a query, even when the caret stands right behind it.
        if let found, mentions.contains(where: { NSIntersectionRange($0.range, found.range).length > 0 }) {
            query = nil
        } else {
            query = found
        }
        guard let query else { suggestions = []; return }
        if let members {
            suggestions = query.filter(members)
        } else {
            Task { await loadMembers() }
        }
    }

    /// The reader picked a member: the "@query" becomes a pill and a space.
    func pick(_ member: ComposerMember) {
        guard let query else { return }
        let ns = text as NSString
        let pill = "@" + member.name
        let replaced = ns.replacingCharacters(in: query.range, with: pill + " ")
        let shift = (pill as NSString).length + 1 - query.range.length
        var moved: [ComposerMention] = mentions.map { mention in
            var mention = mention
            if mention.range.location >= NSMaxRange(query.range) { mention.range.location += shift }
            return mention
        }
        moved.append(ComposerMention(range: NSRange(location: query.range.location, length: (pill as NSString).length),
                                     userID: member.userID, name: member.name))
        text = replaced
        mentions = moved
        self.query = nil
        suggestions = []
        textReset += 1
        scheduleDraftSave()
    }

    private func loadMembers() async {
        guard members == nil, let host, let room = try? host.client.getRoom(roomId: target.roomID) else { return }
        do {
            let iterator = try await room.membersNoSync()
            var found: [ComposerMember] = []
            while let chunk = iterator.nextChunk(chunkSize: 200) {
                for member in chunk where member.membership == .join && member.userId != host.userID {
                    found.append(ComposerMember(userID: member.userId,
                                                name: member.displayName?.isEmpty == false ? member.displayName! : Self.localpart(member.userId),
                                                avatarURL: member.avatarUrl))
                }
            }
            members = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            if let query { suggestions = query.filter(members ?? []) }
        } catch {
            log.error("members failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func localpart(_ userID: String) -> String {
        String(userID.dropFirst().prefix { $0 != ":" })
    }

    // MARK: Reply and edit

    /// The long-press menu asked for a reply or an edit (two-base's `OwnComposerIntent`).
    func apply(_ intent: OwnComposerIntent) {
        switch intent.kind {
        case .reply:
            action = .reply(eventID: intent.eventID)
            context = ComposerContext(kind: .reply, name: intent.senderName, snippet: intent.preview)
        case .edit:
            action = .edit(.eventId(eventId: intent.eventID))
            context = ComposerContext(kind: .edit, name: intent.senderName, snippet: intent.preview)
            text = intent.text
            mentions = []
            textReset += 1
        }
        focusRequest += 1
    }

    /// The × on the quote bar. An edit that is dropped empties the field again.
    func cancelContext() {
        if isEditing {
            text = ""
            mentions = []
            textReset += 1
        }
        action = .send
        context = nil
        target.cancelComposerIntent()
        scheduleDraftSave()
    }

    // MARK: Sending

    /// Sends the text: the timeline makes it a new message, a reply or an edit as its intent
    /// says (`submit`). The field empties at once.
    func send() {
        guard let message = ComposerMessage(text: text, mentions: mentions, action: action) else { return }
        text = ""
        mentions = []
        action = .send
        context = nil
        query = nil
        suggestions = []
        textReset += 1
        clearDraft()
        target.submit(message.sdkContent())
    }

    // MARK: Attachments

    /// Sends prepared attachments, one after another; the caption goes with the first.
    func send(_ prepared: [PreparedMedia], caption: String?) {
        guard let timeline = target.sdkTimeline else { return }
        Task {
            for (index, item) in prepared.enumerated() {
                let sender = MediaSender()
                let upload = ComposerUpload(name: item.fileName, sender: sender)
                uploads.append(upload)
                // A thread-focused timeline relates the attachment to its thread itself.
                try? await sender.send(item, caption: index == 0 ? caption : nil, on: timeline)
                if case .failed(let reason) = sender.state {
                    host?.showMessage("„\(item.fileName)“ ließ sich nicht senden: \(reason)")
                }
                uploads.removeAll { $0.id == upload.id }
            }
        }
    }

    func cancel(_ upload: ComposerUpload) {
        upload.sender.cancel()
        uploads.removeAll { $0.id == upload.id }
    }

    /// Whether the + menu offers "GIFs aus dem Chat" here.
    var offersGIFs: Bool { host?.offersGIFs(roomID: target.roomID) ?? false }

    func pickGIF() {
        guard let host else { return }
        host.pickGIF(roomID: target.roomID) { [weak self] mxc, width, height, size in
            self?.sendGIF(mxc: mxc, width: width, height: height, size: size)
        }
    }

    /// A GIF from the library goes out with its known mxc, no upload. It never replaces a
    /// message being edited: an edit is dropped first; a reply stays a reply.
    private func sendGIF(mxc: String, width: Int?, height: Int?, size: Int?) {
        guard let source = try? MediaSource.fromUrl(url: mxc) else { return }
        if isEditing { cancelContext() }
        let info = ImageInfo(height: height.map(UInt64.init), width: width.map(UInt64.init), mimetype: "image/gif",
                             size: size.map(UInt64.init), thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: true)
        let image = ImageMessageContent(filename: "GIF.gif", caption: nil, formattedCaption: nil, source: source, info: info)
        do {
            let content = try contentWithoutRelationFromMessage(message: MessageContent(
                msgType: .image(content: image), body: "GIF.gif", isEdited: false, mentions: nil))
            action = .send
            context = nil
            target.submit(content)
        } catch {
            log.error("GIF failed: \(error.localizedDescription, privacy: .public)")
            host?.showMessage("Das GIF ließ sich nicht senden.")
        }
    }

    // MARK: Draft

    /// The draft the SDK kept for this room or thread, once per screen.
    func loadDraft() async {
        guard !draftLoaded, let room = room() else { return }
        draftLoaded = true
        guard text.isEmpty, let draft = try? await room.loadComposerDraft(threadRoot: target.threadRootEventID) else { return }
        text = draft.plainText
        mentions = []
        textReset += 1
    }

    private func scheduleDraftSave() {
        guard draftLoaded else { return }
        draftSave?.cancel()
        draftSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.saveDraft()
        }
    }

    /// Saves now (the screen goes away).
    func saveDraft() async {
        guard draftLoaded, let room = room() else { return }
        let thread = target.threadRootEventID
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isEditing {
            try? await room.clearComposerDraft(threadRoot: thread)
            return
        }
        let type: ComposerDraftType = if case .reply(let id) = action { .reply(eventId: id) } else { .newMessage }
        try? await room.saveComposerDraft(draft: ComposerDraft(plainText: text, htmlText: nil, draftType: type, attachments: []),
                                          threadRoot: thread)
    }

    private func clearDraft() {
        draftSave?.cancel()
        guard let room = room() else { return }
        let thread = target.threadRootEventID
        Task { try? await room.clearComposerDraft(threadRoot: thread) }
    }

    private func room() -> Room? {
        guard let host else { return nil }
        return (try? host.client.getRoom(roomId: target.roomID)) ?? nil
    }
}

/// The quote bar above the field.
struct ComposerContext: Equatable {
    enum Kind { case reply, edit }
    var kind: Kind
    var name: String
    var snippet: String
}

/// One attachment on its way up.
@MainActor
final class ComposerUpload: Identifiable {
    let id = UUID()
    let name: String
    let sender: MediaSender
    init(name: String, sender: MediaSender) {
        self.name = name
        self.sender = sender
    }
}
