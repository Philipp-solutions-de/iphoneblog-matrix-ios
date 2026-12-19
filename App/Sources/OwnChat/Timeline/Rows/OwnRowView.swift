// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// What a row may ask of its timeline. two-rows adds the menu's actions here (reply, edit,
/// delete, copy link, report).
struct OwnRowActions {
    var openThread: (String) -> Void
    var openUser: (String) -> Void
    var toggleReaction: (String, OwnMessage) -> Void
    var retry: (OwnMessage) -> Void
    /// The rows sit in a thread: no thread summaries, no tap into a thread.
    var inThread: Bool
}

/// One cell: picks the row view for the item's kind. Each kind has its own file in this folder,
/// so two-rows can deepen one without touching the others.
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
        case .tombstone(let tombstone):
            OwnTombstoneRow(tombstone: tombstone)
        case .readMarker, .timelineStart:
            EmptyView()
        }
    }
}

/// A message's frame: the sender's avatar and name on the first message of a run, the content
/// by kind, then "bearbeitet", the send state, the reactions and the thread summary.
struct OwnMessageRow: View {
    let message: OwnMessage
    let startsGroup: Bool
    let isHighlighted: Bool
    let actions: OwnRowActions
    @ObservedObject private var style = OwnChatStyle.shared

    /// A deleted account (DeletedAccounts): its erased message, or any message of an account
    /// the bot lists. The letter avatar, never a picture.
    private var isDeletedAccount: Bool {
        message.content == .deletedAccount || style.deleted.contains(message.senderID)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if startsGroup {
                Button { actions.openUser(message.senderID) } label: {
                    if isDeletedAccount {
                        InitialsAvatar(name: DeletedAccounts.anonName, size: Theme.Size.chatAvatar)
                    } else {
                        MemberAvatar(userID: message.senderID, name: DeletedAccounts.shownName(message.senderID, given: message.senderName))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            } else {
                Color.clear.frame(width: Theme.Size.chatAvatar, height: 1)
            }
            VStack(alignment: .leading, spacing: 4) {
                if startsGroup {
                    OwnSenderHeader(message: message, openUser: actions.openUser)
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
        .onTapGesture {
            if message.sendState == .failed { actions.retry(message); return }
            // As in "one": a tap on a message opens its thread, also to start one.
            if !actions.inThread, let eventID = message.eventID { actions.openThread(eventID) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("two.message")
    }

    @ViewBuilder
    private var content: some View {
        switch message.content {
        case .text(let body, _, let style):
            OwnTextRow(text: body, style: style, senderName: DeletedAccounts.shownName(message.senderID, given: message.senderName, deleted: self.style.deleted))
        case .image(let image):
            OwnImageRow(image: image)
        case .deleted:
            OwnDeletedRow()
        case .deletedAccount:
            OwnDeletedAccountRow()
        case .unsupported(let what):
            OwnUnsupportedRow(what: what)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if message.isEdited {
            Text("(bearbeitet)").font(Theme.Font.time).foregroundStyle(Theme.ink3)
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
            OwnReactionChips(reactions: message.reactions) { actions.toggleReaction($0, message) }
        }
        if !actions.inThread, message.threadReplies > 0, let eventID = message.eventID {
            Button { actions.openThread(eventID) } label: {
                Text(message.threadReplies == 1 ? "1 Antwort" : "\(message.threadReplies) Antworten")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.teal)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("two.message.thread")
        }
    }
}

#endif
