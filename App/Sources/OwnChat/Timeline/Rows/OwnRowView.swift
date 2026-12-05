import SwiftUI

/// What a row may ask of its timeline and screen.
struct OwnRowActions {
    var openThread: (String) -> Void
    var openUser: (String) -> Void
    var openURL: (URL) -> Void
    var toggleReaction: (String, OwnMessage) -> Void
    /// A long press: the message's menu (reactions on top, then Antworten, Bearbeiten …).
    var showMenu: (OwnMessage) -> Void
    /// The + beside the name, or a long press on the reactions: every emoji.
    var showReactionPicker: (OwnMessage) -> Void
    /// A tap on a reply's quote: go to the original.
    var jumpTo: (String) -> Void
    /// A reply whose original is not loaded yet.
    var loadReply: (OwnMessage) -> Void
    var openMedia: (OwnMediaOpen) -> Void
    var retry: (OwnMessage) -> Void
    /// The rows sit in a thread: no thread lines, no tap into a thread.
    var inThread: Bool
    var roomID: String
    var loader: MediaLoader?
}

/// One cell: picks the row view for the item's kind. Each kind has its own file in this folder.
struct OwnRowView: View {
    let row: OwnTimelineRow
    let actions: OwnRowActions

    var body: some View {
        switch row.item.kind {
        case .message(let message):
            OwnMessageRow(message: message, startsGroup: row.startsGroup, isHighlighted: row.isHighlighted, actions: actions)
        case .dateSeparator(let date):
            OwnDateSeparatorRow(date: date)
        case .state(let text):
            OwnStateRow(text: text)
        case .hidden, .readMarker, .timelineStart:
            EmptyView()
        }
    }
}

/// A message's frame, as in "one": the sender's avatar and name on the first message of a run,
/// the quote of what it answers, the content by kind, "(bearbeitet)", the send state, the
/// reactions and the thread line. A tap opens the thread (also to start one), a long press the
/// menu; a link or mention opens itself instead.
struct OwnMessageRow: View {
    let message: OwnMessage
    let startsGroup: Bool
    let isHighlighted: Bool
    let actions: OwnRowActions
    /// When a link or mention in this message was last tapped: that tap is not a thread tap.
    @State private var linkTappedAt: Date?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if startsGroup {
                Button { actions.openUser(message.senderID) } label: {
                    MemberAvatar(userID: message.senderID, name: message.senderName ?? message.senderID)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            } else {
                Color.clear.frame(width: Theme.Size.chatAvatar, height: 1)
            }
            VStack(alignment: .leading, spacing: 4) {
                if startsGroup {
                    OwnSenderHeader(message: message, openUser: actions.openUser,
                                    react: message.canBeAnswered ? { actions.showReactionPicker(message) } : nil)
                }
                if let reply = message.reply {
                    OwnReplyRow(quote: reply) { actions.jumpTo(reply.eventID) }
                        .onAppear { if reply.state == .loading { actions.loadReply(message) } }
                }
                content
                footer
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Space.page - 4)
        .padding(.top, startsGroup ? 14 : 3)
        .padding(.bottom, 2)
        .background(isHighlighted ? Theme.tealSoft : .clear)
        .animation(.easeOut(duration: 0.3), value: isHighlighted)
        .contentShape(Rectangle())
        .environment(\.openURL, OpenURLAction { url in
            linkTappedAt = .now
            if url.scheme == OwnRichText.userScheme {
                actions.openUser(String(url.absoluteString.dropFirst(OwnRichText.userScheme.count + 1)))
            } else {
                actions.openURL(url)
            }
            return .handled
        })
        .onTapGesture { tapped() }
        .onLongPressGesture(minimumDuration: 0.45) {
            guard message.content != .deleted || message.canBeDeleted else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            actions.showMenu(message)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("two.message")
        .accessibilityAction(named: "Aktionen") { actions.showMenu(message) }
    }

    private func tapped() {
        if message.sendState == .failed { actions.retry(message); return }
        // As in "one": a tap on a message opens its thread, also to start one; not in a thread.
        guard !actions.inThread, let eventID = message.eventID, message.canBeAnswered else { return }
        // The text reports a link on touch-up too; give it a moment to do so.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if let linkTappedAt, Date.now.timeIntervalSince(linkTappedAt) < 0.6 { return }
            actions.openThread(eventID)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch message.content {
        case .text(let text, let style):
            OwnTextRow(text: text, style: style, senderName: message.senderName ?? message.senderID)
        case .media(let media):
            OwnMediaRow(media: media, loader: actions.loader) {
                actions.openMedia(.viewer(MediaViewerItem(
                    source: media.source, thumbnail: media.thumbnail, filename: media.filename, mimeType: media.mimeType,
                    senderName: message.senderName ?? message.senderID, date: message.date, isAnimated: media.isAnimated)))
            } openVideo: {
                actions.openMedia(.file(FilePreviewItem(source: media.source, filename: media.filename, size: media.size)))
            }
        case .file(let file):
            OwnFileRow(file: file) {
                actions.openMedia(.file(FilePreviewItem(source: file.source, filename: file.filename, size: file.size)))
            }
        case .location(let description, let url):
            OwnLocationRow(description: description) { if let url { actions.openURL(url) } }
        case .poll(let question):
            OwnPollRow(question: question)
        case .deleted:
            OwnDeletedRow()
        case .unsupported(let what):
            OwnUnsupportedRow(what: what)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if message.isEdited, message.content != .deleted {
            Text("(bearbeitet)").font(Theme.Font.time).foregroundStyle(Theme.ink3)
                .accessibilityIdentifier("two.message.edited")
        }
        switch message.sendState {
        case .sent: EmptyView()
        case .sending:
            Text("Wird gesendet …").font(Theme.Font.time).foregroundStyle(Theme.ink3)
                .accessibilityIdentifier("two.message.sending")
        case .failed:
            Label("Nicht gesendet. Tippen zum Wiederholen", systemImage: "exclamationmark.circle")
                .font(Theme.Font.time).foregroundStyle(Theme.coralText)
                .accessibilityIdentifier("two.message.failed")
        }
        if !message.reactions.isEmpty {
            OwnReactionChips(reactions: message.reactions,
                             toggle: { actions.toggleReaction($0, message) },
                             more: { actions.showReactionPicker(message) })
        }
        if !actions.inThread, let thread = message.thread, let eventID = message.eventID {
            OwnThreadSummaryRow(roomID: actions.roomID, rootEventID: eventID, line: thread) { actions.openThread(eventID) }
        }
    }
}
