//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The list of "Direkt" (hub#234, design B): the conversations of two, with "Anfragen" on top.

#if DIRECT_MESSAGES
import IBChatKit
import SwiftUI

/// Red, as every dot in the chat.
struct NewsDot: View {
    var body: some View { Circle().fill(Theme.oneRed).frame(width: Theme.Size.unreadDot, height: Theme.Size.unreadDot).accessibilityHidden(true) }
}

/// One row of "Direkt": a conversation, or a request of the reader's own that waits.
struct ConversationEntry: Identifiable, Equatable {
    enum Kind: Equatable { case conversation, waiting }

    /// The room, or the request.
    let id: String
    let kind: Kind
    let personID: String
    let name: String
    let line: String
    let date: Date
    var unread = 0
    var isMarked = false

    /// The newest message first, muted ones too; every number here repeats the row in "Für dich".
    static func all(partners: [String: ForYouModel.Conversation.Person], rooms: [RoomSummary], conversations: [DirectMessagesAnswer.Conversation],
                    waiting: [DirectMessagesAnswer.Sent], names: (String) -> String, me: String, marked: Set<String>,
                    unread: (String) -> Int) -> [ConversationEntry] {
        let summaries = Dictionary(rooms.map { ($0.id, $0) }) { first, _ in first }
        let opened = Dictionary(conversations.map { ($0.roomID, $0.openedTS) }) { first, _ in first }
        let talks = partners.map { room, person in
            let summary = summaries[room]
            // Not map(Double.init): for a UInt64 that is the number with these bits.
            let time = summary?.lastActivity.map { Double($0) } ?? opened[room].map { Double($0) } ?? 0
            return ConversationEntry(id: room, kind: .conversation, personID: person.id, name: person.name,
                                     line: DirectMessagesTexts.lastLine(summary?.lastLine, isMine: summary?.lastSenderID == me),
                                     date: Date(timeIntervalSince1970: time / 1000), unread: unread(room), isMarked: marked.contains(room))
        }
        let asked = waiting.map {
            ConversationEntry(id: $0.id, kind: .waiting, personID: $0.to, name: names($0.to), line: "Anfrage wartet",
                              date: Date(timeIntervalSince1970: Double($0.sentTS) / 1000))
        }
        return (talks + asked).sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }
}

struct ConversationsList: View {
    let session: ChatSession
    @ObservedObject var direct: DirectMessages
    @ObservedObject var model: ForYouModel
    let router: Router
    /// "Neue Nachricht"; nil while nobody can be found by name.
    let startNew: (() -> Void)?
    @ObservedObject private var rooms: RoomListModel
    @ObservedObject private var steps = ChatSteps.shared

    init(session: ChatSession, direct: DirectMessages, model: ForYouModel, router: Router, startNew: (() -> Void)?) {
        self.session = session
        self.direct = direct
        self.model = model
        self.router = router
        self.startNew = startNew
        rooms = session.rooms
    }

    private var entries: [ConversationEntry] {
        ConversationEntry.all(partners: model.partners, rooms: rooms.rooms, conversations: direct.answer?.conversations ?? [],
                              waiting: direct.waiting, names: direct.name(of:), me: session.userID,
                              marked: model.markedRooms.subtracting(direct.conversations(with: session.mentions.blocked)),
                              unread: model.unread(inConversation:))
    }

