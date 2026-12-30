import XCTest

/// The search over blog and #one (ADR-0010), signed out, against the search API stand-in in
/// scripts/blog-fixture-server.py (60 mixed hits for any query, none for "nichts"). The fixture
/// counts every search request and every article page the Blog tab loads, so the test reads
/// what the app asked for, not WebKit's content (which CI's simulator hides from XCUITest).
final class SiteSearchUITests: XCTestCase {
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(appearance: String = "") -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_APPEARANCE": appearance,
            "IPHONEBLOG_SIGNED_OUT": "1",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_SEARCH_URL": "\(fixture)/_iphoneblog/v1/search",
        ], member: false)
        return app
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The search tab at the tab bar's end (iOS 26's search tab). On the iPad the loupe at the end
    /// of the floating bar at the top: iPadOS 26 shows that bar's tabs as plain buttons, no TabBar.
    private func searchTab(_ app: XCUIApplication) -> XCUIElement {
        let names = NSPredicate(format: "label IN {'Suchen', 'Suche', 'Search'}")
        guard isPad else { return app.tabBars.buttons.matching(names).firstMatch }
        return topTab(app, names)
    }

    /// A tab by name: in the tab bar on iPhone, in the bar at the top on the iPad, where a tab
    /// with room for a badge has a space after its name ("Foyer ").
    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        guard isPad else { return app.tabBars.buttons[name] }
        return topTab(app, NSPredicate(format: "label BEGINSWITH %@", name))
    }

    private func topTab(_ app: XCUIApplication, _ names: NSPredicate) -> XCUIElement {
        let top = NSPredicate { element, _ in ((element as? XCUIElementAttributes)?.frame.minY ?? .infinity) < 100 }
        return app.buttons.matching(names).matching(top).firstMatch
    }

    /// The search field: the system's on iPhone, the search tab's own below the bar on the iPad
    /// (SiteSearchField).
    private func searchField(_ app: XCUIApplication) -> XCUIElement {
        isPad ? app.textFields.firstMatch : app.searchFields.firstMatch
    }

    private func search(_ app: XCUIApplication, _ text: String) {
        let field = searchField(app)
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
        XCTAssertTrue(hits(app, containing: "Kommentare").firstMatch.exists, "no discussion hit")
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
        let reply = hits(app, containing: "Kommentare").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10), "no discussion hit")
        // The discussion hit lies under the keyboard (#447's tapHit).
        tapHit(app, reply)
        // The discussion itself, in the Blog tab: not the back button's label, which iOS 26 gives
        // as the previous title ("Blog") or, as on the CI runner since 2026-12-18, "Zurück".
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 15), "the discussion did not open")
        XCTAssertTrue(app.tabBars.buttons["Blog"].isSelected, "the discussion did not open in the Blog tab")
        attach(app, "site-search-discussion")
    }

    /// A post from the search has a share button top right that opens the system share sheet
    /// with the post's public address (iphoneblog#219), light and dark.
    func testAPostFromTheSearchCanBeShared() throws {
        for appearance in ["light", "dark"] {
            let app = launch(appearance: appearance)
            search(app, "akku")
            let post = hits(app, containing: "Beitrag 1 ").firstMatch
            XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit (\(appearance))")
            tapHit(app, post)
            XCTAssertTrue(postPage(app).waitForExistence(timeout: 15), "the post did not open (\(appearance))")
            let button = postPage(app).buttons["search.post.share"]
            XCTAssertTrue(button.waitForExistence(timeout: 15), "no share button over the post (\(appearance))")
            XCTAssertEqual(button.label, "Teilen")
            XCTAssertGreaterThan(button.frame.midX, app.frame.midX, "the share button is not on the right")
            attach(app, "site-search-post-share-button-\(appearance)")
            guard appearance == "light" else { app.terminate(); break }
            button.tap()
            let sheet = app.otherElements["ActivityListView"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the share sheet did not open")
            // What the sheet shows of the address: the public blog, nothing of the app's.
            let texts = sheet.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
            XCTContext.runActivity(named: "share sheet: \(texts)") { _ in }
            XCTAssertFalse(texts.contains("app=1") || texts.contains("127.0.0.1"), "the sheet shows the app's address: \(texts)")
            attach(app, "site-search-post-share-sheet")
            if UIDevice.current.userInterfaceIdiom == .pad {
                // A popover at the button, not a sheet in the middle of the screen.
                XCTAssertLessThan(sheet.frame.minY - button.frame.maxY, 60, "the share sheet does not stand below the button: \(sheet.frame), button \(button.frame)")
                XCTAssertGreaterThan(sheet.frame.maxX, app.frame.width * 0.75, "the share sheet does not stand at the button: \(sheet.frame)")
            }
            app.terminate()
        }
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
        XCTAssertFalse(app.staticTexts["discussion.header"].exists, "the discussion opened over the article")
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
        XCTAssertTrue(blog.waitForExistence(timeout: 10), "no Blog tab (\(who))")
        blog.tap()
        let web = app.webViews.firstMatch
        let first = web.staticTexts["Artikel 1"]
        XCTAssertTrue(first.waitForExistence(timeout: 60), "blog page not loaded (\(who))")
        for _ in 0..<3 { web.swipeDown(velocity: .fast) }
        sleep(2)
        attach(app, "top-blog-\(who)")
        assertClear(first, app, "the Blog page's first article (\(who))")

        search(app, "akku")
        let post = sixthPost(app)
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
        let post = sixthPost(app)
        XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit")
        tapHit(app, post)
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 15), "the post did not open over the search")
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

    /// Back from a hit the hits are still there; the search button from another tab starts a new
    /// search: an empty field with the keyboard up and no hits (hub#207, Thorsten 2026-12-24).
    func testTheSearchButtonFromAnotherTabStartsEmpty() throws {
        let app = launch()
        search(app, "akku")
        let post = hits(app, containing: "Beitrag 1 ").firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit")
        post.tap()
        XCTAssertTrue(postPage(app).waitForExistence(timeout: 15), "the post did not open over the search")
        swipeBack(app)
        // On the iPad the edge swipe may land beside the page: its bar's back button then.
        if isPad, !waitFor(3, { !self.postPage(app).exists }) { postPage(app).buttons.firstMatch.tap() }
        XCTAssertTrue(waitFor(5) { !self.postPage(app).exists }, "the back swipe did not close the post")
        XCTAssertTrue(post.waitForExistence(timeout: 5), "back from the post: the hits went")
        XCTAssertEqual(searchField(app).value as? String, "akku", "back from the post: the word went")
        attach(app, isPad ? "site-search-207-back-to-hits-ipad" : "site-search-207-back-to-hits")

        // Another tab: the search's own back button (the keyboard hides the tab bar on iPhone).
        let field = searchField(app)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        let back = app.buttons["site-search.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no back button")
        back.tap()
        let blog = tab(app, "Blog")
        XCTAssertTrue(waitFor(5) { blog.isSelected }, "back did not return to the Blog tab")

        let searchesBefore = try searches().count
        searchTab(app).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        // Ready to type: the keyboard up, or on a simulator with a hardware keyboard the field focused.
        XCTAssertTrue(waitFor(5) { app.keyboards.firstMatch.exists || (field.value(forKey: "hasKeyboardFocus") as? Bool) == true },
                      "the field is not ready to type")
        let text = field.value as? String ?? ""
        XCTAssertTrue(text.isEmpty || text == field.placeholderValue, "the old word is still in the field: \(text)")
        XCTAssertFalse(hits(app).firstMatch.exists, "the old hits are still there")
        XCTAssertFalse(postPage(app).exists, "a post lies over the new search")
        XCTAssertEqual(try searches().count, searchesBefore, "the new search asked for something")
        attach(app, isPad ? "site-search-207-new-search-ipad" : "site-search-207-new-search")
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
    // MARK: Mitglieder (hub#206)

    /// A member of their own, and the way to the test homeserver, which says what `word` is of the member
    /// search. Not the shared account: the app keeps an account's session with the server's address, and
    /// this one is gone after the test.
    private struct Searcher { let rig: RedDotsRig, stub: MemberSearchStub, proxy: CuttableProxy }

    private func memberSearch(_ word: MemberSearchStub.Word = .on) throws -> Searcher {
        let rig = try RedDotsRig(self, room: "Suche"), proxy = try CuttableProxy(to: rig.member.base), stub = MemberSearchStub(rig.member, word)
        stub.attach(to: proxy)
        addTeardownBlock { @MainActor in
            XCUIApplication().terminate()
            proxy.stop()
        }
        return Searcher(rig: rig, stub: stub, proxy: proxy)
    }

    private func people(_ app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(identifier: "member-search.hit") }

    /// Another word in the search that is open; `search` would tap its tab again on the iPad.
    private func retype(_ app: XCUIApplication, _ text: String) {
        let field = searchField(app)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + text)
    }

    /// The last pill; an iPhone shows it once the row is pushed on, and it stays in sight then.
    private func chooseMembers(_ app: XCUIApplication) {
        let pill = app.buttons["site-search.scope.members"], before = app.buttons["site-search.scope.chat"], links = app.buttons["site-search.scope.links"]
        XCTAssertTrue(pill.waitForExistence(timeout: 120), "no filter Mitglieder for a member")
        XCTAssertGreaterThan(pill.frame.minX, before.frame.maxX, "Mitglieder is not the last filter")
        if !isWhole(pill, app) {
            let start = links.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -300, dy: 0)))
        }
        XCTAssertTrue(waitFor(10) { self.isWhole(pill, app) }, "one swipe does not reach the filter Mitglieder: \(pill.frame)")
        XCTAssertTrue(pill.waitUntilHittable(timeout: 5), "the filter Mitglieder cannot be tapped")
        pill.tap()
        XCTAssertTrue(waitFor(10) { pill.isSelected && self.isWhole(pill, app) }, "the chosen filter Mitglieder is out of sight: \(pill.frame)")
    }

    private func isWhole(_ pill: XCUIElement, _ app: XCUIApplication) -> Bool { app.frame.insetBy(dx: 4, dy: 0).contains(pill.frame) }

    /// The chosen pill stays whole in sight while the reader types, with the keyboard down and up again.
    private func staysInSight(_ app: XCUIApplication, _ scope: String, _ when: String) {
        let pill = app.buttons["site-search.scope.\(scope)"]
        XCTAssertTrue(waitFor(10) { pill.isSelected && self.isWhole(pill, app) }, "\(when): the chosen filter \(scope) is out of sight: \(pill.frame)")
    }

    /// With the largest text too: the filter in sight, and the way from it to a person.
    func testAMemberIsFoundWithTheLargestText() throws {
        let app = try launchMember(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], as: memberSearch())
        XCTAssertTrue(searchTab(app).waitForExistence(timeout: 120), "no search tab")
        search(app, "an")
        attach(app, "member-search-pills-large")
        chooseMembers(app)
        attach(app, "member-search-empty-large")
        retype(app, "ann")
        XCTAssertTrue(people(app).firstMatch.waitForExistence(timeout: 20), "Anna K. was not found")
        XCTAssertTrue(people(app).firstMatch.isHittable, "the person found is out of reach")
        staysInSight(app, "members", "with the largest text")
        attach(app, "member-search-hits-large")
    }

    /// A member finds another by three letters of the name; the tap opens the profile. Before that
    /// nobody shows, and an author imported from Slack never does.
    func testAMemberFindsAnotherByName() throws {
        let app = try launchMember(as: memberSearch())
        XCTAssertTrue(searchTab(app).waitForExistence(timeout: 120), "no search tab")
        search(app, "an")
        let all = app.buttons["site-search.scope.all"], start = all.waitForExistence(timeout: 20) ? all.frame.minX : 0
        attach(app, "member-search-pills")
        chooseMembers(app)
        XCTAssertTrue(app.staticTexts["Wen suchst du?"].waitForExistence(timeout: 10), "no word on what to type")
        XCTAssertTrue(app.staticTexts["Gib mindestens drei Buchstaben des Namens ein."].exists)
        XCTAssertEqual(people(app).count, 0, "people without three letters")
        attach(app, "member-search-empty")

        retype(app, "ann")
        let anna = people(app).firstMatch
        XCTAssertTrue(anna.waitForExistence(timeout: 20), "Anna K. was not found")
        XCTAssertEqual(people(app).allElementsBoundByIndex.map(\.label), ["Anna K., @anna"])
        staysInSight(app, "members", "with hits")
        attach(app, "member-search-hits")
        let field = searchField(app)
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "the keyboard stayed")
        staysInSight(app, "members", "the keyboard down")
        field.tap()
        XCTAssertTrue(waitFor(5) { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the field takes no text")
        staysInSight(app, "members", "the keyboard up again")
        anna.tap()
        XCTAssertTrue(app.buttons["profile.block"].waitForExistence(timeout: 20), "the tap opened no profile")
        XCTAssertTrue(app.staticTexts["@anna"].exists, "another profile")
        attach(app, "member-search-profile")
        app.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(anna.waitUntilHittable(timeout: 10), "the people found are gone after the profile")
        staysInSight(app, "members", "back from the profile")

        retype(app, "slack")
        XCTAssertTrue(app.staticTexts["Kein Treffer"].waitForExistence(timeout: 20), "an imported author, or no word: \(people(app).allElementsBoundByIndex.map(\.label))")

        // A new search from another tab starts with Alle, and the row at its beginning.
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        app.buttons["site-search.back"].tap()
        XCTAssertTrue(waitFor(10) { !all.exists }, "back did not leave the search")
        searchTab(app).tap()
        staysInSight(app, "all", "the search opened again")
        XCTAssertTrue(waitFor(5) { abs(all.frame.minX - start) < 1 }, "the row does not start with Alle: \(all.frame)")
        attach(app, "member-search-reopened")
    }

    /// Each filter once chosen is whole in sight, clear of the fade at the row's end, and the next one
    /// can be tapped.
    func testTheChosenFilterIsWholeInSight() throws {
        let app = try launchMember(as: memberSearch())
        XCTAssertTrue(searchTab(app).waitForExistence(timeout: 120), "no search tab")
        search(app, "an")
        XCTAssertTrue(app.buttons["site-search.scope.members"].waitForExistence(timeout: 120), "no filter Mitglieder for a member")
        for scope in ["posts", "videos", "links", "chat", "members", "chat", "links", "videos", "posts", "all"] {
            let pill = app.buttons["site-search.scope.\(scope)"]
            XCTAssertTrue(pill.waitUntilHittable(timeout: 5), "\(scope) cannot be tapped: \(pill.frame)")
            pill.tap()
            staysInSight(app, scope, "chosen")
            if scope != "members" { XCTAssertTrue(waitFor(5) { pill.frame.maxX <= app.frame.maxX - 40 }, "\(scope) lies under the fade: \(pill.frame)") }
            attach(app, "filter-\(scope)")
        }
    }

    /// Blocked in the profile the search opened: gone from the people found, and not found again.
    func testABlockedMemberIsNotFound() throws {
        let app = try launchMember(as: memberSearch())
        XCTAssertTrue(searchTab(app).waitForExistence(timeout: 120), "no search tab")
        search(app, "ann")
        chooseMembers(app)
        let anna = people(app).firstMatch
        XCTAssertTrue(anna.waitForExistence(timeout: 20), "Anna K. was not found")
        anna.tap()
        let block = app.buttons["profile.block"]
        XCTAssertTrue(block.waitForExistence(timeout: 20), "the tap opened no profile")
        block.tap()
        let confirm = app.alerts.buttons["Blockieren"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no question before blocking")
        confirm.tap()
        XCTAssertTrue(waitFor(20) { block.label == "Blockierung aufheben" }, "not blocked")
        app.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Kein Treffer"].waitForExistence(timeout: 20), "the blocked person still shows")
        retype(app, "anna")
        XCTAssertFalse(anna.waitForExistence(timeout: 5), "found although blocked")
    }

    /// Signed out there are no people to find.
    func testNoMembersFilterSignedOut() throws {
        let app = launch()
        search(app, "akku")
        XCTAssertTrue(app.buttons["site-search.scope.chat"].waitForExistence(timeout: 20), "no filters")
        XCTAssertFalse(app.buttons["site-search.scope.members"].exists, "Mitglieder for someone signed out")
    }

    /// Ich › Privatsphäre: on without an entry; off and on again reach the account.
    func testAMemberLeavesTheMemberSearch() throws {
        let type = "de.iphoneblog.member_search"
        let searcher = try memberSearch(), me = searcher.rig.member
        try me.setAccountData(type, ["other": 1])
        let app = searcher.rig.launch(through: searcher.proxy, extra: ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        page.tap()
        let toggle = app.switches["me.memberSearch"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "no \"In der Mitgliedersuche erscheinen\"")
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(waitFor(20) { toggle.isEnabled && toggle.value as? String == "1" }, "not on from the start")
        attach(app, "member-search-setting")
        for on in [false, true] {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            XCTAssertTrue(waitFor(20) { ((try? me.accountData(type)) ?? nil)?["listed"] as? Bool == on }, "the account did not get listed=\(on)")
            XCTAssertTrue(waitFor(10) { toggle.isEnabled && toggle.value as? String == (on ? "1" : "0") }, "the switch did not stay")
        }
        XCTAssertEqual(try me.accountData(type)?["other"] as? Int, 1, "the entry's other content is gone")
    }

    /// Without the server's word, or with an error instead of it, there is no filter and no switch, and
    /// no name goes out. Once the server says it, both are there without a restart.
    func testWithoutTheServersWordThereIsNoMemberSearch() throws {
        for word in [MemberSearchStub.Word.off, .error] {
            let searcher = try memberSearch(word), stub = searcher.stub
            let app = try launchMember(as: searcher)
            XCTAssertTrue(searchTab(app).waitForExistence(timeout: 120), "no search tab")
            search(app, "ann")
            XCTAssertTrue(app.buttons["site-search.scope.chat"].waitForExistence(timeout: 20), "no filters")
            let pill = app.buttons["site-search.scope.members"]
            XCTAssertFalse(pill.waitForExistence(timeout: 8), "the filter Mitglieder, \(word)")
            XCTAssertTrue(waitFor(60) { !stub.terms.isEmpty }, "the app never asked")
            XCTAssertFalse(pill.waitForExistence(timeout: 3), "the filter Mitglieder after the answer, \(word)")
            attach(app, "member-search-\(word)")
            XCTAssertFalse(stub.terms.contains { $0.lowercased().contains("ann") }, "a name went out, \(word): \(stub.terms)")
            guard word == .error else { continue }
            stub.word = .on
            XCTAssertTrue(pill.waitForExistence(timeout: 120), "no filter Mitglieder although the server has the search now")
        }
        let searcher = try memberSearch(.off)
        let app = searcher.rig.launch(through: searcher.proxy, extra: ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"], toggle = app.switches["me.memberSearch"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        page.tap()
        XCTAssertTrue(app.switches["me.receiveContacts"].waitForExistence(timeout: 20), "Privatsphäre does not open")
        XCTAssertFalse(toggle.waitForExistence(timeout: 8), "a switch the server does not heed")
    }

    /// Turned off on the server while the app runs: the next answer shows nobody, and the filter goes.
    func testTheMemberSearchEndsWithTheServersWord() throws {
        let searcher = try memberSearch(), stub = searcher.stub
        let app = try launchMember(as: searcher)
        XCTAssertTrue(searchTab(app).waitForExistence(timeout: 120), "no search tab")
        search(app, "ann")
        chooseMembers(app)
        XCTAssertTrue(people(app).firstMatch.waitForExistence(timeout: 20), "Anna K. was not found")
        stub.word = .off
        retype(app, "anna")
        XCTAssertTrue(waitFor(20) { !app.buttons["site-search.scope.members"].exists }, "the filter Mitglieder stays")
        XCTAssertEqual(people(app).count, 0, "found without the server's rules")
    }

    private func launchMember(_ arguments: [String] = [], as searcher: Searcher? = nil) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let place = [
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_SEARCH_URL": "\(fixture)/_iphoneblog/v1/search",
            "IPHONEBLOG_START_TAB": "blog",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
        ]
        if let searcher { return searcher.rig.launch(through: searcher.proxy, extra: place, arguments: arguments) }
        return TestApp.launch(place, arguments: TestApp.german + arguments)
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

    /// The sixth hit. A row below the screen may not exist yet: with the field at the top, as after a
    /// first sign-in, the row starts below the window's edge. Then the list scrolls, as a reader does.
    private func sixthPost(_ app: XCUIApplication) -> XCUIElement {
        let post = hits(app, containing: "Beitrag 6 ").firstMatch
        XCTAssertTrue(hits(app).firstMatch.waitForExistence(timeout: 15), "no hits")
        for _ in 0..<4 where !post.waitForExistence(timeout: 2) {
            app.collectionViews["site-search.list"].swipeUp(velocity: .slow)
        }
        return post
    }

    /// Taps a hit that may lie below the screen's visible part. The sixth hit starts at the
    /// window's lower edge, under the keyboard the search keeps up, so a plain tap landed on the
    /// keyboard and opened nothing (ios#447). The keyboard goes first, as a reader closes it to
    /// read the hits, then the list scrolls until the hit's middle is above the bottom bar.
    private func tapHit(_ app: XCUIApplication, _ hit: XCUIElement) {
        let field = searchField(app)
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
}
