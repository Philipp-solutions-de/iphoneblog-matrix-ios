import SwiftUI
import XCTest
@testable import iphoneblog

/// The search over blog and #one (ADR-0010): the answer's highlights, where a hit opens, and the
/// model's typing pause and cancelling.
@MainActor
final class SiteSearchTests: XCTestCase {
    // MARK: Highlights

    func testMarksBecomeTealAndTheRestStaysPlain() {
        let text = SearchMarkup.attributed("… der <mark>Akku</mark> hält &amp; hält, <mark>Akkus</mark> auch")
        XCTAssertEqual(String(text.characters), "… der Akku hält & hält, Akkus auch")
        let marked = text.runs.filter { $0.attributes[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] == Theme.teal }.map { String(text[$0.range].characters) }
        XCTAssertEqual(marked, ["Akku", "Akkus"])
    }

    func testEscapedTagsStayTextAndOtherTagsGo() {
        XCTAssertEqual(SearchMarkup.plain("a &lt;mark&gt; b <b>c</b> <mark>d"), "a <mark> b c d")
        XCTAssertEqual(SearchMarkup.plain("offen <mark"), "offen <mark")
        XCTAssertEqual(SearchMarkup.plain("&quot;Zitat&quot; &#39;x&#39;"), "\"Zitat\" 'x'")
    }

    // MARK: Decoding

    /// As the live API answered on 2026-11-21, a discussion hit with room_id null.
    static let answer = Data("""
    {"q":"akku","page":1,"total":4,"counts":{"post":1,"one":0,"video":1,"link":1,"chat":0,"discussion":1},"took_ms":2,
     "hits":[
      {"id":"chat:$K","type":"discussion","label":"Diskussion","title":"„Welcome Apple HomeView“",
       "snippet":"Bitte <mark>aktu</mark>alisieren.","url":"https://www.iphoneblog.de/2026/10/13/welcome-apple-homeview/",
       "deep_link":"https://chat.iphoneblog.de/#/room/None/$K","t":null,"room_id":null,"event_id":"$K",
       "thread_root":"$Root","room_name":null,"sender_name":"Dominic","domain":null,"mentions":null,"post_id":65738,
       "published":"2026-11-17T13:16:55Z","score":0.7},
      {"id":"video:65744:0012","type":"video","label":"Video","title":"Kalenderwochen","snippet":"der <mark>Akku</mark>",
       "url":"https://www.iphoneblog.de/2026/10/15/kw/","deep_link":"https://www.iphoneblog.de/2026/10/15/kw/?t=754",
       "t":754,"post_id":65744,"published":"2026-10-15T13:31:08Z","score":0.6},
      {"id":"video:65744:0012","type":"video","label":"Video","title":"doppelt","snippet":"","score":0.5},
      {"id":"link:abc","type":"link","label":"Link","title":"Apple","snippet":"<mark>Akku</mark>","url":"https://apple.com/x",
       "deep_link":"https://apple.com/x","domain":"apple.com","published":null},
      {"id":"x:1","type":"podcast","label":"Neu","title":"unbekannt","snippet":""}
     ]}
    """.utf8)

