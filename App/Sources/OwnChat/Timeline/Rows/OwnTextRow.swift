// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// A text message: the plain body for now. two-rows brings the formatted body (bold, links,
/// mentions, quotes, code) and paragraph spacing as in "one".
struct OwnTextRow: View {
    let text: String
    let style: OwnMessageContent.TextStyle
    let senderName: String

    var body: some View {
        Text(style == .emote ? "* \(senderName) \(text)" : text)
            .font(Theme.Font.body)
            .foregroundStyle(style == .notice ? Theme.ink2 : Theme.ink)
            .italic(style == .emote)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("two.message.text")
    }
}

#endif
