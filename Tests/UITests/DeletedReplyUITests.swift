import XCTest

/// A reply deleted in a thread stays deleted when the thread is opened again (phlp, #bugs
/// 2026-12-04: "Achte mal auf den Post den ich lösche und was passiert wenn ich den Thread nach dem
/// löschen erneut öffne"). The app's book of sent replies kept it, and showed its text again.
final class DeletedReplyUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        TestServer.startWithAllRead()
    }

    func testADeletedReplyDoesNotComeBack() throws { try deleteAndReopen(otherThreads: 0) }

    /// With more threads in memory the Matrix SDK can give the deletion to the wrong one (#577).
    func testADeletedReplyDoesNotComeBackBesideOtherThreads() throws { try deleteAndReopen(otherThreads: 5) }

    private func deleteAndReopen(otherThreads: Int) throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Löschthread \(stamp)", in: room)
        try me.send("Erste Antwort \(stamp)", in: room, thread: root)
        for other in 0..<otherThreads {
            let otherRoot = try me.send("Nebenthread \(other) \(stamp)", in: room)
            try me.send("Nebenantwort \(other) \(stamp)", in: room, thread: otherRoot)
        }

        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ])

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
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48)).press(forDuration: 1.2)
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
        // Below the other threads, which have newer replies.
        for _ in 0..<6 where !row.waitForExistence(timeout: 5) || !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in Threads")
        row.tap()
        XCTAssertTrue(app.textViews["Antworten…"].firstMatch.waitForExistence(timeout: 30), "the thread did not open again")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Erste Antwort \(stamp)")).firstMatch
            .waitForExistence(timeout: 30), "the reopened thread shows no replies")
        assertStays(for: 3, "the deleted reply came back when the thread was opened again") {
            !app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Löschtest \(stamp)")).firstMatch.exists
        }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "reopened"; shot.lifetime = .keepAlways; add(shot)
    }
}
