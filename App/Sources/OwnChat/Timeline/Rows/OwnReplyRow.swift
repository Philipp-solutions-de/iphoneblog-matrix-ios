import SwiftUI

/// The message a reply answers, quoted above it: a teal bar, the sender and one or two lines.
/// A tap goes to the original.
struct OwnReplyRow: View {
    let quote: OwnReplyQuote
    let jump: () -> Void

    var body: some View {
        Button(action: jump) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.teal).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    switch quote.state {
                    case .ready(let senderID, let senderName, let preview, let isMedia):
                        Text(senderName ?? MentionsModel.localpart(senderID))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.teal)
                        HStack(spacing: 4) {
                            if isMedia { Image(systemName: "photo").font(.system(size: 12)) }
                            Text(preview).lineLimit(2)
                        }
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.ink2)
                    case .loading:
                        Text("Lädt …").font(.system(size: 14)).foregroundStyle(Theme.ink3)
                    case .unavailable:
                        Text("Nachricht nicht verfügbar").font(.system(size: 14)).italic().foregroundStyle(Theme.ink3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(quote.state == .unavailable)
        .accessibilityIdentifier("two.message.reply")
    }
}
