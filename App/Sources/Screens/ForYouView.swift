import SwiftUI

/// "Für dich" (Thorsten, 2026-11-17): mentions, threads you are in with new replies, and the
/// #one rooms with news, newest first. "Alles · Erwähnungen · Threads" on top; "Alle gelesen"
/// clears exactly what the filter shows. A tap opens the place: the thread at the reply, the
/// room at the message, the article's discussion.
struct ForYouView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var model: ForYouModel
    @ObservedObject var router: Router
    @State private var filter: ForYouModel.Filter = .all

    /// What was new when "Für dich" opened stays under "Neu" until it opens again: a read entry
    /// does not jump away under the finger (variant B, 2026-12-02).
    @State private var newWhenOpened: Set<String> = []
    /// A thread was pushed from here: its `onAppear` on the way back is not a new visit.
    @State private var backFromThread = false

    private var conversations: [ForYouModel.Conversation] { model.conversations(filter, me: session.userID) }

    /// A thread opens on top of the list (`Router.forYouPath`): back returns here, at the same
    /// place and filter, not into the thread's room.
    var body: some View {
        NavigationStack(path: $router.forYouPath) {
            list
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    if case .thread(let thread) = route {
                        ResolvedThreadScreen(thread: thread, screens: ChatScreens.provider(for: .forYou),
                                             session: session, router: router)
                            .toolbarBackground(Theme.background, for: .navigationBar)
                            .toolbarBackground(.visible, for: .navigationBar)
                            // The thread is #one's: the #one red, as in the chat tab.
                            .environment(\.oneTint, true)
                    }
                }
        }
    }

    @ViewBuilder private var list: some View {
        let all = conversations
        let fresh = all.filter { $0.unread > 0 || newWhenOpened.contains($0.id) }
        let read = all.filter { $0.unread == 0 && !newWhenOpened.contains($0.id) }
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                ScreenTitle("Für dich")
                if model.unreadCount(filter) > 0 {
                    Button("Alle gelesen") { Task { await model.markAllRead(filter) } }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.teal)
                        .padding(.trailing, Theme.Space.page)
                        .accessibilityIdentifier("foryou.markAllRead")
                }
            }
            Picker("Anzeigen", selection: $filter) {
                ForEach(ForYouModel.Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, 8)
            .accessibilityIdentifier("foryou.filter")

            if all.isEmpty {
                if session.mentions.hasLoaded {
                    ContentUnavailableView(emptyTitle, systemImage: "checkmark.circle",
                                           description: Text("Wenn dich jemand erwähnt oder in deinen Threads antwortet, steht es hier."))
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if !fresh.isEmpty {
                            section("Neu", fresh.count == 1 ? "1 Gespräch" : "\(fresh.count) Gespräche")
                            ForEach(fresh) { entry($0) }
                        }
                        if !read.isEmpty {
                            section("Gelesen", nil)
                            ForEach(read) { entry($0) }
                        }
                    }
                }
                .refreshable { session.mentions.reload() }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .onAppear {
            session.mentions.reload()
            // Back from a thread the list stays as it was: the entry just read keeps its place
            // under "Neu", so nothing moves under the reader's thumb.
            if backFromThread { backFromThread = false; return }
            newWhenOpened = Set(conversations.filter { $0.unread > 0 }.map(\.id))
        }
        .onChange(of: router.forYouPath.isEmpty) { _, empty in if !empty { backFromThread = true } }
        .onChange(of: filter) { newWhenOpened = Set(conversations.filter { $0.unread > 0 }.map(\.id)) }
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
        VStack(spacing: 0) {
            Button { open(conversation) } label: { ConversationRow(conversation: conversation) }
                .buttonStyle(.plain)
            Divider().overlay(Theme.line)
        }
        // A read entry moves from "Neu" to "Gelesen" under the same id, and the lazy stack kept
        // the old row: under "Gelesen" it still showed "1" and "1 ungelesen" (ReadStateUITests on
        // #115). The count in the id draws it anew.
        .id("\(conversation.id)|\(conversation.unread)")
    }

    private func open(_ conversation: ForYouModel.Conversation) {
        switch conversation.open {
        case .thread(let roomID, let root): router.openThread(roomID: roomID, rootEventID: root)
        case .mention(let mention): router.open(mention)
        case .room(let roomID): router.openRoom(roomID)
        }
    }

    private var emptyTitle: String {
        switch filter {
        case .all: "Alles gelesen"
        case .mentions: "Keine Erwähnungen"
        case .threads: "Noch keine Threads"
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
        HStack(alignment: .top, spacing: 12) {
            avatars
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(conversation.topic)
                        .font(.system(size: 15.5, weight: isNew ? .bold : .regular))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(MentionRow.shortTime(conversation.date))
                        .font(.system(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink3)
                }
                HStack(alignment: .center, spacing: 10) {
                    Text(meta)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink3)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isNew {
                        Text(conversation.unread > 99 ? "99+" : "\(conversation.unread)")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Theme.badge, in: Capsule())
                    }
                }
                if let latest = conversation.latest {
                    (Text(latest.name.isEmpty ? "" : latest.name + ": ").fontWeight(.semibold) + Text(latest.text))
                        .font(.system(size: 14.5))
                        .foregroundStyle(isNew ? Theme.ink2 : Theme.ink3)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isNew ? Theme.unread : Theme.background)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier(conversation.threadRoot == nil ? "foryou.room" : "foryou.thread")
    }

    /// Up to two people, the newest in front, stacked as in the draft.
    @ViewBuilder private var avatars: some View {
        let people = conversation.people.prefix(2)
        if people.count == 2 {
            ZStack(alignment: .topLeading) {
                avatar(people[people.startIndex], size: 26)
                avatar(people[people.startIndex + 1], size: 26)
                    .offset(x: 14, y: 14)
            }
            .frame(width: 40, height: 40, alignment: .topLeading)
        } else if let one = people.first {
            avatar(one, size: 36).frame(width: 40, height: 40)
        } else {
            Text("#").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.ink3)
                .frame(width: 40, height: 40)
        }
    }

    private func avatar(_ person: ForYouModel.Conversation.Person, size: CGFloat) -> some View {
        MemberAvatar(userID: person.id, name: person.name, roomID: conversation.roomID, size: size)
            .overlay(RoundedRectangle(cornerRadius: size * 0.225).stroke(isNew ? Theme.unread : Theme.background, lineWidth: 2))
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
