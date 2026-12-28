import XCTest

/// The green dot (hub#237) against the chat server's own rules, no stand-in between: the app on one side,
/// another member's client on the other. A local run only; without IPHONEBLOG_TEST_DM_PASSWORD, the
/// password of the accounts dm1, dm2 …, it skips. On that server dm16 is in #one and has no dot.
final class ActivePeopleServerUITests: DirectMessagesTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func person(_ number: Int) throws -> TestServer {
        guard let password = env["IPHONEBLOG_TEST_DM_PASSWORD"], !password.isEmpty else { throw XCTSkip("no server with the green dot") }
        let server = try TestServer.signIn(user: "dm\(number)", password: password)
        addTeardownBlock { @MainActor in
            XCUIApplication().terminate()
            try? server.leaveActive()
            server.signOut()
        }
        return server
    }

    private func launch(_ number: Int, _ extra: [String: String]) -> XCUIApplication {
        TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_ACTIVE_EVERY": "2", "IPHONEBLOG_DEV_USER": "dm\(number)",
                        "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_DM_PASSWORD"] ?? ""].merging(extra) { $1 }, arguments: TestApp.german, fresh: true)
    }

    /// Each sees the other come and go, and the switch hides one without blinding them.
    func testEachSeesTheOther() throws {
        let me = try person(9), other = try person(10)
        var app = launch(9, ["IPHONEBLOG_START_PROFILE": other.userID])
        XCTAssertTrue(app.buttons["profile.block"].waitForExistence(timeout: 120), "the profile did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { (try? other.activePeople())?.contains(me.userID) == true }, "nobody sees that the app is in use")
        let line = find(app, "profile.active")
        XCTAssertFalse(line.exists)
        XCTAssertTrue(try other.activePeople(isActive: true).contains(other.userID))
        XCTAssertTrue(line.waitForExistence(timeout: 20), "the app does not see the other one")
        attach(app, "active-server-card")
        try other.leaveActive()
        XCTAssertTrue(waitUntil(timeout: 20) { !line.exists }, "the other one has left, and the dot stays")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitUntil(timeout: 20) { (try? other.activePeople())?.contains(me.userID) == false }, "active with the app behind")

        // Switched off: the others see nothing, the account still sees them.
        app = launch(9, ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        XCTAssertTrue(waitUntil(timeout: 60) { (try? other.activePeople())?.contains(me.userID) == true }, "not active again")
        page.tap()
        let toggle = app.switches["me.showActive"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "no switch")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 20) { (try? other.activePeople())?.contains(me.userID) == false }, "off, and still seen")
        app = launch(9, ["IPHONEBLOG_START_PROFILE": other.userID])
        XCTAssertTrue(app.buttons["profile.block"].waitForExistence(timeout: 120), "the profile did not open")
        _ = try other.activePeople(isActive: true)
        XCTAssertTrue(find(app, "profile.active").waitForExistence(timeout: 30), "off, and blind for the others")
        XCTAssertFalse(try other.activePeople().contains(me.userID), "off, and seen after a new start")
    }

    /// #one's member whom the server's list leaves out: as if there were no dot, on both sides.
    func testAnAccountThatIsNotOnTheList() throws {
        let left = try person(16), other = try person(11)
        _ = try other.activePeople(isActive: true)
        var app = launch(16, ["IPHONEBLOG_START_PROFILE": other.userID])
        XCTAssertTrue(app.buttons["profile.block"].waitForExistence(timeout: 120), "the profile did not open")
        sleep(15)
        _ = try other.activePeople(isActive: true)
        sleep(5)
        XCTAssertFalse(find(app, "profile.active").exists, "it sees a dot")
        XCTAssertFalse(try other.activePeople().contains(left.userID), "it shows one")
        app = launch(16, ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        sleep(10)
        page.tap()
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 20), "the page did not open")
        XCTAssertFalse(app.switches["me.showActive"].exists, "a switch for something it does not have")
    }
}
