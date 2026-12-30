import XCTest

/// "GIFs aus dem Chat" (gif-library.md): the + menu opens the library, a tap sends the GIF by its
/// mxc into the room or thread, a long press edits tags or reports. The library is the fixture
/// server's stand-in (scripts/blog-fixture-server.py, /gifs), the GIF itself a real upload on
/// the test homeserver, so the sent message and its thumbnail are real.
final class GIFPickerUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testATappedGIFGoesIntoTheRoom() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let mxc = try gifLibrary(me, tagged: ["jubeln"], untagged: true)

        let app = launch(["IPHONEBLOG_START_ROOM": room])
        openGIFPicker(app)
        let tiles = app.buttons.matching(identifier: "gif-picker.tile")
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 20), "no GIFs in the picker")
        XCTAssertEqual(tiles.count, 2)
        XCTAssertTrue(app.buttons["GIF ohne Schlagworte"].exists, "the untagged GIF is not marked")
        attach(app, "gif-picker")

        app.buttons["GIF: jubeln"].tap()
        let sent = try XCTUnwrap(try me.image(in: room, mxc: mxc), "the GIF did not go into the room")
        XCTAssertEqual(sent["msgtype"] as? String, "m.image")
        XCTAssertEqual((sent["info"] as? [String: Any])?["mimetype"] as? String, "image/gif")
    }

    func testAGIFPickedInAThreadGoesIntoTheThread() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let words = "GIF-Thread \(Int.random(in: 1000...9999))"
        let root = try me.send(words, in: room)
        try me.send("Antwort", in: room, thread: root)
        let mxc = try gifLibrary(me, tagged: ["facepalm"], untagged: false)

        let app = launch(["IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        if RedDotsRig.isPad {
            // The wide window starts in the thread's room; its card there opens the thread beside it.
            let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)
            let card = app.cells.containing(says).buttons["thread-row"].firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card of the thread in the room")
            card.tap()
        }
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        openGIFPicker(app)
        XCTAssertTrue(app.buttons["GIF: facepalm"].waitForExistence(timeout: 20), "no GIF in the picker")
        app.buttons["GIF: facepalm"].tap()
        let sent = try XCTUnwrap(try me.image(in: room, mxc: mxc), "the GIF was not sent")
        let relation = sent["m.relates_to"] as? [String: Any]
        XCTAssertEqual(relation?["rel_type"] as? String, "m.thread", "the GIF did not go into the thread")
        XCTAssertEqual(relation?["event_id"] as? String, root)
    }

    func testALongPressEditsTagsAndReports() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        _ = try gifLibrary(me, tagged: ["jubeln"], untagged: true)
        let before = try fixtureCalls()

        let app = launch(["IPHONEBLOG_START_ROOM": room])
        openGIFPicker(app)
        let untagged = app.buttons["GIF ohne Schlagworte"]
        XCTAssertTrue(untagged.waitForExistence(timeout: 20))

        untagged.press(forDuration: 1.2)
        app.buttons["Schlagworte bearbeiten"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no tag field")
        field.typeText("Kaffee, Montag")
        app.alerts.buttons["Speichern"].tap()
        XCTAssertTrue(app.buttons["GIF: kaffee, montag"].waitForExistence(timeout: 10), "the new tags do not show")
        XCTAssertEqual(try fixtureState()["last_tags"] as? [String], ["kaffee", "montag"])

        app.buttons["GIF: jubeln"].press(forDuration: 1.2)
        app.buttons["Melden"].tap()
        let confirm = app.sheets.buttons["Melden"].exists ? app.sheets.buttons["Melden"] : app.buttons.matching(identifier: "Melden").element(boundBy: 0)
        confirm.tap()
        XCTAssertTrue(app.buttons["GIF: jubeln"].waitForNonExistence(timeout: 5), "the reported GIF stayed in the grid")
        XCTAssertEqual((try fixtureCalls()["gif_reports"] ?? 0) - (before["gif_reports"] ?? 0), 1)
        attach(app, "gif-picker-after-report")
    }

    /// A GIF of one's own that is new to the library asks for tags above the caption; a tag the
    /// server would refuse is said before anything leaves, a good one reaches the library after
    /// the GIF went out.
    func testANewGIFAsksForTagsAndSendsThem() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        try postGIFs("/gifs-fixture", ["gifs": [[String: Any]]()]) // an empty library: every GIF is new
        let before = try fixtureCalls()

        let app = launch(["IPHONEBLOG_START_ROOM": room])
        app.buttons["composer_toolbar-open_compose_options"].tap()
        app.buttons["room-attachment_picker_photo_library"].tap()
        // build.sh's GIF, found as GifUITests finds it (PhotoPicker.gifs).
        let added = PhotoPicker.gifs(in: app)
        guard added.firstMatch.waitForExistence(timeout: 45) else {
            let labels = app.images.allElementsBoundByIndex.prefix(12).map(\.label)
            XCTFail("no GIF from build.sh in the photo picker; it shows: \(labels)")
            return
        }
        let gif = added.allElementsBoundByIndex.first { $0.isHittable } ?? added.firstMatch
        XCTAssertTrue(gif.waitUntilHittable(timeout: 10), "the GIF in the picker takes no tap")
        gif.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Add"].tap()

        let field = app.textFields["gif-tags.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "no tag field for a GIF new to the library")
        XCTAssertTrue(app.staticTexts["Ohne Schlagwort geht das GIF raus, aber nicht in die Auswahl."].exists)
        attach(app, "gif-tags-field")

        field.tap()
        field.typeText("ab")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 bis 24 Zeichen'")).firstMatch.waitForExistence(timeout: 5),
                      "a too short tag is not said")
        // The composer's Senden: the GIF waits above it with its tag field (#233: no upload preview).
        let sendButton = app.buttons["room-send_button"].firstMatch
        sendButton.tap()
        assertStays(for: 2, "the GIF went out with a tag the server refuses") { field.exists }
        if app.alerts.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }

        field.tap()
        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "jubeln")
        sendButton.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 60), "the GIF did not go out")
        let tagged = NSPredicate { _, _ in ((try? self.fixtureCalls()["gif_tag_changes"]) ?? 0) > (before["gif_tag_changes"] ?? 0) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tagged, object: nil)], timeout: 20), .completed,
                       "the tags did not reach the library")
        XCTAssertEqual(try fixtureState()["last_tags"] as? [String], ["jubeln"])
    }

    // MARK: Helpers

    private func launch(_ start: [String: String]) -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_GIFS_URL": "\(gifFixture)/gifs",
        ].merging(start) { _, new in new })
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        return app
    }

    /// The fixture's counters. /calls also holds lists (the blog's `article_loads`, filled by
    /// another test in the same run), so only the numbers are read (rc9's full run).
    private func fixtureCalls() throws -> [String: Int] {
        let data = try Data(contentsOf: XCTUnwrap(URL(string: "\(gifFixture)/calls")))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return all.compactMapValues { $0 as? Int }
    }

    private func fixtureState() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(URL(string: "\(gifFixture)/gifs-state")))) as? [String: Any])
    }
}

