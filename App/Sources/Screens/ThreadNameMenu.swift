import SwiftUI

/// The thread menu (…) beside the thread's header: "Mitteilungen für diesen Thread" for everyone
/// (ios#418, a push rule in NotificationPrefs), and "Thread benennen", "Namen ändern",
/// "Namen entfernen" for those who may rename the thread (ThreadNames' rule). "Thread benennen" and "Namen ändern" open a system
/// alert with the name to type (phlp, #bugs 2026-12-05: the title quietly taking the focus
/// "checkt doch so keiner"); a tap on the title still edits it in place (ThreadHeader).
struct ThreadNameMenu: View {
    let thread: Router.ThreadRoute
    let mayRename: Bool
    @ObservedObject private var names: ThreadNames
    @ObservedObject private var prefs: NotificationPrefs
    @State private var failed = false
    @State private var editing = false
    @State private var draft = ""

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
            if mayRename {
                Section {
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
                }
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
