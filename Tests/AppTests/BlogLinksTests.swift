import XCTest
@testable import iphoneblog

/// Where links in the blog's web view lead, and how a discussion is found.
final class BlogLinksTests: XCTestCase {
    private let beta = "beta.iphoneblog.de"

    func testDiscussionLinkOpensTheArticle() {
        let link = URL(string: "iphoneblog-chat://diskussion?url=https%3A%2F%2Fwww.iphoneblog.de%2F2026%2F11%2F14%2Fkw46%2F")!
        XCTAssertEqual(BlogLinks.classify(link, blogHost: beta),
                       .discussion(URL(string: "https://www.iphoneblog.de/2026/11/14/kw46/")!))
    }

    func testDiscussionLinkWithoutURLIsIgnored() {
        XCTAssertEqual(BlogLinks.classify(URL(string: "iphoneblog-chat://diskussion")!, blogHost: beta), .ignore)
    }

    func testBlogPageKeepsAppView() {
        let page = URL(string: "https://beta.iphoneblog.de/2026/11/14/kw46/")!
        XCTAssertEqual(BlogLinks.classify(page, blogHost: beta),
                       .blog(keepingAppView: URL(string: "https://beta.iphoneblog.de/2026/11/14/kw46/?app=1")!))
        let already = URL(string: "https://beta.iphoneblog.de/page/2/?app=1")!
        XCTAssertEqual(BlogLinks.classify(already, blogHost: beta), .blog(keepingAppView: nil))
        let plain = URL(string: "http://www.iphoneblog.de/page/2/?app=1")!
        XCTAssertEqual(BlogLinks.classify(plain, blogHost: beta),
                       .blog(keepingAppView: URL(string: "https://www.iphoneblog.de/page/2/?app=1")!))
    }

    func testOtherSitesLeaveTheWebView() {
        XCTAssertEqual(BlogLinks.classify(URL(string: "https://www.apple.com/de/")!, blogHost: beta), .external)
        XCTAssertEqual(BlogLinks.classify(URL(string: "mailto:a@example.org")!, blogHost: beta), .external)
        XCTAssertEqual(BlogLinks.classify(URL(string: "about:blank")!, blogHost: beta), .ignore)
    }

    func testTestHostCountsAsBlog() {
        let local = URL(string: "http://127.0.0.1:8791/blog/")!
        XCTAssertEqual(BlogLinks.classify(local, blogHost: "127.0.0.1"),
                       .blog(keepingAppView: URL(string: "http://127.0.0.1:8791/blog/?app=1")!))
    }

    func testDiscussionKeyIsThePath() {
        // links.json keys carry www; the app view links may carry beta. Only the path counts.
        let live = URL(string: "https://www.iphoneblog.de/2026/11/14/kw46/")!
        let beta = URL(string: "https://beta.iphoneblog.de/2026/11/14/kw46")!
        XCTAssertEqual(DiscussionStore.key(for: live), DiscussionStore.key(for: beta))
        XCTAssertEqual(DiscussionStore.key(for: live), "/2026/11/14/kw46/")
    }

    func testLocalpart() {
        XCTAssertEqual(MentionsModel.localpart("@tim:iphoneblog.de"), "tim")
    }

    func testReplyTimes() {
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        XCTAssertTrue(CommentRow.format(yesterday, now: now).hasPrefix("Gestern, "))
        XCTAssertEqual(MentionRow.shortTime(yesterday, now: now), "Gestern")
    }

    func testArticleThreadEndpointSitsBesideTheBlogFiles() {
        let base = URL(string: "https://chat.iphoneblog.de/_iphoneblog/v1/blog")!
        XCTAssertEqual(DiscussionStore.articleThreadURL(base: base).absoluteString,
                       "https://chat.iphoneblog.de/_iphoneblog/v1/article-thread")
    }

    func testArticleThreadGetsTheArticlesOwnAddress() {
        // The web view may be on beta with app=1; the server wants www without a query.
        let beta = URL(string: "https://beta.iphoneblog.de/2023/02/28/tipp-in-der-reader-darstellung/?app=1#c")!
        XCTAssertEqual(DiscussionStore.canonical(beta).absoluteString,
                       "https://www.iphoneblog.de/2023/02/28/tipp-in-der-reader-darstellung/")
    }
}

/// Datenschutz and Impressum open in the blog's app view, like the Blog tab (#202).
final class LegalPageTests: XCTestCase {
    func testBothOpenInTheAppView() throws {
        for page in [LegalPage.privacy, .imprint] {
            let url = try XCTUnwrap(page.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(items.filter { $0.name == "app" }.map(\.value), ["1"], "\(page) without app=1")
            XCTAssertEqual(BlogLinks.classify(url, blogHost: nil), .blog(keepingAppView: nil), "\(page) is no blog page")
        }
    }

    /// Not the OAuth policy address: its redirect to the blog drops app=1.
    func testPrivacyIsTheBlogsOwnPage() throws {
        let url = try XCTUnwrap(LegalPage.privacy.url)
        XCTAssertNotEqual(url.host(), URL(string: Brand.oauthPolicyURI)?.host())
    }
}

/// The iPad's back chevron on the Blog tab (BlogWebModel.showsBack).
final class BlogBackChevronTests: XCTestCase {
    /// The iPad's back chevron (ios#371): only where the history leads somewhere, never on the
    /// start page (the web login loads it a second time).
    @MainActor
    func testBackChevronOnlyOffTheStartPage() throws {
        let start = try XCTUnwrap(URL(string: "https://beta.iphoneblog.de/?app=1"))
        let article = try XCTUnwrap(URL(string: "https://beta.iphoneblog.de/2026/11/14/kw46/?app=1"))
        XCTAssertTrue(BlogWebModel.showsBack(canGoBack: true, page: article, start: start))
        XCTAssertFalse(BlogWebModel.showsBack(canGoBack: false, page: article, start: start), "an article opened first")
        XCTAssertFalse(BlogWebModel.showsBack(canGoBack: true, page: start, start: start), "the start page after the web login")
        XCTAssertFalse(BlogWebModel.showsBack(canGoBack: true, page: URL(string: "https://beta.iphoneblog.de/"), start: start),
                       "the start page without app=1")
        XCTAssertFalse(BlogWebModel.showsBack(canGoBack: true, page: nil, start: start))
    }
}

/// App Review 3.1.3(f): no way to buy #one from the app (BlogLinks.isPurchase).
final class PurchaseLinksTests: XCTestCase {
    private let beta = "beta.iphoneblog.de"

