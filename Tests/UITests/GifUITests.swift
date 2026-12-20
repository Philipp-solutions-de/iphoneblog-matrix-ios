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
        // Wait for this GIF to play, not for any picture to load. In rc1 the test took another
        // test's still picture while this one was out of its reach, and two shots of a still
        // picture are equal: right after testGifFromLibraryIsSentUnchanged the same account's two
        // GIFs draw as one picture group, whose tiles (chat.pictureGroup.picture) hide the
        // `timeline-image.loaded` marker. So both kinds count, and this GIF is known by what it
        // does: uploadGIF's frames are one colour each, 8 colours for 0.1 s, so a square at its
        // centre is one colour and another one a moment later. A placeholder is one colour but
        // never changes; every other picture in the channel has more than one colour. Squares of
        // the screen are compared, not the marker (a clear 1×1 pt view: rc1's shots were 910 bytes).
        let pictures = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'timeline-image.loaded' OR identifier == 'chat.pictureGroup.picture'"))
        var first = UIImage(), second = UIImage()
        let plays = waitUntil(timeout: 60) {
            let squares = pictures.allElementsBoundByIndex.filter(\.isHittable).map {
                CGRect(x: $0.frame.midX - 30, y: $0.frame.midY - 30, width: 60, height: 60)
            }
            // The screen, not `app`: right after the library test the app element's frame can
            // read empty for a while, and XCTest then refuses its screenshot (rc2, local class run).
            let shotA = XCUIScreen.main.screenshot()
            usleep(350_000)
            let shotB = XCUIScreen.main.screenshot()
            for square in squares {
                let a = self.crop(shotA, to: square), b = self.crop(shotB, to: square)
                if self.isOneColour(a), self.isOneColour(b), a.pngData() != b.pngData() {
                    (first, second) = (a, b)
                    return true
                }
            }
            return false
        }
        attach(first, "gif-frame-a")
        attach(second, "gif-frame-b")
        XCTAssertTrue(plays, "the GIF does not move (no picture in the channel showed two of its frames)")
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

    /// Whether a picture is one colour: drawn into 8 × 8 pixels, no channel differs by more than 6.
    private func isOneColour(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        guard drawn else { return false }
        for channel in 0..<3 {
            let values = stride(from: channel, to: pixels.count, by: 4).map { Int(pixels[$0]) }
            if (values.max() ?? 0) - (values.min() ?? 0) > 6 { return false }
        }
        return true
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