    var body: some View {
        let entries = entries
        ScrollView {
            LazyVStack(spacing: 0) {
                // The Foyer's card has no bar for it.
                if router.wide, let startNew {
                    NewMessageButton(onCard: true, action: startNew)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, CardEdge.side)
                        // The list begins 8 points below the card's edge (FoyerTab): in all where a
                        // page's own buttons stand.
                        .padding(.top, CardEdge.top - 8).padding(.bottom, 8)
                }
                if !direct.requests.isEmpty {
                    requestsRow
                    Divider().overlay(Theme.line).padding(.leading, 70)
                }
                ForEach(entries) { entry in
                    row(entry)
                    if entry.id != entries.last?.id { Divider().overlay(Theme.line).padding(.leading, 70) }
                }
            }
            .padding(.bottom, 16)
        }
        .overlay {
            if entries.isEmpty, direct.requests.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Gespräche", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text(startNew == nil ? "Tippe im Chat auf einen Namen, um jemandem eine Kontaktanfrage zu schicken."
                        : "Such jemanden aus #one oder tippe im Chat auf einen Namen. Zuerst schickst du eine Kontaktanfrage.")
                } actions: {
                    if let startNew { Button("Neue Nachricht", action: startNew).accessibilityIdentifier("directs.newEmpty") }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .refreshable { await direct.refresh() }
    }

    private var requestsRow: some View {
        Button { router.openDirect(.requests) } label: {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.teal)
                    .frame(width: 40, height: 40)
                    .background(Theme.tealSoft, in: AvatarShape.of(40))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Anfragen").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(asking).font(.system(size: 14)).foregroundStyle(Theme.ink2).lineLimit(1)
                }
                Spacer(minLength: 8)
                if direct.hasNewRequest { NewsDot() }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
            .modifier(EntryRow())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(direct.hasNewRequest ? "Anfragen, neu" : "Anfragen")
        .accessibilityValue(asking)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("conversations.requests")
    }

    private var asking: String { DirectMessagesTexts.asking(direct.requests.map { direct.name(of: $0.from) }) }

    private func row(_ entry: ConversationEntry) -> some View {
        let isTalk = entry.kind == .conversation
        let step = isTalk ? steps.room(entry.id) : nil
        return Button {
            router.openDirect(isTalk ? .conversation(entry.id, eventID: nil) : .sent(entry.id))
        } label: {
            HStack(spacing: 12) {
                MemberAvatar(userID: entry.personID, name: entry.name, roomID: isTalk ? entry.id : nil, size: 40)
                    .activeDot(entry.personID, size: 40, on: Theme.background)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(entry.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        if step == .muted { ChatStepSign(step: step).foregroundStyle(Theme.ink3) }
                    }
                    HStack(spacing: 4) {
                        if !isTalk { Image(systemName: "clock").font(.system(size: 12)) }
                        Text(entry.line).lineLimit(1)
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(entry.unread > 0 ? Theme.ink : Theme.ink3)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 5) {
                    if entry.date.timeIntervalSince1970 > 0 {
                        Text(MentionRow.shortTime(entry.date)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.ink3)
                    }
                    if entry.unread > 0 {
                        Text(NewsMark.count(entry.unread))
                            .font(Theme.Font.badge).foregroundStyle(.white)
                            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                            .background(Theme.oneRed, in: Capsule())
                    } else if entry.isMarked {
                        NewsDot()
                    }
                }
            }
            .modifier(EntryRow())
        }
        .buttonStyle(.plain)
        .contextMenu { if isTalk { menu(entry, step: step) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(entry, step: step))
        .activeValue(entry.personID)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(isTalk ? "conversations.row" : "conversations.waiting")
    }

    @ViewBuilder private func menu(_ entry: ConversationEntry, step: ChatStep?) -> some View {
        if entry.unread > 0 || entry.isMarked {
            Button {
                Task {
                    await session.readConversation(entry.id)
                    if entry.isMarked { await model.setRoomMark(entry.id, marked: false) }
                }
            } label: { Label("Als gelesen markieren", systemImage: "checkmark.circle") }
        } else {
            Button { Task { await model.setRoomMark(entry.id, marked: true) } } label: {
                Label("Als ungelesen markieren", systemImage: "circlebadge.fill")
            }
        }
        if steps.actions != nil {
            ChatStepPicker(step: step, steps: ChatStepPicker.conversationSteps) { steps.choose($0, roomID: entry.id) }
        }
    }

    private func spoken(_ entry: ConversationEntry, step: ChatStep?) -> String {
        var parts = [entry.name]
        if entry.unread > 0 { parts.append(DirectMessagesTexts.unread(entry.unread)) } else if entry.isMarked { parts.append("neu") }
        if step == .muted, let muted = ChatStepSign.spoken(step) { parts.append(muted) }
        if !entry.line.isEmpty { parts.append(entry.line) }
        if entry.date.timeIntervalSince1970 > 0 { parts.append(MentionRow.shortTime(entry.date)) }
        return parts.joined(separator: ", ")
    }
}

private struct EntryRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
    }
}
#endif
