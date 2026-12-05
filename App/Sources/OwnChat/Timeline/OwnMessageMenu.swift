import SwiftUI
import UIKit

/// A message's menu, after a long press: the quick reactions on top, then Antworten, Im Thread
/// antworten, Bearbeiten (own text), Kopieren and Löschen (own, asked first). German, as in "one".
struct OwnMessageMenu: View {
    let message: OwnMessage
    let inThread: Bool
    let react: (String) -> Void
    let moreReactions: () -> Void
    let reply: () -> Void
    let openThread: () -> Void
    let edit: () -> Void
    let copy: () -> Void
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    /// The six quick reactions; the last button opens every emoji.
    static let quick = ["👍", "❤️", "😂", "😮", "😢", "🎉"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if message.canBeAnswered {
                HStack(spacing: 6) {
                    ForEach(Self.quick, id: \.self) { key in
                        let mine = message.reactions.contains { $0.key == key && $0.isMine }
                        Button { react(key); dismiss() } label: {
                            Text(key).font(.system(size: 26))
                                .frame(width: 44, height: 44)
                                .background(mine ? Theme.tealSoft : Theme.surface, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key)
                        .accessibilityIdentifier("two.menu.react")
                    }
                    Button { dismiss(); moreReactions() } label: {
                        Image(systemName: "face.smiling").font(.system(size: 20))
                            .foregroundStyle(Theme.ink2)
                            .frame(width: 44, height: 44)
                            .background(Theme.surface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Weitere Reaktionen")
                    .accessibilityIdentifier("two.menu.moreReactions")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                Divider()
            }
            VStack(spacing: 0) {
                if message.canBeAnswered {
                    item("Antworten", "arrowshape.turn.up.left", id: "two.menu.reply") { dismiss(); reply() }
                    if !inThread {
                        item("Im Thread antworten", "bubble.left.and.bubble.right", id: "two.menu.thread") { dismiss(); openThread() }
                    }
                }
                if message.canBeEdited {
                    item("Bearbeiten", "pencil", id: "two.menu.edit") { dismiss(); edit() }
                }
                if message.content != .deleted {
                    item("Kopieren", "doc.on.doc", id: "two.menu.copy") { copy(); dismiss() }
                }
                if message.canBeDeleted {
                    item("Löschen", "trash", id: "two.menu.delete", role: .destructive) { confirmDelete = true }
                }
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .confirmationDialog("Nachricht löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { delete(); dismiss() }
                .accessibilityIdentifier("two.menu.confirmDelete")
            Button("Abbrechen", role: .cancel) { }
        } message: {
            Text("Sie verschwindet für alle im Raum.")
        }
    }

    private var height: CGFloat {
        var rows = 0
        if message.canBeAnswered { rows += inThread ? 1 : 2 }
        if message.canBeEdited { rows += 1 }
        if message.content != .deleted { rows += 1 }
        if message.canBeDeleted { rows += 1 }
        return (message.canBeAnswered ? 82 : 0) + CGFloat(rows) * 52 + 40
    }

    private func item(_ title: String, _ symbol: String, id: String, role: ButtonRole? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 17))
                .foregroundStyle(role == .destructive ? Theme.coralText : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    /// The text "Kopieren" puts on the pasteboard: the message as typed, a caption or file name.
    static func copyText(_ message: OwnMessage) -> String {
        message.content.preview
    }
}
