import Foundation

/// Datenschutz and Impressum, opened in the blog's app view like the Blog tab (`app=1`: no
/// banner, header, menu or footer; #202). Datenschutz is the blog's own page, not the OAuth
/// policy address: that one redirects to it and loses the query on the way.
enum LegalPage {
    case privacy, imprint
    /// The rules for #one and the discussions (ios#292).
    case rules

    var url: URL? {
        let raw = switch self {
        case .privacy: Brand.privacyURL
        case .imprint: Brand.imprintURL
        case .rules: Brand.rulesURL
        }
        return URL(string: raw).map(BlogLinks.withAppView)
    }
}
