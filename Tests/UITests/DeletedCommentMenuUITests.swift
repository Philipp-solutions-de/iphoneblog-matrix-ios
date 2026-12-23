import XCTest

/// A deleted (redacted) message has no long-press menu (#475). Its menu has no actions, and the
/// sheet used to open empty anyway.
///
/// In a room, not in a thread: a room keeps "Nachricht entfernt" where the message stood. In a
/// thread it shows only until the server's deletion arrives, which strips the thread relation;
/// then the row goes, and a long press there opened the menu of the comment above it.
final class DeletedCommentMenuUITests: XCTestCase {

    override func setUp() { continueAfterFailure = false }

    func testLongPressingADeletedMessageOpensNoSheet() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        try me.send("Bleibt \(stamp)", in: room)
        try me.send("Wird gelöscht \(stamp)", in: room)

        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 120), "the room did not open")
        let message = rows(app, "Wird gelöscht \(stamp)").firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 30), "the message to delete is missing")
        sleep(2)
        // Other tests may have deleted messages in this room too.
        let before = rows(app, "Nachricht entfernt").count

        // The same long press that must do nothing later opens the menu here.
        longPress(message)
        let remove = app.buttons["Nachricht entfernen"]
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "no Nachricht entfernen in the own message's menu")
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Entfernen")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no confirmation")
        confirm.tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 30), "the deleted message still shows its text")
        waitUntil(timeout: 15) { self.rows(app, "Nachricht entfernt").count > before }
        // Past the server's answer: what is pressed is what stays.
        sleep(2)
        attach(app, "deleted")
        let deleted = rows(app, "Nachricht entfernt").allElementsBoundByIndex
        XCTAssertGreaterThan(deleted.count, before, "no \"Nachricht entfernt\" in the message's place")
        let newest = try XCTUnwrap(deleted.max { $0.frame.minY < $1.frame.minY })

        longPress(newest)
        sleep(2)
        attach(app, "after long-press")
        XCTAssertFalse(app.otherElements["room-timeline_item_action_menu"].exists, "a menu opened for the deleted message")
        // An empty sheet has no menu to find: it covers the composer, which then cannot be reached.
        XCTAssertTrue(composer.isHittable, "a sheet opened over the room after long-pressing the deleted message")
    }

    /// A message's row by its text; its label holds sender, time and text (as in SwipeUITests).
    private func rows(_ app: XCUIApplication, _ text: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text))
    }

    private func longPress(_ row: XCUIElement) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 1.2)
    }
}
