import XCTest

/// #356: the app shows user IDs without the server part (＠name, not ＠name:server): under the
/// own name on Ich, in a profile and in the composer's ＠ list.
final class ShownUserIDUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func texts(_ app: XCUIApplication, containing text: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text))
    }

    func testIchAndProfileShowTheIDWithoutTheServer() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let myLocalpart = String(me.userID.dropFirst().prefix { $0 != ":" })

        let app = launch(["IPHONEBLOG_START_TAB": "me"])
        XCTAssertTrue(app.staticTexts["@\(myLocalpart)"].waitForExistence(timeout: 120), "Ich shows no @\(myLocalpart)")
        XCTAssertFalse(texts(app, containing: me.userID).firstMatch.exists, "Ich still shows the full ID")
        shot(app, "Ich")
        app.terminate()

        let otherLocalpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        let profile = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_OPEN_URL": "https://matrix.to/#/\(other.userID)"])
        XCTAssertTrue(profile.buttons["profile.block"].waitForExistence(timeout: 120), "no profile opened")
        XCTAssertTrue(profile.staticTexts["@\(otherLocalpart)"].exists, "the profile shows no @\(otherLocalpart)")
        XCTAssertFalse(texts(profile, containing: other.userID).firstMatch.exists, "the profile still shows the full ID")
        shot(profile, "Profil")
    }

    func testMentionListShowsTheIDWithoutTheServer() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        sleep(3)

        let composer = app.textViews["room-message_composer"].firstMatch
        composer.tap()
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        composer.typeText("@\(localpart.prefix(3))")
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", localpart)).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 20), "no suggestion for @\(localpart)")
        XCTAssertFalse(suggestion.label.contains(other.userID), "the @ list still shows the full ID: \(suggestion.label)")
        shot(app, "Erwähnungsliste")
    }
}
