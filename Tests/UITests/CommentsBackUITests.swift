import XCTest

/// Back from an article's comments (its discussion) returns to where they were opened, like a
/// history (#468): the Blog list, the article's own page, or the Threads overview in #one. Each
/// path on the iPhone and on the iPad (its wide layout: the Blog and Threads tabs at the top).
/// A member, the blog fixture (scripts/blog-fixture-server.py) and the test homeserver.
final class CommentsBackUITests: XCTestCase {
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }
    private var wide: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
        TestServer.startWithAllRead()
    }

    // MARK: The paths

    /// The Blog list, "Diskussion" under a card: back returns to the list.
    func testBackFromCommentsOpenedOnTheBlogListReturnsToTheList() throws {
        let app = try launch()
        let web = try openBlog(app)
        let link = web.links["Diskussion 2"]
        XCTAssertTrue(link.waitForExistence(timeout: 30), "blog page not loaded")
        scrollToMiddle(link, in: web, app: app)
        link.tap()
        XCTAssertTrue(discussion(app).waitForExistence(timeout: 45), "the discussion did not open")
        attachScreen(app, "list-discussion")
        app.tapBack()
        XCTAssertTrue(discussion(app).waitForNonExistence(timeout: 10), "back did not leave the discussion")
        XCTAssertTrue(web.staticTexts["Artikel 2"].waitForExistence(timeout: 10), "back did not return to the Blog list")
        XCTAssertTrue(web.links["Weiterlesen 2"].exists, "back landed on another page than the list")
        XCTAssertTrue(isSelected("Blog", in: app), "back left the Blog tab")
        attachScreen(app, "list-after-back")
    }

    /// An article's own page, "Mitdiskutieren" under its comments: back returns to the article.
    func testBackFromCommentsOpenedOnAnArticleReturnsToTheArticle() throws {
        let app = try launch()
        let web = try openBlog(app)
        let more = web.links["Weiterlesen 2"]
        XCTAssertTrue(more.waitForExistence(timeout: 30), "blog page not loaded")
        scrollToMiddle(more, in: web, app: app)
        more.tap()
        XCTAssertTrue(web.staticTexts["Artikel unter /2026/11/14/artikel-2/"].waitForExistence(timeout: 20), "article page not loaded")
        let comments = app.otherElements["article.comments"]
        XCTAssertTrue(comments.waitForExistence(timeout: 30), "no comments under the article")
        let join = app.buttons["article.comments.join"]
        for _ in 0..<6 where !(join.isHittable && join.frame.maxY < app.frame.height * 0.8) { web.swipeUp(velocity: .slow) }
        join.tap()
        XCTAssertTrue(discussion(app).waitForExistence(timeout: 45), "Mitdiskutieren did not open the discussion")
        attachScreen(app, "article-discussion")
        app.tapBack()
        XCTAssertTrue(discussion(app).waitForNonExistence(timeout: 10), "back did not leave the discussion")
        XCTAssertTrue(web.staticTexts["Artikel unter /2026/11/14/artikel-2/"].waitForExistence(timeout: 10),
                      "back did not return to the article")
        XCTAssertTrue(isSelected("Blog", in: app), "back left the Blog tab")
        attachScreen(app, "article-after-back")
    }

    /// #one's Threads overview, an article's thread in it: the comments open on top of the list
    /// (iPhone) or beside it (iPad), in #one, and back returns to the list, not to the Blog.
    func testBackFromCommentsOpenedInThreadsReturnsToTheThreadsList() throws {
        let stamp = try makeArticleThread()
        let app = try launch(wide ? [:] : ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"])
        if wide {
            try openTab("Threads", in: app)
        } else {
            let threads = app.buttons["one.threads"]
            XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads tile on the hub")
            threads.tap()
            XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "the Threads tile does not open the list")
        }
        let entry = row(app, "\(stamp)")
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "the article's thread is not in the Threads list")
        entry.tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 45), "the list opened no discussion")
        XCTAssertFalse(isSelected("Blog", in: app), "the discussion switched to the Blog tab")
        attachScreen(app, "threads-discussion")
        if wide {
            // Beside the list: the list stays, nothing to go back to.
            XCTAssertTrue(isSelected("Threads", in: app), "the discussion left the Threads tab")
            XCTAssertTrue(row(app, "\(stamp)").isHittable, "the Threads list is not beside the discussion")
        } else {
            app.tapBack()
            XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "back does not return to the Threads list")
            XCTAssertTrue(row(app, "\(stamp)").waitForExistence(timeout: 10), "the Threads list lost the thread")
            XCTAssertFalse(isSelected("Blog", in: app), "back landed in the Blog tab")
            XCTAssertFalse(app.buttons["room-send_button"].exists, "back landed in a room")
        }
        attachScreen(app, "threads-after-back")
    }

    // MARK: Helpers

    /// A new article root in the Blog room, as the article bot posts one, with a reply of the
    /// tester's and one of Anna's in its thread: the tester takes part, so it is in Threads.
    private func makeArticleThread() throws -> Int {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try me.join(room)
        try anna.join(room)
        let stamp = Int.random(in: 10000...99999)
        let link = "https://www.iphoneblog.de/test-\(stamp)/"
        let title = "Kommentare zurück \(stamp)"
        let root = try me.sendContent([
            "msgtype": "m.text", "body": "\(title)\n\(link)",
            "de.iphoneblog.article": ["title": title, "link": link, "teaser": "Zwei Zeilen Vorschau.",
                                      "image_url": NSNull(), "published_ts": 1_763_200_000_000] as [String: Any],
        ], in: room)
        try me.send("Meine Antwort \(stamp)", in: room, thread: root)
        try anna.send("Antwort von Anna \(stamp)", in: room, thread: root)
        return stamp
    }

    private func launch(_ extra: [String: String] = [:]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// The Blog tab with its page: on the iPad the wide layout opens on the Mediathek.
    private func openBlog(_ app: XCUIApplication) throws -> XCUIElement {
        if wide {
            try openTab("Blog", in: app)
        } else {
            let blog = app.tabBars.buttons["Blog"]
            XCTAssertTrue(blog.waitForExistence(timeout: 60), "no Blog tab")
            if !blog.isSelected { blog.tap() }
        }
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 30), "no blog web view")
        // The session comes up after the page; the discussion needs it. Members only: "Für dich"
        // in the iPhone's tab bar, Threads in the iPad's tabs at the top.
        let member = wide ? app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Threads")).firstMatch
                          : app.tabBars.buttons["Für dich"]
        XCTAssertTrue(member.waitForExistence(timeout: 120), "not signed in")
        return web
    }

    /// The tab bar's tab: at the bottom on the iPhone, at the top on the iPad.
    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement? {
        if !wide { return app.tabBars.buttons[name] }
        return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex
            .first { $0.frame.minY < 100 && $0.isHittable }
    }

    private func openTab(_ name: String, in app: XCUIApplication) throws {
        let any = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(any.waitForExistence(timeout: 120), "no tab \(name)")
        try XCTUnwrap(tab(name, in: app), "no tab \(name) in the bar").tap()
    }

    private func isSelected(_ name: String, in app: XCUIApplication) -> Bool {
        tab(name, in: app)?.isSelected ?? false
    }

    private func discussion(_ app: XCUIApplication) -> XCUIElement { app.staticTexts["discussion.header"] }

    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Up to the middle: the floating tab bar lies over the page's lower edge.
    private func scrollToMiddle(_ element: XCUIElement, in web: XCUIElement, app: XCUIApplication) {
        for _ in 0..<8 where !(element.isHittable && element.frame.maxY < app.frame.height * 0.6) { web.swipeUp(velocity: .slow) }
    }

    private func attachScreen(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = (wide ? "ipad-" : "iphone-") + name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
