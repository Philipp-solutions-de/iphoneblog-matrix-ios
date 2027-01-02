import XCTest

/// The episode page with something else on screen: a sheet of the page, the keyboard.
/// iPhone and iPad (`DEVICE_TYPE="iPad Pro 11-inch (M5)" scripts/build.sh ui`).
/// Episodes from the bundled fixture, playing the bundled sample.
final class EpisodePageUITests: XCTestCase {
    private var onPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// The double arrow makes the video full screen at once while the description or the comments
    /// are open; it waited until they closed (hub#170). Leaving full screen shows them again.
    func testFullScreenOpensOverTheDescriptionAndTheComments() throws {
        let app = try launch(["IPHONEBLOG_KEEP_VIDEO_CONTROLS": "1"])
        try openVideo(app)
        pause(app)
        let sheets = [("episode.description", app.navigationBars["Beschreibung"], "description"),
                      ("episode.comments", app.otherElements["episode.comments.sheet"], "comments")]
        for (box, sheet, name) in sheets {
            app.buttons[box].tap()
            XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the \(name) did not open")
            sleep(1) // the sheet comes to rest under the video
            save("fullscreen-\(name)-1-open")
            let enter = app.buttons["Vollbild"].firstMatch, leave = app.buttons["Vollbild verlassen"].firstMatch
            XCTAssertTrue(enter.exists, "no double arrow above the \(name)")
            // Its place, not the element: XCTest calls everything beside an open sheet covered.
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: enter.frame.midX, dy: enter.frame.midY)).tap()
            let opened = leave.waitForExistence(timeout: 5)
            sleep(1) // the turn to landscape
            save("fullscreen-\(name)-2-after-the-tap")
            XCTAssertTrue(opened, "the double arrow does nothing while the \(name) is open")
            XCTAssertTrue(leave.waitUntilHittable(timeout: 5), "the \(name) lies over the full-screen video")
            app.buttons.matching(NSPredicate(format: "identifier == 'player.fullscreen' AND label == 'Vollbild verlassen'")).firstMatch.tap()
            XCTAssertTrue(leave.waitForNonExistence(timeout: 5), "full screen stays")
            XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the \(name) went away with full screen")
            sleep(1)
            save("fullscreen-\(name)-3-back")
            app.buttons["Schließen"].firstMatch.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the \(name) stayed")
            XCTAssertFalse(leave.waitForExistence(timeout: 2), "the video went to full screen again as the \(name) closed")
        }
    }

    /// The next video started by hand while a comment is being written (hub#187): the text waits
    /// with the video it was written for, never under the one that plays now, and is sent there.
    func testACommentBeingWrittenStaysWithItsVideo() throws {
        let threads = try episodeThreads()
        let app = try launch(["IPHONEBLOG_KEEP_VIDEO_CONTROLS": "1", "IPHONEBLOG_BLOG_API": "\(fixture)/api"])
        try openVideo(app)
        pause(app)
        let title = app.staticTexts["episode.title"].label
        var composer = try openComments(app)
        let empty = composer.value as? String ?? ""
        composer.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { self.hasFocus(composer) }, "the text field does not take the keyboard")
        let draft = "Entwurf \(UUID().uuidString.prefix(6))"
        composer.typeText(draft)
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["episode.comments.sheet"].waitForNonExistence(timeout: 5), "the comments stayed")
        composer = try openComments(app)
        XCTAssertTrue(waitUntil(timeout: 10) { composer.value as? String == draft }, "the comment is gone after closing the comments")

        // Without the keyboard the player is free above the comments.
        tapPlayer(app, "player.next")
        XCTAssertTrue(waitUntil(timeout: 10) { app.staticTexts["episode.title"].label != title }, "the next video did not open")
        pause(app)
        composer = try openComments(app)
        sleep(2) // a stored text would be in by now
        save("comment-other-video")
        XCTAssertEqual(composer.value as? String ?? "", empty, "the text shows under another video")
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["episode.comments.sheet"].waitForNonExistence(timeout: 5), "the comments stayed")
        app.buttons["player.minimize"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForNonExistence(timeout: 5), "the page stayed")

        try openVideo(app)
        XCTAssertEqual(app.staticTexts["episode.title"].label, title)
        pause(app)
        composer = try openComments(app)
        XCTAssertTrue(waitUntil(timeout: 10) { composer.value as? String == draft }, "the comment is gone")
        save("comment-back-with-its-video")
        app.buttons["room-send_button"].firstMatch.tap()
        let sent = try XCTUnwrap(threads.reader.message(in: threads.room, containing: draft), "the comment was not sent")
        XCTAssertEqual((sent["m.relates_to"] as? [String: Any])?["event_id"] as? String, threads.first, "the comment went to another video")
    }

    // MARK: Helpers

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    /// A new thread for the newest video and one for the others, on the test server and in the
    /// blog fixture: no text of an earlier run waits in them.
    private func episodeThreads() throws -> (reader: TestServer, room: String, first: String) {
        let reader = try TestServer.signIn(2)
        addTeardownBlock { reader.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try reader.join(room)
        let stamp = Int(Date().timeIntervalSince1970)
        let first = try reader.send("Folge eins \(stamp)", in: room), other = try reader.send("Folge zwei \(stamp)", in: room)
        for (path, root) in [("2026/11/17/gewusst-wie-fokus-modi", first), ("2026/11/10/gewusst-wie-kurzbefehle", other),
                             ("2026/11/03/sonderfolge-apple-event", other)] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: "\(fixture)/article-root")))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["url": "https://www.iphoneblog.de/\(path)/", "root": root])
            let posted = expectation(description: "fixture")
            URLSession.shared.dataTask(with: request) { _, _, _ in posted.fulfill() }.resume()
            wait(for: [posted], timeout: 10)
        }
        return (reader, room, first)
    }

    /// Opens the page's comments; returns their text field.
    private func openComments(_ app: XCUIApplication) throws -> XCUIElement {
        app.buttons["episode.comments"].tap()
        XCTAssertTrue(app.otherElements["episode.comments.sheet"].waitForExistence(timeout: 5), "the comments did not open")
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitUntilHittable(timeout: 60), "no text field in the comments")
        sleep(1) // the sheet comes to rest under the video: a tap on its way misses the field
        return composer
    }

    /// Taps a button of the player above an open sheet: at its place, as XCTest calls everything
    /// beside an open sheet covered.
    private func tapPlayer(_ app: XCUIApplication, _ identifier: String) {
        let frame = app.buttons[identifier].firstMatch.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    private func launch(_ extra: [String: String] = [:]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        var own = ["IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1",
                   // Pictures in dark, too: TEST_RUNNER_IPHONEBLOG_APPEARANCE=dark.
                   "IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? ""]
        // The iPad's wide window opens on the Mediathek by itself.
        if !onPad { own.merge(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"]) { $1 } }
        return TestApp.launch(own.merging(extra) { $1 }, arguments: TestApp.german + ["-pushPrimerShown", "YES"])
    }

    /// The newest video's page.
    private func openVideo(_ app: XCUIApplication) throws {
        let video = app.buttons.matching(identifier: onPad ? "mediathek.videos.episode" : "one.episode").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 120), "no video")
        video.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 20), "no episode page")
    }

    /// Pauses the video as soon as it plays. Its controls stay (IPHONEBLOG_KEEP_VIDEO_CONTROLS):
    /// a look at a button that is gone takes XCTest longer than they show, and the sample runs out.
    private func pause(_ app: XCUIApplication) {
        let buttons = app.buttons.matching(identifier: "player.playPause")
        let playing = buttons.matching(NSPredicate(format: "label == 'Pause'")).firstMatch
        let paused = buttons.matching(NSPredicate(format: "label == 'Abspielen'")).firstMatch
        XCTAssertTrue(playing.waitUntilHittable(timeout: 20), "the video does not play")
        // The page slides in: a tap on its way misses the button.
        var top = playing.frame.minY
        _ = waitUntil(timeout: 10) {
            let before = top
            top = playing.frame.minY
            return top == before
        }
        playing.tap()
        XCTAssertTrue(paused.waitForExistence(timeout: 5), "the video does not pause")
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        element.exists && (element.value(forKey: "hasKeyboardFocus") as? Bool ?? false)
    }

    private func save(_ name: String) {
        // The screen, not the app: a landscape app.screenshot() comes out cropped.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(onPad ? "ipad" : "iphone")-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
