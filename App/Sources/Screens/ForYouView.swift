import SwiftUI

/// "Für dich" (Thorsten, 2026-11-17): mentions, threads you are in with new replies, and the
/// #one rooms with news, newest first. "Alles · Erwähnungen · Threads" on top; "Alle gelesen"
/// clears exactly what the filter shows. A tap opens the place: the thread at the reply, the
/// room at the message, the article's discussion.
struct ForYouView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var model: ForYouModel
    @ObservedObject var router: Router
    /// The inbox alone, no filters (Thorsten, 2026-12-06, design A2): what needs you on top,
    /// the read ones folded under "Gelesen". Every thread, yours too, is in #one → Threads.
    private let filter: ForYouModel.Filter = .all
    @State private var showRead = false

    /// What was new when "Für dich" opened stays under "Neu" until it opens again: a read entry
    /// does not jump away under the finger (variant B, 2026-12-02).
    @State private var newWhenOpened: Set<String> = []
    /// A thread was pushed from here: its `onAppear` on the way back is not a new visit.
    @State private var backFromThread = false

    private var conversations: [ForYouModel.Conversation] { model.conversations(filter, me: session.userID) }

    /// What a row opens goes on top of the list (`Router.forYouPath`): back returns here, at the
    /// same place, not into the thread's room or the Blog tab (issue 214).
    var body: some View {
        if router.wide {
            // Wide: the list beside what it opened, as the web chat (Thorsten, 2026-12-10).
            // "Alle gelesen" beside the title: this layout has no navigation bar for it (#381).
            WideListDetail(title: "Für dich", listWidth: 380, accessory: AnyView(markAllRead)) {
                list
            } detail: {
                NavigationStack {
                    if let route = router.forYouPath.last {
                        destination(route)
                            .id(route)
                            .miniPlayerRoom(router)
                    } else {
                        ContentUnavailableView("Nichts offen", systemImage: "tray",
                                               description: Text("Wähle links ein Gespräch."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.background)
                    }
                }
            }
        } else {
            NavigationStack(path: $router.forYouPath) {
                list
                    .tabTitle("Für dich", id: "foryou")
                    .navigationDestination(for: Router.ForYouRoute.self) { route in
                        destination(route)
                            .miniPlayerRoom(router)
                            .toolbarBackground(Theme.background, for: .navigationBar)
                            .toolbarBackground(.visible, for: .navigationBar)
                    }
            }
        }
    }

    @ViewBuilder private func destination(_ route: Router.ForYouRoute) -> some View {
        let screens = ChatScreens.provider(for: .forYou)
        switch route {
        case .thread(let thread):
            ResolvedThreadScreen(thread: thread, screens: screens, session: session, router: router, atFirstNew: true)
                // The thread is #one's: the #one red, as in the chat tab.
                .environment(\.oneTint, true)
                .modifier(CardChatOnWide(wide: router.wide))
                .overlay(alignment: .topTrailing) {
                    if router.wide { ThreadRoomLink(thread: thread, session: session, router: router) }
                }
        case .message(let roomID, let eventID):
            ForYouRoomScreen(roomID: roomID, eventID: eventID, screens: screens, session: session)
                .environment(\.oneTint, true)
                .modifier(CardChatOnWide(wide: router.wide))
        case .room(let roomID):
            ForYouRoomScreen(roomID: roomID, eventID: nil, screens: screens, session: session)
                .environment(\.oneTint, true)
                .modifier(CardChatOnWide(wide: router.wide))
        case .discussion(let root):
            DiscussionView(route: .thread(rootEventID: root), session: session, router: router)
        }
    }

    @ViewBuilder private var list: some View {
        let all = conversations
        let fresh = all.filter { $0.unread > 0 || newWhenOpened.contains($0.id) }
        let read = all.filter { $0.unread == 0 && !newWhenOpened.contains($0.id) }
        VStack(spacing: 0) {
            // The count as Mail says it (no "Dinge"): "3 ungelesen", "Alles gelesen".
            Text(fresh.isEmpty ? "Alles gelesen" : "\(fresh.count) ungelesen")
                .font(.system(size: 15))
                .foregroundStyle(Theme.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, 10)

            if all.isEmpty {
                if session.mentions.hasLoaded {
                    ContentUnavailableView("Alles gelesen", systemImage: "checkmark.circle",
                                           description: Text("Wenn dich jemand erwähnt oder in deinen Threads antwortet, steht es hier."))
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(fresh) { entry($0) }
                        if !read.isEmpty {
                            Button { withAnimation(.snappy) { showRead.toggle() } } label: {
                                HStack {
                                    Text("Gelesen · \(read.count)")
                                    Spacer()
                                    Image(systemName: showRead ? "chevron.down" : "chevron.right")
                                }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.ink3)
                                .padding(.horizontal, 4)
                                .padding(.top, fresh.isEmpty ? 0 : 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("foryou.readToggle")
                            if showRead { ForEach(read) { entry($0) } }
                        }
                    }
                    .padding(.horizontal, Theme.Space.page - 4)
                    .padding(.bottom, 16)
                }
                .refreshable {
                    session.mentions.reload()
                    session.threadMarks.reload(force: true)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        // "Alle gelesen" as the tab's glass button on the right of its title (#200); the wide
        // layout has no bar and draws it beside its title instead (#381).
        .toolbar {
            if !router.wide, model.unreadCount(filter) > 0 {
                ToolbarItem(placement: .topBarTrailing) { markAllReadButton }
            }
        }
        .onAppear { shown() }
        // iOS 26's Tab keeps a tab's view alive and does not call onAppear again when the tab is
        // chosen again (since the search tab, 2026-12-06): what was read elsewhere stayed "ungelesen"
        // (ReadStateUITests). So the tab's selection reloads too.
        .onChange(of: router.tab) { _, tab in if tab == .forYou { shown() } }
        .onChange(of: router.forYouPath.isEmpty) { _, empty in if !empty { backFromThread = true } }
    }

    /// "Alle gelesen": exactly what the filter shows, while something is unread.
    private var markAllReadButton: some View {
        Button { Task { await model.markAllRead(filter) } } label: {
            Image(systemName: "checkmark")
        }
        .tint(Theme.teal)
        .accessibilityLabel("Alle gelesen")
        .accessibilityIdentifier("foryou.markAllRead")
    }

    /// The same beside the wide layout's title, at the size of the Threads list's density switch.
    @ViewBuilder private var markAllRead: some View {
        if model.unreadCount(filter) > 0 {
            markAllReadButton
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    /// The list is shown: reload, and what is new now stays under "Neu" until it shows again.
    /// Back from a thread the list stays as it was: the entry just read keeps its place under
    /// "Neu", so nothing moves under the reader's thumb.
    private func shown() {
        session.mentions.reload()
        // A thread marked "ungelesen" on the web shows here too (ThreadMarks).
        session.threadMarks.reload()
        // A thread read on the web or another device shows read here too (hub#54).
        ChatScreens.element.refreshThreadReads()
        if backFromThread { backFromThread = false; return }
        newWhenOpened = Set(conversations.filter { $0.unread > 0 }.map(\.id))
    }

    private func section(_ title: String, _ count: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let count { Text(count).fontWeight(.regular) }
        }
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(Theme.ink3)
        .padding(.horizontal, Theme.Space.page)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .accessibilityAddTraits(.isHeader)
    }

    private func entry(_ conversation: ForYouModel.Conversation) -> some View {
        Button { open(conversation) } label: {
            ConversationRow(conversation: conversation)
                // The conversation open beside the list (iPad): a teal ground and rim, as the
                // Threads tab marks its open thread (Thorsten, 2026-12-10).
                .overlay {
                    if router.wide, isOpen(conversation) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.teal.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.teal, lineWidth: 2))
                            .allowsHitTesting(false)
                    }
                }
        }
            .buttonStyle(.plain)
            .accessibilityAddTraits(router.wide && isOpen(conversation) ? .isSelected : [])
        // An inbox row's menu (the web's, chat-web#84): the one of the two that fits.
        .contextMenu {
            if conversation.unread > 0 {
                Button { Task { await model.markRead(conversation) } } label: {
                    Label("Als gelesen markieren", systemImage: "checkmark.circle")
                }
            } else {
                Button { Task { await model.markUnread(conversation) } } label: {
                    Label("Als ungelesen markieren", systemImage: "circlebadge.fill")
                }
            }
        }
        .accessibilityAction(named: Text(conversation.unread > 0 ? "Als gelesen markieren" : "Als ungelesen markieren")) {
            Task { conversation.unread > 0 ? await model.markRead(conversation) : await model.markUnread(conversation) }
        }
        // A read entry moves from "Neu" to "Gelesen" under the same id, and the lazy stack kept
        // the old row: under "Gelesen" it still showed "1" and "1 ungelesen" (ReadStateUITests on
        // #115). The count in the id draws it anew.
        .id("\(conversation.id)|\(conversation.unread)")
    }

    /// Whether the detail beside the list shows this conversation.
    private func isOpen(_ conversation: ForYouModel.Conversation) -> Bool {
        guard let shown = router.forYouPath.last else { return false }
        switch (conversation.open, shown) {
        case (.thread(let roomID, let root), .thread(let t)): return t.roomID == roomID && t.rootEventID == root
        case (.thread(_, let root), .discussion(let r)): return r == root
        case (.room(let roomID), .room(let id)): return id == roomID
        case (.mention(let m), .message(_, let eventID)): return m.id == eventID
        case (.mention(let m), .thread(let t)):
            if case .channel(_, let root?, _) = m.place { return root == t.rootEventID }
            return false
        case (.mention(let m), .discussion(let r)):
            if case .discussion(let root, _) = m.place { return root == r }
            return false
        default: return false
        }
    }

    private func open(_ conversation: ForYouModel.Conversation) {
        switch conversation.open {
        case .thread(let roomID, let root): router.openThread(roomID: roomID, rootEventID: root)
        case .mention(let mention): router.open(mention)
        case .room(let roomID): router.openRoomFromForYou(roomID)
        }
    }
}

/// A room opened from "Für dich", with its own header (no room bar), at a message if a mention
/// named one. The message is asked for once the screen is up: the #one tab may hold the same
/// room alive, and asked earlier, that screen took the request and this one opened where the
/// reader stopped.
private struct ForYouRoomScreen: View {
    let roomID: String
    let eventID: String?
    let screens: ChatScreenProviding
    let session: ChatSession
    @State private var focused = false

    var body: some View {
        screens.roomScreen(roomID: roomID, host: session)
            .id(roomID)
            .task {
                guard let eventID, !focused else { return }
                focused = true
                screens.focus(roomID: roomID, eventID: eventID)
            }
    }
}

/// One conversation in "Für dich", variant B "Worum es geht" (Thorsten, phlp and Alex,
/// 2026-12-02): the topic in bold beside up to two avatars; a grey line with the room, why it is
/// here and who took part; the newest message on one line; the time, and under it what is new.
/// Unread keeps the tinted background. Names and rooms are not coloured, mentions no pills.
struct ConversationRow: View {
    let conversation: ForYouModel.Conversation

    private var isNew: Bool { conversation.unread > 0 }

    var body: some View {
        // A thread is the thread card (design A2, 2026-12-06): context, name or start post, the
        // newest reply, the footer. A mention or a room with news is the same card, smaller.
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(context).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(MentionRow.shortTime(conversation.date)).font(.system(size: 12)).monospacedDigit()
            }
            .foregroundStyle(Theme.ink3)
            if conversation.threadRoot != nil {
                if conversation.named {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.teal)
                        Text(conversation.topic).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(2)
                    }
                } else {
                    Text(conversation.topic).font(.system(size: 15)).foregroundStyle(Theme.ink).lineLimit(2)
                }
            }
            if let latest = conversation.latest {
                (Text(latest.name.isEmpty ? "" : latest.name + ": ").fontWeight(.semibold) + Text(latest.text))
                    .font(.system(size: conversation.threadRoot == nil ? 15 : 14))
                    .foregroundStyle(isNew ? Theme.ink2 : Theme.ink3)
                    .lineLimit(conversation.threadRoot == nil ? 2 : 1)
            }
            if conversation.threadRoot != nil {
                HStack(spacing: 8) {
                    if !conversation.named {
                        Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.teal)
                    }
                    avatars
                    if let replies = conversation.replies {
                        Text(replies == 1 ? "1 Antwort" : "\(replies) Antworten")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.teal)
                    }
                    if isNew {
                        Text("\(conversation.unread > 99 ? "99+" : "\(conversation.unread)") neu")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 1)
                            .background(Theme.teal, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
                }
            } else if isNew {
                Text(conversation.reason == .room ? "\(conversation.unread) neue Nachrichten" : "\(conversation.unread) neu")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isNew ? Theme.tealSoft.opacity(0.55) : Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isNew ? Theme.teal.opacity(0.22) : Theme.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier(conversation.threadRoot == nil ? "foryou.room" : "foryou.thread")
    }

    /// "#bugs · Antwort in deinem Thread", "#allgemein · erwähnt dich".
    private var context: String {
        let why: String
        switch conversation.reason {
        case .mention: why = "erwähnt dich"
        case .thread: why = isNew ? "Antwort in deinem Thread" : "Dein Thread"
        case .room: why = "Neue Nachrichten"
        }
        return [conversation.place, why].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Up to three people, overlapping, as in the thread card's footer.
    private var avatars: some View {
        HStack(spacing: -6) {
            ForEach(Array(conversation.people.prefix(3).enumerated()), id: \.offset) { _, person in
                // The ring that parts the overlapping avatars takes the avatars' own shape: a
                // circle on the rounded square drew two shapes on a letter avatar (#311).
                MemberAvatar(userID: person.id, name: person.name, roomID: conversation.roomID, size: 20)
                    .overlay(AvatarShape.of(20).stroke(isNew ? Theme.tealSoft : Theme.surface, lineWidth: 1.5))
            }
        }
    }

    private var reason: String {
        switch conversation.reason {
        case .mention: "Erwähnt dich"
        case .thread: "Dein Thread"
        case .room: "Neue Nachrichten"
        }
    }

    /// "Dominic, Kyrios und du".
    private var who: String {
        var names = conversation.people.map(\.name)
        if conversation.withMe { names.append("du") }
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2, 3: return names.dropLast().joined(separator: ", ") + " und " + names.last!
        default: return names.prefix(2).joined(separator: ", ") + " und \(names.count - 2) weitere"
        }
    }

    private var meta: String { [conversation.place, reason, who].filter { !$0.isEmpty }.joined(separator: " · ") }

    private var accessibilityText: String {
        var parts = [conversation.topic, meta]
        if let replies = conversation.replies { parts.append(replies == 1 ? "1 Antwort" : "\(replies) Antworten") }
        if let latest = conversation.latest { parts.append(latest.name.isEmpty ? latest.text : latest.name + ": " + latest.text) }
        parts.append(MentionRow.shortTime(conversation.date))
        if isNew { parts.append("\(conversation.unread) ungelesen") }
        return parts.joined(separator: ", ")
    }
}

/// The Foyer's card layout for a chat opened from "Für dich", on the iPad only.
private struct CardChatOnWide: ViewModifier {
    let wide: Bool
    func body(content: Content) -> some View {
        if wide { content.modifier(CardChat()) } else { content }
    }
}
