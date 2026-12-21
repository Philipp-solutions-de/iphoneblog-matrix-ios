import XCTest

/// A thread reply shows while it is sent, by the SDK's own local echo (ios#528): the app's own
/// pending rows are gone. The app's Matrix requests go through the blog fixture server as an HTTP
/// proxy (IPHONEBLOG_MATRIX_HTTP_PROXY), whose gate holds sent messages, so the test sees the reply
/// while the server has not taken it yet. A refused send shows nothing in our rows yet (#530);
/// the gate's "fail" is there for that test.
final class ThreadEchoUITests: XCTestCase {

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() { continueAfterFailure = false }

    override func tearDown() { try? gate("open") }

    /// Held at the server: a quote-reply shows within 2 s with its quote, stays while it is held,
    /// and reaches the server once the gate opens.
    func testAThreadReplyShowsWhileTheServerHoldsIt() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        try? other.join(room)
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Echothread \(stamp)", in: room)
        try other.send("Echozitat \(stamp)", in: room, thread: root)

        try gate("open")
        // Fresh: the proxy is set when the app builds its client.
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
                                  "IPHONEBLOG_MATRIX_HTTP_PROXY": fixture], fresh: true)
        let composer = app.textViews["Antworten…"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "the thread did not open")
        XCTAssertTrue(text(app, "Echozitat \(stamp)").waitForExistence(timeout: 30), "the thread's reply is missing")
        sleep(2)

        // 1 and 2: a quote-reply while the server holds every sent message.
        try gate("hold")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: composer.frame.minX + composer.frame.width * 0.3, dy: composer.frame.minY - 48))
            .press(forDuration: 1.2)
        let action = app.buttons["Mit Zitat antworten"]
        XCTAssertTrue(action.waitForExistence(timeout: 20), "no \"Mit Zitat antworten\" in the message's menu")
        action.tap()
        let field = app.textViews.matching(NSPredicate(format: "label IN %@", ["Antworten…", "Im Thread antworten"])).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the thread's composer went away")
        field.tap()
        field.typeText("Gehalten \(stamp)")
        app.buttons["room-send_button"].tap()
        let held = text(app, "Gehalten \(stamp)")
        XCTAssertTrue(held.waitForExistence(timeout: 2), "the reply does not show within 2 s while the server holds it")
        let quote = app.descendants(matching: .any).matching(identifier: "row-quote")
            .matching(NSPredicate(format: "label CONTAINS %@", "Echozitat \(stamp)")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 5), "the held quote-reply shows no quote")
        save(app, "thread-echo-held")
        sleep(3)
        XCTAssertGreaterThan(try gate("hold")["held"] as? Int ?? 0, 0, "the gate held no message: the reply did not go through it")
        XCTAssertNil(try me.message(in: room, containing: "Gehalten \(stamp)", seconds: 1), "the held reply is on the server already")
        XCTAssertTrue(held.exists, "the held reply went away while the server held it")
        try gate("open")
        XCTAssertNotNil(try me.message(in: room, containing: "Gehalten \(stamp)"), "the reply did not reach the server")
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

    private func save(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