    func testAnswerDecodesWithItsMetaAndWithoutDuplicatesOrUnknownKinds() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(page.total, 4)
        XCTAssertEqual(page.hits.map(\.id), ["chat:$K", "video:65744:0012", "link:abc"])
        XCTAssertEqual(page.hits[0].meta, "Dominic · 17. Nov. 2026")
        // The server labels it "Diskussion"; the app has one word for it (ios#396).
        XCTAssertEqual(page.hits[0].label, "Kommentare")
        XCTAssertEqual(page.hits[1].label, "Video")
        XCTAssertEqual(page.hits[1].meta, "ab 12:34 · 15. Okt. 2026")
        XCTAssertEqual(page.hits[1].seconds, 754)
        XCTAssertEqual(page.hits[2].meta, "apple.com")
        XCTAssertEqual(SiteSearchFilter.all.count(in: page.counts), 4)
        XCTAssertEqual(SiteSearchFilter.chat.count(in: page.counts), 1)
        XCTAssertEqual(SiteSearchFilter.posts.types, [.post, .one])
    }

    /// ADR-0010, "Distinct results": a hit's group size under it, by kind; nothing at 0.
    /// "#one" carries its own "#": the badge draws no "#" symbol before it (#312).
    func testTheOneBadgeShowsOneHash() {
        XCTAssertNil(SiteSearchBadge.icon(kind: .one, label: "#one"))
        XCTAssertEqual(SiteSearchBadge.icon(kind: .one, label: "Nur für one"), "number")
        XCTAssertEqual(SiteSearchBadge.icon(kind: .post, label: "Beitrag"), "doc.text")
        let shown = (SiteSearchBadge.icon(kind: .one, label: "#one") == nil ? "" : "# ") + "#one"
        XCTAssertEqual(shown.filter { $0 == "#" }.count, 1)
    }

    func testMoreLineUnderAGroupedHit() throws {
        XCTAssertEqual(SiteSearchPage.moreLine(0, kind: .chat), "")
        XCTAssertEqual(SiteSearchPage.moreLine(1, kind: .chat), "und 1 weitere Antwort")
        XCTAssertEqual(SiteSearchPage.moreLine(3, kind: .discussion), "und 3 weitere Antworten")
        XCTAssertEqual(SiteSearchPage.moreLine(1, kind: .video), "und 1 weitere Stelle")
        XCTAssertEqual(SiteSearchPage.moreLine(7, kind: .video), "und 7 weitere Stellen")
        XCTAssertEqual(SiteSearchPage.moreLine(2, kind: .post), "", "posts have no group")
        XCTAssertEqual(SiteSearchPage.moreLine(2, kind: .link), "")
        let page = try SiteSearchPage.prepare(Data("""
            {"total":2,"counts":{"chat":1,"video":1},"hits":[
              {"id":"chat:$A","type":"chat","title":"","snippet":"a","more":4},
              {"id":"video:1:0001","type":"video","title":"V","snippet":"b","t":3}
            ]}
            """.utf8))
        XCTAssertEqual(page.hits.map(\.more), ["und 4 weitere Antworten", ""], "missing more counts as 0")
    }

    /// A post merged with its own video and discussion (ADR-0010) shows a line for each, and
    /// each opens where a video or discussion hit opens.
    func testMergedPostCarriesVideoAndDiscussionLines() throws {
        let page = try SiteSearchPage.prepare(Data("""
            {"total":2,"counts":{"post":2},"hits":[
              {"id":"post:7","type":"post","title":"P","snippet":"a","url":"https://www.iphoneblog.de/p/","post_id":7,
               "video":{"t":754,"deep_link":"https://www.iphoneblog.de/p/?t=754","more":2},
               "discussion":{"count":3,"deep_link":"https://chat.iphoneblog.de/#/room/!blog:iphoneblog.de/$reply","thread_root":"$article"}},
              {"id":"post:8","type":"post","title":"Q","snippet":"b","video":null,"discussion":null}
            ]}
            """.utf8))
        let merged = page.hits[0], plain = page.hits[1]
        XCTAssertEqual(merged.videoLine, "Im Video ab 12:34")
        XCTAssertEqual(merged.discussionLine, "3 Kommentare")
        XCTAssertEqual(plain.videoLine, "")
        XCTAssertEqual(plain.discussionLine, "")
        XCTAssertNil(plain.videoHit)
        XCTAssertNil(plain.discussionHit)

        let video = try XCTUnwrap(merged.videoHit)
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.seconds, 754)
        XCTAssertEqual(video.postID, 7)
        XCTAssertEqual(video.deepLink?.absoluteString, "https://www.iphoneblog.de/p/?t=754")
        let discussion = try XCTUnwrap(merged.discussionHit)
        XCTAssertEqual(discussion.kind, .discussion)
        XCTAssertEqual(discussion.roomID, "!blog:iphoneblog.de")
        XCTAssertEqual(discussion.eventID, "$reply")
        XCTAssertEqual(discussion.threadRoot, "$article", "the discussion opens by the article's root")
        XCTAssertEqual(Router.target(for: discussion, chat: false), .discussion(rootEventID: "$article"))

        var one = merged
        one.discussionCount = 1
        XCTAssertEqual(one.discussionLine, "1 Kommentar")
        XCTAssertEqual(SiteSearchHit.clock(3725), "1:02:05")
        XCTAssertEqual(SiteSearchHit.clock(5), "0:05")
    }

    /// Main-thread budget (WordPress docs/chat.md, "Performance"): a page's preparation runs off
    /// the main thread anyway; even so it stays far under one 120 Hz frame.
    func testPreparingAFullPageTakesUnderAFrame() throws {
        var hits: [String] = []
        for index in 0..<20 {
            hits.append("""
            {"id":"post:\(index)","type":"post","label":"Beitrag","title":"Titel \(index) mit <mark>Akku</mark>",
             "snippet":"\(String(repeating: "Wort ", count: 30))<mark>Akku</mark> \(String(repeating: "mehr ", count: 10)) &amp; <mark>Akku</mark>",
             "url":"https://www.iphoneblog.de/\(index)/","published":"2026-11-17T13:16:55Z"}
            """)
        }
        let data = Data("{\"total\":20,\"hits\":[\(hits.joined(separator: ","))]}".utf8)
        _ = try SiteSearchPage.prepare(data)
        var best = Double.infinity
        for _ in 0..<5 {
            let start = ContinuousClock.now
            _ = try SiteSearchPage.prepare(data)
            let elapsed = ContinuousClock.now - start
            best = min(best, Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        }
        XCTAssertLessThan(best, 8, "preparing 20 hits took \(best) ms")
    }

    // MARK: Where a hit opens

    /// ios#479: the search field's keyboard stayed up behind the page a hit opened. Every hit
    /// that opens something puts it away first; a hit that opens nothing leaves it.
    func testOpeningAHitPutsTheKeyboardAway() throws {
        let router = Router()
        var hidden = 0
        router.hideKeyboard = { hidden += 1 }
        let article = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/2026/12/11/a/"))
        router.open(hit: .blogPage(article))
        XCTAssertEqual(hidden, 1)
        router.open(hit: .video(postID: 65493, seconds: 484, page: article))
        XCTAssertEqual(hidden, 2)
        router.open(hit: .nothing)
        XCTAssertEqual(hidden, 2)
    }

    /// ios#479: every video hit opens where its video is. The query "24-" finds the "24 Tage im
    /// Dezember" articles, each with its own video and a passage ("Im Video ab 4:21"), and a
    /// #one podcast. An article's video is no #one episode (the server sends no `episode`), so
    /// it opens in the article at the second; looked up in the episode list it showed "Video
    /// nicht gefunden". The shapes are the live server's answer of 2026-12-19.
    func testEveryVideoHitOpensWhereItsVideoIs() throws {
        let page = try SiteSearchPage.prepare(Data("""
            {"total":5,"counts":{"post":3,"video":2},"hits":[
              {"id":"post:66077","type":"post","title":"[24-Tage-im-Dezember] A","snippet":"a",
               "url":"https://www.iphoneblog.de/2026/12/11/a/","post_id":66077,
               "video":{"t":261,"deep_link":"https://www.iphoneblog.de/2026/12/11/a/?t=261"}},
              {"id":"video:66052","type":"video","title":"[24-Tage-im-Dezember] B","snippet":"b",
               "url":"https://www.iphoneblog.de/2026/12/07/b/","deep_link":"https://www.iphoneblog.de/2026/12/07/b/?t=90",
               "t":90,"post_id":66052},
              {"id":"post:65493","type":"post","title":"Kalenderwoche 24","snippet":"c","episode":"podcast",
               "url":"https://www.iphoneblog.de/kw24/","post_id":65493,
               "video":{"t":484,"deep_link":"https://www.iphoneblog.de/kw24/?t=484"}},
              {"id":"video:65522","type":"video","title":"Kalenderwoche 32","snippet":"d","episode":"podcast",
               "url":"https://www.iphoneblog.de/kw32/","deep_link":"https://www.iphoneblog.de/kw32/?t=300",
               "t":300,"post_id":65522},
              {"id":"one:66113","type":"one","title":"Kalenderwoche 50","snippet":"e","episode":"podcast",
               "url":"https://www.iphoneblog.de/kw50/","post_id":66113}
            ]}
            """.utf8))
        let (article, articleVideo, episode, episodeVideo, one) = (page.hits[0], page.hits[1], page.hits[2], page.hits[3], page.hits[4])
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

        // An article with its own video: the article; its passage line: the article at the second.
        XCTAssertNil(article.episode)
        XCTAssertEqual(Router.target(for: article, chat: true), .blogPage(try url("https://www.iphoneblog.de/2026/12/11/a/")))
        XCTAssertEqual(Router.target(for: try XCTUnwrap(article.videoHit), chat: true),
                       .blogPage(try url("https://www.iphoneblog.de/2026/12/11/a/?t=261")))
        // An article's video passage as a hit of its own: the article at the second.
        XCTAssertEqual(Router.target(for: articleVideo, chat: true),
                       .blogPage(try url("https://www.iphoneblog.de/2026/12/07/b/?t=90")))

        // A #one episode: its page; its passage line and its own passage hit: its page at the second.
        XCTAssertEqual(Router.target(for: episode, chat: true),
                       .video(postID: 65493, seconds: 0, page: try url("https://www.iphoneblog.de/kw24/")))
        XCTAssertEqual(Router.target(for: try XCTUnwrap(episode.videoHit), chat: true),
                       .video(postID: 65493, seconds: 484, page: try url("https://www.iphoneblog.de/kw24/?t=484")))
        XCTAssertEqual(Router.target(for: episodeVideo, chat: true),
                       .video(postID: 65522, seconds: 300, page: try url("https://www.iphoneblog.de/kw32/?t=300")))
        XCTAssertEqual(Router.target(for: one, chat: true),
                       .video(postID: 66113, seconds: 0, page: try url("https://www.iphoneblog.de/kw50/")))

        // Outside #one every video opens in its article.
        XCTAssertEqual(Router.target(for: episodeVideo, chat: false), .blogPage(try url("https://www.iphoneblog.de/kw32/?t=300")))
    }

    private func hit(_ kind: SiteSearchHit.Kind, room: String? = nil, event: String? = nil, root: String? = nil,
                     url: String? = "https://www.iphoneblog.de/2026/11/01/a/", deep: String? = nil,
                     seconds: Int? = nil, post: Int? = 1, episode: String? = nil) -> SiteSearchHit {
        var hit = SiteSearchHit(id: "x", kind: kind, label: "", title: "", snippet: "", meta: "", url: url.flatMap(URL.init(string:)),
                                deepLink: deep.flatMap(URL.init(string:)), seconds: seconds, roomID: room, eventID: event,
                                threadRoot: root, postID: post, locked: false)
        hit.episode = episode
        return hit
    }

    func testEachKindOpensWhereItLives() throws {
        let article = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/2026/11/01/a/"))
        let atT = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/2026/11/01/a/?t=90"))
        XCTAssertEqual(Router.target(for: hit(.post), chat: false), .blogPage(article))
        XCTAssertEqual(Router.target(for: hit(.one), chat: true), .blogPage(article))
        XCTAssertEqual(Router.target(for: hit(.video, deep: atT.absoluteString, seconds: 90, post: 7, episode: "video"), chat: true),
                       .video(postID: 7, seconds: 90, page: atT))
        // Outside #one the episode list is closed to the reader: the article at the second.
        XCTAssertEqual(Router.target(for: hit(.video, deep: atT.absoluteString, seconds: 90, post: 7), chat: false), .blogPage(atT))
        XCTAssertEqual(Router.target(for: hit(.chat, room: "!r", event: "$e"), chat: true), .message(roomID: "!r", eventID: "$e"))
        XCTAssertEqual(Router.target(for: hit(.chat, room: "!r", event: "$e", root: "$root"), chat: true),
                       .thread(roomID: "!r", rootEventID: "$root"))
        XCTAssertEqual(Router.target(for: hit(.chat, room: "!r", event: "$root", root: "$root"), chat: true),
                       .message(roomID: "!r", eventID: "$root"))
        XCTAssertEqual(Router.target(for: hit(.discussion, event: "$e", root: "$root"), chat: false), .discussion(rootEventID: "$root"))
        XCTAssertEqual(Router.target(for: hit(.link, url: "https://apple.com/x", deep: "https://apple.com/x"), chat: true),
                       .outside(try XCTUnwrap(URL(string: "https://apple.com/x"))))
    }

    /// A video or podcast post opens its episode page, not the article (Thorsten, 2026-12-06):
    /// the server's `episode` field. An article stays an article, also one with its own video
    /// (ios#479); outside #one the episode list is closed, so the article.
    func testAVideoOrPodcastPostOpensItsEpisodePage() throws {
        let page = try SiteSearchPage.prepare(Data("""
            {"total":4,"counts":{"post":4},"hits":[
              {"id":"post:7","type":"post","title":"V","snippet":"a","url":"https://www.iphoneblog.de/v/","post_id":7,
               "episode":"video","video":{"t":754,"deep_link":"https://www.iphoneblog.de/v/?t=754"}},
              {"id":"post:8","type":"post","title":"P","snippet":"b","url":"https://www.iphoneblog.de/p/","post_id":8,"episode":"podcast"},
              {"id":"post:9","type":"post","title":"W","snippet":"c","url":"https://www.iphoneblog.de/w/","post_id":9,"episode":"video"},
              {"id":"post:10","type":"post","title":"A","snippet":"d","url":"https://www.iphoneblog.de/a/","post_id":10}
            ]}
            """.utf8))
        let (video, podcast, episode, article) = (page.hits[0], page.hits[1], page.hits[2], page.hits[3])
        XCTAssertEqual(Router.target(for: video, chat: true),
                       .video(postID: 7, seconds: 0, page: URL(string: "https://www.iphoneblog.de/v/")))
        XCTAssertEqual(Router.target(for: podcast, chat: true),
                       .video(postID: 8, seconds: 0, page: URL(string: "https://www.iphoneblog.de/p/")))
        XCTAssertEqual(Router.target(for: episode, chat: true),
                       .video(postID: 9, seconds: 0, page: URL(string: "https://www.iphoneblog.de/w/")))
        XCTAssertEqual(Router.target(for: article, chat: true), .blogPage(try XCTUnwrap(URL(string: "https://www.iphoneblog.de/a/"))))
        XCTAssertEqual(Router.target(for: video, chat: false), .blogPage(try XCTUnwrap(URL(string: "https://www.iphoneblog.de/v/"))))
        // The passage line still opens at its second.
        XCTAssertEqual(Router.target(for: try XCTUnwrap(video.videoHit), chat: true),
                       .video(postID: 7, seconds: 754, page: URL(string: "https://www.iphoneblog.de/v/?t=754")))
    }

    func testOpeningMovesTheTabs() throws {
        let router = Router()
        router.tab = .search
        let page = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/x/"))
        router.open(hit: .video(postID: 7, seconds: 90, page: page))
        // A video opens above the search, which stays the tab (2026-12-09: a real back).
        XCTAssertEqual(router.tab, .search)
        XCTAssertEqual(router.videoRequest, Router.VideoRequest(postID: 7, seconds: 90, page: page))
        XCTAssertEqual(router.places.chatPath, [])
        router.open(hit: .blogPage(page))
        // A post opens over the search too, so back returns to the hits (#323).
        XCTAssertEqual(router.tab, .search)
        XCTAssertEqual(router.places.searchPath, [.post(page)])
        XCTAssertNil(router.blogPageRequest, "the Blog tab's page stays as it was")
        router.open(hit: .discussion(rootEventID: "$root"))
        XCTAssertEqual(router.places.blogPath, [.thread(rootEventID: "$root")])
    }

    func testBlogAddressesFollowTheBlogTheTabShows() throws {
        let start = try XCTUnwrap(URL(string: "https://beta.iphoneblog.de/?app=1"))
        let fixture = try XCTUnwrap(URL(string: "http://127.0.0.1:8793/blog/?app=1"))
        let post = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/2026/11/01/a/?t=5"))
        XCTAssertEqual(BlogLinks.onBlog(post, start: start).absoluteString, "https://beta.iphoneblog.de/2026/11/01/a/?t=5")
        XCTAssertEqual(BlogLinks.onBlog(post, start: fixture).absoluteString, "http://127.0.0.1:8793/2026/11/01/a/?t=5")
        let apple = try XCTUnwrap(URL(string: "https://apple.com/x"))
        XCTAssertEqual(BlogLinks.onBlog(apple, start: start), apple)
    }

    // MARK: Typing, cancelling, tokens

    /// Records each request; answers after `delay(query)`.
    private final class Transport: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [URLRequest] = []
        var statuses: [Int] = []
        var delay: @Sendable (String) -> Duration = { _ in .zero }

        var requests: [URLRequest] { lock.withLock { seen } }
        var queries: [String] { requests.map { Self.query($0) } }

        static func query(_ request: URLRequest) -> String {
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? "" // swiftlint:disable:this force_unwrapping
        }

        func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
            let status: Int = lock.withLock {
                seen.append(request)
                return statuses.isEmpty ? 200 : statuses.removeFirst()
            }
            try await Task.sleep(for: delay(Self.query(request)))
            let query = Self.query(request)
            let body = """
            {"total":1,"counts":{"post":1},"hits":[{"id":"post:\(query)","type":"post","label":"Beitrag","title":"\(query)","snippet":""}]}
            """
            // swiftlint:disable:next force_unwrapping
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func model(_ transport: Transport, token: String? = nil) -> SiteSearchModel {
        let model = SiteSearchModel(client: SiteSearchClient(endpoint: URL(string: "https://chat.example/_iphoneblog/v1/search")!, // swiftlint:disable:this force_unwrapping
                                                             token: { token }, refresh: { }, transport: { try await transport.send($0) }))
        return model
    }

    private func wait(_ timeout: TimeInterval = 3, until condition: @escaping () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testTypingSendsOneRequestAfterThePause() async {
        let transport = Transport()
        let model = model(transport)
        // Keystrokes in quick succession: a yield, not a 30 ms sleep, which a loaded runner
        // stretched past the 120 ms pause (main, 2026-11-28: "ak" went out as well).
        for prefix in ["a", "ak", "akk", "akku"] {
            model.query = prefix
            await Task.yield()
        }
        await wait { model.state == .done }
        XCTAssertEqual(transport.queries, ["akku"])
        XCTAssertEqual(model.hits.map(\.id), ["post:akku"])
    }

    func testAStaleAnswerIsDropped() async {
        let transport = Transport()
        transport.delay = { $0 == "akku" ? .milliseconds(400) : .zero }
        let model = model(transport)
        model.query = "akku"
        await wait { transport.queries.count == 1 }
        model.query = "akkus"
        await wait { model.state == .done }
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.hits.map(\.id), ["post:akkus"])
    }

    func testAChipSearchesAtOnceWithItsTypes() async throws {
        let transport = Transport()
        let model = model(transport)
        model.query = "akku"
        await wait { model.state == .done }
        model.filter = .chat
        await wait { transport.requests.count == 2 }
        let types = URLComponents(url: try XCTUnwrap(transport.requests.last?.url), resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "types" }?.value
        XCTAssertEqual(types, "chat,discussion")
    }

    func testARefusedTokenIsRefreshedThenDropped() async throws {
        let transport = Transport()
        transport.statuses = [401, 401, 200]
        let client = SiteSearchClient(endpoint: try XCTUnwrap(URL(string: "https://chat.example/s")), token: { "t" }, refresh: { },
                                      transport: { try await transport.send($0) })
        let page = try await client.search("akku", types: nil, page: 1)
        XCTAssertEqual(page.hits.count, 1)
        XCTAssertEqual(transport.requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer t", "Bearer t", nil])
    }

    func testOneLetterSearchesNothing() async {
        let transport = Transport()
        let model = model(transport)
        model.query = "a"
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(model.state, .idle)
    }

    /// The search button from another tab (hub#207): an empty field, no hits, every kind, and
    /// no request for the old word.
    func testStartingOverEmptiesTheSearch() async {
        let transport = Transport()
        let model = model(transport)
        model.query = "akku"
        await wait { model.state == .done }
        model.filter = .chat
        await wait { transport.requests.count == 2 && model.state == .done }
        model.startOver()
        XCTAssertEqual(model.query, "")
        XCTAssertEqual(model.filter, .all)
        XCTAssertTrue(model.hits.isEmpty)
        XCTAssertEqual(model.state, .idle)
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(transport.requests.count, 2, "starting over searched again")
    }

    // MARK: "Nur dieser Raum" (hub#53)

    private func rooms(_ request: URLRequest?) -> [String] {
        guard let url = request?.url else { return [] }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "room" }.compactMap(\.value) ?? []
    }

    func testTheSwitchSendsTheRoomAndOnlyWhileItIsOn() async {
        let transport = Transport()
        let model = model(transport)
        model.opened(from: SearchRoom(id: "!allgemein:x", name: "allgemein"))
        model.query = "akku"
        await wait { transport.requests.count == 1 }
        XCTAssertEqual(rooms(transport.requests.last), [], "off: every room")
        model.onlyRoom = true
        await wait { transport.requests.count == 2 }
        XCTAssertEqual(rooms(transport.requests.last), ["!allgemein:x"])
        model.onlyRoom = false
        await wait { transport.requests.count == 3 }
        XCTAssertEqual(rooms(transport.requests.last), [])
    }

    func testOpeningFromElsewhereTurnsTheSwitchOff() async {
        let transport = Transport()
        let model = model(transport)
        model.opened(from: SearchRoom(id: "!a:x", name: "a"))
        model.onlyRoom = true
        model.opened(from: SearchRoom(id: "!a:x", name: "a"))
        XCTAssertTrue(model.onlyRoom, "the same room again keeps it")
        model.opened(from: nil)
        XCTAssertNil(model.fromRoom)
        XCTAssertFalse(model.onlyRoom)
        XCTAssertEqual(model.rooms, [])
        model.opened(from: SearchRoom(id: "!a:x", name: "a"))
        model.onlyRoom = true
        model.opened(from: SearchRoom(id: "!b:x", name: "b"))
        XCTAssertFalse(model.onlyRoom, "another room starts with every room")
    }

    func testInOneRoomOnlyChatFiltersAreLeft() {
        let model = model(Transport())
        model.filter = .posts
        model.opened(from: SearchRoom(id: "!a:x", name: "a"))
        model.onlyRoom = true
        XCTAssertEqual(model.filter, .all, "posts carry no room")
        XCTAssertEqual(SiteSearchFilter.visible(findsMembers: true, inRoom: true), [.all])
        XCTAssertEqual(SiteSearchFilter.visible(findsMembers: true), SiteSearchFilter.allCases)
    }

    func testTheRequestCarriesEachRoom() throws {
        let client = SiteSearchClient(endpoint: try XCTUnwrap(URL(string: "https://chat.example/s")), token: { nil }, refresh: { })
        XCTAssertEqual(rooms(client.request(query: "akku", types: nil, rooms: ["!a", "!b"], page: 1, token: nil)), ["!a", "!b"])
        XCTAssertEqual(rooms(client.request(query: "akku", types: nil, page: 1, token: nil)), [])
    }

    func testTheRoomOnScreenIsTheOpenRoomOrTheThreadsRoom() {
        let router = Router()
        router.currentRoomID = "!open"
        router.places.chatPath = []
        XCTAssertNil(router.roomOnScreen, "the hub shows no room")
        router.places.chatPath = [.chat]
        XCTAssertEqual(router.roomOnScreen, "!open")
        router.places.chatPath = [.chat, .thread(.init(roomID: "!t", rootEventID: "$r"))]
        XCTAssertEqual(router.roomOnScreen, "!t")
        router.places.chatPath = [.videos]
        XCTAssertNil(router.roomOnScreen)
    }
}
