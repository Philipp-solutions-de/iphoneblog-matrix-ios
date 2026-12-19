import SwiftUI

/// The one way to rename a thread (#392; Thorsten, 2026-12-15: "one way to rename a thread: the
/// alert"): a system alert with the name to type (phlp, #bugs 2026-12-05: the title quietly taking
/// the focus "checkt doch so keiner"). A menu asks for it: the thread menu (…) on the iPhone and
/// over a #one room (ThreadNameMenu), the Threads list's menu on the iPad, whose thread cards have
/// no header (Thorsten, 2026-12-10). Each menu offers it only to those who may rename the thread
/// (ThreadNames' rule, `ThreadNames.mayRename`). Shared by the app and ChatKit (project.yml), as
/// MatrixREST is.
struct ThreadRename: Equatable {
    enum Kind: Equatable {
        /// The alert, its field holding this text (the current name, or nothing).
        case edit(String)
        /// "Namen entfernen": no alert, the name goes at once.
        case remove
    }

    let roomID: String
    let rootEventID: String
    var kind: Kind
    /// The thread had a name when the menu asked: the alert reads "Namen ändern", else "Thread benennen".
    var named = false

    /// The alert, its field holding the thread's name now.
    static func edit(roomID: String, rootEventID: String, current: String?) -> ThreadRename {
        ThreadRename(roomID: roomID, rootEventID: rootEventID, kind: .edit(current ?? ""), named: current != nil)
    }

    static func remove(roomID: String, rootEventID: String) -> ThreadRename {
        ThreadRename(roomID: roomID, rootEventID: rootEventID, kind: .remove)
    }

    /// One line, no surrounding space, at most 80 characters (the shared rule; ThreadNames.clean).
    static func clean(_ name: String) -> String {
        let line = name.components(separatedBy: .newlines).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespaces).prefix(80))
    }
}

extension View {
    /// The rename alert for `request`, and the message when a name could not be saved.
    /// `current` gives a thread's name now (nil: none); `save` sends a new one ("" takes it away).
    func threadRenameAlert(_ request: Binding<ThreadRename?>,
                           current: @escaping (_ roomID: String, _ rootEventID: String) -> String?,
                           save: @escaping (_ roomID: String, _ rootEventID: String, _ name: String) async throws -> Void) -> some View {
        modifier(ThreadRenameAlert(request: request, current: current, save: save))
    }
}

private struct ThreadRenameAlert: ViewModifier {
    @Binding var request: ThreadRename?
    let current: (String, String) -> String?
    let save: (String, String, String) async throws -> Void
    @State private var failed = false
    /// The title as the alert opened, kept while it closes.
    @State private var named = false

    private var editing: Binding<Bool> {
        Binding(get: { if case .edit = request?.kind { true } else { false } },
                set: { if !$0 { request = nil } })
    }

    private var draft: Binding<String> {
        Binding(get: { if case .edit(let text) = request?.kind { text } else { "" } },
                set: { if case .edit = request?.kind { request?.kind = .edit($0) } })
    }

    private var title: String { (request?.named ?? named) ? "Namen ändern" : "Thread benennen" }

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: editing) {
                TextField("Name", text: draft)
                    .accessibilityIdentifier("thread.rename.field")
                Button("Abbrechen", role: .cancel) { request = nil }
                Button("Sichern") {
                    guard let request, case .edit(let text) = request.kind else { return }
                    let name = ThreadRename.clean(text)
                    if !name.isEmpty, name != current(request.roomID, request.rootEventID) { send(request, name) }
                    self.request = nil
                }
                .accessibilityIdentifier("thread.rename.save")
            } message: {
                Text("Alle sehen den Namen als Titel des Threads.")
            }
            .alert("Der Name ließ sich nicht sichern.", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            }
            .onChange(of: request) { _, new in
                guard let new else { return }
                named = new.named
                guard new.kind == .remove else { return }
                request = nil
                send(new, "")
            }
    }

    private func send(_ thread: ThreadRename, _ name: String) {
        Task { @MainActor in
            do {
                try await save(thread.roomID, thread.rootEventID, name)
            } catch {
                failed = true
            }
        }
    }
}
