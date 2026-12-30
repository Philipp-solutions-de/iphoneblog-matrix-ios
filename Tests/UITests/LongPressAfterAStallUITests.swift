import XCTest

/// A long press on a message opens its menu, also when the app stood still just after the finger
/// touched it (ios#681): the text view's own long presses were due at the same time and stopped ours.
final class LongPressAfterAStallUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTheMenuOpensAfterTheAppStoodStill() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = "Haltetest \(Int(Date().timeIntervalSince1970))"
        _ = try me.send("Lange auf diese Nachricht drücken, \(stamp)", in: room)
        let start = ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room]
        let app = TestApp.launch(start, fresh: true)
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "channel did not open")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", stamp)).firstMatch.waitForExistence(timeout: 30),
                      "the message did not arrive")
        sleep(2)
        let process = try pid(app)
        let edit = app.buttons["Bearbeiten"]
        // XCTest puts the finger down 0.3 to 0.5 s after the call, and ours needs 0.25 s from there:
        // several moments, so that some of them lie in between. The finger stays for 1 s after each.
        for stop in [0.4, 0.45, 0.5, 0.55, 0.6, 0.65] {
            let place = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48))
            let runs = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: stop)
                kill(process, SIGSTOP)
                Thread.sleep(forTimeInterval: 0.4)
                kill(process, SIGCONT)
                runs.signal()
            }
            place.press(forDuration: 2)
            runs.wait()
            XCTAssertTrue(edit.waitForExistence(timeout: 5), "no menu; the app stood still \(stop) s after the press was asked for")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            XCTAssertTrue(edit.waitForNonExistence(timeout: 10), "the menu stays")
            sleep(1)
        }
    }

    /// XCUIApplication has no public one; its description begins with it.
    private func pid(_ app: XCUIApplication) throws -> pid_t {
        let text = app.debugDescription
        let found = try XCTUnwrap(text.range(of: "pid: [0-9]+", options: .regularExpression), "no pid")
        return try XCTUnwrap(pid_t(text[found].dropFirst(5)))
    }
}