    /// Payment providers: nothing opens, not even Safari.
    func testPaymentHostsAreBlocked() {
        for link in ["https://buy.stripe.com/00wcN5cFp6SC5Uw7Ut8IU04", "https://BUY.stripe.com/x",
                     "https://checkout.stripe.com/c/pay/cs_live_a1", "https://billing.stripe.com/p/login/aFa9",
                     "https://memberful.com/", "https://iphoneblog.memberful.com/join",
                     "https://www.paypal.com/donate", "https://paypal.com/", "https://paypal.me/someone",
                     "http://www.paypal.me/someone"] {
            XCTAssertEqual(BlogLinks.classify(URL(string: link)!, blogHost: beta), .blocked, link)
        }
    }

    /// The site's sales and account pages, on every blog host, with or without app=1 and the
    /// closing slash.
    func testTheSitesPurchasePagesAreBlocked() {
        for link in ["https://www.iphoneblog.de/one/", "https://www.iphoneblog.de/one", "https://iphoneblog.de/one/?app=1",
                     "https://www.iphoneblog.de/2016/05/12/one/?app=1", "https://www.iphoneblog.de/2016/05/12/one",
                     "https://www.iphoneblog.de/konto/", "https://www.iphoneblog.de/konto/?passwort=aendern",
                     "https://www.iphoneblog.de/KONTO/abo/", "https://www.iphoneblog.de/konto/name/abo/",
                     "https://www.iphoneblog.de/konto/namen/", "https://www.iphoneblog.de/konto/loeschen/abo/", "https://beta.iphoneblog.de/konto/?app=1",
                     "https://www.iphoneblog.de/willkommen/?session_id=cs_live_x",
                     "http://www.iphoneblog.de/one/"] {
            XCTAssertEqual(BlogLinks.classify(URL(string: link)!, blogHost: beta), .blocked, link)
        }
        XCTAssertEqual(BlogLinks.classify(URL(string: "http://127.0.0.1:8793/konto/")!, blogHost: "127.0.0.1"), .blocked,
                       "the test server is the blog too")
    }

    /// What must stay: articles (one about #one too), the app's help, the rules, the imprint,
    /// account deletion (5.1.1(v)), the display name (hub#149), and pages that only look alike.
    func testEverythingElseStillOpens() {
        for page in ["https://www.iphoneblog.de/2026/12/18/24-tage-im-dezember-ivy/", "https://www.iphoneblog.de/app/hilfe/",
                     "https://www.iphoneblog.de/app/", "https://www.iphoneblog.de/regeln/", "https://www.iphoneblog.de/impressum/",
                     "https://www.iphoneblog.de/konto/loeschen/", "https://www.iphoneblog.de/konto/name/", "https://www.iphoneblog.de/konto/name",
                     "https://www.iphoneblog.de/2026/05/12/one-more-thing/",
                     "https://www.iphoneblog.de/tag/one/", "https://www.iphoneblog.de/onepodcast/", "https://www.iphoneblog.de/kontoauszug/"] {
            guard case .blog = BlogLinks.classify(URL(string: page)!, blogHost: beta) else {
                return XCTFail("\(page) should open in the app")
            }
        }
        XCTAssertFalse(BlogLinks.isPurchase(URL(string: "https://www.iphoneblog.de/konto/loeschen/?geloescht=1&app=1")!, blogHost: nil))
    }

    /// Other sites still open outside the web view: Stripe's own website, a look-alike host, a store link.
    func testNonPurchaseOutsideLinksStillOpen() {
        for link in ["https://stripe.com/de", "https://apps.apple.com/de/app/id123", "https://notpaypal.com/",
                     "https://example.org/one/", "https://example.org/konto/"] {
            XCTAssertEqual(BlogLinks.classify(URL(string: link)!, blogHost: beta), .external, link)
        }
    }

    /// The rules, Datenschutz and Impressum open in the app's steered sheet, not Safari's, which
    /// would let a reader walk from the rules to /konto/ and the sign-in page's prices.
    func testTheBlogsPagesOpenInTheSteeredSheet() {
        for page in [LegalPage.rules.url, LegalPage.privacy.url, LegalPage.imprint.url] {
            XCTAssertTrue(BlogPageSheet.shows(page!), page!.absoluteString)
        }
        XCTAssertFalse(BlogPageSheet.shows(URL(string: "https://www.apple.com/de/")!))
        XCTAssertFalse(BlogPageSheet.shows(URL(string: "mailto:test@example.org")!))
    }
}
