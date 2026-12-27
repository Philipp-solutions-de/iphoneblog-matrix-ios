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

    /// The same set as replies in an article's Diskussion.
    func testDiscussionShowsRichMessages() throws {
        // scripts/homeserver.sh always seeds it: missing, the setup is broken, not the test.
        let root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"].flatMap { $0.isEmpty ? nil : $0 }, "no article thread")
        let app = try launch(["IPHONEBLOG_START_DISCUSSION": root])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "discussion did not open")
        // Other tests reply in this Diskussion too, so the seeded set may sit above the screen,
        // and under load the thread may show only its newest reply until it is scrolled.
        findFileRow(app)
        XCTAssertTrue(fileRow(app).waitForExistence(timeout: 30), "file not shown")
        sleep(4)
        attach(app, "discussion-media")
        scrollTimeline(app, toFind: "Lies das")
        app.swipeDown(velocity: .slow)
        sleep(2)
        attach(app, "discussion-text")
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

    /// + › Textformatierung opens Element X's toolbar; bold from it arrives as <strong>.
    func testFormattingToolbarSendsBold() throws {
        let app = try openChannel()
        app.buttons["composer_toolbar-open_compose_options"].tap()
        let formatting = app.buttons["room-attachment_picker_text_formatting"]
        XCTAssertTrue(formatting.waitForExistence(timeout: 5), "no Textformatierung in the + menu")
        formatting.tap()
        let bold = app.switches["composer_toolbar-bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5), "no formatting toolbar")
        bold.tap()
        let marker = "rt\(Int.random(in: 1000...9999))"
        app.typeText("dick\(marker)")
        attach(app, "composer-formatting-toolbar")
        app.buttons["room-send_button"].tap()
        let event = try latestOwnMessage(containing: marker)
        let html = event["formatted_body"] as? String ?? ""
        XCTAssertTrue(html.contains("<strong>dick\(marker)</strong>"), "not bold: \(html)")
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

    /// The picture first, then the text (#233, Kyrios 2026-12-09: picture and text still came as
    /// two posts): the picture waits above the composer, one Senden sends both, as one post
    /// with the text as its caption.
    func testPhotoFirstThenTextIsOnePost() throws {
        let app = try openChannel()
        let text = "Erst das Bild \(Int(Date().timeIntervalSince1970))"
        let before = Date()
        let event = try sendPhoto(app, shotPrefix: "photo-first-", caption: text, photoFirst: true)
        XCTAssertEqual(event["body"] as? String, text, "the picture does not carry the text: \(event)")
        XCTAssertEqual(try ownMessageCount(containing: text, after: before), 1, "picture and text went out as two posts")
    }

    /// ✕ on a waiting picture takes it out; with no text, Senden is off again.
    func testAWaitingPhotoCanBeRemoved() throws {
        let app = try openChannel()
        try pickLibraryPhoto(app)
        let thumbnail = app.buttons["composer.attachment"].firstMatch
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 60), "the picture is not in the strip above the composer")
        XCTAssertTrue(app.buttons["room-send_button"].firstMatch.isEnabled, "Senden is off with a picture waiting")
        app.buttons["composer.attachment.remove"].firstMatch.tap()
        XCTAssertTrue(thumbnail.waitForNonExistence(timeout: 10), "✕ left the picture in the strip")
        XCTAssertFalse(app.buttons["room-send_button"].firstMatch.isEnabled, "Senden is on with nothing to send")
    }

    /// One's own picture shows once it is on the server, even when the local copy the timeline
    /// showed while sending cannot be read (Philip's picture in #bugs, 2026-11-18, stayed a
    /// blurhash: the timeline kept loading the local copy and never asked the server). The app is
    /// told to fail every local copy; the picture must still appear.
    func testOwnPhotoShowsWhenTheLocalCopyFails() throws {
        let app = try launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
                              "IPHONEBLOG_FAIL_LOCAL_MEDIA": "1"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        _ = try sendPhoto(app, shotPrefix: "local-fail-")
        let waiting = app.descendants(matching: .any).matching(identifier: "timeline-image.waiting")
        let until = Date().addingTimeInterval(60)
        while Date() < until, waiting.count > 0 { sleep(1) }
        attach(app, "local-fail-after")
        XCTAssertEqual(waiting.count, 0, "a picture in the timeline still shows only its blurhash")
        XCTAssertTrue(app.descendants(matching: .any)["timeline-image.loaded"].exists, "no loaded picture in sight")
    }

    /// ios#480: pictures sent together show as one small group, their text below. Both ways a
    /// client sends them: the web's (the text, then each picture) and the app's (the first
    /// picture carries the text as its caption). The screenshots, light and dark, come before
    /// the checks, so a run on main gives the "before" pictures.
    func testPicturesSentTogetherShowAsOneGroup() throws {
        let anna = try TestServer.signIn(2)
        defer { anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        func picture(_ color: UIColor, caption: String? = nil) throws -> [String: Any] {
            ["msgtype": "m.image", "body": caption ?? "bild.png", "filename": "bild.png",
             "url": try anna.uploadPNG(colored: color, width: 240, height: 160),
             "info": ["mimetype": "image/png", "w": 240, "h": 160]]
        }
        // The web: text first, then the pictures.
        try anna.send("Zwei Bilder vom Web \(stamp)", in: room)
        try anna.sendContent(try picture(.systemTeal), in: room)
        try anna.sendContent(try picture(.systemOrange), in: room)
        // More than the window later, so the two batches stay two groups.
        sleep(UInt32(11))
        // The app: the text as the first picture's caption, three pictures.
        try anna.sendContent(try picture(.systemIndigo, caption: "Drei Bilder aus der App \(stamp)"), in: room)
        try anna.sendContent(try picture(.systemPink), in: room)
        try anna.sendContent(try picture(.systemGreen), in: room)

        let app = try openChannel()
        let caption = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@",
                                                                           "Drei Bilder aus der App \(stamp)", "Drei Bilder aus der App \(stamp)")).firstMatch
        _ = caption.waitForExistence(timeout: 60)
        sleep(3) // the pictures load
        XCUIDevice.shared.appearance = .light
        sleep(1)
        attach(app, "picture-group-light")
        XCUIDevice.shared.appearance = .dark
        sleep(2)
        attach(app, "picture-group-dark")
        XCUIDevice.shared.appearance = .light

        let groups = app.descendants(matching: .any).matching(identifier: "chat.pictureGroup")
        XCTAssertGreaterThanOrEqual(groups.count, 2, "the two batches are not drawn as groups")
        let tiles = app.descendants(matching: .any).matching(identifier: "chat.pictureGroup.picture")
        XCTAssertGreaterThanOrEqual(tiles.count, 5, "not every picture is in its group")
        // The text below the pictures: the caption's top under the last group's tiles.
        let lastGroup = groups.element(boundBy: groups.count - 1)
        XCTAssertGreaterThanOrEqual(caption.frame.minY, lastGroup.frame.maxY - 1, "the text is not below the pictures")
    }

    /// A picture's caption keeps its first letter: the rounded corners belong to the picture,
    /// not to the caption below it (Philip, 2026-11-20, "Ein Kreis" lost the left of its E).
    func testCaptionIsNotClippedByThePicturesCorner() throws {
        let anna = try TestServer.signIn(2)
        defer { anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let text = "Ein Kreis \(Int(Date().timeIntervalSince1970) % 100_000)"
        try anna.sendContent(["msgtype": "m.image", "body": text, "filename": "picture.png",
                              "url": try anna.uploadPNG(colored: .systemGray4, width: 240, height: 160),
                              "info": ["mimetype": "image/png", "w": 240, "h": 160]], in: room)
        let app = try openChannel()
        // The caption's own text view: on screen (a frame), narrower than the row.
        let candidates = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", text, text))
        let until = Date().addingTimeInterval(60)
        var found: XCUIElement?
        while found == nil, Date() < until {
            found = candidates.allElementsBoundByIndex.first { element in
                let frame = element.frame
                return frame.width > 20 && frame.height > 8 && frame.width < app.frame.width * 0.9 && app.frame.contains(frame)
            }
            if found == nil { sleep(1) }
        }
        let element = try XCTUnwrap(found, "the caption is not in the channel")
        attach(app, "caption-timeline")
        // The E's stem is the caption's leftmost ink. Cut by the picture's rounded corner, it
        // lost its lower part; whole, it is as tall as the rest of the text.
        let shot = try XCTUnwrap(element.screenshot().image.cgImage)
        let width = shot.width, height = shot.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(shot, in: CGRect(x: 0, y: 0, width: width, height: height))
        func isInk(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            return (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3 < 110
        }
        func rows(columns: Range<Int>) -> (top: Int, bottom: Int) {
            var top = height, bottom = -1
            for x in columns { for y in 0..<height where isInk(x, y) { top = min(top, y); bottom = max(bottom, y) } }
            return (top, bottom)
        }
        let first = try XCTUnwrap((0..<width).first { x in (0..<height).contains { isInk(x, $0) } }, "no text in the caption")
        // The first letters only, so no other text in the element counts.
        let whole = rows(columns: first..<min(first + 60, width))
        let stem = rows(columns: first..<min(first + 3, width))
        let measured = XCTAttachment(string: "first ink column \(first), stem rows \(stem), text rows \(whole), width \(width)")
        measured.name = "caption-measure"
        measured.lifetime = .keepAlways
        add(measured)
        // Where the rounded corner cut, the stem stopped short of the line's foot (measured
        // 2026-11-20: 6 px short before the fix, 1 px after).
        XCTAssertGreaterThanOrEqual(stem.bottom, whole.bottom - 2,
                                    "the caption's first letter is cut at the lower left (stem rows \(stem), text rows \(whole))")
    }

    /// "@Anna" in a picture's caption (Philip, 2026-11-18: a caption's mention reached nobody):
    /// picked from the @ suggestions, sent as a mention (m.mentions, a link in formatted_body,
    /// the name as plain text in body), and Anna gets a mention.
    func testCaptionMentionReachesThePerson() throws {
        let anna = try TestServer.signIn(2)
        addTeardownBlock { anna.signOut() }
        let app = try openChannel()
        let stamp = Int(Date().timeIntervalSince1970)
        let event = try sendPhoto(app, shotPrefix: "caption-mention-", caption: "Bild \(stamp) für @Ann", mention: "Anna K.")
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

    /// A GIF pasted from a keyboard app or copied in Safari arrives animated (Thorsten, 2026-11-19).
    /// Gboard and Safari put a still JPEG beside the GIF on the pasteboard; the JPEG used to win.
    func testPastedGifIsSentAsAGif() throws {
        let app = try openChannel()
        let before = Date()
        UIPasteboard.general.items = [[UTType.gif.identifier: try gifData(), UTType.jpeg.identifier: try stillJPEG()]]
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        // Through "Einsetzen", as a member does. The simulator loses ⌘ keys of XCUITest now and then
        // (EmojiCodeUITests.press): on 2026-12-27 both tries showed no sign that the app began to
        // paste. That a paste always takes the GIF is ComposerPasteTests' part.
        composer.press(forDuration: 1.2)
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Einsetzen", "Paste"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10), "no paste in the composer's menu")
        paste.tap()
        XCTAssertTrue(app.buttons["composer.attachment"].firstMatch.waitForExistence(timeout: 60), "the pasted GIF is not in the strip")
        attach(app, "gif-paste-strip")
        app.buttons["room-send_button"].firstMatch.tap()
        let event = try latestOwnMessage(msgtype: "m.image", after: before)
        let info = event["info"] as? [String: Any] ?? [:]
        XCTAssertEqual(info["mimetype"] as? String, "image/gif", "the pasted GIF was sent as \(info["mimetype"] ?? "nothing"): \(event)")
    }

    /// Eight coloured frames, an endless loop: an animated GIF as Gboard copies one.
    private func gifData() throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 8, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for index in 0..<8 {
            let frame = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80)).image { context in
                UIColor(hue: CGFloat(index) / 8, saturation: 0.8, brightness: 0.9, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
            }
            CGImageDestinationAddImage(destination, try XCTUnwrap(frame.cgImage),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func stillJPEG() throws -> Data {
        try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }.jpegData(compressionQuality: 0.8))
    }

    /// "Markieren" in the upload preview opens a PencilKit canvas over the photo; the marked-up
    /// photo is what is sent (Thorsten, 2026-11-19; PencilKit approved 2026-11-20).
    func testPhotoMarkupIsSent() throws {
        let app = try openChannel()
        let before = Date()
        app.buttons["composer_toolbar-open_compose_options"].tap()
        let photos = app.buttons["room-attachment_picker_photo_library"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "no Fotos in the + menu")
        photos.tap()
        // build.sh's photo dated 2001-01-01, not a GIF other tests saved: Markieren is for
        // photos only, and only that date puts "2001" in the picker's label.
        let picture = app.images.matching(NSPredicate(format: "label CONTAINS '2001'")).firstMatch
        // The picker shows the newest pictures first; this one, the oldest, is further down.
        // Swipe up only: a swipe down closes the picker sheet.
        let anyPicture = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Foto' OR label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(anyPicture.waitForExistence(timeout: 45), "the photo picker did not open")
        for _ in 0..<15 where !picture.isHittable {
            app.swipeUp(velocity: .fast)
            _ = picture.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(picture.isHittable, "photo picker shows no photo from 2001 (build.sh adds it)")
        sleep(1)
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Add"].tap()
        // A tap on the waiting photo opens Markieren (#233: no upload preview).
        let markup = app.buttons["composer.attachment"].firstMatch
        XCTAssertTrue(markup.waitForExistence(timeout: 60), "the photo is not in the strip above the composer")
        markup.tap()
        // Our PencilKit editor: a red stroke across the photo, then Fertig. The canvas is a
        // scroll view to XCTest, so it is looked up by identifier alone.
        let canvas = app.descendants(matching: .any)["markup.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "Markieren opened no drawing canvas")
        let finish = app.buttons["markup.done"]
        XCTAssertFalse(finish.isEnabled, "Fertig is on before anything is drawn")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)))
        attach(app, "markup-drawn")
        XCTAssertTrue(finish.isEnabled, "the stroke did not reach the canvas")
        finish.tap()
        XCTAssertTrue(app.buttons["composer.attachment"].firstMatch.waitForExistence(timeout: 20), "the photo left the strip")
        attach(app, "markup-strip")
        app.buttons["room-send_button"].firstMatch.tap()
        let event = try latestOwnMessage(msgtype: "m.image", after: before)
        let mxc = try XCTUnwrap(event["url"] as? String, "the marked-up photo was not sent: \(event)")
        // The photo has no red; the pen draws red. Red pixels in what the server holds prove
        // the drawing went out, not the untouched photo.
        let sent = try XCTUnwrap(UIImage(data: try TestServer.signIn(1).download(mxc)), "the sent photo does not decode")
        XCTAssertGreaterThan(Self.redPixels(in: sent), 200, "the sent photo carries no drawing")
    }

    /// Pixels that are clearly red, the pen's colour.
    private static func redPixels(in image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 190 && pixels[$0 + 1] < 90 && pixels[$0 + 2] < 90 }.count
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
                let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", pick)).firstMatch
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
        let picture = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH 'Foto'")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 45), "photo picker shows no pictures")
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
