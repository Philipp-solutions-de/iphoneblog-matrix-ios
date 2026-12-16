import SwiftUI
import UIKit

/// The header of a #one thread (Philip, 2026-11-18, option 2): who started it and where. It
/// replaces Element X's header with the room's coloured letter, which said nothing to him.
/// The starter's small picture, "Thread von <Name>", "#<Raum>"; a tap opens the room at the
/// thread's root. A named thread (ThreadNames) shows its name on top and "von <Name> · #<Raum>"
/// below. For those who may rename it (ThreadNames' rule), a tap on the title line makes
/// the title editable where it is, as a tap on a document's name in a Mac app does (Thorsten,
/// 2026-12-04): Return or a tap elsewhere saves, an empty or unchanged field changes nothing. The
/// picture and the line below still open the room.
struct ThreadHeader: View {
    let thread: Router.ThreadRoute
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject private var names: ThreadNames
    @State private var starter: (id: String, name: String)?
    @State private var mayRename = false
    @State private var editing = false
    @State private var draft = ""
    @State private var failed = false

    init(thread: Router.ThreadRoute, session: ChatSession, router: Router) {
        self.thread = thread
        self.session = session
        self.router = router
        names = session.threadNames
    }

    private var threadName: String? { names.name(roomID: thread.roomID, rootEventID: thread.rootEventID) }

    var body: some View {
        Group {
            if editing { editor } else { header }
        }
        .task(id: thread) {
            starter = await loadStarter()
            await names.load(roomID: thread.roomID, rootEventID: thread.rootEventID, creator: starter?.id, force: true)
            mayRename = await names.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID)
        }
        // "Thread benennen" and "Namen ändern" in the thread menu edit here too (ThreadNameMenu).
        .onChange(of: names.renameRequest) { _, request in
            guard let request, request == thread else { return }
            names.renameRequest = nil
            startEditing()
        }
        .onReceive(names.$names.dropFirst()) { _ in
            Task { mayRename = await names.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID) }
        }
        .alert("Der Name ließ sich nicht sichern.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    /// The title in place, editable: the same picture and line below, the title a text field.
    private var editor: some View {
        HStack(spacing: 8) {
            avatar
            VStack(alignment: .leading, spacing: 0) {
                // A UIKit field: SwiftUI's focus does not reach a text field in the navigation bar,
                // and no keyboard came (the nightly run's title test). This one takes the focus
                // itself once it is in the window; Return or leaving it saves.
                TitleTextField(text: $draft, placeholder: starter.map { "Thread von \($0.name)" } ?? "Thread") { commit() }
                    .frame(minWidth: 180, minHeight: 20)
                Text([starter.map { "von \($0.name)" }, "#\(roomName)"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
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
                    if let threadName {
                        Text(threadName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .highPriorityGesture(renameTap, including: mayRename ? .all : .none)
                        Text([starter.map { "von \($0.name)" }, "#\(roomName)"].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(starter.map { "Thread von \($0.name)" } ?? "Thread")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .highPriorityGesture(renameTap, including: mayRename ? .all : .none)
                        Text("#\(roomName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("thread.header")
        .accessibilityHint("Öffnet den Raum an dieser Stelle")
        .modifier(RenameAction(enabled: mayRename) { startEditing() })
        // The thread menu's entries, for the iPad, which shows no menu button (ResolvedThreadScreen).
        .contextMenu {
            if mayRename, router.wide {
                Button { startEditing() } label: {
                    Label(threadName == nil ? "Thread benennen" : "Namen ändern", systemImage: "pencil")
                }
                if threadName != nil {
                    Button(role: .destructive) { removeName() } label: {
                        Label("Namen entfernen", systemImage: "xmark")
                    }
                }
            }
        }
    }

    private func removeName() {
        Task {
            do {
                try await names.rename(roomID: thread.roomID, rootEventID: thread.rootEventID, to: "")
            } catch {
                failed = true
            }
        }
    }

    private var renameTap: some Gesture {
        TapGesture().onEnded { startEditing() }
    }

    private func startEditing() {
        guard mayRename, !editing else { return }
        draft = threadName ?? ""
        editing = true
    }

    /// Saves a new, non-empty name; "Namen entfernen" in the menu removes one.
    private func commit() {
        guard editing else { return }
        editing = false
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != threadName else { return }
        Task {
            do {
                try await names.rename(roomID: thread.roomID, rootEventID: thread.rootEventID, to: name)
            } catch {
                failed = true
            }
        }
    }

    private var roomName: String {
        session.oneRooms.first { $0.id == thread.roomID }?.name
            ?? session.rooms.rooms.first { $0.id == thread.roomID }?.name
            ?? ""
    }

    private func loadStarter() async -> (id: String, name: String)? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        guard let room = thread.roomID.addingPercentEncoding(withAllowedCharacters: allowed),
              let event = thread.rootEventID.addingPercentEncoding(withAllowedCharacters: allowed),
              let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(event)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sender = json["sender"] as? String else { return nil }
        return (sender, await session.mentions.name(of: sender, session: session))
    }
}

/// VoiceOver reads the header as one button that opens the room; the rename is an action on it.
private struct RenameAction: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: Text("Thread umbenennen"), action)
        } else {
            content
        }
    }
}

/// The thread title, editable in place: a UITextField that becomes first responder as soon as it
/// is in a window, which a SwiftUI TextField in a toolbar item did not.
private struct TitleTextField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let done: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FocusingField {
        let field = FocusingField()
        field.placeholder = placeholder
        field.font = UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        field.returnKeyType = .done
        field.autocapitalizationType = .sentences
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.accessibilityIdentifier = "thread.title.field"
        field.text = text
        return field
    }

    func updateUIView(_ field: FocusingField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: TitleTextField
        init(_ parent: TitleTextField) { self.parent = parent }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return false
        }
        func textFieldDidEndEditing(_ field: UITextField) { parent.done() }
    }

    final class FocusingField: UITextField {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}

/// The way from a thread on an iPad card to its room (#381). The card has no header (CardChat;
/// Thorsten, 2026-12-10), so a small "#Raum" capsule in its top trailing corner opens the room
/// at the thread's start, as a tap on ThreadHeader does on iPhone. The name is in the list
/// beside it.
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
        .padding(.top, 36)
        .padding(.trailing, 16)
        .opacity(roomName.isEmpty ? 0 : 1)
        .accessibilityLabel("Im Raum zeigen, #\(roomName)")
        .accessibilityIdentifier("thread.room")
    }
}
