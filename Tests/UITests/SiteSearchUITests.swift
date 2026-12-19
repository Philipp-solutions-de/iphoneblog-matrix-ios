import XCTest

/// The search over blog and #one (ADR-0010), signed out, against the search API stand-in in
/// scripts/blog-fixture-server.py (60 mixed hits for any query, none for "nichts"). The fixture
/// counts every search request and every article page the Blog tab loads, so the test reads
/// what the app asked for, not WebKit's content (which CI's simulator hides from XCUITest).
final class SiteSearchUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(appearance: String = "") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_APPEARANCE": appearance,
            "IPHONEBLOG_SIGNED_OUT": "1",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_SEARCH_URL": "\(fixture)/_iphoneblog/v1/search",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// The search tab at the tab bar's end (iOS 26's search tab).
    private func searchTab(_ app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons.matching(NSPredicate(format: "label IN {'Suchen', 'Suche', 'Search'}")).firstMatch
    }

    private func search(_ app: XCUIApplication, _ text: String) {
        let field = app.searchFields.firstMatch
        // On iPhone the open search is the bar itself (#237): no button to tap while it is open.
        // Open, the field rides on the keyboard (since #262 choosing the tab focuses it), so it
        // sits in the screen's lower half, not at its very bottom.
        if !(field.exists && field.frame.minY > app.frame.height * 0.5) {
            let tab = searchTab(app)
            XCTAssertTrue(tab.waitForExistence(timeout: 60), "no search tab: \(app.tabBars.buttons.allElementsBoundByIndex.map(\.label))")
            tab.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        // Whatever the last test typed goes first.
        if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    private func hits(_ app: XCUIApplication, containing text: String = "") -> XCUIElementQuery {
        let format = text.isEmpty ? "identifier == 'site-search-hit'" : "identifier == 'site-search-hit' AND label CONTAINS %@"
        return app.descendants(matching: .any).matching(text.isEmpty ? NSPredicate(format: format) : NSPredicate(format: format, text))
    }

    /// Typing searches once after the pause, the list mixes kinds with their badges, a chip asks
    /// for its types, the end of the list loads the next page, and a video passage opens its
    /// article at the second when the reader is not in #one.
    func testMixedHitsFiltersPagesAndAVideoAtItsSecond() throws {
        let app = launch()
        let before = try searches().count
        search(app, "akku")
        XCTAssertTrue(hits(app, containing: "Beitrag").firstMatch.waitForExistence(timeout: 15), "no post hit")
        XCTAssertTrue(hits(app, containing: "Video").firstMatch.exists, "no video hit")
        XCTAssertTrue(hits(app, containing: "Diskussion").firstMatch.exists, "no discussion hit")
        XCTAssertTrue(hits(app, containing: "Nur für #one").firstMatch.exists, "a #one post is not marked for anonymous readers")
        XCTAssertFalse(hits(app, containing: "Foyer").firstMatch.exists, "Foyer hits for an anonymous reader")
        attach(app, "site-search-all")

        let sent = try searches().dropFirst(before)
        XCTAssertEqual(sent.last?["q"] as? String, "akku")
        XCTAssertFalse(sent.contains { $0["auth"] as? Bool == true }, "signed out, but a token went out")
        XCTAssertTrue(sent.allSatisfy { ($0["q"] as? String ?? "").count >= 2 }, "a one-letter search went out")

        // The end of the list asks for page 2.
        // The keyboard covers the lower half: "Suchen" closes it, then the finger drags the list.
        // Without focus (a hardware keyboard, a list update) there is no return to type.
        let field = app.searchFields.firstMatch
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "the keyboard stayed")
        let list = app.descendants(matching: .any)["site-search.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "no list of hits")
        for _ in 0..<10 { drag(list, from: 0.8, to: 0.3) }
        XCTAssertTrue(waitFor(10) { (try? self.searches().contains { $0["page"] as? Int == 2 }) ?? false }, "no second page")

        // The filters are the search's scope bar.
        // "Medien" (#473): videos and audio; the server's type stays "video".
        let media = app.buttons.matching(NSPredicate(format: "label == 'Medien'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 5), "no Medien chip")
        media.tap()
        XCTAssertTrue(waitFor(10) { (try? self.searches().last?["types"] as? [String]) == ["video"] }, "the chip did not ask for videos")
        XCTAssertTrue(waitFor(10) { !self.hits(app, containing: "Beitrag").firstMatch.exists }, "a post under Medien")
        let video = hits(app, containing: "Video").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        attach(app, "site-search-videos")

        XCTAssertTrue(waitFor(10) { video.isHittable }, "the video hit is out of reach: \(video.frame)")
        let loads = try articleLoads().count
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(15) { ((try? self.articleLoads()) ?? []).count > loads }, "the article did not open")
        let opened = try XCTUnwrap(articleLoads().last)
        XCTAssertTrue(opened.contains("/video-") && opened.contains("t=") && opened.contains("app=1"), opened)
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 5), "the article did not open over the search (#323)")

        // Back, it shows what it showed.
        swipeBack(app)
        XCTAssertTrue(hits(app, containing: "Video").firstMatch.waitForExistence(timeout: 5), "the search forgot its hits")
    }

    /// A post opens over the search in a web view of its own, and the back swipe returns to the
    /// hits, not to the Blog tab (#323); a discussion reply opens in the article's discussion.
    func testAPostOpensOverTheSearchAndAReplyInItsDiscussion() throws {
        let app = launch()
        search(app, "akku")
        let post = hits(app, containing: "Beitrag 1 ").firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit")
        let loads = try articleLoads().count
        post.tap()
        XCTAssertTrue(waitFor(15) { ((try? self.articleLoads()) ?? []).count > loads }, "the post did not open")
        XCTAssertTrue(try XCTUnwrap(articleLoads().last).contains("/post-1/"))
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 5), "the post did not open over the search")
        XCTAssertFalse(app.tabBars.buttons["Blog"].isSelected, "the post opened in the Blog tab")
        attach(app, "site-search-post-over-search")

        swipeBack(app)
        XCTAssertTrue(waitFor(5) { !self.postPage(app).exists }, "the back swipe did not close the post")
        XCTAssertTrue(post.waitForExistence(timeout: 5), "the back swipe did not return to the hits")
        // Back on the hits the search has its keyboard again, as before the post opened, and with
        // the keyboard up the iPhone shows no tab bar: no tab bar is not the Blog tab either.
        let blogTab = app.tabBars.buttons["Blog"]
        XCTAssertFalse(blogTab.exists && blogTab.isSelected, "the back swipe went to the Blog tab")
        attach(app, "site-search-back-to-hits")
        app.buttons.matching(NSPredicate(format: "label == 'Foyer'")).firstMatch.tap()
        XCTAssertTrue(waitFor(10) { (try? self.searches().last?["types"] as? [String]) == ["chat", "discussion"] }, "the chip did not ask for chat")
        XCTAssertTrue(waitFor(10) { !self.hits(app, containing: "Beitrag").firstMatch.exists }, "posts under Foyer")
        let reply = hits(app, containing: "Diskussion").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10), "no discussion hit")
        // The discussion hit lies under the keyboard (#447's tapHit).
        tapHit(app, reply)
        XCTAssertTrue(app.navigationBars.buttons["Blog"].waitForExistence(timeout: 15), "the discussion did not open")
        attach(app, "site-search-discussion")
    }

    /// The row of an article merged with its discussion opens the article, not the discussion:
    /// in a List row plain buttons all fired on one tap (Thorsten, 2026-12-06, signed out).
    func testAnArticleRowWithADiscussionLineOpensTheArticle() throws {
        let app = launch()
        search(app, "folge")
        let article = hits(app, containing: "Artikel über").firstMatch
        XCTAssertTrue(article.waitForExistence(timeout: 15), "no article")
        XCTAssertTrue(app.buttons["search.discussion"].waitForExistence(timeout: 5), "no discussion line under the article")
        let loads = try articleLoads().count
        article.tap()
        XCTAssertTrue(waitFor(15) { ((try? self.articleLoads()) ?? []).count > loads }, "the article did not open")
        XCTAssertTrue(try XCTUnwrap(articleLoads().last).contains("/artikel-folge/"))
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 5), "the article did not open over the search")
        sleep(2)
        XCTAssertFalse(app.staticTexts["DISKUSSION"].exists, "the discussion opened over the article")
        attach(app, "site-search-article-not-discussion")
    }

    /// At the end of an article opened from the search, "Mitdiskutieren" sits above the bar at
    /// the bottom, not under it (hub#100: in the Blog tab it did, from the search it was covered).
    func testMitdiskutierenAtAnArticlesEndClearsTheBottomBar() throws {
        try mitdiskutierenClearsTheBottomBar(launch())
    }

    /// The same signed in, as the tester was: five tabs (ios#368).
    func testMitdiskutierenClearsTheBottomBarForAMember() throws {
        let app = try launchMember()
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in as a member")
        try mitdiskutierenClearsTheBottomBar(app)
    }

    /// The tops of the Blog page and of an article from the search start under the navigation
    /// bar, not under the status bar or the Dynamic Island, and the text keeps inside the sides.
    /// The web view keeps no room of its own since ios#368.
    func testPageTopsClearTheBars() throws {
        try pageTopsClearTheBars(launch(), "out")
    }

    func testPageTopsClearTheBarsForAMember() throws {
        let app = try launchMember()
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in as a member")
        try pageTopsClearTheBars(app, "member")
    }

    private func pageTopsClearTheBars(_ app: XCUIApplication, _ who: String) throws {
        let blog = app.tabBars.buttons["Blog"].firstMatch
        if blog.waitForExistence(timeout: 10) { blog.tap() }
        let web = app.webViews.firstMatch
        let first = web.staticTexts["Artikel 1"]
        XCTAssertTrue(first.waitForExistence(timeout: 60), "blog page not loaded (\(who))")
        for _ in 0..<3 { web.swipeDown(velocity: .fast) }
        sleep(2)
        attach(app, "top-blog-\(who)")
        assertClear(first, app, "the Blog page's first article (\(who))")

        search(app, "akku")
        let post = hits(app, containing: "Beitrag 6 ").firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit (\(who))")
        tapHit(app, post)
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 15), "the post did not open (\(who))")
        let title = app.webViews.firstMatch.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Artikel unter'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 30), "no article title (\(who))")
        sleep(2)
        attach(app, "top-article-\(who)")
        assertClear(title, app, "the article's title (\(who))")
    }

    /// Below every navigation bar on screen and inside the window's sides.
    private func assertClear(_ element: XCUIElement, _ app: XCUIApplication, _ what: String) {
        let frame = element.frame
        let barBottom = app.navigationBars.allElementsBoundByIndex.filter { $0.exists && $0.frame.minY < 200 }
            .map(\.frame.maxY).max() ?? 0
        XCTAssertGreaterThanOrEqual(frame.minY, barBottom, "\(what) at \(frame) is under the navigation bar (to \(barBottom))")
        XCTAssertGreaterThanOrEqual(frame.minX, app.frame.minX + 8, "\(what) at \(frame) touches the left edge")
        XCTAssertLessThanOrEqual(frame.minX, app.frame.width * 0.5, "\(what) at \(frame) is pushed right")
    }

    private func mitdiskutierenClearsTheBottomBar(_ app: XCUIApplication) throws {
        // A long post whose picture grows after the load, as the tester's review (fixture: post 6).
        search(app, "akku")
        let post = hits(app, containing: "Beitrag 6 ").firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit")
        tapHit(app, post)
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 15), "the post did not open over the search")
        sleep(3)
        let join = app.buttons["article.comments.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 30), "no Mitdiskutieren under the article")
        // To the page's very end: the last swipes change nothing once it is there.
        let web = app.webViews.firstMatch
        for _ in 0..<8 { web.swipeUp(velocity: .fast) }
        sleep(1)
        attach(app, "search-post-end")
        let bars = app.tabBars.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }
        let barTop = bars.map(\.frame.minY).min() ?? app.frame.maxY
        XCTAssertLessThanOrEqual(join.frame.maxY, barTop,
                                 "Mitdiskutieren \(join.frame) is under the bottom bar (top at \(barTop)), bars: \(bars.map(\.frame))")
        XCTAssertTrue(join.isHittable, "Mitdiskutieren is covered")
    }

    /// The filter pills stay over the hits once they show, a pill narrows the same word, and the
    /// back button top left returns to the tab the search was opened from (#313).
    func testThePillsStayOverTheHitsAndBackLeavesTheSearch() throws {
        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["Blog"].waitForExistence(timeout: 60))
        app.tabBars.buttons["Blog"].tap()
        search(app, "akku")
        XCTAssertTrue(hits(app).firstMatch.waitForExistence(timeout: 15), "no hits")
        let field = app.searchFields.firstMatch
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "the keyboard stayed")
        let videos = app.buttons["site-search.scope.videos"]
        XCTAssertTrue(videos.waitForExistence(timeout: 5), "no pills over the hits")
        XCTAssertTrue(videos.isHittable, "the pills are not reachable with hits showing")
        XCTAssertLessThan(videos.frame.maxY, hits(app).firstMatch.frame.minY + 1, "the pills are not above the hits")
        attach(app, "site-search-pills-with-hits")
        videos.tap()
        XCTAssertTrue(waitFor(10) { (try? self.searches().last?["types"] as? [String]) == ["video"] }, "the pill did not ask for videos")
        XCTAssertTrue(waitFor(10) { (try? self.searches().last?["q"] as? String) == "akku" }, "the pill lost the word")
        XCTAssertTrue(app.buttons["site-search.scope.all"].isHittable, "the pills went with the new hits")
        app.buttons["site-search.scope.all"].tap()

        let back = app.buttons["site-search.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no back button")
        XCTAssertLessThan(back.frame.midX, app.frame.width / 2, "the back button is not on the left")
        XCTAssertLessThan(back.frame.midY, app.frame.height / 4, "the back button is not at the top")
        back.tap()
        XCTAssertTrue(waitFor(5) { app.tabBars.buttons["Blog"].isSelected }, "back did not return to the Blog tab")
    }

    /// Dark mode, few hits and many (screenshots for the design round).
    func testDarkMode() throws {
        let app = launch(appearance: "dark")
        search(app, "zwei")
        XCTAssertTrue(waitFor(15) { self.hits(app).count == 2 }, "not two hits")
        attach(app, "site-search-two-dark")
        search(app, "akku")
        XCTAssertTrue(waitFor(15) { self.hits(app).count > 2 }, "not many hits")
        attach(app, "site-search-many-dark")
    }

    /// The empty search page, before anything is typed (ios#458, wording agreed 2026-12-17): the
    /// heading "Suche" and no line under it; the field stays empty, with no placeholder. Signed
    /// out and as a member.
    func testTheEmptySearchPageSaysOnlySuche() throws {
        // The iPhone's search tab and system field; the iPad's own field shares the empty page.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPhone search tab only")
        try assertEmptyPage(launch(), "signed-out")
        if env["IPHONEBLOG_TEST_HOMESERVER"] != nil { try assertEmptyPage(launchMember(), "member") }
    }

    private func assertEmptyPage(_ app: XCUIApplication, _ who: String) throws {
        let tab = searchTab(app)
        XCTAssertTrue(tab.waitForExistence(timeout: 120), "no search tab")
        tab.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        // Whatever the last test typed goes first.
        if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        // The page's heading, in the middle of the screen (the tab bar's "Suche" is a button).
        let window = app.windows.firstMatch.frame
        let heading = app.staticTexts.matching(NSPredicate(format: "label == 'Suche'")).allElementsBoundByIndex
            .first { $0.frame.midY > window.minY + 150 && $0.frame.midY < window.maxY * 0.75 }
        sleep(1)
        attach(app, "site-search-empty-\(who)")
        let shown = app.staticTexts.allElementsBoundByIndex.map(\.label)
        let found = try XCTUnwrap(heading, "no heading Suche on the empty page: \(shown)")
        for old in ["Blog durchsuchen", "Blog und #one durchsuchen", "Beiträge, Links und Diskussionen.", "Beiträge, Videos, Links und Foyer."] {
            XCTAssertFalse(app.staticTexts[old].exists, "the old line \"\(old)\" is still on the page")
        }
        // Nothing under the heading.
        let under = app.staticTexts.allElementsBoundByIndex.filter {
            $0.frame.minY >= found.frame.maxY - 1 && $0.frame.minY < found.frame.maxY + 60 && $0.frame.height > 0
        }
        XCTAssertTrue(under.isEmpty, "a line under the heading: \(under.map(\.label))")
        let placeholder = field.placeholderValue ?? ""
        XCTAssertTrue(placeholder.isEmpty, "the field has a placeholder: \"\(placeholder)\"")
        let value = field.value as? String ?? ""
        XCTAssertTrue(value.isEmpty, "the field is not empty: \"\(value)\"")
    }

    func testNoHitsSaysSo() throws {
        let app = launch()
        search(app, "nichts")
        XCTAssertTrue(app.staticTexts["Keine Treffer"].waitForExistence(timeout: 15))
        attach(app, "site-search-none")
    }

    /// Signed in as a member: Blog, one, Für dich, Ich and the search tab, five and no "Mehr"
    /// (Thorsten, 2026-12-06: "Max 5"); its hits come from blog and #one, and a video post opens
    /// its episode page, not the article (Thorsten, 2026-12-06), while an article stays one.
    func testAMemberSeesFiveTabsAndAVideoPostOpensItsEpisode() throws {
        let app = try launchMember()
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in as a member")
        XCTAssertTrue(searchTab(app).waitForExistence(timeout: 10), "no search tab beside four tabs")
        for tab in ["Blog", "one", "Für dich", "Ich"] {
            XCTAssertTrue(app.tabBars.buttons.matching(NSPredicate(format: "label == %@", tab)).firstMatch.isHittable, "\(tab) is not in the tab bar")
        }
        XCTAssertEqual(app.tabBars.buttons.count, 5, "not five tabs: \(app.tabBars.buttons.allElementsBoundByIndex.map(\.label))")
        XCTAssertFalse(app.tabBars.buttons["Mehr"].exists, "a sixth tab behind Mehr")
        attach(app, "site-search-tabbar-member")
        search(app, "akku")
        // A member's search carries the token, so the server adds #one's chat.
        XCTAssertTrue(waitFor(15) { (try? self.searches().last?["auth"] as? Bool) == true }, "the search went without the member's token")
        XCTAssertTrue(hits(app).firstMatch.waitForExistence(timeout: 15), "no hits for a member")
        attach(app, "site-search-member")

        // A video post: the episode page in #one, not the article.
        search(app, "folge")
        XCTAssertTrue(waitFor(15) { (try? self.searches().last?["q"] as? String) == "folge" },
                      "no search for folge: \(app.searchFields.firstMatch.value ?? "")")
        let video = hits(app, containing: "Videobeitrag").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 15), "no video post: \(hits(app).allElementsBoundByIndex.prefix(3).map(\.label))")
        XCTAssertTrue(waitFor(10) { video.isHittable }, "the video post is out of reach: \(video.frame)")
        let loads = try articleLoads().count
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the video post did not open its episode page")
        XCTAssertEqual(title.label, "Fokus-Modi, die wirklich helfen")
        XCTAssertEqual(try articleLoads().count, loads, "the article opened as well")
        attach(app, "site-search-video-post")
        // The video page covers the tabs: down, back to the search.
        app.swipeDownTheVideo()
        // Over the search, not in #one: closing it returns to the hits (2026-12-09). The search
        // is open again then, and an open search on iPhone hides the tab bar (#237), so the check
        // is the hits, not a tab (rc10's full run: the hits were back, no tab bar to ask).
        XCTAssertTrue(waitFor(10) { video.isHittable }, "the video page went down, but not back to the hits")
        XCTAssertFalse(app.staticTexts["episode.title"].exists, "the video page is still open")

        // An article stays an article.
        search(app, "folge")
        let article = hits(app, containing: "Artikel über").firstMatch
        XCTAssertTrue(article.waitForExistence(timeout: 15), "no article")
        XCTAssertTrue(waitFor(10) { article.isHittable }, "the article is out of reach: \(article.frame)")
        article.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(waitFor(15) { ((try? self.articleLoads()) ?? []).count > loads }, "the article did not open")
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 5), "the article did not open over the search")
    }

    // MARK: Helpers

    /// A post a hit opened, over the search (SearchPostPage).
    private func postPage(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars["Beitrag"]
    }

    /// Signed in as a member on the test homeserver (five tabs).
    private func launchMember() throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_SEARCH_URL": "\(fixture)/_iphoneblog/v1/search",
            "IPHONEBLOG_START_TAB": "blog",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// A finger from the left edge to the right: the system's back swipe.
    private func swipeBack(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 1200, thenHoldForDuration: 0)
    }

    private func calls() throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: "\(fixture)/calls"))
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func searches() throws -> [[String: Any]] { try calls()["search"] as? [[String: Any]] ?? [] }
    private func articleLoads() throws -> [String] { try calls()["article_loads"] as? [String] ?? [] }

    /// Taps a hit that may lie below the screen's visible part. The sixth hit starts at the
    /// window's lower edge, under the keyboard the search keeps up, so a plain tap landed on the
    /// keyboard and opened nothing (ios#447). The keyboard goes first, as a reader closes it to
    /// read the hits, then the list scrolls until the hit's middle is above the bottom bar.
    private func tapHit(_ app: XCUIApplication, _ hit: XCUIElement) {
        let field = app.searchFields.firstMatch
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "the keyboard stayed")
        let list = app.collectionViews["site-search.list"]
        func visible() -> Bool {
            let barTop = app.tabBars.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }
                .map(\.frame.minY).min() ?? app.frame.maxY
            return hit.isHittable && hit.frame.midY < barTop
        }
        for _ in 0..<4 where !visible() {
            list.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(visible(), "the hit \(hit.frame) is not on screen")
        hit.tap()
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    /// A finger drag over the middle of an element, from one height to another (0 top, 1 bottom).
    private func drag(_ element: XCUIElement, from: CGFloat, to: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
        let end = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 1500, thenHoldForDuration: 0)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
