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

    private func search(_ app: XCUIApplication, _ text: String) {
        let button = app.buttons["blog.search"]
        XCTAssertTrue(button.waitForExistence(timeout: 60), "no search in the Blog tab")
        button.tap()
        let field = app.textFields["site-search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        // The field is focused when the search opens (with a hardware keyboard the simulator
        // shows no on-screen one, so the focus itself is checked).
        XCTAssertTrue(waitFor(5) { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the field is not focused")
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
        XCTAssertFalse(hits(app, containing: "Chat").firstMatch.exists, "chat for an anonymous reader")
        attach(app, "site-search-all")

        let sent = try searches().dropFirst(before)
        XCTAssertEqual(sent.last?["q"] as? String, "akku")
        XCTAssertFalse(sent.contains { $0["auth"] as? Bool == true }, "signed out, but a token went out")
        XCTAssertTrue(sent.allSatisfy { ($0["q"] as? String ?? "").count >= 2 }, "a one-letter search went out")

        // The end of the list asks for page 2.
        // The keyboard covers the lower half: "Suchen" closes it, then the finger drags the list.
        // Without focus (a hardware keyboard, a list update) there is no return to type.
        let field = app.textFields["site-search.field"]
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { field.typeText("\n") }
        XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "the keyboard stayed")
        // The hits sit in a panel under the field, over the page: the finger drags inside it.
        let list = app.descendants(matching: .any)["site-search.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "no list of hits")
        // Many hits: the panel grows to about two thirds of the screen, then scrolls.
        XCTAssertGreaterThan(list.frame.height, app.frame.height * 0.45, "the panel stayed small with 60 hits: \(list.frame)")
        XCTAssertLessThanOrEqual(list.frame.maxY, app.frame.height * 0.85, "the panel ran down the screen: \(list.frame)")
        for _ in 0..<10 { drag(list, from: 0.85, to: 0.15) }
        XCTAssertTrue(waitFor(10) { (try? self.searches().contains { $0["page"] as? Int == 2 }) ?? false }, "no second page")

        app.buttons["site-search.filter.videos"].tap()
        XCTAssertTrue(waitFor(10) { (try? self.searches().last?["types"] as? [String]) == ["video"] }, "the chip did not ask for videos")
        XCTAssertTrue(waitFor(10) { !self.hits(app, containing: "Beitrag").firstMatch.exists }, "a post under Videos")
        let video = hits(app, containing: "Video").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        attach(app, "site-search-videos")

        // The filter's list starts at the top: the hit sits below the chips, where a finger
        // reaches it. XCUITest's own scroll-to-visible ignores the chips' inset and taps them.
        let chips = app.buttons["site-search.filter.videos"]
        XCTAssertTrue(waitFor(10) { video.isHittable && video.frame.minY >= chips.frame.maxY }, "the video hit is under the chips: \(video.frame), chips \(chips.frame)")
        let loads = try articleLoads().count
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(15) { ((try? self.articleLoads()) ?? []).count > loads }, "the article did not open")
        let opened = try XCTUnwrap(articleLoads().last)
        XCTAssertTrue(opened.contains("/video-") && opened.contains("t=") && opened.contains("app=1"), opened)
        XCTAssertFalse(app.textFields["site-search.field"].exists, "the search stayed open")

        // Opened again, it shows what it showed.
        app.buttons["blog.search"].tap()
        XCTAssertTrue(hits(app, containing: "Video").firstMatch.waitForExistence(timeout: 5), "the search forgot its hits")
    }

    /// A post opens in the Blog tab's web view, a discussion reply in the article's discussion.
    func testAPostOpensInTheBlogAndAReplyInItsDiscussion() throws {
        let app = launch()
        search(app, "akku")
        let post = hits(app, containing: "Beitrag 1 ").firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), "no post hit")
        let loads = try articleLoads().count
        post.tap()
        XCTAssertTrue(waitFor(15) { ((try? self.articleLoads()) ?? []).count > loads }, "the post did not open")
        XCTAssertTrue(try XCTUnwrap(articleLoads().last).contains("/post-1/"))

        app.buttons["blog.search"].tap()
        app.buttons["site-search.filter.chat"].tap()
        XCTAssertTrue(waitFor(10) { (try? self.searches().last?["types"] as? [String]) == ["chat", "discussion"] }, "the chip did not ask for chat")
        XCTAssertTrue(waitFor(10) { !self.hits(app, containing: "Beitrag").firstMatch.exists }, "posts under Chat")
        let reply = hits(app, containing: "Diskussion").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10), "no discussion hit")
        reply.tap()
        XCTAssertTrue(app.navigationBars.buttons["Blog"].waitForExistence(timeout: 15), "the discussion did not open")
        attach(app, "site-search-discussion")
    }

    /// One or two hits make a panel just that tall, not two thirds of the screen.
    func testTwoHitsMakeASmallPanel() throws {
        let app = launch()
        search(app, "eins")
        XCTAssertTrue(waitFor(15) { self.hits(app).count == 1 }, "not one hit")
        attach(app, "site-search-one")
        app.buttons["site-search.clear"].tap()
        app.textFields["site-search.field"].typeText("zwei")
        XCTAssertTrue(waitFor(15) { self.hits(app).count == 2 }, "not two hits")
        let list = app.descendants(matching: .any)["site-search.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "no list of hits")
        // As tall as the two rows with their padding, not the two thirds 60 hits get.
        let rows = hits(app).allElementsBoundByIndex.map(\.frame.height).reduce(0, +)
        XCTAssertTrue(waitFor(5) { list.frame.height < rows + 80 }, "two hits, but a tall panel: \(list.frame), rows \(rows)")
        XCTAssertLessThan(list.frame.height, app.frame.height * 0.5)
        attach(app, "site-search-two")
    }

    /// The field and its panel in dark mode, with one hit and with many (screenshots for the
    /// design round; the app's own switch, IPHONEBLOG_APPEARANCE).
    func testDarkModeOneAndManyHits() throws {
        let app = launch(appearance: "dark")
        search(app, "eins")
        XCTAssertTrue(waitFor(15) { self.hits(app).count == 1 }, "not one hit")
        attach(app, "site-search-one-dark")
        app.buttons["site-search.clear"].tap()
        app.textFields["site-search.field"].typeText("akku")
        XCTAssertTrue(waitFor(15) { self.hits(app).count > 2 }, "not many hits")
        attach(app, "site-search-many-dark")
    }

    func testNoHitsSaysSo() throws {
        let app = launch()
        search(app, "nichts")
        XCTAssertTrue(app.staticTexts["Keine Treffer"].waitForExistence(timeout: 15))
        attach(app, "site-search-none")
        // The x where the magnifier was folds the field back; the magnifier is there again.
        app.buttons["site-search.done"].tap()
        XCTAssertTrue(waitFor(5) { !app.textFields["site-search.field"].exists }, "the search stayed open")
        XCTAssertTrue(app.buttons["blog.search"].isHittable)
        // A tap beside the panel closes it too.
        app.buttons["blog.search"].tap()
        XCTAssertTrue(app.textFields["site-search.field"].waitForExistence(timeout: 5))
        // Under the small panel, above the keyboard.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(5) { !app.textFields["site-search.field"].exists }, "a tap beside it did not close the search")
    }

    /// Signed in as a member: the magnifier on Blog, #one, Für dich and Ich opens the same field
    /// in place, grown leftwards out of the magnifier, and its x folds it back.
    func testEveryTabOpensTheSearchInPlace() throws {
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
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in as a member")

        let field = app.textFields["site-search.field"]
        for (tab, id, query) in [("Blog", "blog.search", "akku"), ("one", "hub.search", "zwei"),
                                 ("Für dich", "foryou.search", "eins"), ("Ich", "me.search", "akku")] {
            // The keyboard of the last tab's search slides down over the tab bar: a tap
            // into it would land on the keyboard.
            XCTAssertTrue(waitFor(5) { !app.keyboards.firstMatch.exists }, "the keyboard stayed")
            let tabButton = app.tabBars.buttons.matching(NSPredicate(format: "label == %@", tab)).firstMatch
            tabButton.tap()
            let button = app.buttons[id]
            if !button.waitForExistence(timeout: 10) { tabButton.tap() }
            XCTAssertTrue(button.waitForExistence(timeout: 60), "no magnifier on \(tab)")
            let magnifier = button.frame
            button.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5), "no field on \(tab)")
            XCTAssertTrue(waitFor(5) { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }, "the field is not focused on \(tab)")
            // The field sits where the magnifier was and reaches far to the left of it.
            XCTAssertTrue(waitFor(3) { field.frame.minX < magnifier.minX - 150 }, "the field did not grow leftwards on \(tab): \(field.frame)")
            XCTAssertLessThan(abs(field.frame.midY - magnifier.midY), 4, "the field is not level with the magnifier on \(tab)")
            let clear = app.buttons["site-search.clear"]
            if clear.exists { clear.tap() }
            field.typeText(query)
            XCTAssertTrue(hits(app).firstMatch.waitForExistence(timeout: 15), "no hits on \(tab)")
            attach(app, "site-search-\(id)")
            app.buttons["site-search.done"].tap()
            XCTAssertTrue(waitFor(5) { !field.exists }, "the search stayed open on \(tab)")
        }
    }

    // MARK: Helpers

    private func calls() throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: "\(fixture)/calls"))
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func searches() throws -> [[String: Any]] { try calls()["search"] as? [[String: Any]] ?? [] }
    private func articleLoads() throws -> [String] { try calls()["article_loads"] as? [String] ?? [] }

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
