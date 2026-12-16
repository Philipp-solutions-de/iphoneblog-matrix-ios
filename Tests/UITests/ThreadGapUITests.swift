import XCTest

/// ios#337: a thread stayed "1 neu" in Für dich for good. Its newest reply came in while the app
/// was away, the reader opened the thread, and the thread view ended one reply early: the reply
/// never showed, so no receipt reached it. The view must show the thread's newest reply after a
/// gap in the sync, and reading it must reach the server.
final class ThreadGapUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    func testAReplyFromWhileAwayShowsInTheThreadAndGetsRead() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let label = "Lücke \(Int.random(in: 10000...99999))"
        let root = try me.send(label, in: room)
        try anna.send("Erste Antwort", in: room, mention: me.userID, thread: root)

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "foryou",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        let forYou = app.tabBars.buttons["Für dich"]
        XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
        forYou.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich")

        // Read once, so the app holds the thread as it was.
        row.tap()
        let header = app.descendants(matching: .any)["thread.header"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread")
        XCTAssertTrue(text(app, "Erste Antwort").waitForExistence(timeout: 20), "the first reply is not in the thread")
        sleep(3)
        app.tapBack()
        XCTAssertTrue(header.waitForNonExistence(timeout: 10), "the thread did not close")

        // Away; the room moves on by more than a sync's worth, the newest reply in the middle.
        XCUIDevice.shared.press(.home)
        sleep(20)
        for n in 1...25 { try anna.send("Raum \(label) \(n)", in: room) }
        let marker = "Neueste Antwort \(Int.random(in: 10000...99999))"
        // It names the tester: Für dich lists notifications only (ios#413).
        let newest = try anna.send(marker, in: room, mention: me.userID, thread: root)
        for n in 26...35 { try anna.send("Raum \(label) \(n)", in: room) }
        sleep(2)
        app.activate()

        XCTAssertTrue(forYou.waitForExistence(timeout: 30), "no tab bar after coming back")
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread left Für dich")
        row.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 30), "Für dich opened no thread after coming back")
        let reply = text(app, marker)
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the thread view lacks its newest reply (ios#337)")
        // The thread, not the room around it: none of the room's messages in the view.
        XCTAssertFalse(text(app, "Raum \(label) 35").exists, "the thread view shows the room's messages")
        XCTAssertTrue(header.exists, "the thread view went away")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "thread-after-gap"
        shot.lifetime = .keepAlways
        add(shot)
        // Shown at the end, so read: the receipt reaches the server.
        var covered = false
        for _ in 0..<15 where !covered {
            covered = (try? me.receiptsCover(newest, in: room, thread: root)) ?? false
            if !covered { sleep(2) }
        }
        XCTAssertTrue(covered, "the newest reply was shown but not marked read")
    }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }
}
