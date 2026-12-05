import SwiftUI

/// The thread menu (…) beside the thread's header: "Thread benennen", "Namen ändern",
/// "Namen entfernen". Only those who may rename the thread see it (ThreadNames' rule): the thread screen adds it
/// for them alone (ResolvedThreadScreen). "Thread benennen" and "Namen ändern" open a system
/// alert with the name to type (phlp, #bugs 2026-12-05: the title quietly taking the focus
/// "checkt doch so keiner"); a tap on the title still edits it in place (ThreadHeader).
struct ThreadNameMenu: View {
    let thread: Router.ThreadRoute
    @ObservedObject private var names: ThreadNames
    @State private var failed = false
    @State private var editing = false
    @State private var draft = ""

    init(thread: Router.ThreadRoute, session: ChatSession) {
        self.thread = thread
        names = session.threadNames
    }

    private var current: String? { names.name(roomID: thread.roomID, rootEventID: thread.rootEventID) }

    /// The thread screen shows it only to those who may rename (ResolvedThreadScreen).
    var body: some View {
        Menu {
            Button {
                draft = current ?? ""
                editing = true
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
        .alert(current == nil ? "Thread benennen" : "Namen ändern", isPresented: $editing) {
            TextField("Name", text: $draft)
                .accessibilityIdentifier("thread.rename.field")
            Button("Abbrechen", role: .cancel) {}
            Button("Sichern") {
                let name = ThreadNames.clean(draft)
                if !name.isEmpty, name != current { save(name) }
            }
            .accessibilityIdentifier("thread.rename.save")
        } message: {
            Text("Alle sehen den Namen als Titel des Threads.")
        }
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
