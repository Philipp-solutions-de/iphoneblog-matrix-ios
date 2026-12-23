import SwiftUI

// iphoneblog: a link's preview card opens like the link in the text above it. LPLinkView opens its
// link by itself, always in the device's browser, past the app's link rules (hub#190): the card
// only draws, and the tap and VoiceOver go through `openURL` (TimelineRowStyler, MainView).
extension View {
    func opensLinkPreview(_ url: URL, title: String?) -> some View {
        modifier(LinkPreviewTap(url: url, title: title))
    }
}

private struct LinkPreviewTap: ViewModifier {
    let url: URL
    let title: String?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(false)
            .contentShape(Rectangle())
            .onTapGesture { openURL(url) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, url.host()].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(.isLink)
            .accessibilityAction { openURL(url) }
    }
}
