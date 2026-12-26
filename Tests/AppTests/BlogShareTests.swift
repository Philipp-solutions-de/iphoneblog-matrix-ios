import XCTest
@testable import iphoneblog

/// What the share button over a blog page shares (iphoneblog#219): the public address on
/// www.iphoneblog.de, nothing of the app's or the sign-in's.
final class BlogShareTests: XCTestCase {
    private let beta = "beta.iphoneblog.de"

    private func share(_ page: String, title: String? = "Ein Artikel", blogHost: String? = "beta.iphoneblog.de") -> BlogShare? {
        BlogShare.make(page: URL(string: page)!, title: title, blogHost: blogHost)
    }

    func testTheAppViewAndTheSignInGoAway() {
        let shared = share("https://beta.iphoneblog.de/2026/11/14/kw46/?app=1&weiter=%2Fkonto%2F&token=abc&session=1#comment-3")
        XCTAssertEqual(shared?.url, URL(string: "https://www.iphoneblog.de/2026/11/14/kw46/"))
        XCTAssertEqual(shared?.title, "Ein Artikel")
    }

    func testAnyBlogHostAndTheFixtureBecomeThePublicOne() {
        XCTAssertEqual(share("http://iphoneblog.de/page/2/?app=1")?.url, URL(string: "https://www.iphoneblog.de/page/2/"))
        XCTAssertEqual(share("http://127.0.0.1:8793/blog/post-1/?app=1", blogHost: "127.0.0.1")?.url,
                       URL(string: "https://www.iphoneblog.de/blog/post-1/"))
        XCTAssertEqual(share("https://user:pw@www.iphoneblog.de/a/")?.url, URL(string: "https://www.iphoneblog.de/a/"))
    }

    func testAnAddressWithoutAPermalinkKeepsItsPost() {
        XCTAssertEqual(share("https://beta.iphoneblog.de/?p=123&app=1")?.url, URL(string: "https://www.iphoneblog.de/?p=123"))
    }

    func testNoAddressNoShare() {
        XCTAssertNil(BlogShare.make(page: nil, title: "Titel", blogHost: beta))
        XCTAssertNil(share("https://www.apple.com/de/"), "another site")
        XCTAssertNil(share("about:blank"))
        XCTAssertNil(share("iphoneblog-chat://diskussion?url=x"))
        XCTAssertNil(share("https://beta.iphoneblog.de/konto/loeschen/?app=1"), "an account page")
        XCTAssertNil(share("https://www.iphoneblog.de/wp-login.php?redirect_to=x"), "the sign-in page")
    }

    func testAPageWithoutATitleSharesTheBlogsName() {
        XCTAssertEqual(share("https://www.iphoneblog.de/a/", title: nil)?.title, "iPhoneBlog.de")
        XCTAssertEqual(share("https://www.iphoneblog.de/a/", title: "  \n")?.title, "iPhoneBlog.de")
    }

    // MARK: The Blog tab: an article or not (hub#219)

    private let post = "https://beta.iphoneblog.de/2026/11/14/artikel-2/?app=1"
    private func discussion(_ article: String) -> String {
        "iphoneblog-chat://diskussion?url=" + (article.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? article)
    }
    private func article(_ page: String, links: [String]) -> BlogShare? {
        BlogShare.article(page: URL(string: page)!, title: "Artikel 2", blogHost: beta, discussionLinks: links)
    }

    func testAnArticleIsShared() {
        let share = article(post, links: [discussion("https://beta.iphoneblog.de/2026/11/14/artikel-2/")])
        XCTAssertEqual(share?.url.absoluteString, "https://www.iphoneblog.de/2026/11/14/artikel-2/")
        XCTAssertEqual(share?.title, "Artikel 2")
    }

    func testTheStartPageAndListsAreNot() {
        let links = [discussion("https://beta.iphoneblog.de/2026/11/14/artikel-2/"),
                     discussion("https://beta.iphoneblog.de/2026/11/13/artikel-1/")]
        XCTAssertNil(article("https://beta.iphoneblog.de/?app=1", links: links), "the start page")
        XCTAssertNil(article("https://beta.iphoneblog.de/blog/?app=1", links: links), "the blog list")
        XCTAssertNil(article("https://beta.iphoneblog.de/category/apps/?app=1", links: links), "a category")
    }

    /// A page with no discussion of its own (Impressum, a page the theme makes) has no button,
    /// and neither has an article before its links are read: a new page starts without.
    func testAPageWithoutItsOwnDiscussionIsNot() {
        XCTAssertNil(article("https://beta.iphoneblog.de/impressum/?app=1", links: []), "a page")
        XCTAssertNil(article(post, links: []), "an article whose links are not read yet")
        XCTAssertNil(article(post, links: [discussion("https://beta.iphoneblog.de/2026/11/13/artikel-1/")]),
                     "the links of the page before")
    }

    /// An article on a page the app does not share (the account) stays without.
    func testTheAddressRulesStillHold() {
        let account = "https://beta.iphoneblog.de/konto/"
        XCTAssertNil(article(account, links: [discussion(account)]))
    }
}
