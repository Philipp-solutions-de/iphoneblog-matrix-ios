import AVKit
import XCTest

/// The Blog tab loads its page once, and the #one hub asks for episodes only with the staff
/// gate's session (Philip's 500 in the Blog tab, build 220, 2026-11-20: several web views loaded
/// the blog at once and the episodes request followed the gate to /oauth2/start).
/// scripts/blog-fixture-server.py stands in for the blog and the gate and counts both.
final class BlogLoadUITests: XCTestCase {
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Signed in: the start loads the blog once, and a tab switch there and back loads nothing.
    func testTabSwitchDoesNotReloadTheBlog() throws {
        let before = try count("blog_loads")
        let app = try launch(tab: "blog", blog: "/blog/?app=1")
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 120), "no blog web view")
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "blog page not loaded")
        // The session restores after the page: give the sign-in time to settle.
        XCTAssertTrue(oneTab(app).waitForExistence(timeout: 60))
        sleep(5)
        let started = try count("blog_loads")
        XCTAssertEqual(started - before, 1, "the start loaded the blog \(started - before) times")

        oneTab(app).tap()
        sleep(2)
        app.buttons["Blog"].firstMatch.tap()
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 10), "the blog is gone after the tab switch")
        sleep(3)
        XCTAssertEqual(try count("blog_loads"), started, "the tab switch reloaded the blog")
    }

    /// The page appears once it stands, not while it arrives, and a slow font or picture does not
    /// hold it back (ios#534). The page's font and a picture take 8 s: just after the page came,
    /// nothing of it is on screen; about 2 s later (the upper bound) its text is, long before
    /// the font or the picture.
    func testPageAppearsOnceItStands() throws {
        let before = try count("blog_loads")
        let app = try launch(tab: "blog", blog: "/blog/?app=1&slowfont=8&slow=8")
        let deadline = Date().addingTimeInterval(120)
        while try count("blog_loads") == before, Date() < deadline { usleep(50_000) }
        XCTAssertGreaterThan(try count("blog_loads"), before, "the blog page was never asked for")
        let came = Date()
        // What the reader sees, not the accessibility tree: WebKit lists a hidden page's text too.
        while Self.textPixels(app.screenshot()) < 500, Date().timeIntervalSince(came) < 15 { usleep(100_000) }
        let shown = Date().timeIntervalSince(came)
        attach(app, "shown")
        XCTAssertGreaterThanOrEqual(Self.textPixels(app.screenshot()), 500, "the page never appeared")
        // Painted as it arrived, the text showed at once in the fallback font.
        XCTAssertGreaterThan(shown, 1.2, "the page showed after \(shown) s, before its font had its 1.5 s")
        XCTAssertLessThan(shown, 6, "the page waited \(shown) s for its slow font or picture")
    }

    /// VoiceOver reads "Wird geladen …" on the spinner, not nothing (ios#540): in the Blog tab
    /// while the page is on its way, and in a room while its screen loads.
    func testSpinnersSayThatSomethingLoads() throws {
        let app = try launch(tab: "blog", blog: "/blog/?app=1&wait=12", extra: ["IPHONEBLOG_SLOW_CHAT_SCREEN": "8"])
        let page = app.descendants(matching: .any)["blog.loading"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 60), "no spinner while the blog page loads")
        XCTAssertEqual(page.label, "Wird geladen …")
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Artikel 1"].waitForExistence(timeout: 60), "blog page not loaded")
        XCTAssertTrue(page.waitForNonExistence(timeout: 5), "the spinner stayed over the page")

        oneTab(app).tap()
        let room = app.buttons["one.room.Allgemein"].firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 120), "no Allgemein tile")
        room.tap()
        let chat = app.descendants(matching: .any)["chat.loading"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 7), "no spinner while the room loads")
        XCTAssertEqual(chat.label, "Wird geladen …")
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 60), "the room did not open")
        XCTAssertTrue(chat.waitForNonExistence(timeout: 5), "the spinner stayed over the room")
    }

    /// Dark pixels in the screen's middle (no bars, no logo): the page's text.
    private static func textPixels(_ shot: XCUIScreenshot) -> Int {
        guard let image = shot.image.cgImage else { return 0 }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var dark = 0
        for y in stride(from: height / 4, to: height * 3 / 4, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let i = (y * width + x) * 4
                if Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) < 200 { dark += 1 }
            }
        }
        return dark
    }

    /// Without a gate session the hub shows no episodes and starts no sign-in; after the Blog
    /// web view went through the gate, the hub shows them.
    func testHubAsksForEpisodesWithTheGateSession() throws {
        try post("/gate/reset")
        let gateBefore = try count("gate_starts"), gatedBefore = try count("episodes_gated")
        // Without the page an earlier run kept: the hub shows a kept page before the route
        // answers, and the second half of this test keeps one (#370).
        var app = try launch(tab: "chat", blog: "/blog/?app=1", hub: true,
                             extra: ["IPHONEBLOG_EPISODES_CACHE_RESET": "1"])
        XCTAssertTrue(app.descendants(matching: .any)["tab.title.one"].waitForExistence(timeout: 120), "no hub")
        XCTAssertTrue(waitFor(30) { (try? self.count("episodes_gated")) ?? 0 > gatedBefore }, "the hub did not ask for episodes")
        sleep(2)
        XCTAssertFalse(app.buttons.matching(identifier: "one.episode").firstMatch.exists, "episodes without a gate session")
        XCTAssertEqual(try count("gate_starts"), gateBefore, "the episodes request followed the gate's redirect")
        app.terminate()

        // The Blog web view signs in at the gate, as a tester does on beta.
        let okBefore = try count("episodes_ok")
        app = try launch(tab: "blog", blog: "/gate/start?rd=%2Fblog%2F%3Fapp%3D1", hub: true)
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Artikel 1"].waitForExistence(timeout: 120), "the gate did not lead to the blog")
        oneTab(app).tap()
        XCTAssertTrue(app.buttons.matching(identifier: "one.episode").firstMatch.waitForExistence(timeout: 60), "no episodes with the gate session")
        XCTAssertGreaterThan(try count("episodes_ok"), okBefore)
    }

    /// Scrolled to its end, the page's last link ("Ältere Artikel") clears the floating tab bar
    /// and can be tapped (#203: it stayed under the bar).
    func testPageEndClearsTheTabBar() throws {
        let app = try launch(tab: "blog", blog: "/blog/?app=1")
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 120), "blog page not loaded")
        let older = web.links["Ältere Artikel"]
        for _ in 0..<20 { web.swipeUp(velocity: .fast) }
        sleep(2)
        XCTAssertTrue(older.waitForExistence(timeout: 10), "no \"Ältere Artikel\" at the page's end")
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.exists, "no tab bar")
        // Clear of the bar with room to tap (phlp on build 658: "das muss noch höher").
        XCTAssertLessThanOrEqual(older.frame.maxY, bar.frame.minY - 20,
                                 "\"Ältere Artikel\" ends at \(older.frame.maxY), too close to the tab bar from \(bar.frame.minY)")
        XCTAssertTrue(older.isHittable)
    }

    /// With the mini player showing, the blog page's end clears it too (#203, Kyrios
    /// 2026-12-07: the mini player covered the UI in many places). A podcast from the hub plays
    /// on after its page closes; on Blog the last link ends above the mini player.
    func testPageEndClearsTheMiniPlayer() throws {
        let app = try launch(tab: "chat", blog: "/blog/?app=1", hub: true,
                             extra: ["IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_PODCAST": "1",
                                     "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1"])
        let episode = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 120), "no episode on the hub")
        episode.tap()
        let play = app.buttons["episode.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "no episode page")
        // The page plays as it opens (docs/players.md): no tap.
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "label == 'Pause'"), evaluatedWith: play)], timeout: 15) == .completed,
                      "the podcast does not play")
        // The page lies above the tabs (2026-12-09): its chevron returns to where it was opened.
        app.buttons["episode.close"].tap()
        let mini = app.descendants(matching: .any)["miniplayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "no mini player after leaving the page")

        app.tabBars.buttons["Blog"].firstMatch.tap()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 120), "blog page not loaded")
        let older = web.links["Ältere Artikel"]
        for _ in 0..<20 { web.swipeUp(velocity: .fast) }
        sleep(2)
        XCTAssertTrue(older.waitForExistence(timeout: 10), "no \"Ältere Artikel\" at the page's end")
        XCTAssertTrue(mini.exists, "the mini player went away")
        XCTAssertLessThanOrEqual(older.frame.maxY, mini.frame.minY - 8,
                                 "\"Ältere Artikel\" ends at \(older.frame.maxY), under the mini player from \(mini.frame.minY)")
        XCTAssertTrue(older.isHittable)
    }

    /// Screens pushed inside #one clear the mini player too, and Ich shows none (#242, Thorsten
    /// 2026-12-07: it covered a room's composer, the Threads list's end and "Abmelden"). The
    /// padding on a tab's stack reached only its root.
    func testPushedScreensClearTheMiniPlayerAndIchHidesIt() throws {
        let app = try launch(tab: "chat", blog: "/blog/?app=1", hub: true,
                             extra: ["IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_PODCAST": "1",
                                     "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1"])
        let mini = try playPodcastFromTheHub(app)

        // A room: its composer sits above the mini player.
        let room = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 60), "no room on the hub")
        room.tap()
        let send = app.buttons["room-send_button"]
        let composer = app.textViews.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Nachricht' OR label BEGINSWITH 'Nachricht'")).firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "no composer in the room")
        sleep(1)
        attach(app, "room-composer-above-mini-player")
        XCTAssertTrue(mini.exists, "no mini player in the room")
        XCTAssertLessThanOrEqual(composer.frame.maxY, mini.frame.minY,
                                 "the composer ends at \(composer.frame.maxY), under the mini player from \(mini.frame.minY)")
        XCTAssertTrue(composer.isHittable, "the composer cannot be tapped")
        if send.exists { XCTAssertLessThanOrEqual(send.frame.maxY, mini.frame.minY) }
        // Typing (#304): with the keyboard up the mini player goes, so it cannot sit where the
        // field goes; it is back once the keyboard is gone.
        composer.tap()
        sleep(2)
        attach(app, "room-typing")
        XCTAssertTrue(composer.isHittable, "the composer cannot be tapped while typing")
        let keyboard = app.keyboards.firstMatch
        // XCTest lists a hardware-keyboard simulator's keyboard below the screen: count it only on screen.
        if keyboard.exists, keyboard.frame.minY < app.windows.firstMatch.frame.maxY - 100 {
            // A software keyboard: the card is gone, the field sits on the keyboard.
            XCTAssertTrue(mini.waitForNonExistence(timeout: 5), "the mini player stays up with the keyboard")
            XCTAssertLessThanOrEqual(composer.frame.maxY, keyboard.frame.minY + 1, "the composer sits under the keyboard")
        } else {
            // A hardware keyboard (the simulator's): no keyboard on screen, the card stays below the field.
            XCTAssertLessThanOrEqual(composer.frame.maxY, mini.frame.minY, "the mini player covers the composer while typing")
        }
        // Back is the round button at the left of the room's pill row (#261), not in a bar.
        app.buttons["one.roomBar.back"].tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "the mini player did not come back after typing")

        // Threads: the list's last card scrolls free above the mini player.
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 30), "no Threads row on the hub")
        threads.tap()
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Antworten'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 60), "no thread in the list")
        for _ in 0..<10 { app.swipeUp(velocity: .fast) }
        sleep(2)
        attach(app, "threads-end-above-mini-player")
        let window = app.windows.firstMatch.frame
        let lowest = cards.allElementsBoundByIndex.map(\.frame).filter { $0.minY < window.maxY && $0.height > 0 }.map(\.maxY).max() ?? 0
        XCTAssertGreaterThan(lowest, 0, "no card on screen at the list's end")
        XCTAssertLessThanOrEqual(lowest, mini.frame.minY,
                                 "the last card ends at \(lowest), under the mini player from \(mini.frame.minY)")

        // A thread: its reply field sits above the mini player.
        // Throwaway: what is tapped, and what is on screen afterwards. Nothing else is changed.
        say("cards \(cards.count), mini player \(mini.frame)")
        for (n, card) in cards.allElementsBoundByIndex.enumerated() { say("card \(n) \(card.identifier) \(card.frame) \(card.label)") }
        say("taps \(cards.firstMatch.identifier) \(cards.firstMatch.frame) \(cards.firstMatch.label)")
        cards.firstMatch.tap()
        let reply = app.textViews["Antworten…"]
        for wait in [3.0, 12, 30] where !reply.waitForExistence(timeout: wait) { sayScreen(app, "no reply field after \(wait) s more") }
        XCTAssertTrue(reply.waitForExistence(timeout: 60), "no reply field in the thread")
        sleep(1)
        attach(app, "thread-reply-above-mini-player")
        XCTAssertLessThanOrEqual(reply.frame.maxY, mini.frame.minY,
                                 "the reply field ends at \(reply.frame.maxY), under the mini player from \(mini.frame.minY)")
        XCTAssertTrue(reply.isHittable, "the reply field cannot be tapped")

        // Ich: no mini player; back on another tab it is there again.
        app.tabBars.buttons["Ich"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Abmelden"].waitForExistence(timeout: 20) || app.staticTexts["Abmelden"].exists, "no Ich page")
        sleep(1)
        attach(app, "ich-without-mini-player")
        XCTAssertFalse(mini.exists, "the mini player shows in Ich")
        app.tabBars.buttons["Blog"].firstMatch.tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "the mini player did not come back after Ich")
    }

    /// The iPhone #one hub, the tab's root, scrolls its last row of tiles out from under the mini
    /// player (ios#459, Kyrios 2026-12-18: "Overlay vom miniplayer im weg. Und man kann nicht
    /// scrollen."). The room the tab keeps on its NavigationStack never reached the hub's scroll
    /// view; the pushed screens (#242) have their own.
    func testHubsLastTilesClearTheMiniPlayer() throws {
        let app = try launch(tab: "chat", blog: "/blog/?app=1", hub: true,
                             extra: ["IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_PODCAST": "1",
                                     "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1"])
        let mini = try playPodcastFromTheHub(app)
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.' OR identifier IN {'one.threads', 'one.videos.all'}"))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 60), "no tiles on the hub")
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        sleep(2)
        attach(app, "hub-end-above-mini-player")
        XCTAssertTrue(mini.exists, "the mini player went away")
        let window = app.windows.firstMatch.frame
        let shown = tiles.allElementsBoundByIndex.filter { $0.exists && $0.frame.height > 0 && $0.frame.minY < window.maxY }
        let last = try XCTUnwrap(shown.max { $0.frame.maxY < $1.frame.maxY }, "no tile on screen at the hub's end")
        XCTAssertLessThanOrEqual(last.frame.maxY, mini.frame.minY,
                                 "the last tile (\(last.identifier)) ends at \(last.frame.maxY), under the mini player from \(mini.frame.minY)")
        XCTAssertTrue(last.isHittable, "the last tile (\(last.identifier)) cannot be tapped")
        app.buttons["miniplayer.close"].tap()
    }

    /// A playing video's page swiped down: the video goes on in the mini player, as YouTube's
    /// (Thorsten, 2026-12-09), and a tap on it brings the page back.
    func testSwipingDownAPlayingVideoGoesToTheMiniPlayer() throws {
        let app = try launch(tab: "chat", blog: "/blog/?app=1", hub: true,
                             extra: ["IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1",
                                     "IPHONEBLOG_PLAYBACK_RESET": "1"])
        app.buttons["one.videos.all"].tap()
        let row = app.buttons.matching(identifier: "videos.row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 120), "no videos")
        row.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no video page")
        // It plays as it opens.
        sleep(4)
        app.swipeDownTheVideo()
        let mini = app.descendants(matching: .any)["miniplayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "no mini player after the swipe down")
        XCTAssertTrue(app.buttons.matching(identifier: "videos.row").firstMatch.isHittable, "the list is not back under the mini player")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "video-swiped-down-mini-player"
        shot.lifetime = .keepAlways
        add(shot)
        // The card's first button: its cover and title, which open the page.
        mini.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "the mini player did not open the page again")
        app.swipeDownTheVideo()
        app.buttons["miniplayer.close"].tap()
    }

    // MARK: Helpers

    /// Plays the hub's first episode (the fixture's podcast) and leaves its page: the mini player.
    private func playPodcastFromTheHub(_ app: XCUIApplication) throws -> XCUIElement {
        let episode = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 120), "no episode on the hub")
        episode.tap()
        let play = app.buttons["episode.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "no episode page")
        // The page plays as it opens (docs/players.md): no tap.
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "label == 'Pause'"), evaluatedWith: play)], timeout: 15) == .completed,
                      "the podcast does not play")
        // The page lies above the tabs (2026-12-09): its chevron returns to where it was opened.
        app.buttons["episode.close"].tap()
        let mini = app.descendants(matching: .any)["miniplayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "no mini player after leaving the page")
        return mini
    }

    /// The Blog page and an article start under the bars and keep inside the sides, on iPhone and
    /// iPad (the app is portrait only, OrientationGate): the web view keeps no room of its own
    /// since ios#368. The article's comments still come under it.
    func testPageTopsAndSidesClearTheBars() throws {
        let app = try launch(tab: "blog", blog: "/blog/?app=1")
        let web = app.webViews.firstMatch
        // The iPad opens on Mediathek; its tab bar at the top has "Blog" as a button.
        if !web.staticTexts["Artikel 1"].waitForExistence(timeout: 30) { app.buttons["Blog"].firstMatch.tap() }
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 120), "blog page not loaded")
        for _ in 0..<3 { web.swipeDown(velocity: .fast) }
        sleep(2)
        attach(app, "top-blog")
        assertClear(web.staticTexts["Artikel 1"], app, "the Blog page's first article")
        // The link must be above the floating tab bar: isHittable alone is true under it (#453).
        openArticle(web.links["Weiterlesen 2"], in: web, app)
        let title = web.staticTexts["Artikel unter /2026/11/14/artikel-2/"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "article page not loaded")
        XCTAssertTrue(app.otherElements["article.comments"].waitForExistence(timeout: 30), "no comments under the article")
        sleep(1)
        attach(app, "top-article")
        assertClear(title, app, "the article's title")
    }

    /// The way back from an article to the Blog page (ios#371): on the iPad's wide layout, which
    /// has no logo, a back chevron in the bar and the Blog tab tapped again; on the iPhone the
    /// logo, no chevron, and the Blog tab tapped again too (ios#481).
    func testArticleHasAVisibleWayBackToTheBlogPage() throws {
        let app = try launch(tab: "blog", blog: "/blog/?app=1")
        let web = app.webViews.firstMatch
        // The iPad opens on Mediathek; its tab bar at the top has "Blog" as a button.
        if !web.staticTexts["Artikel 1"].waitForExistence(timeout: 30) { app.buttons["Blog"].firstMatch.tap() }
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 120), "blog page not loaded")
        let back = app.navigationBars.buttons["blog.back"]
        let logo = app.navigationBars.buttons["iPhoneBlog.de, zum Anfang"]
        XCTAssertFalse(back.exists, "a back chevron on the Blog page itself")
        let more = web.links["Weiterlesen 2"]
        openArticle(more, in: web, app)
        let title = web.staticTexts["Artikel unter /2026/11/14/artikel-2/"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "article page not loaded")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(back.waitForExistence(timeout: 10), "no back chevron on an iPad article")
            XCTAssertTrue(back.isHittable, "the back chevron is not tappable")
            XCTAssertFalse(logo.exists, "the logo on the iPad's wide layout")
            sleep(1)
            attach(app, "ipad-article-back")
            back.tap()
            XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "the chevron did not return to the Blog page")
            XCTAssertTrue(waitFor(10) { !back.exists }, "the back chevron stays on the Blog page")
            // The second way: the selected Blog tab tapped again leads to the Blog page.
            openArticle(more, in: web, app)
            XCTAssertTrue(title.waitForExistence(timeout: 30), "article page not loaded a second time")
            app.buttons["Blog"].firstMatch.tap()
            XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "the Blog tab tapped again did not return to the Blog page")
        } else {
            XCTAssertTrue(logo.exists, "no logo on the iPhone")
            XCTAssertFalse(back.exists, "a back chevron on the iPhone")
            logo.tap()
            XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "the logo did not return to the Blog page")
            // The selected Blog tab tapped again leads to the Blog page as well (ios#481).
            openArticle(more, in: web, app)
            XCTAssertTrue(title.waitForExistence(timeout: 30), "article page not loaded a second time")
            app.tabBars.buttons["Blog"].firstMatch.tap()
            XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "the Blog tab tapped again did not return to the Blog page")
        }
    }

    /// An article in the Blog tab has the share button top right, as a post from the search
    /// (hub#219); the Blog page, a list, has none, also after going back to it.
    func testAnArticleInTheBlogTabCanBeShared() throws {
        for appearance in ["light", "dark"] {
            let app = try launch(tab: "blog", blog: "/blog/?app=1", extra: ["IPHONEBLOG_APPEARANCE": appearance])
            let web = app.webViews.firstMatch
            if !web.staticTexts["Artikel 1"].waitForExistence(timeout: 30) { app.buttons["Blog"].firstMatch.tap() }
            XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 120), "blog page not loaded (\(appearance))")
            let button = app.buttons["blog.share"]
            sleep(2)
            XCTAssertFalse(button.exists, "a share button on the Blog page (\(appearance))")
            attach(app, "blog-list-no-share-\(appearance)")
            openArticle(web.links["Weiterlesen 2"], in: web, app)
            XCTAssertTrue(web.staticTexts["Artikel unter /2026/11/14/artikel-2/"].waitForExistence(timeout: 30), "article page not loaded (\(appearance))")
            XCTAssertTrue(button.waitForExistence(timeout: 15), "no share button over the article (\(appearance))")
            XCTAssertEqual(button.label, "Teilen")
            XCTAssertGreaterThan(button.frame.midX, app.frame.width * 0.75, "the share button is not top right: \(button.frame)")
            XCTAssertLessThan(button.frame.maxY, app.frame.height * 0.25, "the share button is not top right: \(button.frame)")
            // On the iPad "Ich" floats at the top right: the button stands beside it, not under it.
            let profile = app.buttons["profile.button"]
            if profile.exists {
                XCTAssertLessThan(button.frame.maxX, profile.frame.minX - 4, "the share button is under \"Ich\": \(button.frame), Ich \(profile.frame)")
            }
            sleep(1)
            attach(app, "blog-article-share-button-\(appearance)")
            guard appearance == "light" else { app.terminate(); break }
            button.tap()
            let sheet = app.otherElements["ActivityListView"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the share sheet did not open")
            let texts = sheet.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
            XCTContext.runActivity(named: "share sheet: \(texts)") { _ in }
            XCTAssertFalse(texts.contains("app=1") || texts.contains("127.0.0.1"), "the sheet shows the app's address: \(texts)")
            attach(app, "blog-article-share-sheet")
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCTAssertLessThan(sheet.frame.minY - button.frame.maxY, 60, "the share sheet does not stand below the button: \(sheet.frame), button \(button.frame)")
                XCTAssertGreaterThan(sheet.frame.maxX, app.frame.width * 0.75, "the share sheet does not stand at the button: \(sheet.frame)")
            }
            // The sheet's own close button, else a tap on the page above it.
            let close = app.buttons.matching(NSPredicate(format: "label IN {'Schließen', 'Close'}")).firstMatch
            if close.exists && close.isHittable {
                close.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.12)).tap()
            }
            XCTAssertTrue(waitFor(10) { !sheet.exists }, "the share sheet stays")
            // Back to the Blog page: the button goes.
            if UIDevice.current.userInterfaceIdiom == .pad {
                app.navigationBars.buttons["blog.back"].tap()
            } else {
                app.navigationBars.buttons["iPhoneBlog.de, zum Anfang"].tap()
            }
            XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "not back on the Blog page")
            XCTAssertTrue(waitFor(10) { !button.exists }, "the share button stays on the Blog page")
            app.terminate()
        }
    }

    /// Scrolls the link clear of the iPhone's tab bar, which lies over the page's end, and taps it.
    private func openArticle(_ link: XCUIElement, in web: XCUIElement, _ app: XCUIApplication) {
        // The iPad's tab bar is at the top and covers nothing here.
        let bar = app.tabBars.firstMatch
        let barTop = bar.exists && bar.frame.minY > app.frame.midY ? bar.frame.minY : app.frame.maxY
        XCTAssertTrue(web.scroll(link, bottomAbove: barTop - 40, in: app), "\(link) not reached")
        link.tap()
    }

    /// Below every navigation bar near the top and inside the window's sides.
    private func assertClear(_ element: XCUIElement, _ app: XCUIApplication, _ what: String) {
        let frame = element.frame
        let barBottom = app.navigationBars.allElementsBoundByIndex.filter { $0.exists && $0.frame.minY < 200 }
            .map(\.frame.maxY).max() ?? 0
        XCTAssertGreaterThanOrEqual(frame.minY, barBottom, "\(what) at \(frame) is under the navigation bar (to \(barBottom))")
        XCTAssertGreaterThanOrEqual(frame.minX, app.frame.minX + 8, "\(what) at \(frame) touches the left edge")
        XCTAssertLessThanOrEqual(frame.minX, app.frame.width * 0.5, "\(what) at \(frame) is pushed right")
    }

    /// The #one tab; its label is "one" since Thorsten's request of 2026-11-20 (#58).
    private func oneTab(_ app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons.matching(NSPredicate(format: "label IN {'#one', 'one'}")).firstMatch
    }

    private func launch(tab: String, blog path: String, hub: Bool = false, extra: [String: String] = [:]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_BLOG_WEB": fixture + path,
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_START_TAB": tab,
            "IPHONEBLOG_START_HUB": hub ? "1" : "",
        ].merging(extra) { _, new in new })
        return app
    }

    private func count(_ name: String) throws -> Int {
        let data = try request("/calls", method: "GET")
        let calls = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return calls[name] as? Int ?? 0
    }

    private func post(_ path: String) throws {
        _ = try request(path, method: "POST")
    }

    private func request(_ path: String, method: String) throws -> Data {
        var request = URLRequest(url: try XCTUnwrap(URL(string: fixture + path)))
        request.httpMethod = method
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in result = data; semaphore.signal() }.resume()
        _ = semaphore.wait(timeout: .now() + 10)
        return try XCTUnwrap(result, "the fixture server did not answer \(path)")
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if condition() { return true }
            sleep(1)
        }
        return condition()
    }

    private func say(_ text: String) { print("mini: " + text.replacingOccurrences(of: "\n", with: " ")) }

    /// Every element with words or a name that lies on the screen.
    private func sayScreen(_ app: XCUIApplication, _ when: String) {
        guard let root = try? app.snapshot() else { return say("\(when): no look") }
        say("== \(when), state \(app.state.rawValue)")
        func walk(_ node: XCUIElementSnapshot) {
            let words = [node.identifier, node.label, node.placeholderValue ?? "", node.value as? String ?? ""]
            if words.contains(where: { !$0.isEmpty }), root.frame.intersects(node.frame), node.frame.height > 0 {
                let f = node.frame
                say("type \(node.elementType.rawValue) (\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))) \(node.isEnabled ? "" : "disabled ")\(words.map { String($0.prefix(110)) }.joined(separator: " | "))")
            }
            node.children.forEach(walk)
        }
        walk(root)
    }
}
