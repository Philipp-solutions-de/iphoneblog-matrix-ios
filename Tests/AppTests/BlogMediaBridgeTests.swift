import WebKit
import XCTest
@testable import iphoneblog

/// Every blog web view that lives is paused when an app player starts and gets the app player's
/// state for its bars: the Blog tab's page and a search hit's article at the same time (ios#382).
@MainActor
final class BlogMediaBridgeTests: XCTestCase {
    /// A web view that counts instead of acting.
    private final class Page: WKWebView {
        var paused = 0
        var mirrored = 0

        override func pauseAllMediaPlayback(completionHandler: (@MainActor @Sendable () -> Void)? = nil) {
            paused += 1
        }

        override func evaluateJavaScript(_ javaScriptString: String,
                                         completionHandler: (@MainActor @Sendable (Any?, (any Error)?) -> Void)? = nil) {
            if javaScriptString.contains("__ipbMirror") { mirrored += 1 }
        }
    }

    private var window: UIWindow!

    override func setUp() async throws {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    }

    override func tearDown() async throws {
        window = nil
    }

    /// A page as BlogWebModel makes it: installed with a weak reference, and on screen.
    private func page() -> Page {
        let page = Page(frame: window.bounds, configuration: WKWebViewConfiguration())
        BlogMedia.install(in: page.configuration) { [weak page] in page }
        window.addSubview(page)
        return page
    }

    func testAnAppPlayerPausesEveryLivePage() {
        let blog = page()
        var search: Page? = page()

        EpisodePlayer.pauseWebMedia?()
        XCTAssertEqual(blog.paused, 1, "the Blog tab's page is not paused once a second page exists")
        XCTAssertEqual(search?.paused, 1)

        // The search hit's article is closed: the Blog tab's page is still reached.
        search?.removeFromSuperview()
        search = nil
        EpisodePlayer.pauseWebMedia?()
        XCTAssertEqual(blog.paused, 2, "the Blog tab's page is lost after the second page went away")
    }

    func testEveryLivePageGetsThePlayersState() async throws {
        let blog = page()
        let search = page()
        // The mirror writes twice a second.
        try await Task.sleep(for: .milliseconds(1300))
        XCTAssertGreaterThan(blog.mirrored, 0, "the Blog tab's bars get no state once a second page exists")
        XCTAssertGreaterThan(search.mirrored, 0)
    }
}
