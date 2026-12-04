import SwiftUI

/// The thread menu (…) beside the thread's header: "Thread benennen", "Namen ändern",
/// "Namen entfernen". Only those who may rename the thread see it (ThreadNames' rule): the thread screen adds it
/// for them alone (ResolvedThreadScreen). Naming and renaming happen in the title itself, in
/// place (ThreadHeader, through ThreadNames.renameRequest), as does a tap on the title.
struct ThreadNameMenu: View {
    let thread: Router.ThreadRoute
    @ObservedObject private var names: ThreadNames
    @State private var failed = false

    init(thread: Router.ThreadRoute, session: ChatSession) {
        self.thread = thread
        names = session.threadNames
    }

    private var current: String? { names.name(roomID: thread.roomID, rootEventID: thread.rootEventID) }

    /// The thread screen shows it only to those who may rename (ResolvedThreadScreen).
    var body: some View {
        Menu {
            Button {
                names.renameRequest = thread
            } label: {
                Label(current == nil ? "Thread benennen" : "Namen ändern", systemImage: "pencil")
            }
            .accessibilityIdentifier("thread.rename")
            if current != nil {
                Button(role: .destructive) {
                    save("")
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
        .alert("Der Name ließ sich nicht sichern.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func save(_ name: String) {
        Task {
            do {
                try await names.rename(roomID: thread.roomID, rootEventID: thread.rootEventID, to: name)
            } catch {
                failed = true
            }
        }
    }
}
