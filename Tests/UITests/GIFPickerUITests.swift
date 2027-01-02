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

    // MARK: Helpers

    private func launch(_ start: [String: String]) -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_GIFS_URL": "\(gifFixture)/gifs",
        ].merging(start) { _, new in new })
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        return app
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
