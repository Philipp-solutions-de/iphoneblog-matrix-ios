import XCTest

/// hub#54, "if the user has seen it, it's seen": the app and the web share one read state, this
/// account's read receipts and the server's counts. The web's half of this test
/// (chat-web dev/test-read-state.mjs) checks that the web sends exactly the receipt used here
/// ("read on the web": m.read, thread_id = the root, on the thread's newest event) and that the
/// receipt the app sends shows read on the web. scripts/cross-client-read.sh runs both halves
/// against one local Synapse.
final class CrossClientReadUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
    }

    /// A reply in my thread, read on the web: Für dich, its badge and the app icon show it read in
    /// the app, without the app ever opening the thread.
    func testAThreadReadOnTheWebShowsReadInTheApp() throws {
        let (me, other) = try (TestServer.signIn(1), TestServer.signIn(2))
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try me.send("Querlesen Frage \(stamp)", in: room)
        // The room read up to my question, as the room screen leaves it.
        try me.readReceipt(root, in: room, thread: "main")

        // With a mention: Für dich lists notifications only (ios#413), and a thread I am in is not one by itself.
        let reply = try other.send("Querlesen Antwort \(stamp)", in: room, mention: me.userID, thread: root)

        let app = launch()
        // The thread's own row: once the thread is read, #Allgemein's room row may show the
        // same reply as its newest line.
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@",
                                                   "Querlesen Antwort \(stamp)")).firstMatch
        XCTAssertTrue(reveal(row, timeout: 120), "the thread is not in Für dich, not even under \"Gelesen\"")
        XCTAssertTrue(row.label.contains("ungelesen"), "the new reply is not unread to start with: \(row.label)")
        let unread = try XCTUnwrap(waitForBadges(app) { $0.forYou > 0 }, "Für dich's badge does not count the reply")

        // Read on the web: the web's thread receipt (dev/test-read-state.mjs, step 2).
        try me.readReceipt(reply, in: room, thread: root)
        app.tabBars.buttons["Ich"].tap()
        app.tabBars.buttons["Für dich"].tap()
        XCTAssertTrue(waitUntilRead(row), "a thread read on the web is still unread in Für dich")
        XCTAssertNotNil(waitForBadges(app) { $0.forYou < unread.forYou }, "Für dich's badge still counts it")
        // The icon follows (ios#413: the icon is Für dich's number).
        XCTAssertNotNil(waitForBadges(app) { $0.icon == $0.forYou }, "the icon differs from Für dich's badge")
        SharedApp.drop()
    }

    /// The other way round: a thread read in the app leaves the receipt the web reads.
    func testAThreadReadInTheAppIsReadForTheWeb() throws {
        let (me, other) = try (TestServer.signIn(1), TestServer.signIn(2))
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try me.send("Querlesen App \(stamp)", in: room)
        try me.readReceipt(root, in: room, thread: "main")
        let reply = try other.send("Querlesen App Antwort \(stamp)", in: room, mention: me.userID, thread: root)

        let app = launch()
        let row = self.row(app, "Querlesen App \(stamp)")
        XCTAssertTrue(row.waitForExistence(timeout: 120), "the thread is not in Für dich")
        XCTAssertTrue(row.label.contains("ungelesen"), "the new reply is not unread to start with")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 30), "the thread did not open")
        var covered = false
        for _ in 0..<20 where !covered {
            covered = (try? me.receiptsCover(reply, in: room, thread: root)) ?? false
            if !covered { sleep(1) }
        }
        XCTAssertTrue(covered, "no thread receipt of this account covers the reply: the web shows it unread")
        app.tabBars.buttons["Für dich"].tap()
        SharedApp.drop()
    }

    // MARK: - Helpers

    private struct Badges { let forYou: Int; let icon: Int }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "mentions", "IPHONEBLOG_EXPOSE_BADGES": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in")
        return app
    }

    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Für dich's badge and the icon (MainView's debug.badges, "foryou=N icon=N") once `ok` holds, 30 s at most.
    private func waitForBadges(_ app: XCUIApplication, _ ok: (Badges) -> Bool) -> Badges? {
        for _ in 0..<30 {
            let label = app.descendants(matching: .any)["debug.badges"].label
            let numbers = label.split(separator: " ").compactMap { $0.split(separator: "=").last.flatMap { Int($0) } }
            if numbers.count == 2 {
                let badges = Badges(forYou: numbers[0], icon: numbers[1])
                if ok(badges) { return badges }
            }
            sleep(1)
        }
        return nil
    }

    /// The row, under "Neu" or, folded, under "Gelesen".
    private func reveal(_ row: XCUIElement, timeout: TimeInterval) -> Bool {
        if row.waitForExistence(timeout: timeout / 2) { return true }
        let fold = XCUIApplication().buttons["foryou.readToggle"]
        if fold.exists { fold.tap() }
        return row.waitForExistence(timeout: timeout / 2)
    }

    /// Read: the row shows without "ungelesen", or, read, the thread has left "Alles" (Für dich
    /// lists a thread there only while it has new replies).
    private func waitUntilRead(_ row: XCUIElement, timeout: TimeInterval = 30) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if !row.exists || !row.label.contains("ungelesen") { return true }
            sleep(1)
        }
        return false
    }
}
