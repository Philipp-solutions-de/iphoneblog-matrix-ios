import LinkPresentation
import SwiftUI

// iphoneblog: a link's preview card opens like the link in the text above it. LPLinkView opens its
// link by itself, always in the device's browser, past the app's link rules (hub#190): the card
// only draws, and the tap and VoiceOver go through `openURL` (TimelineRowStyler, MainView).
//
// A video's card stays LPLinkView's own: it plays in the card, which it can only do with the tap
// itself. Not where the app opens nothing (a way to buy #one): there the rule wins.
extension View {
    func opensLinkPreview(_ url: URL, metadata: LPLinkMetadata?) -> some View {
        modifier(LinkPreviewTap(url: url, title: metadata?.title,
                                keepsItsOwnTap: LinkPreviewTap.keepsItsOwnTap(url, metadata: metadata)))
    }
}

struct LinkPreviewTap: ViewModifier {
    let url: URL
    let title: String?
    let keepsItsOwnTap: Bool
    @Environment(\.openURL) private var openURL

    @MainActor static func keepsItsOwnTap(_ url: URL, metadata: LPLinkMetadata?) -> Bool {
        guard let metadata, metadata.videoProvider != nil || metadata.remoteVideoURL != nil else { return false }
        return ChatKitLinks.opensNothing?(url) != true
    }

    func body(content: Content) -> some View {
        if keepsItsOwnTap {
            content
        } else {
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
}
