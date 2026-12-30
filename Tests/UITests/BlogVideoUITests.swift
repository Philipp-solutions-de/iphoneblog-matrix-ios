import XCTest

/// A blog article's own video, one that is no #one episode, opens the app's video page and
/// player, the same as an episode's (ios#369, Thorsten 2026-12-17: "Episodes' player"). In the
/// article it shows only its picture and a round play button: it never plays there with the
/// page's own controls. On the video page the captions start off, as the app's setting says
/// (Thorsten 2026-12-17: off by default), although the page marks its German track `default`
/// and switches it on by script; the progress bar lies whole inside the picture, and the play button
/// goes away with the other controls while the video plays.
///
/// scripts/blog-fixture-server.py serves the article (/2026/12/01/video-im-artikel/) with a
/// 40 s clip and its WebVTT captions; a line under the video tells whether the page played it.
final class BlogVideoUITests: XCTestCase {
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    func testArticleVideoOpensTheEpisodeVideoPage() throws {
        let keepControls = TestSignal()
        let app = try launch(path: "/2026/12/01/video-im-artikel/", ["IPHONEBLOG_KEEP_VIDEO_CONTROLS": keepControls.path])
        let state = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Videozustand controls='")).firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 60), "the article with the video did not load")

        // In the article: the picture under a round play button, no controls of the page.
        XCTAssertTrue(wait(state, "label CONTAINS 'controls=0' AND label CONTAINS 'strip=0'", 10),
                      "the page's video has controls of its own: \(state.label)")
        // The page forces its captions on; the app's player must not take that over.
        XCTAssertTrue(wait(state, "label CONTAINS 'tracks=showing'", 10),
                      "the page did not force its captions on: \(state.label)")
        let play = app.webViews.buttons.matching(NSPredicate(format: "label IN {'Video abspielen', 'Abspielen'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "no round play button on the article's video")
        attach(app, "1-article-picture-with-round-button")

        // A tap opens the app's video page, the episodes' one, with the figure's caption as title.
        play.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15),
                      "the tap did not open the app's video page; the page shows: \(state.exists ? state.label : "-")")
        XCTAssertEqual(title.label, "Der Clip zum Artikel")
        // An article's video is no #one episode: nothing follows it.
        XCTAssertFalse(app.descendants(matching: .any)["episode.upnext.list"].exists,
                       "an article's video shows \"Als Nächstes\"")

        // It plays as it opens; the captions stay off, as the app's setting says, though the page
        // marks its track `default` and switches it on (every cue of the clip's track covers the whole 40 s, so any on would show).
        let caption = app.staticTexts["player.caption"]
        XCTAssertFalse(caption.waitForExistence(timeout: 5), "captions show at the start")
        let playPause = app.buttons["player.playPause"]
        // The controls go away three seconds into playing: the play button with them.
        XCTAssertTrue(playPause.waitForNonExistence(timeout: 10), "the play button stays on the playing video")
        XCTAssertFalse(caption.exists, "captions show while playing")
        attach(app, "2-playing-controls-away")

        // A tap on the picture's left side brings the controls back: the whole progress bar
        // inside the picture, and the CC switch says captions are off. From here on they stay: they
        // would go again three seconds later, while XCTest still reads them one by one.
        keepControls.give()
        let video = app.otherElements["player.video"].exists ? app.otherElements["player.video"] : nil
        let picture = video?.frame ?? CGRect(x: 0, y: title.frame.minY - 12 - app.frame.width * 9 / 16,
                                              width: app.frame.width, height: app.frame.width * 9 / 16)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: picture.minX + picture.width * 0.08, dy: picture.midY)).tap()
        let bar = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Fortschritt'")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "no progress bar with the controls")
        let cc = app.buttons["player.captions"]
        XCTAssertTrue(cc.exists, "no CC switch for a video with captions")
        XCTAssertEqual(cc.label, "Untertitel an", "the captions are on")
        let width = app.frame.width
        XCTAssertGreaterThanOrEqual(bar.frame.minX, 0, "the progress bar starts off screen: \(bar.frame)")
        XCTAssertLessThanOrEqual(bar.frame.maxX, width, "the progress bar ends off screen: \(bar.frame)")
        XCTAssertGreaterThan(bar.frame.width, width * 0.5, "the progress bar is cut short: \(bar.frame)")
        attach(app, "3-controls-with-whole-progress-bar")

        // Dragging the bar seeks: from a tenth to eight tenths of the 40 s.
        let from = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        from.press(forDuration: 0.2, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        XCTAssertTrue(wait(bar, "value MATCHES '0:(2[6-9]|3[0-9]) von 0:40'", 5), "the drag did not seek: \(bar.value ?? "-")")
        attach(app, "4-after-drag-seek")

        // Leaving the page: the article again, and the page never played its video itself.
        app.swipeDownTheVideo()
        let close = app.buttons["miniplayer.close"]
        if close.waitForExistence(timeout: 5) { close.tap() }
        XCTAssertTrue(state.waitForExistence(timeout: 10), "not back in the article")
        XCTAssertTrue(wait(state, "label CONTAINS 'playing=0' AND label CONTAINS 'time=0' AND label CONTAINS 'controls=0'", 5),
                      "the page played its video itself: \(state.label)")
    }

    /// An article's video has no number, date or notes: the episodes' grey box under the video
    /// held only its length, a block that must not be there (ios#466).
    func testArticleVideoPageShowsNoLengthBlock() throws {
        let app = try launch(path: "/2026/12/01/video-im-artikel/")
        let play = app.webViews.buttons.matching(NSPredicate(format: "label IN {'Video abspielen', 'Abspielen'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 60), "no round play button on the article's video")
        play.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the tap did not open the app's video page")
        // Long enough for the player to learn the clip's 40 s, which the box would then show.
        let length = app.staticTexts.matching(NSPredicate(format: "label == '0:40'")).firstMatch
        _ = length.waitForExistence(timeout: 5)
        attach(app, "article-video-page")
        XCTAssertFalse(app.descendants(matching: .any)["episode.description"].exists,
                       "the box under an article's video is there")
        XCTAssertFalse(length.exists, "a block under an article's video shows its length")
        app.swipeDownTheVideo()
        let close = app.buttons["miniplayer.close"]
        if close.waitForExistence(timeout: 5) { close.tap() }
    }

    // MARK: Helpers

    /// True once `format` holds for `element`; checked at once first, as XCTWaiter looks only
    /// about once a second.
    private func wait(_ element: XCUIElement, _ format: String, _ timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: format)
        if predicate.evaluate(with: element) { return true }
        return XCTWaiter.wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout) == .completed
    }

    private func launch(path: String, _ more: [String: String] = [:]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_BLOG_WEB": fixture + path,
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "blog",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            // From the clip's start: no "Weiter ab" of an earlier run.
            "IPHONEBLOG_PLAYBACK_RESET": "1",
        ].merging(more) { $1 }
        // The captions choice is the app's, kept across launches; another test (the discussion
        // card's) leaves it on. Its default, off, is what a reader who never chose sees.
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-cardCaptionsOn", "NO"]
        SharedApp.launch(app)
        // Signing in replaces the signed-out screens (RootView), and the page moves into the new ones:
        // a tap at that moment is lost. "Für dich" is there once the member is signed in.
        let forYou = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Für dich'")).firstMatch
        XCTAssertTrue(forYou.waitForExistence(timeout: 60), "the member is not signed in")
        return app
    }
}
