import IBChatKit
import SwiftUI

/// The header of a #one thread (Philip, 2026-11-18, option 2): who started it and where. It
/// replaces Element X's header with the room's coloured letter, which said nothing to him.
/// The starter's small picture, "Thread von <Name>", "#<Raum>"; a tap opens the room at the
/// thread's root. A named thread (ThreadNames) shows its name on top and "von <Name> · #<Raum>"
/// below. It renames nothing: the thread menu's alert is the one way to rename (#392,
/// ThreadRename).
struct ThreadHeader: View {
    let thread: Router.ThreadRoute
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject private var names: ThreadNames
    @ObservedObject private var steps = ChatSteps.shared
    @State private var starter: (id: String, name: String)?

    init(thread: Router.ThreadRoute, session: ChatSession, router: Router) {
        self.thread = thread
        self.session = session
        self.router = router
        names = session.threadNames
    }

    private var step: ChatSteps.ThreadStep? { steps.thread(roomID: thread.roomID, root: thread.rootEventID) }
    private var threadName: String? { names.name(roomID: thread.roomID, rootEventID: thread.rootEventID) }

    var body: some View {
        header
            .task(id: thread) {
                starter = await loadStarter()
                await names.load(roomID: thread.roomID, rootEventID: thread.rootEventID, creator: starter?.id, force: true)
            }
    }

    @ViewBuilder private var avatar: some View {
        if let starter {
            MemberAvatar(userID: starter.id, name: starter.name, roomID: thread.roomID, size: 28)
        } else {
            AvatarShape.of(28).fill(Color.secondary.opacity(0.2)).frame(width: 28, height: 28)
        }
    }

    private var header: some View {
        Button {
            router.open(.message(roomID: thread.roomID, eventID: thread.rootEventID))
        } label: {
            HStack(spacing: 8) {
                avatar
                VStack(alignment: .leading, spacing: 0) {
                    Text(threadName ?? starter.map { "Thread von \($0.name)" } ?? "Thread")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    // Not on Normal: its sign, and in words where the silence comes from the room.
                    HStack(spacing: 4) {
                        ChatStepSign(step: step?.step)
                        Text(step?.throughRoom == true ? "\(ChatStepPicker.throughRoomTitle) · \(subtitle)" : subtitle)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(step?.throughRoom == true ? "" : ChatStepSign.spoken(step?.step) ?? "")
        .accessibilityIdentifier("thread.header")
        .accessibilityHint("Öffnet den Raum an dieser Stelle")
    }

    /// "von <Name> · #<Raum>" under a name, "#<Raum>" under "Thread von <Name>".
    private var subtitle: String {
        guard threadName != nil else { return "#\(roomName)" }
        return [starter.map { "von \($0.name)" }, "#\(roomName)"].compactMap { $0 }.joined(separator: " · ")
    }

    private var roomName: String {
        session.oneRooms.first { $0.id == thread.roomID }?.name
            ?? session.rooms.rooms.first { $0.id == thread.roomID }?.name
            ?? ""
    }

    private func loadStarter() async -> (id: String, name: String)? {
        let room = MatrixREST.segment(thread.roomID), event = MatrixREST.segment(thread.rootEventID)
        guard let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(event)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sender = json["sender"] as? String else { return nil }
        return (sender, await session.mentions.name(of: sender, session: session))
    }
}

/// The way from a thread on an iPad card to its room (#381). The card has no header (CardChat;
/// Thorsten, 2026-12-10), so a small "#Raum" capsule in its top trailing corner opens the room
/// at the thread's start, as a tap on ThreadHeader does on iPhone. The name is in the list
/// beside it. ThreadCardCorner puts it there, with the thread menu.
struct ThreadRoomLink: View {
    let thread: Router.ThreadRoute
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router

    private var roomName: String {
        let name = session.oneRooms.first { $0.id == thread.roomID }?.name
            ?? session.rooms.rooms.first { $0.id == thread.roomID }?.name
            ?? ""
        return name.hasPrefix("#") ? String(name.dropFirst()) : name
    }

    var body: some View {
        Button {
            router.open(.message(roomID: thread.roomID, eventID: thread.rootEventID))
        } label: {
            HStack(spacing: 4) {
                Text("#\(roomName)").lineLimit(1)
                Image(systemName: "arrow.up.forward").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color(.separator), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(roomName.isEmpty ? 0 : 1)
        .accessibilityLabel("Im Raum zeigen, #\(roomName)")
        .accessibilityIdentifier("thread.room")
    }
}

/// The top trailing corner of a thread's iPad card without a header (Threads, Für dich): the way to
/// the room and, at the right end of the same line, the thread menu (hub#165). The card has no
/// title to stand beside, by design (CardChat). Circle and capsule are 34 points high and 16
/// clear of the card's edge; the tap area of the menu is 44, which the paddings make up for. A long
/// room name is cut before the menu.
struct ThreadCardCorner: View {
    let thread: Router.ThreadRoute
    let session: ChatSession
    let router: Router
    let isChecked: Bool

    var body: some View {
        HStack(spacing: 3) {
            ThreadRoomLink(thread: thread, session: session, router: router)
            ThreadCardMenu(thread: thread, session: session, isChecked: isChecked)
                .background {
                    Circle().fill(.regularMaterial)
                        .overlay(Circle().stroke(Color(.separator), lineWidth: 0.5))
                        .frame(width: 34, height: 34)
                }
        }
        .padding(.top, 31)
        .padding(.trailing, 11)
        .padding(.leading, 16)
    }
}
