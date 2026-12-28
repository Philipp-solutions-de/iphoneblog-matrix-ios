import XCTest

/// Core paths of the release gate that had no test of their own (#643): each short, on its own
/// data from the local test homeserver.
final class CorePathsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    private func aliases() -> [String: String] {
        ["IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
         "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "", "IPHONEBLOG_NO_PUSH_PROMPT": "1"]
    }

    /// The app without a session, so the next test starts as it would.
    private func signOutTheApp() {
        let out = TestApp.launch(["IPHONEBLOG_SIGNED_OUT": "1"], member: false, fresh: true)
        XCTAssertTrue(out.buttons["one.signIn"].waitForExistence(timeout: 30) || out.tabBars.firstMatch.exists,
                      "the signed-out app did not start")
        out.terminate()
    }

    /// Types into a field once it has the keyboard. Why more than one tap: in the first local run
    /// (28 Dec) the screen recording shows the sign-in sheet moving up by about 18 points when iOS's
    /// "Passwords" bar appears above the keyboard, a moment after the first letters of the name.
    /// The tap on the password field fell into that move and hit the gap between the fields; the
    /// name field kept the keyboard. Nothing lay over the field and the view was not rebuilt. A
    /// person taps where the field is once it has moved, so this is the test's timing, not the
    /// app's. The form shows only on servers without the blog sign-in (test servers); the App
    /// Store app signs in in the browser.
    private func type(_ text: String, into field: XCUIElement) {
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 where !focused.evaluate(with: field) {
            field.tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 3)
        }
        XCTAssertTrue(focused.evaluate(with: field), "\(field.identifier) does not take the keyboard")
        field.typeText(text)
    }

    /// A new member signs in through the form, with name and password typed in, and #one opens.
    func testASignInThroughTheFormWithNameAndPassword() throws {
        if UIDevice.current.userInterfaceIdiom == .pad { throw XCTSkip("the iPhone's #one tab has the form's entry") }
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"] else { throw XCTSkip("no test homeserver configured") }
        let tester = try TestServer.signIn(1), admin = try TestServer.signIn(0)
        defer { tester.signOut(); admin.signOut() }
        let name = "formular\(Int.random(in: 100_000..<999_999))", password = UUID().uuidString
        try admin.createUser(name, password: password, displayName: "Formular")
        let member = try TestServer.signIn(user: name, password: password)
        for room in [try tester.resolve(try XCTUnwrap(env["IPHONEBLOG_ONE_ALIAS"])), try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])] {
            try tester.invite(member.userID, to: room)
            try member.join(room)
        }
        member.signOut()
        signOutTheApp()
        addTeardownBlock { @MainActor in self.signOutTheApp() }

        let app = TestApp.launch(aliases().merging(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1", "IPHONEBLOG_HOMESERVER": server]) { $1 },
                                 member: false, fresh: true)
        let signIn = app.buttons["one.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30), "no sign-in")
        signIn.tap()
        let user = app.textFields["signIn.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 20), "no sign-in form")
        type(name, into: user)
        type(password, into: app.secureTextFields["signIn.password"])
        attach(app, "sign-in-form-filled")
        app.buttons["signIn.submit"].tap()
        let opened = app.buttons["one.threads"].waitForExistence(timeout: 90)
        attach(app, "sign-in-form-after")
        XCTAssertTrue(opened, "#one did not open for the new member")
        XCTAssertTrue(app.tabBars.buttons["Für dich"].exists, "no member tabs")
        attach(app, "sign-in-form")
    }

    /// A member writes a plain reply in a thread; it shows there and reaches the server in the thread.
    func testATextReplyInAThreadReachesTheServer() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Antwortthread \(stamp)", in: room)
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        let composer = app.textViews["Antworten…"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "the thread did not open")
        composer.tap()
        composer.typeText("Einfach geantwortet \(stamp)")
        app.buttons["room-send_button"].tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Einfach geantwortet \(stamp)")).firstMatch
            .waitForExistence(timeout: 10), "the reply does not show in the thread")
        let content = try XCTUnwrap(try me.message(in: room, containing: "Einfach geantwortet \(stamp)"), "the reply is not on the server")
        let relation = content["m.relates_to"] as? [String: Any]
        XCTAssertEqual(relation?["rel_type"] as? String, "m.thread", "the reply is not in a thread")
        XCTAssertEqual(relation?["event_id"] as? String, root, "the reply is in another thread")
        attach(app, "thread-text-reply")
    }

    /// A member reports another member's comment under an article; the report reaches the server.
    func testReportACommentUnderAnArticle() throws {
        let other = try TestServer.signIn(2), admin = try TestServer.signIn(0)
        defer { other.signOut(); admin.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try other.join(room) // the Blog room is public; the second person is not in it yet
        let stamp = "Kommentarmeldung \(Int(Date().timeIntervalSince1970))"
        let root = try other.send("Meldediskussion \(stamp)", in: room)
        try other.send(stamp, in: room, thread: root)
        let app = TestApp.launch(["IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1", "IPHONEBLOG_BLOG_API": "\(fixture)/api",
                                  "IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_DISCUSSION": root])
        XCTAssertTrue(app.staticTexts["discussion.header"].waitForExistence(timeout: 60), "the discussion did not open")
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "no composer")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", stamp)).firstMatch.waitForExistence(timeout: 30),
                      "the comment to report is not there")
        sleep(2)
        // The newest comment sits just above the composer (rows report no frame), as in ReportUITests.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48)).press(forDuration: 1.2)
        let report = app.buttons["Melden"]
        XCTAssertTrue(report.waitForExistence(timeout: 15), "no Melden in another member's comment menu")
        report.tap()
        let send = app.buttons["report.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), "the report sheet did not open")
        app.buttons["Beleidigung oder Belästigung"].tap()
        let note = app.textFields["report.note"].exists ? app.textFields["report.note"] : app.textViews["report.note"]
        note.tap()
        note.typeText(stamp)
        send.tap()
        XCTAssertTrue(app.staticTexts["Danke. Die Moderation schaut es sich an."].waitForExistence(timeout: 20), "no thanks")
        var reasons: [String] = []
        for _ in 0..<10 where !reasons.contains(where: { $0.contains(stamp) }) {
            reasons = try admin.reportReasons().events
            if !reasons.contains(where: { $0.contains(stamp) }) { sleep(1) }
        }
        XCTAssertTrue(reasons.contains { $0.contains(stamp) }, "the server has no report of the comment")
        attach(app, "report-comment")
    }
}
