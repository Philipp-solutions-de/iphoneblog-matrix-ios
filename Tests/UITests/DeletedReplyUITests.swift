import XCTest

/// A reply deleted in a thread stays deleted when the thread is opened again (phlp, #bugs
/// 2026-12-04: "Achte mal auf den Post den ich lösche und was passiert wenn ich den Thread nach dem
/// löschen erneut öffne"). The app's book of sent replies kept it, and showed its text again.
final class DeletedReplyUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    func testADeletedReplyDoesNotComeBack() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Löschthread \(stamp)", in: room)
        try me.send("Erste Antwort \(stamp)", in: room, thread: root)

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)

        let composer = app.textViews["Antworten…"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "the thread did not open")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Erste Antwort \(stamp)")).firstMatch
            .waitForExistence(timeout: 30), "the thread's reply is missing")
        composer.tap()
        composer.typeText("Löschtest \(stamp)")
        app.buttons["room-send_button"].tap()
        let sent = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Löschtest \(stamp)")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 30), "the reply did not show")
        sleep(2)

        // Delete it: the newest message sits just above the composer.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 24)).press(forDuration: 1.2)
        let remove = app.buttons["Nachricht entfernen"]
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "no Nachricht entfernen in the own reply's menu")
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Entfernen")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no confirmation")
        confirm.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sent)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 20), .completed, "the deleted reply still shows its text")

        // Leave the thread and open it again, in the same run of the app.
        // Back to #one's hub, whose Threads row opens the list: the "one" tab, since a room has no
        // navigation bar to go back by (2026-12-07).
        let threads = app.buttons["one.threads"]
        for _ in 0..<2 where !threads.waitForExistence(timeout: 5) { app.tabBars.buttons["one"].tap() }
        XCTAssertTrue(threads.waitForExistence(timeout: 30), "no Threads row to open the thread again")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Löschthread \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in Threads")
        row.tap()
        XCTAssertTrue(app.textViews["Antworten…"].firstMatch.waitForExistence(timeout: 30), "the thread did not open again")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Erste Antwort \(stamp)")).firstMatch
            .waitForExistence(timeout: 30), "the reopened thread shows no replies")
        sleep(3)
        XCTAssertFalse(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Löschtest \(stamp)")).firstMatch.exists,
                       "the deleted reply came back when the thread was opened again")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "reopened"; shot.lifetime = .keepAlways; add(shot)
    }
}
