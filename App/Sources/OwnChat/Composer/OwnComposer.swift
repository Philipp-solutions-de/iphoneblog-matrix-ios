// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// The composer of our own views: a text field that grows to six lines and a send button.
/// Seams for two-composer: `leading` takes the + menu (attachments, GIFs), `onSend` gets the
/// text and decides what goes out (mentions, a reply, an edit: `OwnTimeline.send(_:)`).
struct OwnComposer<Leading: View>: View {
    let placeholder: String
    let onSend: (String) -> Void
    @ViewBuilder var leading: () -> Leading
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            leading()
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .font(Theme.Font.body)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
                .accessibilityIdentifier("two.composer")
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(canSend ? Theme.teal : Theme.ink3)
            }
            .disabled(!canSend)
            .accessibilityLabel("Senden")
            .accessibilityIdentifier("two.send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.background)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        guard canSend else { return }
        onSend(text)
        text = ""
    }
}

extension OwnComposer where Leading == EmptyView {
    init(placeholder: String, onSend: @escaping (String) -> Void) {
        self.init(placeholder: placeholder, onSend: onSend) { EmptyView() }
    }
}

#endif
