import XCTest

/// Blog articles are read when their card was scrolled past or the article was opened, never by
/// opening the Blog tab alone (ios#414, rules 4 and 12 of hub#102). Another member posts three
/// articles as the article bot does, for cards 2, 3 and 4 of the blog fixture; the app's list
/// (`de.iphoneblog.read_articles`), the Blog room's receipt and the Blog tab's number follow.
/// Needs the test homeserver and the blog fixture (scripts/build.sh ui).
final class ArticleReadUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }
    private let type = "de.iphoneblog.read_articles"

    override func setUp() {
        continueAfterFailure = false
    }

    func testScrollingPastAndOpeningReadArticles() throws {
        let blog = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"].flatMap { $0.isEmpty ? nil : $0 }, "no test Blog room")
        let me = try TestServer.signIn(1)
        let bot = try TestServer.signIn(2)
        defer { me.signOut(); bot.signOut() }
        try bot.join(blog)
        // As at the account's first count: everything posted so far is read.
        try me.setRoomAccountData(type, in: blog, ["since": Int64(Date().timeIntervalSince1970 * 1000) - 2000, "event_ids": []])
        sleep(3)
        // Oldest first on the timeline: cards 3 and 4, then card 2 (opened out of order below).
        let ids = try [3, 4, 2].map { number in
            try bot.sendContent(["msgtype": "m.text", "body": "Artikel \(number)",
                                 "de.iphoneblog.article": ["title": "Artikel \(number)",
                                                           "link": "https://www.iphoneblog.de/2026/11/\(16 - number)/artikel-\(number)/"]],
                                in: blog)
        }
        let (third, second) = (ids[0], ids[2])

        let app = launch()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "blog page not loaded")
        XCTAssertTrue(waitForBadge(app, 3), "the Blog tab does not count three unread articles: \(badges(app))")
        XCTAssertTrue(web.images["Ungelesen"].waitForExistence(timeout: 10), "no dot on an unread card")
        attach(app, "blog-unread-dots")

        // Opening the tab reads nothing.
        sleep(4)
        XCTAssertEqual(try readIDs(me, blog), [], "opening the Blog tab read articles")
        XCTAssertFalse(try me.receiptsCover(third, in: blog, thread: nil), "opening the Blog tab moved the receipt")
        XCTAssertEqual(blogBadge(app), 3, "opening the Blog tab read articles")

        // Article 2 opened from its card: the newest, read out of order, so it goes in the list and
        // the receipt stays (articles 3 and 4 are unread).
        let more = web.links["Weiterlesen 2"]
        for _ in 0..<6 where !(more.isHittable && more.frame.maxY < app.frame.height * 0.6) { web.swipeUp(velocity: .slow) }
        more.tap()
        let page = web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Artikel unter")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the article did not open")
        XCTAssertTrue(waitForBadge(app, 2), "opening article 2 did not read it: \(badges(app))")
        XCTAssertTrue(try wait { try self.readIDs(me, blog) == [second] }, "article 2 is not in the list: \(try readIDs(me, blog))")
        XCTAssertFalse(try me.receiptsCover(third, in: blog, thread: nil), "the receipt passed an unread article")

        // Back to the list and past card 3: read, and as the oldest the receipt goes on it.
        app.buttons["iPhoneBlog.de, zum Anfang"].tap()
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 20), "not back on the list")
        scrollPast(web.links["Diskussion 3"], in: web)
        XCTAssertTrue(waitForBadge(app, atMost: 1), "scrolling past card 3 did not read it: \(badges(app))")
        XCTAssertTrue(try wait { try me.receiptsCover(third, in: blog, thread: nil) }, "no receipt on the article scrolled past")

        // Past card 4: all read, the receipt on the newest, the list empty, and the server counts
        // nothing in the Blog room (#374).
        scrollPast(web.links["Diskussion 4"], in: web)
        XCTAssertTrue(waitForBadge(app, 0), "all read, but the Blog tab still counts: \(badges(app))")
        XCTAssertTrue(try wait { try me.receiptsCover(second, in: blog, thread: nil) }, "the receipt did not reach the newest article")
        XCTAssertTrue(try wait { try self.readIDs(me, blog).isEmpty }, "IDs below the receipt stayed in the list: \(try readIDs(me, blog))")
        XCTAssertTrue(try wait { try me.notificationCount(in: blog) == 0 }, "the server still counts the Blog room")
        XCTAssertFalse(web.images["Ungelesen"].exists, "a dot stayed on a read card")
    }

    /// Slow swipes until the card's last link is above the page's top edge, then one more, so the
    /// whole card has left the screen upwards.
    private func scrollPast(_ link: XCUIElement, in web: XCUIElement) {
        for _ in 0..<15 where !(link.exists && link.frame.maxY < web.frame.minY) { web.swipeUp(velocity: .slow) }
        web.swipeUp(velocity: .slow)
    }

    // MARK: Helpers

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_EXPOSE_BADGES": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    private func readIDs(_ me: TestServer, _ blog: String) throws -> [String] {
        try me.roomAccountData(type, in: blog)?["event_ids"] as? [String] ?? []
    }

    private func badges(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any)["debug.badges"].label
    }

    private func blogBadge(_ app: XCUIApplication) -> Int? {
        guard let part = badges(app).split(separator: " ").first(where: { $0.hasPrefix("blog=") }) else { return nil }
        return Int(part.dropFirst("blog=".count))
    }

    private func waitForBadge(_ app: XCUIApplication, _ value: Int? = nil, atMost: Int? = nil, seconds: Int = 60) -> Bool {
        for _ in 0..<seconds {
            if let badge = blogBadge(app), value.map({ badge == $0 }) ?? true, atMost.map({ badge <= $0 }) ?? true { return true }
            sleep(1)
        }
        return false
    }

    private func wait(seconds: Int = 30, _ condition: () throws -> Bool) throws -> Bool {
        for _ in 0..<seconds {
            if try condition() { return true }
            sleep(1)
        }
        return false
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
