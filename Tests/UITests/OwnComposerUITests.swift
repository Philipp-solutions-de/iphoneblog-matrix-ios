import XCTest

/// The composer in tab "two" (App/Sources/OwnChat/Composer): a text with a picked mention goes
/// out as "one" sends it, and a photo goes through the + menu and the upload preview. What was
/// sent is read back from the server.
final class OwnComposerUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func openRoomInTwo(_ room: String) throws -> XCUIApplication {
        guard let url = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": url,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            "IPHONEBLOG_START_TAB": "blog",
            "IPHONEBLOG_START_ROOM": room,
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        let tab = app.tabBars.buttons["two"]
        XCTAssertTrue(tab.waitForExistence(timeout: 120), "no tab two")
        tab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["two.composer"].firstMatch.waitForExistence(timeout: 60), "no room in two")
        return app
    }

    func testTextWithMentionAndPhotoGoOutFromTwo() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let app = try openRoomInTwo(room)
        let composer = app.descendants(matching: .any)["two.composer"].firstMatch

        // Text with a mention: "@" and a few letters, pick, then the rest.
        composer.tap()
        let localpart = String(other.userID.dropFirst().prefix { $0 != ":" })
        composer.typeText("@\(localpart.prefix(3))")
        let suggestion = app.buttons["two.mention.\(other.userID)"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 30), "no suggestion for @\(localpart)")
        attach(app, "two-composer-mention")
        suggestion.tap()
        let stamp = "aus two \(Int(Date().timeIntervalSince1970))"
        composer.typeText(stamp)
        attach(app, "two-composer-pill")
        app.buttons["two.send"].tap()

        let content = try XCTUnwrap(me.message(in: room, containing: stamp), "the message did not arrive")
        let body = content["body"] as? String ?? ""
        let html = content["formatted_body"] as? String ?? ""
        XCTAssertFalse(body.contains("matrix.to"), "the mention went out as a link in body: \(body)")
        XCTAssertFalse(body.contains("]("), "the mention went out as markdown in body: \(body)")
        XCTAssertTrue(html.contains("https://matrix.to/#/\(other.userID)"), "formatted_body has no mention link: \(html)")
        XCTAssertEqual((content["m.mentions"] as? [String: Any])?["user_ids"] as? [String], [other.userID], "no m.mentions")

        // A photo: + → Foto- und Videobibliothek → picker → upload preview with a caption.
        app.buttons["two.composer.plus"].tap()
        let photos = app.buttons["Foto- und Videobibliothek"]
        XCTAssertTrue(photos.waitForExistence(timeout: 15), "no photo item in the + menu")
        photos.tap()
        let picture = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH 'Foto'")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 60), "photo picker shows no pictures")
        sleep(1)
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let add = app.buttons["Add"]
        if add.waitForExistence(timeout: 5) { add.tap() }
        let caption = app.descendants(matching: .any).matching(identifier: "upload-caption").firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: 150), "no upload preview")
        caption.tap()
        let photoStamp = "Foto aus two \(Int(Date().timeIntervalSince1970))"
        caption.typeText(photoStamp)
        let send = app.buttons["upload-send"]
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: send)
        wait(for: [enabled], timeout: 120)
        send.tap()

        let photo = try XCTUnwrap(me.message(in: room, containing: photoStamp, seconds: 120), "the photo did not arrive")
        XCTAssertEqual(photo["msgtype"] as? String, "m.image")
        let info = photo["info"] as? [String: Any] ?? [:]
        XCTAssertNotNil(info["thumbnail_url"] ?? info["thumbnail_file"], "no thumbnail: \(photo)")
        sleep(3)
        attach(app, "two-composer-sent")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
