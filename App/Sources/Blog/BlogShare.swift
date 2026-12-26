import Foundation

/// What the share button over a blog page shares (iphoneblog#219): the page's public address on
/// www.iphoneblog.de and its title. The address the web view shows carries the app's own
/// additions (`app=1`, a sign-in's return address) and may be on beta or a test fixture; none of
/// that goes out. A page off the blog, or the account pages, share nothing.
struct BlogShare: Equatable {
    let url: URL
    let title: String

    static let publicHost = "www.iphoneblog.de"
    /// The only query items a public blog address keeps: WordPress's addresses without a permalink.
    static let keptQueryItems: Set<String> = ["p", "page_id"]

    /// Nil while there is nothing to share: no page yet, a page off the blog, or an account page.
    /// The Blog tab's button: only a single article is shared, not the start page or a list
    /// (Thorsten, hub#219). An article is what gets the comments footer (ArticleFooter): one of
    /// the page's discussion links names the page's own address; a list's links name others.
    static func article(page: URL?, title: String?, blogHost: String?, discussionLinks: [String]) -> BlogShare? {
        guard let page, ArticleFooter.article(onPage: page, discussionLinks: discussionLinks, blogHost: blogHost) != nil else {
            return nil
        }
        return make(page: page, title: title, blogHost: blogHost)
    }

    static func make(page: URL?, title: String?, blogHost: String?) -> BlogShare? {
        guard let page, let url = publicAddress(page, blogHost: blogHost) else { return nil }
        let title = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return BlogShare(url: url, title: title.isEmpty ? "iPhoneBlog.de" : title)
    }

    /// The page's address as anyone may open it: https on www.iphoneblog.de, the same path,
    /// nothing of the app's or the sign-in's.
    static func publicAddress(_ page: URL, blogHost: String?) -> URL? {
        guard ["http", "https"].contains(page.scheme?.lowercased() ?? ""),
              let host = page.host()?.lowercased(),
              BlogLinks.blogHosts.contains(host) || host == blogHost?.lowercased(),
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return nil }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        if path.lowercased().hasPrefix("/konto/") || path.lowercased().hasPrefix("/wp-") { return nil }
        components.scheme = "https"
        components.host = publicHost
        components.port = nil
        components.user = nil
        components.password = nil
        components.fragment = nil
        components.percentEncodedPath = path
        let kept = (components.queryItems ?? []).filter { keptQueryItems.contains($0.name) }
        components.queryItems = kept.isEmpty ? nil : kept
        return components.url
    }
}
