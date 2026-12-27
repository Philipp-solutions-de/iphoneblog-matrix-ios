import XCTest

/// Animated GIFs: a GIF in the channel plays (two screenshots a moment apart differ), and a GIF
/// from the photo library goes out unchanged (image/gif, not converted to JPEG). build.sh puts
/// scripts/fixtures/animation.gif into the simulator's library; the test server seeds one.
final class GifUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openChannel() throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        return app
    }

    /// Sends a GIF of its own first: other tests write into the channel, and the seeded GIF
    /// scrolls out of sight.
    func testGifPlaysInTheChannel() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"].flatMap { $0.isEmpty ? nil : $0 })
        // A caption of its own (body differs from filename: Matrix shows the body as the
        // caption) tells when the message has reached the channel.
        let tag = "gif-\(UUID().uuidString.prefix(8).lowercased())"
        try me.sendContent(["msgtype": "m.image", "body": tag, "filename": "animation.gif", "url": try me.uploadGIF(),
                            "info": ["mimetype": "image/gif", "w": 240, "h": 160]], in: room)
        let app = try openChannel()
        let caption = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", tag)).firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: 60), "the GIF's caption is not in the channel")
        // The GIF stands right above its caption, alone or as a tile in a picture group (right after
        // testGifFromLibraryIsSentUnchanged). It is looked for on the screen, not through the
        // pictures' elements: in a group the squares cut out at their centres showed no single
        // colour, and the test was red while its recording showed the GIF playing.
        var first = UIImage(), second = UIImage()
        let plays = waitUntil(timeout: 60) {
            guard let (a, b) = self.shotsAbove(caption) else { return false }
            (first, second) = (a, b)
            return self.showsTwoFrames(a, b)
        }
        attach(first, "gif-frame-a")
        attach(second, "gif-frame-b")
        XCTAssertTrue(plays, "the GIF does not move (above its caption no square changed from one of its colours to another)")
    }

    func testGifFromLibraryIsSentUnchanged() throws {
        let app = try openChannel()
        let before = Date()
        app.buttons["composer_toolbar-open_compose_options"].tap()
        app.buttons["room-attachment_picker_photo_library"].tap()
        // build.sh puts the GIF and a photo dated 2001 into the library (scripts/build.sh,
        // test_photos). The picker labels each picture with its date, in the system's language
        // (it runs outside the app): "Foto, 16. November, 16:34" here, "Photo, November 16,
        // 4:34 PM" on CI's English simulator. Not by today's date: CI's golden simulator imported
        // the GIF on the day it was built, so a match on today skipped this test there every day
        // after (ios#405). Any picture not from 2001 is a GIF from build.sh.
        let added = PhotoPicker.gifs(in: app)
        guard added.firstMatch.waitForExistence(timeout: 45) else {
            let labels = app.images.allElementsBoundByIndex.prefix(12).map(\.label)
            XCTFail("no GIF from build.sh in the photo picker; it shows: \(labels)")
            return
        }
        // Earlier local runs added the GIF too; any of them will do, as long as it is on screen.
        let gif = added.allElementsBoundByIndex.first { $0.isHittable } ?? added.firstMatch
        XCTAssertTrue(gif.waitUntilHittable(timeout: 10), "the GIF in the picker takes no tap")
        gif.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Add"].tap()
        // Into the strip above the composer, then its Senden (#233: no upload preview).
        XCTAssertTrue(app.buttons["composer.attachment"].firstMatch.waitForExistence(timeout: 60), "the GIF is not in the strip")
        app.buttons["room-send_button"].firstMatch.tap()
        let info = try latestOwnImageInfo(after: before)
        XCTAssertEqual(info["mimetype"] as? String, "image/gif", "the GIF was converted: \(info)")
    }

    // MARK: Helpers

    private func attach(_ image: UIImage, _ name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Two shots, 0.35 s apart, of the 130 pt that end with the caption: a group's tile (about
    /// 85 pt) fits, the picture of the message before does not. Nil while the caption moves, or a
    /// picture scrolling by would look like a change of colour. The screen, not `app`: right after
    /// the library test the app element's frame can read empty, and XCTest refuses its screenshot.
    private func shotsAbove(_ caption: XCUIElement) -> (UIImage, UIImage)? {
        guard let before = try? caption.snapshot().frame, !before.isEmpty else { return nil }
        let shotA = XCUIScreen.main.screenshot()
        usleep(350_000)
        let shotB = XCUIScreen.main.screenshot()
        guard let after = try? caption.snapshot().frame, after == before else { return nil }
        let screen = CGRect(origin: .zero, size: shotA.image.size)
        let area = CGRect(x: 0, y: before.maxY - 130, width: screen.width, height: 130).intersection(screen)
        guard area.height >= 40 else { return nil }
        return (crop(shotA, to: area), crop(shotB, to: area))
    }

    /// Whether a square of 40 pt is one strong colour in `a` and another one in `b`. uploadGIF's
    /// frames are one colour each, 8 colours for 0.1 s. A still picture keeps its colour, a
    /// placeholder is grey, and the library's GIF has stripes narrower than the square.
    private func showsTwoFrames(_ a: UIImage, _ b: UIImage) -> Bool {
        guard let a = Cells(a), let b = Cells(b), a.columns == b.columns, a.rows == b.rows,
              a.columns >= 4, a.rows >= 4 else { return false }
        for row in 0...(a.rows - 4) {
            for column in 0...(a.columns - 4) {
                if let old = a.colour(column, row), let new = b.colour(column, row),
                   zip(old, new).contains(where: { abs($0 - $1) > 60 }) { return true }
            }
        }
        return false
    }

    /// A picture as cells of 10 × 10 pt, each with its mean colour.
    private struct Cells {
        let columns: Int, rows: Int
        private var pixels: [UInt8]

        init?(_ image: UIImage) {
            guard let cg = image.cgImage else { return nil }
            columns = Int(image.size.width / 10)
            rows = Int(image.size.height / 10)
            guard columns > 0, rows > 0 else { return nil }
            pixels = [UInt8](repeating: 0, count: columns * rows * 4)
            let (width, height) = (columns, rows)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.interpolationQuality = .high
                context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
        }

        /// The colour of the 4 × 4 cells from here; nil if they are not one colour, or a grey one.
        func colour(_ column: Int, _ row: Int) -> [Int]? {
            let cells = (0..<16).map { cell -> [Int] in
                let start = ((row + cell / 4) * columns + column + cell % 4) * 4
                return (0..<3).map { Int(pixels[start + $0]) }
            }
            for channel in 0..<3 {
                let values = cells.map { $0[channel] }
                if (values.max() ?? 0) - (values.min() ?? 0) > 12 { return nil }
            }
            return (cells[0].max() ?? 0) - (cells[0].min() ?? 0) > 100 ? cells[0] : nil
        }
    }

    /// `rect` (in points) cut out of a screenshot of the whole screen.
    private func crop(_ shot: XCUIScreenshot, to rect: CGRect) -> UIImage {
        let image = shot.image
        let scale = image.scale
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
        guard let cg = image.cgImage?.cropping(to: pixels.integral) else { return image }
        return UIImage(cgImage: cg, scale: scale, orientation: .up)
    }

    private func latestOwnImageInfo(after: Date) throws -> [String: Any] {
        let server = try XCTUnwrap(env["IPHONEBLOG_TEST_HOMESERVER"])
        let user = try XCTUnwrap(env["IPHONEBLOG_TEST_USER"])
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        func call(_ path: String, method: String, token: String?, body: [String: Any]?) throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: server + path)))
            request.httpMethod = method
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            var result: Data?
            let done = expectation(description: path)
            URLSession.shared.dataTask(with: request) { data, _, _ in result = data; done.fulfill() }.resume()
            wait(for: [done], timeout: 20)
            return (try? JSONSerialization.jsonObject(with: result ?? Data()) as? [String: Any]) ?? [:]
        }
        let login = try call("/_matrix/client/v3/login", method: "POST", token: nil, body: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user],
            "password": try XCTUnwrap(env["IPHONEBLOG_TEST_PASSWORD"]),
        ])
        let token = try XCTUnwrap(login["access_token"] as? String)
        let encoded = try XCTUnwrap(room.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        for _ in 0..<40 {
            let page = try call("/_matrix/client/v3/rooms/\(encoded)/messages?dir=b&limit=20", method: "GET", token: token, body: nil)
            for event in page["chunk"] as? [[String: Any]] ?? [] {
                guard (event["sender"] as? String)?.hasPrefix("@\(user):") == true,
                      let content = event["content"] as? [String: Any], content["msgtype"] as? String == "m.image",
                      let ts = event["origin_server_ts"] as? Double, ts / 1000 >= after.timeIntervalSince1970 - 5 else { continue }
                return content["info"] as? [String: Any] ?? [:]
            }
            sleep(1)
        }
        XCTFail("no image from the tester on the server")
        return [:]
    }
}
