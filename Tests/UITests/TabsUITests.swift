import XCTest

/// Who sees which tabs (Thorsten, 2026-11-16/17): #one members see Blog, #one, Für dich and
/// Ich; everyone else Blog and #one; all of them the search at the end (2026-12-06; on iPhone the round search button, #237), which offers the sign-in (signed out) or says
/// "Kein Zugang zu #one" with another account's sign-in and Konto löschen (signed in without
/// #one). Neither gate shows a price or a way to buy (spec-ios.md, App Store reader rule).
final class TabsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    private func signIn(_ user: String?, _ password: String?) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user, let password else {
            throw XCTSkip("no test homeserver configured")
        }
        return launch(["IPHONEBLOG_HOMESERVER": server, "IPHONEBLOG_DEV_USER": user, "IPHONEBLOG_DEV_PASSWORD": password])
    }

    private func tabs(_ app: XCUIApplication) -> [String] {
        app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
    }

    func testSignedOutSeesBlogAndASignIn() {
        let app = launch(["IPHONEBLOG_SIGNED_OUT": "1"])
        XCTAssertTrue(app.buttons["one.signIn"].waitForExistence(timeout: 30), "no sign-in in #one-Chat")
        XCTAssertEqual(tabs(app), ["Blog", "one", "Suchen"]) // the system names the search button
        XCTAssertEqual(app.staticTexts["one.gate.text"].label, "Melde dich mit deinem iPhoneBlog-Konto an, um #one zu öffnen.")
        assertNoBuyWording(app)
        attach(app, "tabs-signed-out")
    }

    func testSignedInNonMemberSeesMembersOnly() throws {
        let app = try signIn(env["IPHONEBLOG_TEST_USER2"], env["IPHONEBLOG_TEST_PASSWORD2"]) // Anna: no #one
        XCTAssertTrue(app.buttons["one.signOut"].waitForExistence(timeout: 120), "not signed in")
        // Membership is checked after sync; it must stay "no" through it.
        let noAccess = app.staticTexts["Kein Zugang zu #one"]
        XCTAssertTrue(noAccess.waitForExistence(timeout: 30), "no \"Kein Zugang zu #one\"")
        assertStays(for: 10, "\"Kein Zugang zu #one\" went away after sync") { noAccess.exists }
        XCTAssertTrue(app.staticTexts["one.gate.text"].label.hasSuffix("hat keinen Zugang zu #one."), app.staticTexts["one.gate.text"].label)
        XCTAssertEqual(app.buttons["one.signOut"].label, "Mit anderem Konto anmelden")
        XCTAssertTrue(app.buttons["one.deleteAccount"].exists, "no Konto löschen")
        assertNoBuyWording(app)
        XCTAssertEqual(tabs(app), ["Blog", "one", "Suchen"]) // the system names the search button
        attach(app, "tabs-non-member")
    }

    func testMemberSeesAllFour() throws {
        let app = try signIn(env["IPHONEBLOG_TEST_USER"], env["IPHONEBLOG_TEST_PASSWORD"])
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "no member tabs")
        #if TWO
        XCTAssertEqual(tabs(app), ["Blog", "one", "two", "Für dich", "Ich", "Suchen"])
        #else
        // No tab "two" without the compiler flag TWO (docs/two.md); four tabs and, on iPhone,
        // the search as its own round button at the far right (#237, 2026-12-07).
        XCTAssertEqual(tabs(app), ["Blog", "one", "Für dich", "Ich", "Suchen"])
        #endif
        attach(app, "tabs-member")
    }

    /// On iPhone, Suche is the bar's round search button at the far right, apart from the tabs
    /// (iOS 26 search tab, #237), and it opens the search with its field.
    func testSearchIsTheRoundButtonAtTheRight() throws {
        let app = try signIn(env["IPHONEBLOG_TEST_USER"], env["IPHONEBLOG_TEST_PASSWORD"])
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "no member tabs")
        // The system names the search button "Suchen".
        let search = app.tabBars.buttons.matching(NSPredicate(format: "label IN {'Suche', 'Suchen'}")).firstMatch
        let me = app.tabBars.buttons["Ich"]
        XCTAssertTrue(search.exists && me.exists, "tabs: \(tabs(app))")
        let rightmost = app.tabBars.buttons.allElementsBoundByIndex.max { $0.frame.maxX < $1.frame.maxX }
        XCTAssertEqual(rightmost?.label, search.label, "the search is not at the far right: \(tabs(app))")
        // Apart from the tabs: a gap between Ich and the search button, and about as wide as tall.
        // (The bar's glass gives Ich a frame a few points wider than its pill.)
        XCTAssertGreaterThan(search.frame.midX, me.frame.maxX, "the search is not beside Ich: \(search.frame) \(me.frame)")
        XCTAssertLessThan(abs(search.frame.width - search.frame.height), 16, "the search button is not round: \(search.frame)")
        attach(app, "tabs-search-button")
        search.tap()
        // Chosen, the bar turns into the search field at the bottom, the filters on top. The
        // field has the keyboard at once (#262), so it rides on the keyboard: lower half.
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), "Suche did not open its field")
        XCTAssertGreaterThan(field.frame.minY, app.frame.height * 0.5, "the search field is not at the bottom: \(field.frame)")
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1,
                                     "the search field is not on the keyboard: \(field.frame)")
        }
        XCTAssertTrue(app.buttons["Beiträge"].exists, "no filters")
        attach(app, "tabs-search-open")
    }

    /// Every tab but Blog names itself on the left in its bar, at one height (#200, variant B):
    /// switching tabs moves no headline.
    func testTabTitlesSitAtOneHeight() throws {
        var extra = ["IPHONEBLOG_START_HUB": "1"]
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else { throw XCTSkip("no test homeserver configured") }
        extra.merge(["IPHONEBLOG_HOMESERVER": server, "IPHONEBLOG_DEV_USER": user, "IPHONEBLOG_DEV_PASSWORD": password]) { _, new in new }
        let app = launch(extra)
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "no member tabs")
        var frames: [String: CGRect] = [:]
        // Not Suche: on iPhone it is the bar's search button, and its field takes the bar's place
        // with no title (#237).
        for (tab, id) in [("one", "one"), ("Für dich", "foryou"), ("Ich", "me")] {
            app.tabBars.buttons[tab].tap()
            let title = app.descendants(matching: .any)["tab.title.\(id)"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 30), "no title on \(tab)")
            frames[tab] = title.frame
        }
        attach(app, "tab-title-ich")
        let one = try XCTUnwrap(frames["one"])
        for (tab, frame) in frames {
            XCTAssertEqual(frame.midY, one.midY, accuracy: 1, "\(tab)'s title is not at #one's height")
            XCTAssertEqual(frame.minX, one.minX, accuracy: 1, "\(tab)'s title does not start where #one's does")
            XCTAssertEqual(frame.height, one.height, accuracy: 1, "\(tab)'s title is not #one's size")
        }
    }

    /// No price, no buy hint, no "Mitglied werden", no link to the offer.
    private func assertNoBuyWording(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let words = ["abonnieren", "werden", "kaufen", "Preis", "€", "Angebot", "Mitgliedschaft"]
        for element in app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex {
            for word in words where element.label.localizedCaseInsensitiveContains(word) {
                XCTFail("buy wording on the gate: \(element.label)", file: file, line: line)
            }
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
