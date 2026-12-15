import XCTest

/// Blog articles are read when their card was scrolled past or the article was opened, never by
/// opening the Blog tab alone (ios#414). Another member posts four articles as the article bot
/// does, for cards 1 to 4 of the blog fixture, card 1 the newest. Reading one sends the Blog room's
/// receipt on it, which clears the notifications (#374); the dots ("Neu") come from the account
/// data `de.iphoneblog.read_articles` alone, so the older cards keep theirs.
/// Needs the test homeserver and the blog fixture (scripts/build.sh ui).
final class ArticleReadUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }
    private let type = "de.iphoneblog.read_articles"

    override func setUp() {
        continueAfterFailure = false
    }

    /// The fixture's card links (scripts/blog-fixture-server.py, ARTICLES).
    private func link(_ number: Int) -> String {
        number == 1 ? "https://www.iphoneblog.de/2023/02/28/tipp-in-der-reader-darstellung-verschickt-apple-mail-einen-kompletten-web-artikel/"
            : "https://www.iphoneblog.de/2026/11/\(16 - number)/artikel-\(number)/"
    }

    func testScrollingPastAndOpeningReadArticles() throws {
        let blog = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"].flatMap { $0.isEmpty ? nil : $0 }, "no test Blog room")
        let me = try TestServer.signIn(1)
        let bot = try TestServer.signIn(2)
        defer { try? me.setRoomRule(blog, notify: nil); me.signOut(); bot.signOut() }
        // The app joins the Blog room when it starts; the counts before that need the member in it.
        try me.join(blog)
        try bot.join(blog)
        // Every article notifies, so the server's count shows what the receipt clears.
        try me.setRoomRule(blog, notify: true)
        func post(_ number: Int) throws -> String {
            try bot.sendContent(["msgtype": "m.text", "body": "Artikel \(number)",
                                 "de.iphoneblog.article": ["title": "Artikel \(number)", "link": link(number)]], in: blog)
        }
        // As after the account's first count: everything so far read, nothing counted.
        let before = try post(0)
        try me.setRoomAccountData(type, in: blog, ["up_to": before, "read": [] as [String]])
        try me.readReceipt(before, in: blog, thread: "main")
        // Oldest first on the timeline: card 4 … card 1, so card 1 at the top is the newest.
        let ids = try [4, 3, 2, 1].map(post)
        let (second, first) = (ids[2], ids[3])
        XCTAssertTrue(try wait { try me.notificationCount(in: blog) >= 4 }, "the new articles do not count on the server")

        let app = launch()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "blog page not loaded")
        XCTAssertTrue(waitForDots(web, 4), "not four unread cards with a dot: \(dots(web))")
        attach(app, "blog-unread-dots")

        // Opening the tab reads nothing.
        sleep(4)
        XCTAssertEqual(try readIDs(me, blog), [], "opening the Blog tab read articles")
        XCTAssertEqual(dots(web), 4, "opening the Blog tab read articles")
        XCTAssertGreaterThanOrEqual(try me.notificationCount(in: blog), 4, "opening the Blog tab cleared notifications")

        // Past the top card: read, and its receipt clears the Blog room's notifications, the
        // older articles' too; their cards keep the dot.
        scrollPast(web.links["Diskussion 1"], in: web)
        XCTAssertTrue(try wait { try me.notificationCount(in: blog) == 0 }, "scrolling past the top card left notifications")
        XCTAssertTrue(try wait { try self.readIDs(me, blog) == [first] }, "article 1 is not in the list: \((try? readIDs(me, blog)) ?? [])")
        XCTAssertTrue(waitForDots(web, 3), "the older cards lost their dots: \(dots(web))")
        attach(app, "blog-top-card-read")

        // Article 2 opened from its card: read out of order too.
        let more = web.links["Weiterlesen 2"]
        for _ in 0..<6 where !(more.isHittable && more.frame.maxY < app.frame.height * 0.6) { web.swipeUp(velocity: .slow) }
        more.tap()
        let page = web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Artikel unter")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the article did not open")
        XCTAssertTrue(try wait { try Set(self.readIDs(me, blog)) == [first, second] }, "article 2 is not in the list: \((try? readIDs(me, blog)) ?? [])")

        // Back to the list and past cards 3 and 4: all read, `up_to` on the newest, `read` empty.
        app.buttons["iPhoneBlog.de, zum Anfang"].tap()
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 20), "not back on the list")
        XCTAssertTrue(waitForDots(web, 2), "cards 3 and 4 do not show their dots: \(dots(web))")
        scrollPast(web.links["Diskussion 4"], in: web)
        XCTAssertTrue(waitForDots(web, 0), "all read, but \(dots(web)) dots stayed")
        XCTAssertTrue(try wait { try self.upTo(me, blog) == first }, "up_to did not move to the newest article")
        XCTAssertTrue(try wait { try self.readIDs(me, blog).isEmpty }, "IDs at or before up_to stayed in read: \((try? readIDs(me, blog)) ?? [])")
        attach(app, "blog-all-read")
    }

    /// Short held drags, which do not fling, until the card's last link is above the page's top
    /// edge, then one more, so the whole card has left the screen upwards and the next one has not.
    private func scrollPast(_ link: XCUIElement, in web: XCUIElement) {
        func drag() {
            web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.2, thenDragTo: web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        for _ in 0..<60 where !(link.exists && link.frame.maxY < web.frame.minY) { drag() }
        drag()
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

    private func upTo(_ me: TestServer, _ blog: String) throws -> String? {
        try me.roomAccountData(type, in: blog)?["up_to"] as? String
    }

    private func readIDs(_ me: TestServer, _ blog: String) throws -> [String] {
        try me.roomAccountData(type, in: blog)?["read"] as? [String] ?? []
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
