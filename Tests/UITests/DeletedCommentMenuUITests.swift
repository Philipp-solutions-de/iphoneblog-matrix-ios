import XCTest

/// A deleted (redacted) comment has no long-press menu (#475). Its menu has no actions, and the
/// sheet used to open empty anyway.
final class DeletedCommentMenuUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    func testLongPressingADeletedCommentOpensNoSheet() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Kommentarthread \(stamp)", in: room)
        try me.send("Bleibt \(stamp)", in: room, thread: root)
        try me.send("Wird gelöscht \(stamp)", in: room, thread: root)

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
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Bleibt \(stamp)")).firstMatch
            .waitForExistence(timeout: 30), "the thread's reply is missing")
        // Deleted from its own menu, as a member does: a deletion through the API strips the
        // reply's thread relation, and the thread then no longer shows it at all.
        let reply = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Wird gelöscht \(stamp)")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "the reply to delete is missing")
        sleep(2)
        // The newest reply sits just above the composer (its text view has no frame of its own).
        let newest = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48))
        newest.press(forDuration: 1.2)
        let remove = app.buttons["Nachricht entfernen"]
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "no Nachricht entfernen in the own reply's menu")
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Entfernen")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no confirmation")
        confirm.tap()
        // Its text goes and "Nachricht entfernt" takes its place (the placeholder is not always
        // in the accessibility tree, so the text's going is what is waited for).
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: reply)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 30), .completed, "the deleted comment still shows its text")
        let deleted = XCTAttachment(screenshot: app.screenshot()); deleted.name = "deleted"; deleted.lifetime = .keepAlways; add(deleted)
        sleep(2)

        // The deleted comment takes the reply's place.
        newest.press(forDuration: 1.2)
        sleep(2)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "after long-press"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertFalse(app.otherElements["room-timeline_item_action_menu"].exists, "a menu opened for the deleted comment")
        // An empty sheet has no menu to find: it covers the composer, which then cannot be reached.
        XCTAssertTrue(composer.isHittable, "a sheet opened over the thread after long-pressing the deleted comment")
    }
}