/// For every test that sends a GIF from the library.
extension XCTestCase {
    var gifFixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    /// Uploads a GIF as the tester and lists it in the fixture's library: once tagged, and, when
    /// asked, once more without tags. Returns the tagged GIF's mxc.
    func gifLibrary(_ me: TestServer, tagged tags: [String], untagged: Bool) throws -> String {
        let mxc = try me.uploadGIF()
        var gifs: [[String: Any]] = [["id": String(repeating: "a", count: 64), "mxc": mxc, "width": 240, "height": 160,
                                      "size": 4000, "uses": 3, "tags": tags]]
        if untagged {
            gifs.append(["id": String(repeating: "b", count: 64), "mxc": try me.uploadGIF(width: 200, height: 200),
                         "width": 200, "height": 200, "size": 3000, "uses": 1, "tags": [String]()])
        }
        try postGIFs("/gifs-fixture", ["gifs": gifs])
        return mxc
    }

    /// The + of the thread where one is open: on a wide iPad it stands at the right of its room, with a + of its own.
    func openGIFPicker(_ app: XCUIApplication) {
        let all = app.buttons.matching(identifier: "composer_toolbar-open_compose_options")
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 10), "no + beside the input field")
        let plus = all.allElementsBoundByIndex.max { $0.frame.minX < $1.frame.minX } ?? all.firstMatch
        // The library's entry needs the #one rooms loaded; the menu is built when it opens.
        let entry = app.buttons["room-attachment_picker_gif_library"]
        for _ in 0..<5 {
            plus.tap()
            if entry.waitForExistence(timeout: 3) { break }
            app.swipeDown() // closes the menu
            sleep(3)
        }
        XCTAssertTrue(entry.exists, "no \"GIFs aus dem Chat\" in the + menu")
        entry.tap()
        XCTAssertTrue(app.navigationBars["GIFs aus dem Chat"].waitForExistence(timeout: 10), "the picker did not open")
    }

    fileprivate func postGIFs(_ path: String, _ body: [String: Any]) throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: gifFixture + path)))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let done = XCTestExpectation(description: path)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 10)
    }
}
