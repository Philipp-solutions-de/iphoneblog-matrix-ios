// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import XCTest

/// Threads on our own views (tab "two"): the "Threads" row above the room opens the list, a tap
/// there opens the thread with its start post on top; "Für dich" opens the same thread on our
/// views when Ich › Chat-Ansicht is on "Eigen". Each test writes its own thread just before.
final class TwoThreadsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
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
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// A thread I started, with a reply from Anna: mine, so it is in the list and in Für dich.
    private func makeThread(_ label: String) throws -> (root: String, text: String, reply: String) {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 10000...99999)
        let text = "\(label) \(stamp)", reply = "Antwort von Anna \(stamp)"
        let root = try me.send(text, in: room)
        // A mention: Für dich lists notifications only (ios#413).
        try anna.send(reply, in: room, mention: me.userID, thread: root)
        return (root, text, reply)
    }

    private func labelled(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The thread screen of "two": the start post above the reply, our composer below.
    private func assertThreadOpen(_ app: XCUIApplication, root: String, reply: String, _ how: String, in tab: String = "two") {
        XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "\(how): the thread did not open in \(tab)")
        let timeline = app.collectionViews["two.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 30), "\(how): no thread timeline")
        let rootText = timeline.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", root)).firstMatch
        let replyText = timeline.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", reply)).firstMatch
        XCTAssertTrue(replyText.waitForExistence(timeout: 30), "\(how): the reply is missing")
        XCTAssertTrue(rootText.waitForExistence(timeout: 30), "\(how): the start post is missing")
        XCTAssertLessThan(rootText.frame.minY, replyText.frame.minY, "\(how): the start post is not above the reply")
        XCTAssertTrue(app.descendants(matching: .any)["two.composer"].firstMatch.exists, "\(how): no composer")
    }

    func testThreadsListInTwoOpensTheThread() throws {
        let thread = try makeThread("Thread aus der Liste")
        let app = try launch(["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? ""])
        let tab = app.tabBars.buttons["two"]
        XCTAssertTrue(tab.waitForExistence(timeout: 120), "no tab two")
        tab.tap()
        let entry = app.descendants(matching: .any)["threads-entry"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "no Threads row in two")
        entry.tap()
        // Newest activity first: the thread just written is on top.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", thread.text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in two's list")
        XCTAssertTrue(row.label.contains("1 Antwort"), "the row shows the wrong count: \(row.label)")
        attach(app, "two-threads-list")
        row.tap()
        assertThreadOpen(app, root: thread.text, reply: thread.reply, "from the list")
        attach(app, "two-thread-from-list")
    }

    func testFuerDichOpensTheThreadInTwo() throws {
        let thread = try makeThread("Thread aus Für dich")
        let app = try launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_CHAT_VIEWS": "own"])
        let forYou = app.tabBars.buttons["Für dich"]
        XCTAssertTrue(forYou.waitForExistence(timeout: 120), "not signed in")
        forYou.tap()
        // Für dich is an inbox (design A2, 2026-12-06): read entries fold under "Gelesen".
        let fold = app.buttons["foryou.readToggle"]
        if fold.waitForExistence(timeout: 30) { fold.tap() }
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", thread.text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich")
        row.tap()
        // On top of "Für dich", so back returns there; on our views, as Ich › Chat-Ansicht says.
        assertThreadOpen(app, root: thread.text, reply: thread.reply, "from Für dich", in: "Für dich")
        attach(app, "two-thread-from-fuer-dich")
    }

    /// The same thread in "one" and in "two", for the side-by-side look (attachments only).
    func testSameThreadInOneAndTwo() throws {
        let thread = try makeThread("Derselbe Thread")
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        for tab in ["chat", "two"] {
            let app = try launch(["IPHONEBLOG_START_TAB": tab, "IPHONEBLOG_START_THREAD": "\(room)|\(thread.root)"])
            XCTAssertTrue(labelled(app, thread.reply).waitForExistence(timeout: 120), "\(tab): the thread did not open")
            sleep(3) // avatars and names settle
            attach(app, "thread-in-\(tab == "chat" ? "one" : "two")")
            app.terminate()
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

#endif
