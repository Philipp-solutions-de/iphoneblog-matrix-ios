import XCTest

/// App Review's items in the running app, against scripts/test-homeserver.sh: Ich › Privatsphäre
/// holds the blocked list and the moderation contact, Ich › Konto "Konto löschen", and the push primer asks on
/// #one instead of at sign-in. "Melden" on a message is ReportUITests.
final class ModerationUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String], arguments: [String] = []) throws -> XCUIApplication {
        guard let url = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": url,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + arguments
        SharedApp.launch(app, fresh: !arguments.isEmpty) // the primer belongs to the first moments after a launch
        return app
    }

    /// One of the pages under Ich's overview (MePages.swift).
    private func openPage(_ app: XCUIApplication, _ identifier: String) {
        let row = app.buttons[identifier]
        XCTAssertTrue(row.waitForExistence(timeout: 120), "no \(identifier) row on Ich")
        row.tap()
    }

    private func back(_ app: XCUIApplication) {
        app.tapBack()
    }

    /// Ich › Privatsphäre: the blocked list opens (empty for the test user) and the moderation
    /// contact is there. Ich › Konto: the deletion screen says what goes before it opens the page.
    func testIchHasBlockedListContactAndDeletion() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "me"])
        openPage(app, "me.page.privacy")
        XCTAssertTrue(app.buttons["me.blocked"].waitForExistence(timeout: 20), "no Blockiert row")
        XCTAssertTrue(app.buttons["me.moderation"].exists, "no moderation contact")
        app.buttons["me.blocked"].tap()
        XCTAssertTrue(app.staticTexts["Du hast niemanden blockiert."].waitForExistence(timeout: 20))
        app.buttons["Fertig"].tap()
        back(app)
        openPage(app, "me.page.account")
        XCTAssertTrue(app.buttons["me.deleteAccount"].waitForExistence(timeout: 20), "no Konto löschen row")
        app.buttons["me.deleteAccount"].tap()
        XCTAssertTrue(app.buttons["me.deleteAccount.continue"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'keine Erstattung'")).firstMatch.exists)
        // The messages stay, under "Gelöschtes Konto", unless the page's box is ticked, as the page
        // and the server do (#357, #184).
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Deine Nachrichten bleiben unter „Gelöschtes Konto“ stehen'")).firstMatch.exists)
        attach(app, "delete-explained")
        app.buttons["Abbrechen"].tap()
    }

    /// Ich › #one for a member (the test user is one; there is no Ich without #one): the video
    /// feed's two rows above "Wiedergabeverlauf löschen", from the fixture's address. When the
    /// rows show and what the route answers is VideoFeedTests.
    func testIchOneShowsTheVideoFeedForAMember() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "me", "IPHONEBLOG_VIDEO_FEED_FIXTURE": "1"])
        openPage(app, "me.page.one")
        XCTAssertTrue(app.buttons["me.clearProgress"].waitForExistence(timeout: 20), "no Wiedergabeverlauf row on Ich › #one")
        XCTAssertTrue(app.buttons["me.videoFeed.subscribe"].waitForExistence(timeout: 30), "no feed row for a member")
        XCTAssertTrue(app.buttons["me.videoFeed.copy"].exists, "no copy row for a member")
    }

    /// Ich › Über die App: "Regeln für #one" is there and opens the rules page, the rules
    /// members agree to (App Review 1.2, ios#292; go-live missed it on rc8, which predates it).
    func testIchLinksTheRulesForOne() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "me"])
        openPage(app, "me.page.about")
        let rules = app.buttons["me.rules"]
        XCTAssertTrue(rules.waitForExistence(timeout: 20), "no \"Regeln für #one\" row")
        XCTAssertEqual(rules.label, "Regeln für #one")
        for _ in 0..<4 where !rules.isHittable { app.swipeDown() }
        rules.tap()
        // The in-app Safari is its own process: its sheet covering the row is the check, as for
        // Impressum.
        XCTAssertTrue(waitUntil(20) { !rules.isHittable }, "Regeln für #one did not open")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(waitUntil(20) { rules.isHittable }, "the rules page did not close")
    }

    /// Ich › Über die App: the provider line, "Impressum" opens the imprint page as "Datenschutz" does, and
    /// "Lizenzen" shows the licence, the notices and the way to the source, offline from the bundle.
    func testIchHasImprintAndLicenses() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "me"])
        openPage(app, "me.page.about")
        let imprint = app.buttons["me.imprint"]
        XCTAssertTrue(imprint.waitForExistence(timeout: 20), "no Impressum row")
        XCTAssertTrue(app.buttons["me.privacy"].exists, "no Datenschutz row")
        // Who provides the app (#209), below the rows.
        let provider = app.staticTexts["me.provider"]
        for _ in 0..<4 where !provider.exists { app.swipeUp() }
        XCTAssertTrue(provider.waitForExistence(timeout: 5), "no provider line")
        XCTAssertTrue(provider.label.hasPrefix("Anbieter der App: Thorsten Philipp, Philipp Solutions,"), "provider line reads \(provider.label)")
        XCTAssertTrue(provider.label.contains("83209 Prien am Chiemsee"), "no address in the provider line")
        for _ in 0..<4 where !imprint.isHittable { app.swipeDown() }
        imprint.tap()
        // The in-app Safari runs in its own process: its buttons are not in the app's tree, so
        // the check is that its sheet covers Ich. No screenshot: the page names a person.
        // The page's own Impressum row is covered while the sheet is open and free again after.
        XCTAssertTrue(waitUntil(20) { !imprint.isHittable }, "Impressum did not open")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(waitUntil(20) { imprint.isHittable }, "Impressum did not close")

        let licenses = app.buttons["me.licenses"]
        for _ in 0..<4 where !licenses.isHittable { app.swipeUp() }

        licenses.tap()
        XCTAssertTrue(app.staticTexts["licenses.notice"].waitForExistence(timeout: 10), "no notices")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Element X iOS'")).firstMatch.exists, "NOTICE not shown")
        XCTAssertTrue(app.descendants(matching: .any)["licenses.source"].exists, "no link to the source")
        attach(app, "licenses")
        // The licence follows the notices, further down.
        let license = app.staticTexts["licenses.license"]
        for _ in 0..<4 where !license.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        XCTAssertTrue(license.waitForExistence(timeout: 5), "LICENSE not shown")
        XCTAssertTrue(license.label.contains("GNU AFFERO GENERAL PUBLIC LICENSE"), "LICENSE not shown")
        app.buttons["Fertig"].tap()
        XCTAssertTrue(licenses.waitForExistence(timeout: 10))
    }

    /// No system prompt after sign-in; on #one the primer card, and "Später" puts it away.
    func testPushPrimerOnOneChat() throws {
        // "-pushPrimerShown NO" resets the card's flag for this launch (the argument domain wins
        // over the stored value), so an earlier run's "Später" does not hide it.
        // The card sits on the hub, #one's root; a run that starts in #one lands in Chat unless
        // IPHONEBLOG_START_HUB keeps it on the hub.
        // The fixture's episodes, so the videos stand under the card.
        let app = try launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1", "IPHONEBLOG_EPISODES_FIXTURE": "1"],
                             arguments: ["-pushPrimerShown", "NO"])
        let later = app.buttons["Später"]
        XCTAssertTrue(later.waitForExistence(timeout: 120), "no primer on #one")
        attach(app, "push-primer")
        // The card is part of the page's scroll view and scrolls with it; pinned above it, the
        // videos slid under the card (#360). On a page that fits the screen a swipe bounces back,
        // so the test asks where the card is, not how far it moved.
        XCTAssertTrue(app.scrollViews.containing(.button, identifier: "Später").firstMatch.exists,
                      "the card is not in #one's scrolling page")
        app.swipeUp(velocity: .slow)
        attach(app, "push-primer-scrolled")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(later.waitForExistence(timeout: 5), "primer gone after scrolling back")
        later.tap()
        XCTAssertFalse(later.waitForExistence(timeout: 3), "primer still there")
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return condition()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
