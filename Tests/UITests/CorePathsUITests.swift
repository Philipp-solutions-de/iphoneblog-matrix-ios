import XCTest

/// Core paths of the release gate that had no test of their own (#643): each short, on its own
/// data from the local test homeserver.
final class CorePathsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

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
