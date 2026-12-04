import XCTest

/// An edited message shows "(bearbeitet)" under it, as the web does (Alex O., #bugs 2026-12-04:
/// "Sehe das (bearbeitet) nicht in der iOS-App"; Thorsten: "Do it"). An unedited one does not.
final class EditedMarkerUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    func testAnEditedMessageSaysSo() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let edited = try other.send("Vorher \(stamp)", in: room)
        _ = try other.edit(edited, in: room, to: "Nachher \(stamp)")
        try other.send("Unverändert \(stamp)", in: room)

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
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
