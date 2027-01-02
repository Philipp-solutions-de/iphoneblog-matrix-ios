import WebKit
import XCTest
@testable import iphoneblog

/// The blog's front page is a list of whole articles. A player there carries its own article's
/// headline, not the page's first one: every card and every video the app opened said the newest
/// article's title, as if an episode had got stuck.
@MainActor
final class BlogPlayerTitleTests: XCTestCase {
    private final class Messages: NSObject, WKScriptMessageHandler {
        var titles: [String] = []
        var articles: [String] = []
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated {
                let body = message.body as? [String: Any]
                if let title = body?["title"] as? String { titles.append(title) }
                if let article = body?["article"] as? String { articles.append(article) }
            }
        }
    }

    private struct NoBars: Error, CustomStringConvertible {
        let description = "the page's players never got the app's bars"
    }

    private var window: UIWindow!

    /// `continueAfterFailure` stays true: false runs the async `tearDown` inside the failed
    /// assertion, which holds the main actor it needs, and the run never ends.
    override func setUp() async throws {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    }

    override func tearDown() async throws {
        window = nil
    }

    /// A page with the app's two scripts, its messages kept instead of played.
    private func load(_ body: String, barAlone: Bool = false) async throws -> (page: WKWebView, messages: Messages) {
        let messages = Messages()
        let configuration = WKWebViewConfiguration()
        if !barAlone { configuration.userContentController.addUserScript(BlogMedia.script) }
        configuration.userContentController.addUserScript(BlogPlayerBar.script)
        configuration.userContentController.add(messages, name: BlogMedia.handlerName)
        let page = WKWebView(frame: window.bounds, configuration: configuration)
        window.addSubview(page)
        page.loadHTMLString("<!doctype html><html><head><title>iPhoneBlog</title></head><body>\(body)</body></html>",
                            baseURL: URL(string: "http://127.0.0.1/"))
        for _ in 0..<100 {
            if try await count(".ipb-bar, .ipb-video", in: page) > 0 { return (page, messages) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw NoBars()
    }

    private func count(_ selector: String, in page: WKWebView) async throws -> Int {
        try await page.evaluateJavaScript("document.querySelectorAll('\(selector)').length") as? Int ?? 0
    }

    private func cardTitles(_ page: WKWebView) async throws -> [String] {
        try await page.evaluateJavaScript("Array.from(document.querySelectorAll('.ipb-title')).map(e => e.textContent)") as? [String] ?? []
    }

    /// Taps every video's picture and returns the titles the app is told.
    private func tapVideos(_ page: WKWebView, _ messages: Messages) async throws -> [String] {
        let videos = try await count(".ipb-video", in: page)
        _ = try await page.evaluateJavaScript("document.querySelectorAll('.ipb-video').forEach(e => e.click()); 0")
        for _ in 0..<50 where messages.titles.count < videos { try await Task.sleep(for: .milliseconds(100)) }
        return messages.titles
    }

    /// As the theme prints the list (index.php): an article per post, its headline a link.
    private let list = """
    <article class="post"><h1 class="post__title"><a href="/a/"><span>Folge A</span></a></h1>
      <figure><video src="/a/720.mp4" preload="none" controls></video></figure></article>
    <article class="post"><h1 class="post__title"><a href="/b/"><span>Folge B</span></a></h1>
      <figure><video src="/b/720.mp4" preload="none" controls></video></figure></article>
    <article class="post"><h1 class="post__title"><a href="/w/"><span>Kalenderwoche</span></a></h1>
      <audio src="/w/w.mp3" preload="none" controls></audio></article>
    """

    func testAnAudioCardInTheListCarriesItsOwnArticlesHeadline() async throws {
        let (page, _) = try await load(list)
        let titles = try await cardTitles(page)
        XCTAssertEqual(titles, ["Kalenderwoche"])
    }

    func testAVideoOpenedFromTheListCarriesItsOwnArticlesHeadline() async throws {
        let (page, messages) = try await load(list)
        let titles = try await tapVideos(page, messages)
        XCTAssertEqual(titles, ["Folge A", "Folge B"])
        XCTAssertEqual(messages.articles, ["http://127.0.0.1/a/", "http://127.0.0.1/b/"])
    }

    /// What named a player before still does: its own title, a video's caption, and the page's
    /// headline for a player outside every article.
    func testAPlayersOwnTitleTheCaptionAndThePagesHeadlineStay() async throws {
        let (page, messages) = try await load("""
        <h1>Seite</h1><audio src="/s/s.mp3" preload="none" controls></audio>
        <article><h1>Artikel</h1><audio title="Eigener Titel" src="/t/t.mp3" preload="none" controls></audio>
          <figure><video src="/c/720.mp4" preload="none" controls></video><figcaption>Der Clip</figcaption></figure></article>
        """)
        let cards = try await cardTitles(page)
        XCTAssertEqual(cards, ["Seite", "Eigener Titel"])
        let videos = try await tapVideos(page, messages)
        XCTAssertEqual(videos, ["Der Clip"])
    }

    /// The bar without the media bridge's script: still there, with the page's headline.
    func testTheBarStandsWithoutTheMediaScript() async throws {
        let (page, _) = try await load(list, barAlone: true)
        let titles = try await cardTitles(page)
        XCTAssertEqual(titles, ["Folge A"])
    }
}
