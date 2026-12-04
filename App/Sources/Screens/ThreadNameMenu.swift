import SwiftUI

/// The thread menu (…) beside the thread's header: "Thread benennen", "Namen ändern",
/// "Namen entfernen". Only the thread's creator and moderators see it (ThreadNames). A tap on
/// the thread's title opens the same rename sheet (ThreadHeader, ThreadNames.renameRequest).
struct ThreadNameMenu: View {
    let thread: Router.ThreadRoute
    @ObservedObject private var names: ThreadNames
    @State private var mayRename = false
    @State private var editing = false
    @State private var draft = ""
    @State private var failed = false

    init(thread: Router.ThreadRoute, session: ChatSession) {
        self.thread = thread
        names = session.threadNames
    }

    private var current: String? { names.name(roomID: thread.roomID, rootEventID: thread.rootEventID) }

    var body: some View {
        Group {
            if mayRename {
                Menu {
                    Button {
                        startEditing()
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
            } else {
                // Not empty: an empty Group never runs its .task, and the menu never came.
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        .task(id: thread) {
            mayRename = await names.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID)
        }
        // The same sheet when the title is tapped (ThreadHeader).
        .onChange(of: names.renameRequest) { _, request in
            guard let request, request == thread else { return }
            names.renameRequest = nil
            if mayRename { startEditing() }
        }
        .alert(current == nil ? "Thread benennen" : "Namen ändern", isPresented: $editing) {
            TextField("Name", text: $draft)
                .accessibilityIdentifier("thread.rename.field")
            Button("Abbrechen", role: .cancel) {}
            Button("Sichern") { save(draft) }
                .accessibilityIdentifier("thread.rename.save")
        } message: {
            Text("Alle sehen den Namen als Titel des Threads.")
        }
        .alert("Der Name ließ sich nicht sichern.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func startEditing() {
        draft = current ?? ""
        editing = true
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
