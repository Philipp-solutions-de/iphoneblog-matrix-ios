import ImageIO
import UniformTypeIdentifiers
import XCTest

/// Rich messages in #one-Chat and in an article's Diskussion: what the timeline shows and what
/// the composer sends. scripts/test-homeserver.sh seeds one message of each kind
/// (scripts/test-rich-messages.py) at the end of Allgemein and in the article's thread; the
/// screenshots are the record of how they look. What the composer sends is read back from the
/// server, so a green test means the event left the phone formatted.
final class RichMessagesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private struct Server {
        let url: String
        let user: String
        let password: String
    }

    private func server() throws -> Server {
        guard let url = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        return Server(url: url, user: user, password: password)
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
        _ = try server()
        let app = TestApp.launch(extra)
        return app
    }

    private func openChannel() throws -> XCUIApplication {
        let app = try launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? ""])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        return app
    }

    /// The seeded set in Allgemein: formatted text, a link with its preview, a reply's quote,
    /// then a picture, a video and a PDF.
    func testChannelShowsRichMessages() throws {
        let app = try openChannel()
        // Tests that run earlier write into Allgemein too (the hub's, for one), so the seeded set
        // may sit above the screen: wait for the timeline, then scroll up to the PDF.
        // Each suite added there pushes it further up (25 swipes; 10 stopped short on CI once
        // the hub's and the long-press tests had written), and a swipe can carry past the row
        // while the list still moves, so the search also comes back down.
        findFileRow(app)
        XCTAssertTrue(fileRow(app).waitForExistence(timeout: 30), "file not shown")
        sleep(4) // pictures and the link preview load
        attach(app, "channel-media")
        scrollTimeline(app, toFind: "Lies das")
        app.swipeDown(velocity: .slow)
        sleep(2)
        attach(app, "channel-text")
    }

    /// Markdown typed into the composer leaves as formatted HTML; a bare address stays a link.
    func testComposerSendsMarkdown() throws {
        let app = try openChannel()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10), "no composer")
        composer.tap()
        let marker = "md\(Int.random(in: 1000...9999))"
        composer.typeText("**fett** und *schräg* \(marker) https://www.iphoneblog.de/")
        app.buttons["room-send_button"].tap()
        let event = try latestOwnMessage(containing: marker)
        let html = event["formatted_body"] as? String ?? ""
        XCTAssertTrue(html.contains("<strong>fett</strong>"), "not bold: \(html)")
        XCTAssertTrue(html.contains("<em>schräg</em>"), "not italic: \(html)")
        sleep(3)
        attach(app, "composer-markdown-sent")
    }

    /// + › Fotos: a picture from the library goes up through the upload preview and arrives as
    /// m.image. The screenshot right after Senden catches the progress bar when the upload is slow
    /// enough to see.
    func testPhotoFromLibraryIsSent() throws {
        let app = try openChannel()
        let event = try sendPhoto(app)
        XCTAssertNil(event["m.relates_to"], "a channel photo should not be in a thread: \(event)")
    }

    /// Text typed in the composer before + › Fotos goes out with the picture as its caption, in
    /// one message, and leaves the composer (#233: a picture and its text arrived as two posts).
    func testComposerTextGoesWithThePhotoAsOneMessage() throws {
        let app = try openChannel()
        let stamp = Int(Date().timeIntervalSince1970)
        let text = "Bild mit Text \(stamp)"
        let composer = app.textViews["room-message_composer"].firstMatch
        let before = Date()
        let event = try sendPhoto(app, shotPrefix: "composer-caption-", caption: text)
        XCTAssertEqual(event["body"] as? String, text, "the picture does not carry the composer's text: \(event)")
        XCTAssertEqual(try ownMessageCount(containing: text, after: before), 1, "the text went out a second time")
        let left = (composer.value as? String) ?? ""
        XCTAssertFalse(left.contains(text), "the text stayed in the composer: \(left)")
        attach(app, "composer-caption-after")

        // Its long press has no caption entries (#233: no separate captions any more).
        let posted = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", text, text))
            .allElementsBoundByIndex.first { $0.frame.height > 8 && app.frame.contains($0.frame) && $0.frame.minY > 100 }
        let row = try XCTUnwrap(posted, "the picture's text is not in the channel")
        row.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Kopieren"].firstMatch.waitForExistence(timeout: 5) || app.buttons["Bildunterschrift kopieren"].firstMatch.exists,
                      "no long press menu")
        attach(app, "composer-caption-menu")
        for entry in ["Bildunterschrift hinzufügen", "Bildunterschrift bearbeiten", "Bildunterschrift entfernen"] {
            XCTAssertFalse(app.buttons[entry].exists, "\(entry) in the picture's long press menu")
        }
    }

    /// "@Anna" in a picture's caption (Philip, 2026-11-18: a caption's mention reached nobody):
    /// picked from the @ suggestions, sent as a mention (m.mentions, a link in formatted_body,
    /// the name as plain text in body), and Anna gets a mention.
    func testCaptionMentionReachesThePerson() throws {
        let anna = try TestServer.signIn(2)
        addTeardownBlock { anna.signOut() }
        let app = try openChannel()
        let stamp = Int(Date().timeIntervalSince1970)
        let event = try sendPhoto(app, shotPrefix: "caption-mention-", caption: "Bild \(stamp) für @Ann", mention: "@" + anna.userID.dropFirst().prefix { $0 != ":" })
        let mentions = (event["m.mentions"] as? [String: Any])?["user_ids"] as? [String] ?? []
        XCTAssertEqual(mentions, [anna.userID], "m.mentions: \(event)")
        let html = event["formatted_body"] as? String ?? ""
        XCTAssertTrue(html.contains("https://matrix.to/#/\(anna.userID)"), "no mention link in formatted_body: \(event)")
        let body = event["body"] as? String ?? ""
        XCTAssertTrue(body.contains("Bild \(stamp) für") && body.contains("Anna K.") && !body.contains("]("),
                      "body is not plain text with the name: \(body)")
        var mentioned = false
        for _ in 0..<20 where !mentioned {
            mentioned = (try? anna.hasMention(containing: "Bild \(stamp)")) ?? false
            if !mentioned { sleep(1) }
        }
        XCTAssertTrue(mentioned, "Anna got no mention")
        sleep(2)
        attach(app, "caption-mention-timeline")
    }

    /// The same in a thread: the picture arrives as a thread reply.
    func testPhotoInThreadIsSent() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"], "no channel")
        let root = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_THREAD"], "no channel thread")
        let app = try launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 120), "thread did not open")
        let event = try sendPhoto(app, shotPrefix: "thread-")
        let relation = event["m.relates_to"] as? [String: Any]
        XCTAssertEqual(relation?["rel_type"] as? String, "m.thread", "the photo did not go into the thread: \(event)")
        XCTAssertEqual(relation?["event_id"] as? String, root)
    }

    /// + › Fotos, the first library picture into the strip above the composer, then the
    /// composer's Senden (#233: no upload preview); returns the server's event. `typed` goes into
    /// the composer before the picture, or after it with `photoFirst`.
    private func sendPhoto(_ app: XCUIApplication, shotPrefix: String = "",
                           caption typed: String? = nil, mention pick: String? = nil,
                           photoFirst: Bool = false) throws -> [String: Any] {
        let before = Date()
        let composer = app.textViews["room-message_composer"].firstMatch
        func type() {
            guard let typed else { return }
            XCTAssertTrue(composer.waitForExistence(timeout: 60), "no composer")
            composer.tap()
            composer.typeText(typed)
            if let pick {
                // "@name", as the list's rows say it: a thread's card names its people too.
                let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", pick)).firstMatch
                XCTAssertTrue(suggestion.waitForExistence(timeout: 15), "no @ suggestion for \(pick) in the composer")
                attach(app, shotPrefix + "caption-suggestion")
                suggestion.tap()
            }
        }
        if !photoFirst { type() }
        try pickLibraryPhoto(app)

        // No preview: the picture waits above the text field.
        let thumbnail = app.buttons["composer.attachment"].firstMatch
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 60), "the picture is not in the strip above the composer")
        XCTAssertFalse(app.buttons["upload.send"].exists, "an upload preview opened")
        if photoFirst { type() }
        attach(app, shotPrefix + "strip")
        let send = app.buttons["room-send_button"].firstMatch
        XCTAssertTrue(send.isEnabled, "Senden is off with a picture waiting")
        send.tap()
        XCTAssertTrue(thumbnail.waitForNonExistence(timeout: 10), "the picture stayed in the strip after Senden")
        sleep(2)
        attach(app, shotPrefix + "upload-sending")
        let event = try latestOwnMessage(msgtype: "m.image", after: before)
        XCTAssertNotNil(event["url"], "image without a file: \(event)")
        sleep(3)
        attach(app, shotPrefix + "upload-sent")
        return event
    }

    /// + › Fotos, the first picture of the library, Fertig.
    private func pickLibraryPhoto(_ app: XCUIApplication) throws {
        app.buttons["composer_toolbar-open_compose_options"].tap()
        let photos = app.buttons["room-attachment_picker_photo_library"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "no Fotos in the + menu")
        photos.tap()
        // The system photo picker runs in its own process but shows inside the app.
        let picture = PhotoPicker.firstPicture(in: app)
        sleep(1) // the sheet slides in; the picture is not hittable until it rests
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let add = app.buttons["Add"] // the picker's checkmark, "Fertig"
        XCTAssertTrue(add.waitForExistence(timeout: 5), "picker has no Fertig")
        add.tap()
    }

    // MARK: Helpers

    /// The PDF's row; Element X labels a file "Datei" for VoiceOver.
    /// Inside the window, by its frame. Not isHittable: for a row the list has laid out off
    /// screen, XCTest fails the test with "Failed to determine hittability" instead of answering
    /// false (CI, #54 and #56, 2026-11-21).
    private func onScreen(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Waits for the PDF's row, and if it does not come, scrolls up towards older messages and
    /// back down, since a swipe can carry past the row while the list still moves.
    private func findFileRow(_ app: XCUIApplication) {
        guard !fileRow(app).waitForExistence(timeout: 30) else { return }
        for _ in 0..<25 where !onScreen(fileRow(app), app) {
            app.swipeDown(velocity: .slow)
            _ = fileRow(app).waitForExistence(timeout: 2)
        }
        for _ in 0..<25 where !onScreen(fileRow(app), app) {
            app.swipeUp(velocity: .slow)
            _ = fileRow(app).waitForExistence(timeout: 2)
        }
    }

    private func fileRow(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Datei' OR label CONTAINS 'dokument.pdf'")).firstMatch
    }

    /// Swipes the timeline down (towards older messages) until a text shows, at most eight times.
    private func scrollTimeline(_ app: XCUIApplication, toFind text: String) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        for _ in 0..<8 where !app.staticTexts.matching(predicate).firstMatch.isHittable {
            app.swipeDown(velocity: .slow)
        }
    }

    // MARK: Reading back from the server

    private func call(_ path: String, method: String = "GET", token: String? = nil, body: [String: Any]? = nil) throws -> [String: Any] {
        let server = try server()
        var request = URLRequest(url: try XCTUnwrap(URL(string: server.url + path)))
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        var result: Result<Data, Error> = .failure(URLError(.timedOut))
        let done = expectation(description: path)
        URLSession.shared.dataTask(with: request) { data, _, error in
            result = data.map { .success($0) } ?? .failure(error ?? URLError(.badServerResponse))
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 20)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: result.get()) as? [String: Any])
    }

    /// The newest message the tester sent to Allgemein that matches; waits up to 30 s for it.
    /// How many of one's own messages in the channel since `after` have `text` in their body.
    private func ownMessageCount(containing text: String, after: Date) throws -> Int {
        sleep(3) // a second message would follow the picture closely
        let server = try server()
        let login = try call("/_matrix/client/v3/login", method: "POST", body: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": server.user], "password": server.password,
        ])
        let token = try XCTUnwrap(login["access_token"] as? String)
        defer { _ = try? call("/_matrix/client/v3/logout", method: "POST", token: token, body: [:]) }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"], "no channel room")
        let encoded = try XCTUnwrap(room.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        let page = try call("/_matrix/client/v3/rooms/\(encoded)/messages?dir=b&limit=30", token: token)
        return (page["chunk"] as? [[String: Any]] ?? []).filter { event in
            guard event["type"] as? String == "m.room.message",
                  (event["sender"] as? String)?.hasPrefix("@\(server.user):") == true,
                  let content = event["content"] as? [String: Any],
                  let ts = event["origin_server_ts"] as? Double, ts / 1000 >= after.timeIntervalSince1970 - 5 else { return false }
            return (content["body"] as? String ?? "").contains(text)
        }.count
    }

    private func latestOwnMessage(containing text: String? = nil, msgtype: String? = nil, after: Date? = nil) throws -> [String: Any] {
        let server = try server()
        let login = try call("/_matrix/client/v3/login", method: "POST", body: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": server.user], "password": server.password,
        ])
        let token = try XCTUnwrap(login["access_token"] as? String)
        defer { _ = try? call("/_matrix/client/v3/logout", method: "POST", token: token, body: [:]) }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"], "no channel room")
        let encoded = try XCTUnwrap(room.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        for _ in 0..<30 {
            let page = try call("/_matrix/client/v3/rooms/\(encoded)/messages?dir=b&limit=20", token: token)
            for event in page["chunk"] as? [[String: Any]] ?? [] {
                guard event["type"] as? String == "m.room.message",
                      (event["sender"] as? String)?.hasPrefix("@\(server.user):") == true,
                      let content = event["content"] as? [String: Any] else { continue }
                if let text, !(content["body"] as? String ?? "").contains(text) { continue }
                if let msgtype, content["msgtype"] as? String != msgtype { continue }
                if let after, let ts = event["origin_server_ts"] as? Double, ts / 1000 < after.timeIntervalSince1970 - 5 { continue }
                return content
            }
            sleep(1)
        }
        XCTFail("message not on the server")
        return [:]
    }
}
