import XCTest

/// The header of a #one thread (Philip, 2026-11-18, option 2): the starter's picture,
/// "Thread von <Name>", "#<Raum>"; a tap opens the room at the thread's root.
final class ThreadHeaderUITests: XCTestCase {
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testHeaderNamesStarterAndRoomAndOpensTheRoom() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Kopfzeile Wurzel \(stamp)", in: room)
        _ = try other.send("Kopfzeile Antwort \(stamp)", in: room, thread: root)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        let header = app.descendants(matching: .any)["thread.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 120), "no thread header")
        let named = NSPredicate(format: "label CONTAINS 'Thread von Anna K.' AND label CONTAINS '#Allgemein'")
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: named, evaluatedWith: header)], timeout: 20) == .completed,
                      "header reads \"\(header.label)\"")
        sleep(2) // the starter's picture loads
        save(app, "thread-header")

        // On the picture; a tap on the title line opens the room too (ThreadNameUITests, #392).
        header.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 14, dy: 0)).tap()
        XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 30), "the tap did not open the room")
        XCTAssertFalse(app.descendants(matching: .any)["thread.header"].exists, "still in the thread")
    }

    private func launch(_ extra: [String: String], arguments: [String] = []) -> XCUIApplication {
        let app = TestApp.launch(extra, arguments: TestApp.german + arguments)
        return app
    }

    /// With TEST_RUNNER_IPHONEBLOG_SHOTS=1, a PNG in the runner's tmp folder iphoneblog-shots/,
    /// named after the simulator's appearance.
    private func save(_ app: XCUIApplication, _ name: String) {
        guard env["IPHONEBLOG_SHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphoneblog-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let style = env["IPHONEBLOG_SHOT_STYLE"] ?? "light"
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name)-\(style).png"))
    }
}
