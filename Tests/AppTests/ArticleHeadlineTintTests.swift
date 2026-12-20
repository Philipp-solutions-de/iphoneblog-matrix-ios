import Combine
import SwiftUI
import XCTest
@testable import iphoneblog

/// The comments page's headline (ios#486): the #one red for a #one article, as its page on the
/// site since #451; teal for every other article. Light and dark.
@MainActor
final class ArticleHeadlineTintTests: XCTestCase {
    private func episode(_ id: String, link: String?) throws -> Episode {
        let link = link.map { "\"\($0)\"" } ?? "null"
        let json = #"{"post_id":1,"number":null,"title":"T \#(id)","published":"2026-12-05T06:00:00Z","duration_s":1532,"video_id":"\#(id)","poster":null,"link":\#(link),"notes_html":null,"manifest":null,"files":[],"captions":[],"kind":"podcast","week":49}"#
        return try JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }

    func testAnEpisodesArticleIsOne() throws {
        let episodes = [try episode("kw49", link: "https://www.iphoneblog.de/2026/12/05/kalenderwoche-49/"),
                        try episode("v527", link: nil)]
        XCTAssertTrue(EpisodesModel.isOneArticle(URL(string: "https://www.iphoneblog.de/2026/12/05/kalenderwoche-49/"), in: episodes))
        XCTAssertTrue(EpisodesModel.isOneArticle(URL(string: "https://iphoneblog.de/2026/12/05/kalenderwoche-49"), in: episodes),
                      "the same page without www and the trailing slash")
        XCTAssertFalse(EpisodesModel.isOneArticle(URL(string: "https://www.iphoneblog.de/2026/12/04/ein-artikel/"), in: episodes))
        XCTAssertFalse(EpisodesModel.isOneArticle(nil, in: episodes))
        XCTAssertFalse(EpisodesModel.isOneArticle(URL(string: "https://www.iphoneblog.de/2026/12/05/kalenderwoche-49/"), in: []),
                       "no episode list yet: teal, as before")
    }

    /// The page opened before #one loaded its list: teal, one load starts (a second ask while it
    /// runs starts none), and the headline is red once the list is in.
    func testAnArticleOpenedBeforeTheEpisodesTurnsRedWhenTheyArrive() async throws {
        let page = URL(string: "https://www.iphoneblog.de/2026/12/05/kalenderwoche-49/")
        let source = HeldSource(page: EpisodesPage(total: 1, next: nil, episodes: [try episode("kw49", link: page?.absoluteString)]))
        let model = EpisodesModel(source: source)
        let tints = Tints()
        let watch = model.$episodes.sink { tints.all.append(EpisodesModel.isOneArticle(page, in: $0)) }
        defer { watch.cancel() }
        XCTAssertFalse(model.isOneArticle(page), "no list yet: teal")

        let first = Task { await model.loadUnlessUnderWay() }
        await source.waitForAsk()
        await model.loadUnlessUnderWay()                     // while the first runs: no second load
        await source.release()
        await first.value
        await model.loadUnlessUnderWay()                     // after it answered: none either

        let asks = await source.asks
        XCTAssertEqual(asks, 1)
        XCTAssertTrue(model.isOneArticle(page), "red once the list is in")
        XCTAssertEqual(tints.all.last, true, "the change is published, so the open page re-tints")
        XCTAssertEqual(tints.all.first, false)
    }

    func testOneIsRedAndAnyOtherArticleKeepsTeal() {
        XCTAssertEqual(hex(Theme.articleHeadline(isOne: true), .light), 0xDA505A)
        XCTAssertEqual(hex(Theme.articleHeadline(isOne: true), .dark), 0xEB686E)
        XCTAssertEqual(hex(Theme.articleHeadline(isOne: false), .light), hex(Theme.tealBright, .light))
        XCTAssertEqual(hex(Theme.articleHeadline(isOne: false), .dark), hex(Theme.tealBright, .dark))
        XCTAssertNotEqual(hex(Theme.articleHeadline(isOne: false), .dark), 0xEB686E)
    }
}

/// What the headline would have shown, in order.
private final class Tints { var all: [Bool] = [] }

/// A route that answers only when the test lets it, and counts how often it was asked.
private actor HeldSource: EpisodesSource {
    let firstPage: EpisodesPage
    private(set) var asks = 0
    private var held: [CheckedContinuation<Void, Never>] = []
    private var askWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false

    init(page: EpisodesPage) { firstPage = page }

    func page(before: String?) async throws -> EpisodesPage {
        asks += 1
        askWaiters.forEach { $0.resume() }
        askWaiters = []
        if !released { await withCheckedContinuation { held.append($0) } }
        return firstPage
    }
    func waitForAsk() async {
        if asks > 0 { return }
        await withCheckedContinuation { askWaiters.append($0) }
    }
    func release() {
        released = true
        held.forEach { $0.resume() }
        held = []
    }
    func trendingVideos() async throws -> EpisodesPage { EpisodesPage(total: 0, next: nil, episodes: []) }
    nonisolated func cachedFirstPage() -> EpisodesPage? { nil }
    nonisolated func clearCache() {}
}
