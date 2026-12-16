// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
//
// The Threads screen and the "Threads" row of #two: the same content, order and German texts
// as tab "one", drawn in the app's own style (Theme). Data: OwnThreadsStore.

import SwiftUI

/// Texts and sizes of the threads views, as tab "one" shows them.
enum OwnThreadsStyle {
    static let title = "Threads"
    static let emptyTitle = "Noch keine Threads"
    static let emptyText = "Wenn du in einem Thread schreibst oder einen beginnst, steht er hier."
    static func replies(_ count: Int) -> String {
        count == 0 ? "Noch keine Antworten" : count == 1 ? "1 Antwort" : "\(count) Antworten"
    }
    static func channel(_ name: String) -> String { name.hasPrefix("#") ? name : "#\(name)" }
    static func unread(_ count: Int) -> String { "\(count) ungelesen" }
    /// The composer's placeholder in a thread, as in tab "one".
    static let replyPlaceholder = "Antworten…"

    static let senderName = Font.system(size: 15, weight: .bold)
    static let time = Font.system(size: 12)
    static let summary = Font.system(size: 14, weight: .bold)
    static let preview = Font.system(size: 13)
    static let page = Theme.Space.page - 4
    static let avatar = Theme.Size.chatAvatar
    static let avatarGap: CGFloat = 12
    static let icon = "bubble.left.and.text.bubble.right"
    static var pills: OwnThreadPill.Renderer { .init(mine: Theme.badge, others: Theme.tealSoft) }
}

/// Every thread you take part in, newest activity first; a tap opens it.
struct OwnThreadsListView: View {
    @ObservedObject var store: OwnThreadsStore
    let open: (OwnThreadEntry) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.entries) { entry in
                    Button {
                        store.markSeen(roomID: entry.roomID, rootEventID: entry.rootEventID)
                        open(entry)
                    } label: {
                        OwnThreadRow(entry: entry, store: store)
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Theme.line).frame(height: 1)
                        .padding(.leading, OwnThreadsStyle.page + OwnThreadsStyle.avatar + OwnThreadsStyle.avatarGap)
                }
            }
        }
        .background(Theme.background)
        .overlay {
            if !store.hasLoaded {
                ProgressView()
            } else if store.entries.isEmpty {
                ContentUnavailableView(OwnThreadsStyle.emptyTitle, systemImage: OwnThreadsStyle.icon,
                                       description: Text(OwnThreadsStyle.emptyText))
            }
        }
        .task { await store.start() }
    }
}

/// "Threads" at the top of the #two room: a tap opens the list; the badge counts your threads
/// with unread replies.
struct OwnThreadsEntryRow: View {
    @ObservedObject var store: OwnThreadsStore
    let open: () -> Void

    var body: some View {
        Button(action: open) { OwnThreadsEntryLabel(store: store) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("threads-entry")
    }
}

/// The same row inside tab "two"'s navigation stack: it pushes the Threads list route.
struct OwnThreadsEntryLink: View {
    @ObservedObject var store: OwnThreadsStore

    var body: some View {
        NavigationLink(value: Router.ChatRoute.threads) { OwnThreadsEntryLabel(store: store) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("threads-entry")
    }
}

/// What the Threads row shows: the icon, "Threads", the news count and a chevron.
struct OwnThreadsEntryLabel: View {
    @ObservedObject var store: OwnThreadsStore

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: OwnThreadsStyle.icon)
                .foregroundStyle(Theme.teal)
            Text(OwnThreadsStyle.title)
                .font(OwnThreadsStyle.senderName)
                .foregroundStyle(Theme.ink)
            Spacer()
            if store.unreadCount > 0 {
                Text("\(store.unreadCount)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Theme.teal, in: Capsule())
                    .accessibilityLabel(OwnThreadsStyle.unread(store.unreadCount))
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink3)
        }
        .padding(.horizontal, OwnThreadsStyle.page)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .task { await store.start() }
    }
}

/// One thread: where it is, who started it with what (a named thread: its name instead of who
/// started it), how many replies and who wrote last.
struct OwnThreadRow: View {
    let entry: OwnThreadEntry
    @ObservedObject var store: OwnThreadsStore

    var body: some View {
        let isUnread = store.isUnread(entry)
        HStack(alignment: .top, spacing: OwnThreadsStyle.avatarGap) {
            MemberAvatar(userID: entry.rootSenderID, name: entry.rootSenderName ?? UserIDText.localpart(entry.rootSenderID),
                         roomID: entry.roomID, size: OwnThreadsStyle.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.isDirect ? entry.roomName : OwnThreadsStyle.channel(entry.roomName))
                        .font(OwnThreadsStyle.time.weight(.semibold))
                        .foregroundStyle(Theme.ink3)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(entry.lastActivity.formatted(.relative(presentation: .named)))
                        .font(OwnThreadsStyle.time)
                        .foregroundStyle(Theme.ink3)
                    if isUnread {
                        Circle().fill(Theme.badge).frame(width: Theme.Size.unreadDot, height: Theme.Size.unreadDot)
                    }
                }
                let name = store.name(roomID: entry.roomID, rootEventID: entry.rootEventID)
                // Who started it only for an unnamed thread: a named one has its name as title and
                // just the channel above it, as in tab "one".
                if name == nil {
                    Text(UserIDText.name(entry.rootSenderName, userID: entry.rootSenderID))
                        .font(OwnThreadsStyle.senderName)
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("thread.author")
                }
                if let name {
                    // A named thread: the name is its title, the start post one line below.
                    Text(name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .accessibilityIdentifier("thread.name")
                    entry.root.pillText(font: OwnThreadsStyle.preview)
                        .textRenderer(OwnThreadsStyle.pills)
                        .font(OwnThreadsStyle.preview)
                        .foregroundStyle(Theme.ink3)
                        .lineLimit(1)
                } else {
                    entry.root.pillText(font: .body)
                        .textRenderer(OwnThreadsStyle.pills)
                        .foregroundStyle(Theme.ink)
                        .fontWeight(isUnread ? .semibold : .regular)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(OwnThreadsStyle.replies(store.replies(for: entry)))
                        .font(OwnThreadsStyle.summary)
                        .foregroundStyle(Theme.teal)
                    if let latestID = entry.latestSenderID, let text = entry.latest {
                        Text("· \(UserIDText.name(entry.latestSenderName, userID: latestID)): \(text.pillText(font: OwnThreadsStyle.preview))")
                            .textRenderer(OwnThreadsStyle.pills)
                            .font(OwnThreadsStyle.preview)
                            .foregroundStyle(Theme.ink3)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, OwnThreadsStyle.page)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isUnread ? [.isButton, .updatesFrequently] : .isButton)
        .onAppear { store.loadReplyCount(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: entry.replies) }
    }
}

#endif
