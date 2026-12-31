import XCTest

/// The way from the blog into an article's discussion and back, driven like a reader does it.
/// scripts/build.sh ui starts scripts/blog-fixture-server.py and passes its address; the member
/// test also needs the test homeserver (scripts/test-homeserver.sh).
final class DiscussionUITests: XCTestCase {
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(member: Bool, extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = TestApp.app([
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
        ].merging(extra) { _, new in new }, member: false)
        if member {
            guard env["IPHONEBLOG_TEST_HOMESERVER"] != nil, env["IPHONEBLOG_TEST_USER"] != nil,
                  env["IPHONEBLOG_TEST_PASSWORD"] != nil else {
                throw XCTSkip("no test homeserver configured")
            }
            app.launchEnvironment.merge(TestApp.member) { _, new in new }
        } else {
            app.launchEnvironment["IPHONEBLOG_SIGNED_OUT"] = "1"
        }
        SharedApp.launch(app)
        return app
    }

    /// An article's video plays right in its card (Thorsten, 2026-11-20, blog-card-video.md):
    /// the poster with play, then the player. Captions are off until "CC" turns them on, and
    /// stay on for the next launch (Thorsten, 2026-11-21: "CC sollen default off sein und
    /// brauchen einen toggle"). A tap on the title, outside the player, still opens the
    /// article in the Blog tab.
    func testCardVideoPlaysInTheCard() throws {
        var app = try launch(member: false, extra: ["IPHONEBLOG_PLAYBACK_RESET": "1"])
        try playCardVideo(app)
        let caption = app.staticTexts["player.caption"]
        XCTAssertFalse(caption.waitForExistence(timeout: 4), "captions over the video although off")
        // The small CC switch top right (2026-12-09).
        XCTAssertEqual(captionsSwitch(app)?.label, "Untertitel an", "captions are on by default")
        attach(app, "card-video-captions-off")
        // The screenshot takes seconds, and the controls hide 3 s after the last touch: show
        // them again before the tap, or it lands on the picture and only toggles the controls.
        // A tap can still meet the controls as they fade: then it only toggles them. The label
        // says whether it reached the switch. The tap goes to its place: an element's own tap
        // ends the test when the controls hide just before it.
        var seen: [String] = []
        for _ in 0..<3 {
            guard let toggle = captionsSwitch(app), toggle.label != "Untertitel aus" else { break }
            seen.append("\(toggle.label) at \(toggle.frame.integral)")
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: toggle.frame.midX, dy: toggle.frame.midY)).tap()
        }
        XCTAssertEqual(captionsSwitch(app)?.label, "Untertitel aus", "the switch did not turn the captions on: \(seen)")
        XCTAssertTrue(caption.waitForExistence(timeout: 20), "captions on, but none over the video")
        attach(app, "card-video-captions-on")

        // The choice is kept: the next launch plays with captions.
        app.terminate()
        app = try launch(member: false)
        try playCardVideo(app)
        XCTAssertTrue(app.staticTexts["player.caption"].waitForExistence(timeout: 20), "no captions after turning them on before")
        XCTAssertEqual(captionsSwitch(app)?.label, "Untertitel aus", "the captions choice was not kept")

        app.buttons["discussion.title"].tap()
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 10), "the title does not open the article")
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10), "not back in the Blog tab")
    }

    /// The card's player (BrandVideoPlayer, 2026-12-06) hides its controls three seconds into
    /// playing; a tap on the picture brings them back.
    private func revealControls(_ app: XCUIApplication) {
        if app.buttons["player.speed"].isHittable { return }
        app.descendants(matching: .any)["card.video.player"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
    }

    /// The CC switch top right, with the controls shown.
    private func openCaptionsMenu(_ app: XCUIApplication) -> XCUIElement {
        let item = app.buttons["player.captions"]
        for _ in 0..<3 {
            if item.exists, item.isHittable { return item }
            revealControls(app)
            if item.waitForExistence(timeout: 3), item.isHittable { return item }
        }
        XCTFail("no captions switch in the player")
        return item
    }

    /// The CC switch's label and place, read in one look: the controls can hide between two.
    private func captionsSwitch(_ app: XCUIApplication) -> XCUIElementSnapshot? {
        for _ in 0..<3 {
            if let seen = try? openCaptionsMenu(app).snapshot() { return seen }
        }
        XCTFail("the captions switch hid at every look")
        return nil
    }

    private func playCardVideo(_ app: XCUIApplication) throws {
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 30), "blog page not loaded")
        let link = web.links["Diskussion 2"]
        // Hittable is not enough: since "Weiterlesen 2" (#327) the link sits at the screen's
        // lower edge, behind the floating tab bar, and the tap landed on the bar (ios#453).
        // Up to the middle, as testReaderOpensDiscussionAndSwipesBack does.
        XCTAssertTrue(web.scroll(link, bottomAbove: app.frame.height * 0.6, in: app), "Diskussion 2 not reached")
        link.tap()
        let play = app.buttons["card.video.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20), "the card shows no video")
        attach(app, "card-video-poster")
        play.tap()
        XCTAssertTrue(app.descendants(matching: .any)["card.video.player"].waitForExistence(timeout: 10), "no player in the card")
    }

    /// Signed out: the discussion of an article that has a thread loads and opens read-only,
    /// without a sign-in screen and without "Artikel lesen", and a swipe from the left edge
    /// returns to the blog where it was.
    func testReaderOpensDiscussionAndSwipesBack() throws {
        let app = try launch(member: false)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 20), "no blog web view")
        XCTAssertTrue(web.staticTexts["Artikel 1"].waitForExistence(timeout: 20), "blog page not loaded")

        // Down to article 6, well below the first screen, so "the same place" means something.
        let link = web.links["Diskussion 6"]
        // Hittable is not enough: the floating tab bar lies over the page's lower edge, and a link
        // just behind it counts as hittable while the tap lands on the bar. Up to the middle.
        XCTAssertTrue(web.scroll(link, bottomAbove: app.frame.height * 0.6, in: app), "Diskussion 6 not reached")
        XCTAssertFalse(web.staticTexts["Artikel 1"].isHittable, "the blog did not scroll")
        let heading = web.staticTexts["Artikel 6"]
        let before = heading.frame.minY

        link.tap()
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 45), "discussion did not open")
        XCTAssertTrue(app.staticTexts["Guter Punkt."].waitForExistence(timeout: 45), "replies not shown")
        // Signed out the discussion loads; no sign-in screen in its place (Thorsten, 2026-11-30
        // evening: discussions stay public; the fixture answers without a token, as the server).
        XCTAssertFalse(app.staticTexts["Melde dich an, um die Diskussion zu lesen."].exists, "sign-in screen instead of the discussion")
        XCTAssertFalse(app.otherElements["discussion.signInToRead"].exists, "sign-in screen instead of the discussion")
        XCTAssertFalse(app.buttons["Artikel lesen"].exists, "\"Artikel lesen\" is still there")
        attach(app, "reader-thread")

        swipeBackFromLeftEdge(app)
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 5), "swipe did not go back")
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertFalse(web.staticTexts["Artikel 1"].isHittable, "the blog went back to the top")
        XCTAssertEqual(heading.frame.minY, before, accuracy: 2, "the blog lost its scroll position")
        attach(app, "reader-after-swipe-back")
    }

    /// An article's own page shows its comments at its end (#319, Thorsten 2026-12-10: "web page +
    /// comments"): the page's "Kommentare lesen" gives way to the replies and "Mitdiskutieren",
    /// which opens the discussion; back returns to the article.
    func testArticlePageShowsItsCommentsAtTheEnd() throws {
        let app = try launch(member: false)
        let web = app.webViews.firstMatch
        let more = web.links["Weiterlesen 2"]
        XCTAssertTrue(more.waitForExistence(timeout: 20), "blog page not loaded")
        XCTAssertTrue(web.scroll(more, bottomAbove: app.frame.height * 0.6, in: app), "Weiterlesen 2 not reached")
        more.tap()
        XCTAssertTrue(web.staticTexts["Artikel unter /2026/11/14/artikel-2/"].waitForExistence(timeout: 20), "article page not loaded")

        let comments = app.otherElements["article.comments"]
        XCTAssertTrue(comments.waitForExistence(timeout: 30), "no comments under the article")
        XCTAssertTrue(app.staticTexts["Guter Punkt."].waitForExistence(timeout: 30), "the reply is not shown")
        XCTAssertFalse(web.links["Kommentare lesen"].isHittable, "the page's own link still shows")
        let join = app.buttons["article.comments.join"]
        XCTAssertTrue(join.exists)
        // Below the page's text, not over it.
        XCTAssertGreaterThan(comments.frame.minY, web.staticTexts["Text."].frame.maxY)
        for _ in 0..<4 where !(join.isHittable && join.frame.maxY < app.frame.height * 0.8) { web.swipeUp(velocity: .slow) }
        attach(app, "article-comments")

        join.tap()
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 30), "Mitdiskutieren did not open the discussion")
        swipeBackFromLeftEdge(app)
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 5), "swipe did not go back")
        XCTAssertTrue(comments.waitForExistence(timeout: 5), "back did not return to the article")
    }

    /// Signed out, an article without a thread: no empty screen, an offer to sign in.
    func testReaderWithoutThreadIsOfferedSignIn() throws {
        let app = try launch(member: false)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 3"].waitForExistence(timeout: 20))
        web.links["Diskussion 3"].tap()
        XCTAssertTrue(app.staticTexts["Noch keine Kommentare"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.buttons["Anmelden"].exists)
        attach(app, "reader-no-thread")
    }

    /// Signed in: the first tap on an article without a thread has the server make one and
    /// opens it; the second tap opens the same thread without making another.
    func testMemberGetsAThreadMadeOnce() throws {
        let app = try launch(member: true)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 1"].waitForExistence(timeout: 30))
        // The sign-in runs in the background; the thread needs the session.
        waitForSession(app)
        web.links["Diskussion 1"].tap()
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 45))
        // The chat views expose senders, not message text: the bot's root by the test writer, and
        // the composer that answers in the thread.
        XCTAssertTrue(app.staticTexts["Stefan L."].firstMatch.waitForExistence(timeout: 30), "thread not opened")
        XCTAssertTrue(app.buttons["room-send_button"].exists, "no composer")
        attach(app, "member-thread")

        // At the top: the root, a line, the live count, and the first reply with its sender (the
        // root's writer answered, which must not read like a caption under the root).
        let count = replyCount(app)
        XCTAssertTrue(onScreen(count, in: app), "no reply count under the root")
        XCTAssertNotEqual(count.label, "0 Antworten")
        attach(app, "member-thread-top")

        swipeBackFromLeftEdge(app)
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 5), "swipe did not go back")
        attach(app, "member-after-swipe-back")

        web.links["Diskussion 1"].tap()
        XCTAssertTrue(app.staticTexts["Stefan L."].firstMatch.waitForExistence(timeout: 30), "second tap: thread not opened")
        let calls = try fixtureCalls()
        XCTAssertEqual(calls["created"], 1, "the server should make the thread once: \(calls)")
    }

    /// A member's reply in a discussion shows at once, and is still there after going back and
    /// opening the thread again (testers did not see theirs until they restarted the app).
    func testMemberReplyShowsAndStays() throws {
        let app = try launch(member: true)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 1"].waitForExistence(timeout: 30))
        waitForSession(app)
        web.links["Diskussion 1"].tap()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "no composer")
        // Text only in the Blog's discussions (#bugs, 2026-12-07): no + menu with Fotos, Dateien,
        // Kamera or GIFs. A channel's composer keeps it (GIFPickerUITests opens it there).
        XCTAssertFalse(app.buttons["composer_toolbar-open_compose_options"].exists,
                       "a Blog discussion offers attachments")
        XCTAssertTrue(composer.waitUntilHittable(timeout: 30), "the composer takes no tap")
        composer.tap()
        let marker = "antwort\(Int.random(in: 1000...9999))"
        composer.typeText("Meine \(marker)")
        app.buttons["room-send_button"].tap()
        let reply = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", marker)).firstMatch
        // While it is sent, as the SDK's local echo in the thread (0.3–0.6 s after Send, ios#528);
        // before #88 it came only with the server's echo, 20 s on a busy server.
        XCTAssertTrue(reply.waitForExistence(timeout: 5), "the reply does not show at once after sending")
        attach(app, "member-reply-sent")

        swipeBackFromLeftEdge(app)
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 5), "swipe did not go back")
        sleep(12) // the guest file refetch and a sync pass
        web.links["Diskussion 1"].tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", marker)).firstMatch
            .waitForExistence(timeout: 30), "the reply is gone after reopening the thread")
        attach(app, "member-reply-reopened")
    }

    /// The ＠ list in an article discussion offers only the people there, and says so above the
    /// list (ios#450, Thorsten 2026-12-18: "Keep it, add a hint"); a channel's list has no such hint.
    func testDiscussionMentionListSaysItOffersOnlyItsPeople() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try other.join(room)
        let root = try other.send("Hinweis-Diskussion \(Int(Date().timeIntervalSince1970))", in: room)
        try other.send("Erste Antwort", in: room, thread: root)
        let app = try launch(member: true, extra: ["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_DISCUSSION": root])
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 60), "the discussion did not open")
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitUntilHittable(timeout: 60), "the composer takes no tap")
        composer.tap()
        composer.typeText("@")
        let hint = app.descendants(matching: .any).matching(identifier: "discussion-mention-hint").firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 20), "no hint above the discussion's ＠ list")
        XCTAssertTrue(app.staticTexts["Nur Leute aus diesen Kommentaren"].exists, "the hint says something else")
        attach(app, "discussion-mention-hint")
    }

    /// A comment deleted under a blog post stays deleted after going back and opening
    /// Mitdiskutieren again (ios#476; tester report, 2026-12-19, iPhone and iPad). Deleted a
    /// moment after it was sent, while the app still draws it from its own book of sent replies.
    func testMemberDeletedCommentStaysDeletedRightAfterSending() throws {
        let app = try openMemberDiscussion()
        let composer = app.textViews["room-message_composer"].firstMatch
        composer.tap()
        let marker = "sofort\(Int.random(in: 1000...9999))"
        composer.typeText("Gleich weg \(marker)")
        app.buttons["room-send_button"].tap()
        let sent = comment(app, marker)
        XCTAssertTrue(sent.waitForExistence(timeout: 30), "the comment did not show")
        deleteNewest(app, sent, confirmation: false)
        reopenAndCheckGone(app, marker)
    }

    /// The same for an older comment of one's own, on the server before the app started (ios#476).
    func testMemberDeletedOlderCommentStaysDeleted() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        let marker = "alt\(Int.random(in: 1000...9999))"
        try me.send("Schon älter \(marker)", in: room, thread: root)
        let app = try openMemberDiscussion()
        let old = comment(app, marker)
        XCTAssertTrue(old.waitForExistence(timeout: 30), "the older comment does not show")
        sleep(2)
        deleteNewest(app, old, confirmation: true)
        reopenAndCheckGone(app, marker)
    }

    /// A comment deleted elsewhere (the web chat) while its discussion was open before: the
    /// reopened discussion does not show it (ios#476).
    func testMemberCommentDeletedElsewhereStaysDeleted() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        try me.join(room) // alone, no test before has joined
        let marker = "web\(Int.random(in: 1000...9999))"
        let event = try me.send("Vom Web gelöscht \(marker)", in: room, thread: root)
        let app = try openMemberDiscussion()
        XCTAssertTrue(comment(app, marker).waitForExistence(timeout: 30), "the comment does not show")
        swipeBackFromLeftEdge(app)
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 5), "swipe did not go back")
        _ = try me.redact(event, in: room)
        traceStep("deleted on the server")
        sleep(5) // a sync pass brings the redaction
        reopenAndCheckGone(app, marker, goBack: false)
    }

    private func openMemberDiscussion() throws -> XCUIApplication {
        let app = try launch(member: true)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 1"].waitForExistence(timeout: 30))
        waitForSession(app)
        web.links["Diskussion 1"].tap()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "no composer")
        XCTAssertTrue(composer.waitUntilHittable(timeout: 30), "the composer takes no tap")
        return app
    }

    private func comment(_ app: XCUIApplication, _ marker: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", marker)).firstMatch
    }

    /// Long-presses the newest comment, just above the composer, and deletes it. A comment the
    /// app still draws from its book goes without the confirmation (a send-queue abort).
    private func deleteNewest(_ app: XCUIApplication, _ shown: XCUIElement, confirmation: Bool) {
        let composer = app.textViews["room-message_composer"].firstMatch
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48)).press(forDuration: 1.2)
        let remove = app.buttons["Nachricht entfernen"]
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "no Nachricht entfernen in the own comment's menu")
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Entfernen")).firstMatch
        if confirm.waitForExistence(timeout: confirmation ? 10 : 3) {
            confirm.tap()
        } else {
            XCTAssertFalse(confirmation, "no confirmation")
        }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: shown)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 20), .completed, "the deleted comment still shows its text")
    }

    /// Back once, then Mitdiskutieren again: the deleted comment's text is not there.
    private func reopenAndCheckGone(_ app: XCUIApplication, _ marker: String, goBack: Bool = true, line: UInt = #line) {
        if goBack {
            sleep(2)
            swipeBackFromLeftEdge(app)
            XCTAssertTrue(app.staticTexts["discussion.header"].waitForNonExistence(timeout: 5), "swipe did not go back")
        }
        app.webViews.firstMatch.links["Diskussion 1"].tap()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "the discussion did not open again")
        XCTAssertTrue(composer.waitUntilHittable(timeout: 30), "the reopened discussion takes no tap")
        sleep(5)
        attach(app, "member-deleted-reopened-\(marker)")
        if comment(app, marker).exists {
            traceStep("the deleted comment is on screen")
            traceStep(comment(app, marker).waitForNonExistence(timeout: 60) ? "it went by itself" : "still there after 60 s more")
            XCTFail("the deleted comment was on screen after opening Mitdiskutieren again", line: line)
        }
        XCTAssertFalse(comment(app, marker).exists, "the deleted comment came back after opening Mitdiskutieren again",
                       line: line)
    }

    /// A discussion without replies shows one calm note right under the header, and no date
    /// divider and no "Noch keine Antworten" at the bottom above the reply field (#320).
    func testMemberSeesAnEmptyDiscussionNoteUnderTheHeader() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try other.join(room)
        let root = try other.send("Leere Diskussion \(Int(Date().timeIntervalSince1970))", in: room)
        for appearance in ["light", "dark"] {
            let app = try launch(member: true, extra: ["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_DISCUSSION": root,
                                                       "IPHONEBLOG_APPEARANCE": appearance])
            XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 60), "the discussion did not open")
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 60), "no reply field")
            let note = app.staticTexts["discussion.empty"]
            XCTAssertTrue(note.waitForExistence(timeout: 30), "no empty note")
            XCTAssertEqual(note.label, "Noch keine Kommentare. Schreib den ersten.")
            let header = app.staticTexts["discussion.header"].frame
            XCTAssertLessThan(note.frame.minY - header.maxY, 120, "the note is not under the header: \(note.frame) vs \(header)")
            for divider in ["Heute", "Today"] {
                XCTAssertFalse(app.staticTexts[divider].exists, "a date divider in a discussion without replies")
            }
            XCTAssertFalse(app.staticTexts["Noch keine Antworten"].exists, "the start post's count at the bottom")
            attach(app, "member-empty-discussion-\(appearance)")
            app.terminate()
        }
    }

    /// A thread with replies shows them on the first open, not only on the second
    /// (2026-11-21: a blog thread was empty the first time).
    func testMemberSeesTheRepliesOnTheFirstOpen() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        try other.join(room) // the Blog room is public; the second person is not in it yet
        let marker = "erst\(Int.random(in: 1000...9999))"
        try other.send("Schon da \(marker)", in: room, thread: root)

        let app = try launch(member: true)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 1"].waitForExistence(timeout: 30))
        waitForSession(app)
        web.links["Diskussion 1"].tap()
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 45))
        let reply = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the thread's reply does not show on the first open")
        // The header shows the article; the bot's start post with its link preview is not
        // repeated under it (Kyrios, #bugs 2026-12-04: "Doppelt").
        let title = app.buttons["discussion.title"].label.trimmingCharacters(in: .whitespaces)
        XCTAssertFalse(title.isEmpty, "the header has no title yet")
        let repeated = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", title)).firstMatch
        XCTAssertFalse(repeated.exists, "the start post repeats the article under the header")
        attach(app, "member-thread-first-open")
    }

    /// The reply count under the thread's first message follows a new reply while the thread is
    /// open (it kept its old number).
    func testMemberSeesTheReplyCountGrow() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        try other.join(room) // the Blog room is public; the second person is not in it yet
        try other.send("Vorher \(Int.random(in: 1000...9999))", in: room, thread: root)

        let app = try launch(member: true)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 1"].waitForExistence(timeout: 30))
        waitForSession(app)
        web.links["Diskussion 1"].tap()
        let count = replyCount(app)
        XCTAssertTrue(count.exists, "no reply count under the root")
        let before = Int(count.label.prefix { $0.isNumber }) ?? 0
        XCTAssertGreaterThan(before, 0, "the count shows no replies: \(count.label)")

        try other.send("Neu \(Int.random(in: 1000...9999))", in: room, thread: root)
        let grown = NSPredicate { _, _ in (Int(count.label.prefix { $0.isNumber }) ?? 0) > before }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: grown, object: nil)], timeout: 30), .completed,
                       "the count stayed at \(count.label) after a new reply")
        attach(app, "member-thread-count-grown")
    }

    /// Philip's case (build 275, 2026-11-21, "Jump Desktop in Version 10"): an article a month
    /// old whose thread holds only replies from days ago, its root far behind the Blog room's
    /// newest events. Opened once, the thread shows its reply; a new reply raises the count.
    func testMemberOpensAnOldArticleThreadOnce() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try other.join(room)
        let stamp = Int.random(in: 1000...9999)
        let root = try other.send("Ein alter Artikel \(stamp)", in: room)
        _ = try other.send("Alte Antwort \(stamp)", in: room, thread: root)
        // Newer articles: the root ends up far behind the window a timeline loads first.
        for n in 1...40 { _ = try other.send("Neuerer Artikel \(n) \(stamp)", in: room) }

        // Article 4's discussion is this thread; opened the reader's way, from the blog.
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(fixture)/article-root")))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["article": 4, "root": root])
        let posted = XCTestExpectation(description: "fixture")
        URLSession.shared.dataTask(with: request) { _, _, _ in posted.fulfill() }.resume()
        wait(for: [posted], timeout: 10)

        let app = try launch(member: true)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Diskussion 4"].waitForExistence(timeout: 30))
        waitForSession(app)
        web.links["Diskussion 4"].tap()
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 45), "the discussion did not open")
        let reply = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Alte Antwort \(stamp)")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the old reply does not show on the first open")
        attach(app, "old-thread-first-open")

        // The root, far back, loads with the thread (ChatThreadCoordinator.loadRoot), and its
        // count follows a new reply.
        // The root sits above the reply; on a slow runner the count comes a little later
        // (main failed twice at a 10 s wait, 2026-11-27).
        let count = replyCount(app, timeout: 40)
        XCTAssertTrue(count.exists, "no reply count under the root")
        XCTAssertEqual(count.label, "1 Antwort")
        try other.send("Neue Antwort \(stamp)", in: room, thread: root)
        let grown = NSPredicate { _, _ in count.label == "2 Antworten" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: grown, object: nil)], timeout: 30), .completed,
                       "the count stayed at \(count.label) after a new reply")
        attach(app, "old-thread-count-grown")
    }

    /// A chat link to a reply in an article's discussion, handed over at launch (iOS opens the
    /// app from a chat.iphoneblog.de link), opens that discussion with the reply in it, in the
    /// Blog tab (in build 320 such a link opened nothing).
    func testLaunchLinkToABlogReplyOpensIt() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        try other.join(room) // the Blog room is public; the second person is not in it yet
        let marker = "verlinkt\(Int.random(in: 1000...9999))"
        let reply = try other.send("Antwort \(marker)", in: room, thread: root)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~$")
        // On the brand's chat host: the beta app opens only links to the test chat (#246). The
        // older fragment form, which links shared before #287 carry, must keep opening.
        let link = Brand.homeserverURL.trimmingCharacters(in: ["/"]) + "/#/" + [room, reply].map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
            .joined(separator: "/")

        let app = try launch(member: true, extra: ["IPHONEBLOG_OPEN_URL": link])
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 90), "the link did not open the discussion")
        let shown = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", marker)).firstMatch
        if !shown.waitForExistence(timeout: 30) {
            // What the screen holds instead (kept as the CI artifact failed-ui).
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "launch-link-tree"
            tree.lifetime = .keepAlways
            add(tree)
            attach(app, "launch-link-missing-reply")
        }
        XCTAssertTrue(shown.exists, "the linked reply does not show")
        attach(app, "launch-link-blog-reply")
    }

    // MARK: Helpers

    /// The sign-in runs in the background and the thread needs the session: the member tabs
    /// appear once it is there (a fixed 8 s sleep before).
    private func waitForSession(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 60), "not signed in as a member")
    }

    /// The reply count under the thread's root ("8 Antworten"), scrolled into sight. The root
    /// sits above the replies; once a thread holds a few, it opens with the root out of sight
    /// (the test server's Diskussion 1 gains replies with every run of these tests).
    /// The finger holds still at the end of each drag, so the list stops with it instead of
    /// coasting on: after a fling, 9 of 13 swipes back never reached the app, all sent 2.7 to 2.9 s
    /// after it; the 4 that arrived were sent 2.9 to 3.6 s after. Without the fling 10 of 10 went
    /// back, with this drag 10 of 10 (ios#576, simulator).
    private func replyCount(_ app: XCUIApplication, timeout: TimeInterval = 30) -> XCUIElement {
        let count = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ Antworten|1 Antwort'")).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if onScreen(count, in: app) {
                // Seen twice, a second apart: a link preview that finishes loading in a reply below
                // makes its row taller, and the thread keeps its bottom fixed, so the count above
                // can still be pushed out of sight after the first look (ios#576). Not a wait for
                // the swipe: without this the next check finds the count gone.
                sleep(1)
                if onScreen(count, in: app) { break }
                continue
            }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.45)),
                       withVelocity: .fast, thenHoldForDuration: 0.3)
            _ = count.waitForExistence(timeout: 1)
        }
        return count
    }

    /// Whether the element lies on the screen, whole enough to tap. Not `isHittable`: for an
    /// element the list keeps but has moved out of sight, that fails the test ("Failed to
    /// determine hittability … Activation point invalid": main and #115, #118, 2026-12-03; the
    /// same in PerformanceTests, #108) instead of answering false.
    private func onScreen(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame, visible = frame.intersection(app.frame)
        return !frame.isEmpty && !visible.isNull && visible.height >= min(frame.height, 10)
    }

    private func swipeBackFromLeftEdge(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// The fixture's counters; /calls also holds lists (`article_loads`), so only the numbers.
    private func fixtureCalls() throws -> [String: Int] {
        let data = try Data(contentsOf: XCTUnwrap(URL(string: "\(fixture)/calls")))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return all.compactMapValues { $0 as? Int }
    }
}
