import XCTest

/// Signing in in the browser, as members and App Review do (#653): "Anmelden", the system's own
/// sign-in sheet with the account service's page, name and password there, and back in the app.
/// The page and its answers come from a stand-in for the account service
/// (scripts/test-account-service.py), beside a Synapse of its own that takes no passwords
/// (scripts/homeserver.sh oauth; scripts/build.sh ui starts both). The real service and the blog's
/// own sign-in page are not in this test.
final class BrowserSignInUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// The process that draws the system's sign-in sheet.
    private let sheet = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")

    override func setUpWithError() throws {
        continueAfterFailure = false
        if UIDevice.current.userInterfaceIdiom == .pad { throw XCTSkip("the iPhone's #one tab has the sign-in") }
        guard env["IPHONEBLOG_OAUTH_HOMESERVER"] != nil else { throw XCTSkip("no test server with an account service") }
    }

    func testSignInInTheBrowserOpensOne() throws {
        let app = try openSignInPage()
        try signIn(password: XCTUnwrap(env["IPHONEBLOG_OAUTH_PASSWORD"]))
        expectOne(app)
    }

    func testCancelLeavesTheAppSignedOutAndTheNextTryOpensThePage() throws {
        let app = try openSignInPage()
        let cancel = sheet.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Abbrechen"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the sheet has no way out")
        cancel.tap()
        let button = app.buttons["signIn.blog"]
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 15), "the page stayed open")
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the sign-in screen is gone")
        XCTAssertTrue(button.isEnabled, "the sign-in cannot be tried again")
        XCTAssertFalse(app.staticTexts["Der Anmeldedienst ist gerade nicht erreichbar."].exists, "cancelling shows an error")
        attach(app, "browser-sign-in-cancelled")
        openPage(from: button)
    }

    func testAWrongPasswordStaysOnThePageAndTheRightOneSignsIn() throws {
        let app = try openSignInPage()
        try signIn(password: "falsch")
        XCTAssertTrue(sheet.staticTexts["Name oder Passwort ist falsch."].waitForExistence(timeout: 20), "no word about the wrong password")
        try signIn(password: XCTUnwrap(env["IPHONEBLOG_OAUTH_PASSWORD"]))
        expectOne(app)
    }

    // MARK: - Steps

    private var nameField: XCUIElement { sheet.webViews.textFields.firstMatch }

    /// The app signed out, #one's "Anmelden", and the account service's page in the system's sheet.
    private func openSignInPage() throws -> XCUIApplication {
        let server = try XCTUnwrap(env["IPHONEBLOG_OAUTH_HOMESERVER"])
        let signedOut = ["IPHONEBLOG_SIGNED_OUT": "1", "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_HOMESERVER": server,
                         "IPHONEBLOG_ONE_ALIAS": "#one:localhost", "IPHONEBLOG_BLOG_ALIAS": "#blog:localhost",
                         "IPHONEBLOG_CHANNEL_ALIAS": "#allgemein:localhost", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
                         // On a Mac with beta's gate token the debug build signs in in a web view of its
                         // own (TestGate); without the way to the token it takes the system's sheet.
                         "SIMULATOR_HOST_HOME": "/var/empty"]
        let app = TestApp.launch(signedOut, member: false, fresh: true)
        // The next test starts without this member's session.
        addTeardownBlock { @MainActor in
            TestApp.launch(signedOut, member: false, fresh: true)
            SharedApp.drop()
        }
        let entry = app.buttons["one.signIn"]
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "no sign-in in #one")
        entry.tap()
        let button = app.buttons["signIn.blog"]
        XCTAssertTrue(button.waitForExistence(timeout: 20), "the app does not offer the sign-in in the browser")
        openPage(from: button)
        return app
    }

    /// iOS asks first whether the app may use the site to sign in; then the page shows.
    private func openPage(from button: XCUIElement) {
        button.tap()
        let goOn = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Continue", "Fortfahren"])).firstMatch
        XCTAssertTrue(goOn.waitForExistence(timeout: 30), "iOS did not ask about the sign-in")
        goOn.tap()
        XCTAssertTrue(nameField.waitForExistence(timeout: 40), "the sign-in page did not open")
    }

    private func signIn(password: String) throws {
        type(try XCTUnwrap(env["IPHONEBLOG_OAUTH_USER"]), into: nameField)
        type(password, into: sheet.webViews.secureTextFields.firstMatch)
        attach(sheet, "browser-sign-in-page")
        // Return sends the form, as on a phone; the page's button can lie under the keyboard.
        sheet.webViews.secureTextFields.firstMatch.typeText("\n")
    }

    private func type(_ text: String, into field: XCUIElement) {
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 where !focused.evaluate(with: field) {
            field.tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 3)
        }
        XCTAssertTrue(focused.evaluate(with: field), "the page's field does not take the keyboard")
        field.typeText(text)
    }

    private func expectOne(_ app: XCUIApplication) {
        let opened = app.buttons["one.threads"].waitForExistence(timeout: 90)
        attach(app, "browser-sign-in-after")
        XCTAssertTrue(opened, "#one did not open after the sign-in")
        XCTAssertTrue(app.tabBars.buttons["Für dich"].exists, "no member tabs")
    }
}
