import XCTest
@testable import iphoneblog

/// The Blog tab's web view stays on iphoneblog.de (BlogURLPolicy): the age rating depends on it.
final class BlogURLPolicyTests: XCTestCase {
    private let live = "www.iphoneblog.de"
    private let beta = "beta.iphoneblog.de"

    private func url(_ s: String) -> URL { URL(string: s)! }

    func testBlogPagesStay() {
        XCTAssertEqual(BlogURLPolicy.decide(url("https://www.iphoneblog.de/2026/11/16/kw47/?app=1"), mainFrame: true, blogHost: live), .allow)
        XCTAssertEqual(BlogURLPolicy.decide(url("https://iphoneblog.de/konto/loeschen/?app=1"), mainFrame: true, blogHost: live), .allow)
        XCTAssertEqual(BlogURLPolicy.decide(url("https://beta.iphoneblog.de/anmelden/?app=1"), mainFrame: true, blogHost: beta), .allow)
    }

    /// The case the policy exists for: a redirect off the blog (a short link in an article) must
    /// not open in the app's web view.
    func testRedirectOffTheBlogOpensOutside() {
        XCTAssertEqual(BlogURLPolicy.decide(url("https://bit.ly/3abcdef"), mainFrame: true, blogHost: live), .openOutside)
        XCTAssertEqual(BlogURLPolicy.decide(url("https://www.google.com/search?q=iphone"), mainFrame: true, blogHost: live), .openOutside)
        // A look-alike host is not the blog.
        XCTAssertEqual(BlogURLPolicy.decide(url("https://www.iphoneblog.de.example.org/"), mainFrame: true, blogHost: live), .openOutside)
        XCTAssertEqual(BlogURLPolicy.decide(url("http://evil-iphoneblog.de/"), mainFrame: true, blogHost: live), .openOutside)
    }

    func testStaffGateOnlyOnBeta() {
        let gate = url("https://auth.phso.de/?rd=https%3A%2F%2Fbeta.iphoneblog.de%2F")
        XCTAssertEqual(BlogURLPolicy.decide(gate, mainFrame: true, blogHost: beta), .allow)
        XCTAssertEqual(BlogURLPolicy.decide(gate, mainFrame: true, blogHost: live), .openOutside)
    }

    func testEmbedsInFramesLoad() {
        XCTAssertEqual(BlogURLPolicy.decide(url("https://www.youtube-nocookie.com/embed/abc"), mainFrame: false, blogHost: live), .allow)
        XCTAssertEqual(BlogURLPolicy.decide(url("about:blank"), mainFrame: false, blogHost: live), .allow)
    }

    func testOtherSchemesAreRefused() {
        XCTAssertEqual(BlogURLPolicy.decide(url("about:blank"), mainFrame: true, blogHost: live), .allow)
        XCTAssertEqual(BlogURLPolicy.decide(url("data:text/html,<h1>x</h1>"), mainFrame: true, blogHost: live), .cancel)
        XCTAssertEqual(BlogURLPolicy.decide(url("file:///etc/hosts"), mainFrame: true, blogHost: live), .cancel)
        XCTAssertEqual(BlogURLPolicy.decide(url("javascript:alert(1)"), mainFrame: false, blogHost: live), .cancel)
    }

    func testCleartextHTTPOnBlogAndGateHostsIsRefused() {
        XCTAssertEqual(BlogURLPolicy.decide(url("http://www.iphoneblog.de/?app=1"), mainFrame: true, blogHost: live), .cancel)
        XCTAssertEqual(BlogURLPolicy.decide(url("http://beta.iphoneblog.de/?app=1"), mainFrame: true, blogHost: beta), .cancel)
        XCTAssertEqual(BlogURLPolicy.decide(url("http://auth.phso.de/"), mainFrame: true, blogHost: beta), .cancel)
        XCTAssertEqual(BlogURLPolicy.decide(url("http://127.0.0.1:8793/?app=1"), mainFrame: true, blogHost: "127.0.0.1"), .allow)
    }

    /// App Review 3.1.3(f): a redirect or a form that leads to a purchase is stopped, not opened
    /// in Safari, in the main frame and in a frame; from the blog and from the deletion page.
    func testARedirectToAPurchaseIsCancelled() {
        for link in ["https://billing.stripe.com/p/session/live_YWNjdF8xTjRx", "https://checkout.stripe.com/c/pay/cs_live_a1",
                     "https://buy.stripe.com/00wcN5cFp6SC5Uw7Ut8IU04", "https://www.paypal.com/checkoutnow",
                     "https://iphoneblog.memberful.com/checkout", "https://www.iphoneblog.de/konto/?app=1",
                     "https://www.iphoneblog.de/one/", "https://www.iphoneblog.de/willkommen/?session_id=cs_live_x",
                     "https://beta.iphoneblog.de/2016/05/12/one/?app=1"] {
            XCTAssertEqual(BlogURLPolicy.decide(url(link), mainFrame: true, blogHost: live), .cancel, link)
            XCTAssertEqual(BlogURLPolicy.decide(url(link), mainFrame: false, blogHost: live), .cancel, "frame: \(link)")
        }
    }
}
