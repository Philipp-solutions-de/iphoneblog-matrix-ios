import SwiftUI

/// The thread menu (…) beside the thread's header: "Mitteilungen für diesen Thread" for everyone
/// (ios#418, a push rule in NotificationPrefs), and "Thread benennen", "Namen ändern",
/// "Namen entfernen" for those who may rename the thread (ThreadNames' rule). Naming opens the
/// rename alert, the one way to rename a thread (#392, ThreadRename).
struct ThreadNameMenu: View {
    let thread: Router.ThreadRoute
    let mayRename: Bool
    /// The side of the symbol's square tap area; nil: as large as the symbol (a bar gives its own).
    let tapArea: CGFloat?
    @ObservedObject private var names: ThreadNames
    @ObservedObject private var prefs: NotificationPrefs
    @State private var rename: ThreadRename?

    init(thread: Router.ThreadRoute, session: ChatSession, mayRename: Bool, tapArea: CGFloat? = nil) {
        self.thread = thread
        self.mayRename = mayRename
        self.tapArea = tapArea
        names = session.threadNames
        prefs = session.notificationPrefs
    }

    private var current: String? { names.name(roomID: thread.roomID, rootEventID: thread.rootEventID) }

    private var following: Binding<Bool> {
        Binding(get: { prefs.isFollowing(roomID: thread.roomID, rootEventID: thread.rootEventID) },
                set: { prefs.setFollowing($0, roomID: thread.roomID, rootEventID: thread.rootEventID) })
    }

    var body: some View {
        Menu {
            Toggle(isOn: following) {
                Label("Mitteilungen für diesen Thread", systemImage: "bell")
            }
            .accessibilityIdentifier("thread.notify")
            // A divider, not a Section: in a Section the buttons lost their identifiers.
            if mayRename {
                Divider()
                Button {
                    rename = .edit(roomID: thread.roomID, rootEventID: thread.rootEventID, current: current)
                } label: {
                    Label(current == nil ? "Thread benennen" : "Namen ändern", systemImage: "pencil")
                }
                .accessibilityIdentifier("thread.rename")
            }
            if mayRename, current != nil {
                Button(role: .destructive) {
                    rename = .remove(roomID: thread.roomID, rootEventID: thread.rootEventID)
                } label: {
                    Label("Namen entfernen", systemImage: "xmark")
                }
                .accessibilityIdentifier("thread.rename.remove")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: tapArea, height: tapArea)
                .contentShape(Rectangle())
                .accessibilityLabel("Thread-Menü")
        }
        .accessibilityIdentifier("thread.menu")
        .threadRenameAlert($rename,
                           current: { names.name(roomID: $0, rootEventID: $1) },
                           save: { try await names.rename(roomID: $0, rootEventID: $1, to: $2) })
    }
}

/// The thread menu on an iPad card (hub#165): the iPhone's, with a tap area of 44 points, and its
/// own look at whether the reader may name the thread. Its place is kept while the thread is
/// checked (ResolvedThreadScreen), so nothing beside it moves.
struct ThreadCardMenu: View {
    let thread: Router.ThreadRoute
    let session: ChatSession
    let isChecked: Bool
    @State private var mayRename = false

    var body: some View {
        ThreadNameMenu(thread: thread, session: session, mayRename: mayRename, tapArea: 44)
            .font(.system(size: 20))
            .fixedSize()
            .opacity(isChecked ? 1 : 0)
            .disabled(!isChecked)
            .accessibilityHidden(!isChecked)
            .task(id: thread) { await askMayRename() }
            // A new title can take the right away (a member's first name) or give it.
            .onReceive(session.threadNames.$names.dropFirst()) { _ in Task { await askMayRename() } }
    }

    private func askMayRename() async {
        mayRename = await session.threadNames.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID)
    }
}
