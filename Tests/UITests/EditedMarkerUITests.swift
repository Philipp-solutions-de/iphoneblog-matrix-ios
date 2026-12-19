import XCTest

/// An edited message shows "(bearbeitet)" under it, as the web does (Alex O., #bugs 2026-12-04:
/// "Sehe das (bearbeitet) nicht in der iOS-App"; Thorsten: "Do it"). An unedited one does not.
final class EditedMarkerUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAnEditedMessageSaysSo() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let edited = try other.send("Vorher \(stamp)", in: room)
        _ = try other.edit(edited, in: room, to: "Nachher \(stamp)")
        try other.send("Unverändert \(stamp)", in: room)

        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ])
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "channel did not open")

        // A row's parts are read as one: its label holds the text and the marker.
        let editedRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Nachher \(stamp)", "(bearbeitet)")).firstMatch
        XCTAssertTrue(editedRow.waitForExistence(timeout: 60), "the edited message shows no (bearbeitet)")
        let plainRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Unverändert \(stamp)")).firstMatch
        XCTAssertTrue(plainRow.waitForExistence(timeout: 10), "the unedited message is missing")
        XCTAssertFalse(plainRow.label.contains("(bearbeitet)"), "an unedited message says (bearbeitet): \(plainRow.label)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "edited-marker"; shot.lifetime = .keepAlways; add(shot)
    }
}
