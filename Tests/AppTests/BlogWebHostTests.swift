import WebKit
import XCTest
@testable import iphoneblog

/// The Blog tab's page and a search hit's article are one kind of web view (ios#397): the same
/// scripts, the same media bridge (ios#382), and only the back swipe differs (#323).
@MainActor
final class BlogWebHostTests: XCTestCase {
    private let start = URL(string: "https://beta.iphoneblog.de/")! // swiftlint:disable:this force_unwrapping

    private func scripts(_ model: BlogWebModel) -> [String] {
        model.webView.configuration.userContentController.userScripts.map(\.source)
    }

    func testBothPagesGetTheSameScripts() {
        let tab = BlogWebModel(start: start)
        let post = BlogWebModel.searchPost(URL(string: "https://www.iphoneblog.de/2026/12/01/artikel/")!, // swiftlint:disable:this force_unwrapping
                                           blog: start)
        for model in [tab, post] {
            let sources = scripts(model)
            XCTAssertTrue(sources.contains(BlogMedia.script.source), "no media bridge (ios#382)")
            XCTAssertTrue(sources.contains(BlogPlayerBar.script.source), "no player bar")
            XCTAssertTrue(sources.contains(BlogLayout.clipSideways.source), "the page slides sideways")
        }
        XCTAssertEqual(Set(scripts(tab)), Set(scripts(post)))
    }

    /// The tab's edge swipe goes back in the page; over the search it returns to the hits (#323).
    func testBackSwipe() {
        XCTAssertTrue(BlogWebModel(start: start).webView.allowsBackForwardNavigationGestures)
        let post = BlogWebModel.searchPost(URL(string: "https://www.iphoneblog.de/a/")!, blog: start) // swiftlint:disable:this force_unwrapping
        XCTAssertFalse(post.webView.allowsBackForwardNavigationGestures)
    }

    /// www's address on beta becomes beta's, in the app view.
    func testASearchPostOpensOnTheTabsBlogInTheAppView() {
        let page = BlogWebModel.searchPostPage(URL(string: "https://www.iphoneblog.de/2026/12/01/artikel/")!, // swiftlint:disable:this force_unwrapping
                                               blog: start)
        XCTAssertEqual(page.host(), "beta.iphoneblog.de")
        XCTAssertEqual(page.path(), "/2026/12/01/artikel/")
        XCTAssertTrue(page.query()?.contains("app=1") == true, page.absoluteString)
    }
}
