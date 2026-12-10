import XCTest
@testable import iphoneblog

/// The comments under a single article's page in the Blog tab (#319).
final class ArticleFooterTests: XCTestCase {
    private let post = "https://www.iphoneblog.de/2026/11/14/artikel-2/"
    private func link(_ article: String) -> String {
        "iphoneblog-chat://diskussion?url=" + (article.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? article)
    }

    func testASingleArticleGetsItsComments() throws {
        let page = try XCTUnwrap(URL(string: "https://beta.iphoneblog.de/2026/11/14/artikel-2/?app=1"))
        let found = ArticleFooter.article(onPage: page, discussionLinks: [link(post)], blogHost: "beta.iphoneblog.de")
        XCTAssertEqual(found?.url.absoluteString, post, "beta's page, www's permalink: the same article")
        XCTAssertEqual(found?.index, 0)
    }

    func testTheArticlesOwnLinkAmongOthers() throws {
        let page = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/2026/11/14/artikel-2?app=1"))
        let links = [link("https://www.iphoneblog.de/2026/11/13/artikel-3/"), "", link(post)]
        XCTAssertEqual(ArticleFooter.article(onPage: page, discussionLinks: links, blogHost: nil)?.index, 2)
    }

    func testListsAndPagesGetNone() throws {
        let home = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/?app=1"))
        XCTAssertNil(ArticleFooter.article(onPage: home, discussionLinks: [link(post)], blogHost: nil), "the start page")
        let category = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/category/apps/?app=1"))
        XCTAssertNil(ArticleFooter.article(onPage: category, discussionLinks: [link(post)], blogHost: nil), "a list")
        let page = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/impressum/?app=1"))
        XCTAssertNil(ArticleFooter.article(onPage: page, discussionLinks: [], blogHost: nil), "a page without discussion")
        let article = try XCTUnwrap(URL(string: post))
        XCTAssertNil(ArticleFooter.article(onPage: article, discussionLinks: ["https://example.com/"], blogHost: nil), "no discussion link")
    }

    func testTheFooterSitsUnderTheContent() {
        XCTAssertEqual(ArticleFooter.frame(contentHeight: 2400, width: 390, footerHeight: 310),
                       CGRect(x: 0, y: 2400, width: 390, height: 310))
        XCTAssertEqual(ArticleFooter.frame(contentHeight: -1, width: 390, footerHeight: -5), CGRect(x: 0, y: 0, width: 390, height: 0))
    }
}
