import SwiftUI

/// Every reaction, not only the six quick ones: a grid of common emoji by group, and a field for
/// any emoji from the keyboard. A pick reacts (or takes the reader's back) and closes.
struct OwnReactionPicker: View {
    let mine: Set<String>
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    static let groups: [(String, [String])] = [
        ("Häufig", ["👍", "❤️", "😂", "😮", "😢", "🎉", "🙏", "👏", "🔥", "💯", "✅", "👀"]),
        ("Gesichter", ["😀", "😃", "😄", "😁", "😆", "😅", "🤣", "🙂", "😉", "😊", "😇", "🥰", "😍", "🤩", "😘", "😋",
                       "😜", "🤪", "🤔", "🤨", "😐", "😑", "😶", "🙄", "😏", "😬", "😌", "😴", "🤯", "🥳", "😎", "🤓",
                       "😕", "😟", "🙁", "😯", "😲", "😳", "🥺", "😭", "😱", "😤", "😡", "🤬", "🤡", "💀", "🫠", "🫡"]),
        ("Gesten", ["👎", "👌", "🤌", "✌️", "🤞", "🤝", "🙌", "💪", "👋", "🤷", "🤦", "🫶", "☝️", "👉", "👈", "👆"]),
        ("Dinge", ["📱", "💻", "⌚️", "🎧", "📷", "🍎", "☕️", "🍺", "🍕", "🚀", "⭐️", "💡", "🐛", "⚠️", "❓", "❗️"]),
        ("Herzen", ["🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "💔"]),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Emoji eingeben", text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submitTyped)
                        .onChange(of: typed) { _, new in if Self.isEmoji(new) { submitTyped() } }
                        .accessibilityIdentifier("two.picker.field")
                    ForEach(Self.groups, id: \.0) { group in
                        Text(group.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 4) {
                            ForEach(group.1, id: \.self) { key in
                                Button { choose(key) } label: {
                                    Text(key).font(.system(size: 28))
                                        .frame(maxWidth: .infinity, minHeight: 42)
                                        .background(mine.contains(key) ? Theme.tealSoft : .clear,
                                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(key)
                                .accessibilityIdentifier("two.picker.emoji")
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Reagieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func choose(_ key: String) {
        pick(key)
        dismiss()
    }

    private func submitTyped() {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isEmoji(key) else { return }
        typed = ""
        choose(key)
    }

    /// One emoji (a single grapheme drawn as emoji), not a letter or a word.
    static func isEmoji(_ text: String) -> Bool {
        guard text.count == 1, let first = text.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && text.unicodeScalars.count > 1)
    }
}
