import XCTest

/// #356: the app shows user IDs without the server part (＠name, not ＠name:server): under the
/// own name on Ich, in a profile and in the composer's ＠ list.
final class ShownUserIDUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String]) -> XCUIApplication {
        let app = TestApp.launch(extra)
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

    /// hub#138: someone without a display name types.
    func testTypingLineShowsNoServerPart() throws {
        let other = try TestServer.signIn(2)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        // Also after a failure: the server does not tell of someone twice, so the next try saw no line.
        defer { try? other.setTyping(false, in: room); other.signOut() }
        let name = try other.displayName()
        try other.setDisplayName("", andWaitIn: room)
        addTeardownBlock { try? TestServer.signIn(2).setDisplayName(name ?? "") }
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        let stamp = "Gleich mehr \(Int(Date().timeIntervalSince1970))"
        _ = try other.send(stamp, in: room)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        let last = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", stamp)).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 120), "message not shown")
        try other.setTyping(true, in: room)
        let line = texts(app, containing: "schreibt…").firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 30), "no typing line")
        sleep(1)
        shot(app, "Tippzeile")
        XCTAssertEqual(line.label, "@\(localpart) schreibt…")
        XCTAssertFalse(texts(app, containing: other.userID).firstMatch.exists, "a label shows \(other.userID)")
    }
}
