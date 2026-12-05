import SwiftUI

/// A text message: the formatted body (bold, italics, code, quotes, lists), links and mentions
/// as pills (OwnRichText). A notice in grey; an emote as "* Name text".
struct OwnTextRow: View {
    let text: OwnText
    let style: OwnMessageContent.TextStyle
    let senderName: String

    var body: some View {
        Text(shown)
            .font(Theme.Font.body)
            .foregroundStyle(style == .notice ? Theme.ink2 : Theme.ink)
            .italic(style == .emote)
            .tint(Theme.teal)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("two.message.text")
    }

    private var shown: AttributedString {
        guard style == .emote else { return text.rich }
        return AttributedString("* \(senderName) ") + text.rich
    }
}
