import XCTest

/// The profile picture under Ich: picked from the photo library, placed in the squircle (zoom and
/// move), uploaded with its progress showing, then removed; the server's profile follows each
/// step (testers: "Profilbilder lassen sich nicht setzen"; Thorsten, 2026-11-19: crop, progress).
final class AvatarUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    func testSetAndRemoveTheProfilePicture() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "me",
            "IPHONEBLOG_AVATAR_UPLOAD_DELAY": "2",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        let choose = app.buttons["Bild wählen"]
        // A picture left by an earlier attempt goes first.
        if app.buttons["me.avatarRemove"].waitForExistence(timeout: 30) { app.buttons["me.avatarRemove"].tap() }
        XCTAssertTrue(choose.waitForExistence(timeout: 120), "no Bild wählen under Ich")
        choose.tap()
        let picture = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH 'Foto'")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 45), "photo picker shows no pictures")
        // Placed in the squircle first: zoom in, move, save.
        let crop = app.otherElements["avatar.crop"]
        // On a slow CI runner the picker can swallow the first tap while its grid is still
        // settling (main 3c2ddaf, 2026-11-20: one query took 30 s, the tap brought no crop
        // step). Tap again while the picker is still there.
        for _ in 0..<3 where !crop.exists {
            sleep(1)
            if picture.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            _ = crop.waitForExistence(timeout: 20)
        }
        XCTAssertTrue(crop.waitForExistence(timeout: 10), "no crop step after picking a picture")
        crop.pinch(withScale: 2, velocity: 1)
        crop.swipeLeft()
        attach(app, "avatar-crop")
        app.buttons["avatar.cropSave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["me.avatarProgress"].waitForExistence(timeout: 10), "no progress while uploading")
        attach(app, "avatar-progress")

        XCTAssertTrue(app.buttons["me.avatarRemove"].waitForExistence(timeout: 60), "the picture was not set")
        let mxc = try avatarURL(server: server, user: user)
        XCTAssertFalse(mxc.isEmpty, "the server has no picture")
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let uploaded = try XCTUnwrap(UIImage(data: try me.download(mxc)), "the upload is no picture")
        // The newest photo may be a small GIF another test added: square, 128 to 512 px, never
        // the screen's 3× (AvatarCropTests holds the exact sizes).
        XCTAssertEqual(uploaded.size.width, uploaded.size.height, "the upload is not square")
        XCTAssertTrue((128...512).contains(uploaded.size.width), "the upload is \(uploaded.size.width) px")
        XCTAssertEqual(uploaded.scale, 1)
        attach(app, "avatar-set")

        app.buttons["me.avatarRemove"].tap()
        XCTAssertTrue(app.buttons["Bild wählen"].waitForExistence(timeout: 30), "the picture was not removed")
        XCTAssertTrue(try avatarURL(server: server, user: user).isEmpty, "the server still has a picture")
    }

    /// Another member's picture in Für dich (Thorsten, 2026-11-17: only letters showed), in the
    /// footer of a thread's card.
    func testMentionsShowTheSendersPicture() throws {
        let other = try TestServer.signIn(2)
        let me = try TestServer.signIn(1)
        defer { try? other.setAvatar(colored: nil); other.signOut(); me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        try other.setAvatar(colored: .systemPink)
        let stamp = Int(Date().timeIntervalSince1970)
        // In a thread of mine: since design A2 (2026-12-06) Für dich draws the people of a
        // thread in its card's footer; a mention alone is a card without pictures.
        let root = try me.send("Bildtest Wurzel \(stamp)", in: room)
        try other.send("Bildtest \(stamp)", in: room, mention: me.userID, thread: root)

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "mentions", "IPHONEBLOG_EXPOSE_AVATARS": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Bildtest \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 120), "the mention is not in @Mentions")
        XCTAssertTrue(row.descendants(matching: .any)["avatar-image"].waitForExistence(timeout: 30)
                      || app.descendants(matching: .any)["avatar-image"].exists,
                      "@Mentions shows letters, not the sender's picture")
        attach(app, "mentions-avatar")
    }

    private func avatarURL(server: String, user: String) throws -> String {
        let url = try XCTUnwrap(URL(string: "\(server)/_matrix/client/v3/profile/%40\(user)%3Alocalhost/avatar_url"))
        var result: Data?
        let done = expectation(description: "profile")
        URLSession.shared.dataTask(with: url) { data, _, _ in result = data; done.fulfill() }.resume()
        wait(for: [done], timeout: 20)
        let json = (try? JSONSerialization.jsonObject(with: result ?? Data()) as? [String: Any]) ?? [:]
        return json["avatar_url"] as? String ?? ""
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
