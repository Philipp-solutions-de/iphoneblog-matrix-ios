import XCTest

/// A thread's iPad card has no header: the way to its room and the thread menu stand in its top corner, over
/// the messages. "Zum ersten Neuen" and the floating date stand clear of them at every text size (ios#676).
/// The iPhone's thread has a header: there both stand where they always stood.
final class ThreadCornerUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    func testNothingCoversTheButtonAndTheDateAtTheLargestTextSize() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone's thread has a header")
        let app = try openThread(room: "Technik", arguments: Self.largest)
        let seen = try frames(app, "ipad-groesste-schrift")
        assertClear(seen)
        // The whole button can be tapped: its upper edge as well.
        let button = app.buttons["room.firstNew"]
        XCTAssertTrue(button.isHittable, "the button cannot be tapped: \(seen)")
        XCTAssertGreaterThanOrEqual(seen.button.height, 44)
    }

    /// At the normal size the place is the same for every name: in the middle, below the line of the menu's
    /// 44 points. So the date cannot jump between two places while the thread scrolls from one day to another.
    func testBothStandInOnePlaceForAShortAndALongRoomName() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone's thread has a header")
        for (name, room) in [("ipad-kurzer-name", "Technik"), ("ipad-langer-name", "Heimnetz, Technik und alles rund ums Haus")] {
            let seen = try frames(try openThread(room: room), name)
            assertClear(seen)
            XCTAssertEqual(seen.date.minY - seen.menu.maxY, 8, accuracy: 1, "\(name): \(seen)")
            XCTAssertEqual(seen.button.minY - seen.date.minY, 39, accuracy: 1, "\(name): \(seen)")
            XCTAssertEqual(seen.date.midX, seen.list.midX, accuracy: 1, "\(name): \(seen)")
        }
    }

    /// No corner there: at the normal size everything stands where it always stood, 13 and 52 points down.
    func testOnTheIPhoneNothingMoves() throws {
        try XCTSkipIf(RedDotsRig.isPad, "the iPad's cards have a corner")
        let seen = try frames(try openThread(room: "Technik"), "iphone")
        XCTAssertEqual(seen.date.minY - seen.list.minY, 13, accuracy: 0.5, "\(seen)")
        XCTAssertEqual(seen.button.minY - seen.list.minY, 52, accuracy: 0.5, "\(seen)")
        let large = try frames(try openThread(room: "Technik", arguments: Self.largest), "iphone-groesste-schrift")
        let both = large.date.intersection(large.button)
        XCTAssertTrue(both.isNull || both.height < 1, "the date lies under the button: \(large)")
    }

    // MARK: Helpers

    private struct Frames: CustomStringConvertible {
        var room = CGRect.null, menu = CGRect.null, button = CGRect.null, date = CGRect.null, list = CGRect.null
        var description: String { "room \(room), menu \(menu), button \(button), date \(date), list \(list)" }
    }

    /// A thread of which nobody can say where its new replies begin (as in ShortThreadUITests): it opens at
    /// its end, with "Zum ersten Neuen". The member is new, so its rooms and threads need no stamp.
    private func openThread(room: String, arguments: [String] = []) throws -> XCUIApplication {
        let rig = try RedDotsRig(self, room: room, isStamped: false)
        let title = "Welche Heizkörperthermostate taugen etwas?"
        let words = ["Ich habe zwei im Bad. Das Einrichten ging schnell.", "Bei mir laufen sie seit dem Herbst, bisher ohne Aussetzer.",
                     "Wie laut sind die Motoren nachts?", "Kaum zu hören, nur beim ersten Anlernen etwas.", "Danke, dann bestelle ich mir auch welche."]
        let root = try rig.anna.send(title, in: rig.room)
        let replies = try (0..<60).map { try rig.anna.send(words[$0 % words.count], in: rig.room, thread: root) }
        try rig.member.readReceipt(replies[4], in: rig.room, thread: root)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.refuse("\"conn_id\":\"news\"", "/m.thread?limit=100")
        let app: XCUIApplication
        if RedDotsRig.isPad {
            app = rig.launch(through: proxy, extra: ["IPHONEBLOG_START_TAB": "chat"], arguments: arguments)
            let threads = rig.threadsEntry(app)
            XCTAssertTrue(threads.waitForExistence(timeout: 120), "no way to Threads")
            threads.tap()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            XCTAssertTrue(row.waitUntilHittable(timeout: 60), "the thread is not listed")
            row.tap()
            XCTAssertTrue(app.buttons["thread.room"].waitForExistence(timeout: 60), "the thread did not open")
        } else {
            app = rig.launch(through: proxy, extra: ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"], arguments: arguments)
        }
        XCTAssertTrue(app.buttons["room.firstNew"].waitForExistence(timeout: 120), "no Zum ersten Neuen")
        return app
    }

    /// The button at rest, and the date while the reader scrolls: it goes again a moment later.
    private func frames(_ app: XCUIApplication, _ name: String) throws -> Frames {
        sleep(2)
        var seen = Frames()
        seen.room = app.buttons["thread.room"].exists ? app.buttons["thread.room"].frame : .null
        seen.menu = app.buttons["thread.menu"].firstMatch.exists ? app.buttons["thread.menu"].firstMatch.frame : .null
        seen.button = app.buttons["room.firstNew"].frame
        let list = app.tables.firstMatch
        seen.list = list.frame
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)), end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let date = app.buttons.matching(NSPredicate(format: "identifier == 'room.floatingDate' OR label == 'Heute'")).firstMatch
        for _ in 0..<5 where seen.date.isNull {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 400, thenHoldForDuration: 0.2)
            guard date.waitForExistence(timeout: 1) else { continue }
            let shot = XCUIScreen.main.screenshot(), frame = (try? date.snapshot())?.frame
            if let frame { seen.date = frame }
            let picture = XCTAttachment(screenshot: shot)
            picture.name = name + "-date"
            picture.lifetime = .keepAlways
            add(picture)
        }
        attach(app, name)
        XCTContext.runActivity(named: "ios676 \(name): \(seen)") { _ in }
        XCTAssertFalse(seen.date.isNull, "no floating date while the thread scrolls")
        return seen
    }

    private func assertClear(_ seen: Frames) {
        for (one, a, other, b) in [("the button", seen.button, "the way to the room", seen.room), ("the date", seen.date, "the way to the room", seen.room),
                                   ("the button", seen.button, "the thread menu", seen.menu), ("the date", seen.date, "the thread menu", seen.menu),
                                   ("the date", seen.date, "the button", seen.button)] {
            let both = a.intersection(b)
            XCTAssertTrue(both.isNull || both.width < 1 || both.height < 1, "\(one) lies under \(other), \(both.size): \(seen)")
        }
    }
}
