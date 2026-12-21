import XCTest

/// A message the server refused can be sent again from its long-press menu (#530): our rows have
/// no bubble for Element X's failure alert, so the menu carries "Erneut versuchen" and "Nachricht
/// entfernen". The app's Matrix requests go through the blog fixture server
/// (IPHONEBLOG_MATRIX_HTTP_PROXY), whose gate refuses sent messages with 403 while it is "fail".
final class FailedSendUITests: XCTestCase {

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() { continueAfterFailure = false }

    override func tearDown() { try? gate("open") }

    /// Refused, then "Erneut versuchen" in the menu sends it again, and it reaches the server.
    /// In a thread of its own: a refused send holds up the room's send queue until it is retried.
    func testARefusedMessageIsSentAgainFromItsMenu() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Sendefehler \(stamp)", in: room)

        try gate("open")
        // Fresh: the proxy is set when the app builds its client.
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
                                  "IPHONEBLOG_MATRIX_HTTP_PROXY": fixture], fresh: true)
        let composer = app.textViews["Antworten…"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "the thread did not open")
        XCTAssertTrue(text(app, "Sendefehler \(stamp)").waitForExistence(timeout: 30), "the thread's root is missing")
        sleep(2)

        try gate("fail")
        composer.tap()
        composer.typeText("Abgelehnt \(stamp)")
        app.buttons["room-send_button"].tap()
        let sent = text(app, "Abgelehnt \(stamp)")
        XCTAssertTrue(sent.waitForExistence(timeout: 15), "the message does not show after sending")
        var refused = 0
        for _ in 0..<15 where refused == 0 {
            refused = try gate("fail")["refused"] as? Int ?? 0
            if refused == 0 { sleep(1) }
        }
        XCTAssertGreaterThan(refused, 0, "the gate refused nothing: the send did not go through it")
        sleep(2)
        attach(app, "failed-send-refused")

        // The newest row, just above the composer.
        let field = app.textViews.matching(NSPredicate(format: "label IN %@", ["Antworten…", "Im Thread antworten"])).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the thread's composer went away")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: field.frame.minX + field.frame.width * 0.3, dy: field.frame.minY - 48))
            .press(forDuration: 1.2)
        let retry = app.buttons["Erneut versuchen"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20), "no \"Erneut versuchen\" in the refused message's menu")
        XCTAssertTrue(app.buttons["Nachricht entfernen"].exists, "no \"Nachricht entfernen\" in the refused message's menu")
        attach(app, "failed-send-menu")

        try gate("open")
        retry.tap()
        XCTAssertNotNil(try me.message(in: room, containing: "Abgelehnt \(stamp)"), "the retried message did not reach the server")
        XCTAssertGreaterThan(try gate("open")["passed"] as? Int ?? 0, 0, "the retry did not go through the gate")
        XCTAssertTrue(sent.exists, "the message went away after the retry")
    }

    // MARK: - Helpers

    /// Sets the fixture proxy's gate for sent messages and returns its counts.
    @discardableResult
    private func gate(_ mode: String) throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: "\(fixture)/matrix-gate?mode=\(mode)"))
        let done = DispatchSemaphore(value: 0)
        var answer: Data?
        URLSession.shared.dataTask(with: url) { data, _, _ in answer = data; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 10)
        let data = try XCTUnwrap(answer, "the fixture server did not answer /matrix-gate")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
    }
}
