import XCTest

/// Blog articles are read when their card was scrolled past or the article was opened, never by
/// opening the Blog tab alone (ios#414, rules 4 and 12 of hub#102). Another member posts three
/// articles as the article bot does, for cards 2, 3 and 4 of the blog fixture; the app's list
/// (`de.iphoneblog.read_articles`), the Blog room's receipt and the dots ("Neu") on the cards follow; no tab counts them.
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
        XCTAssertTrue(waitForDots(web, 3), "not three unread cards with a dot: \(dots(web))")
        attach(app, "blog-unread-dots")

        // Opening the tab reads nothing.
        sleep(4)
        XCTAssertEqual(try readIDs(me, blog), [], "opening the Blog tab read articles")
        XCTAssertFalse(try me.receiptsCover(third, in: blog, thread: nil), "opening the Blog tab moved the receipt")
        XCTAssertEqual(dots(web), 3, "opening the Blog tab read articles")

        // Article 2 opened from its card: the newest, read out of order, so it goes in the list. The
        // receipt goes on it, which covers 3 and 4 on the server too (Matrix receipts cover
        // everything older), but their dots stay (hub#102 v2, rule 15).
        let more = web.links["Weiterlesen 2"]
        for _ in 0..<6 where !(more.isHittable && more.frame.maxY < app.frame.height * 0.6) { web.swipeUp(velocity: .slow) }
        more.tap()
        let page = web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Artikel unter")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the article did not open")
        app.buttons["iPhoneBlog.de, zum Anfang"].tap()
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 20), "not back on the list")
        XCTAssertTrue(waitForDots(web, 2), "opening article 2 did not read it: \(dots(web)) dots")
        XCTAssertTrue(try wait { try self.readIDs(me, blog) == [second] }, "article 2 is not in the list: \(try readIDs(me, blog))")
        XCTAssertTrue(try wait { try me.receiptsCover(second, in: blog, thread: nil) }, "opening article 2 sent no receipt on it")

        // Past card 3: read, and as the oldest the receipt goes on it.
        scrollPast(web.links["Diskussion 3"], in: web)
        XCTAssertTrue(waitForDots(web, atMost: 1), "scrolling past card 3 did not read it: \(dots(web)) dots")
        XCTAssertTrue(try wait { try self.readIDs(me, blog) == [second] }, "the list changed: \(try readIDs(me, blog))")
        XCTAssertTrue(try wait { try self.readUpTo(me, blog) != nil }, "read_up_to_ts did not move to article 3")

        // Past card 4: all read, the list empty, and the server counts nothing in the Blog room (#374).
        scrollPast(web.links["Diskussion 4"], in: web)
        XCTAssertTrue(waitForDots(web, 0), "all read, but \(dots(web)) dots stayed")
        XCTAssertTrue(try wait { try self.readIDs(me, blog).isEmpty }, "IDs below the receipt stayed in the list: \(try readIDs(me, blog))")
        XCTAssertTrue(try wait { try me.notificationCount(in: blog) == 0 }, "the server still counts the Blog room")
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
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    private func readUpTo(_ me: TestServer, _ blog: String) throws -> Int64? {
        (try me.roomAccountData(type, in: blog)?["read_up_to_ts"] as? NSNumber)?.int64Value
    }

    private func readIDs(_ me: TestServer, _ blog: String) throws -> [String] {
        try me.roomAccountData(type, in: blog)?["event_ids"] as? [String] ?? []
    }

    /// The unread dots on the page's cards (ArticleSeen), on screen or not.
    private func dots(_ web: XCUIElement) -> Int {
        web.images.matching(NSPredicate(format: "label == %@", "Neu")).count
    }

    private func waitForDots(_ web: XCUIElement, _ value: Int? = nil, atMost: Int? = nil, seconds: Int = 60) -> Bool {
        for _ in 0..<seconds {
            let count = dots(web)
            if value.map({ count == $0 }) ?? true, atMost.map({ count <= $0 }) ?? true { return true }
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
