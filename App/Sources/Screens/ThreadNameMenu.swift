import SwiftUI

/// The thread menu (…) beside the thread's header: "Mitteilungen für diesen Thread" for everyone
/// (ios#418, a push rule in NotificationPrefs), and "Thread benennen", "Namen ändern",
/// "Namen entfernen" for those who may rename the thread (ThreadNames' rule). Naming opens the
/// rename alert, the one way to rename a thread (#392, ThreadRename).
struct ThreadNameMenu: View {
    let thread: Router.ThreadRoute
    let mayRename: Bool
    @ObservedObject private var names: ThreadNames
    @ObservedObject private var prefs: NotificationPrefs
    @State private var rename: ThreadRename?

    init(thread: Router.ThreadRoute, session: ChatSession, mayRename: Bool) {
        self.thread = thread
        self.mayRename = mayRename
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
                .accessibilityLabel("Thread-Menü")
        }
        .accessibilityIdentifier("thread.menu")
        .threadRenameAlert($rename,
                           current: { names.name(roomID: $0, rootEventID: $1) },
                           save: { try await names.rename(roomID: $0, rootEventID: $1, to: $2) })
    }
}
