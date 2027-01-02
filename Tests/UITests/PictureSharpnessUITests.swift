import XCTest

/// Measures only, on a branch that is never merged: is a picture in the full-screen viewer as sharp under the
/// bars as without them? Numbers go to the log; the only pictures kept are of a generated one.
final class PictureSharpnessUITests: XCTestCase {
    private static let size = CGSize(width: 1206, height: 2622)

    /// Rows of fine text from top to bottom, in the shape of a phone's screenshot.
    private func picture(dark: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            (dark ? UIColor.black : .white).setFill(); context.fill(CGRect(origin: .zero, size: Self.size))
            let text = String(repeating: "Hill mill till fill ", count: 8) as NSString
            for y in stride(from: CGFloat(0), to: Self.size.height, by: 30) {
                text.draw(at: CGPoint(x: -10, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: dark ? UIColor.white : .black])
            }
        }
    }

    private struct Grey {
        let width: Int, height: Int, pixels: [UInt8]
        init(_ image: UIImage) {
            let cg = image.cgImage!
            width = cg.width; height = cg.height
            var data = [UInt8](repeating: 0, count: width * height)
            data.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            }
            pixels = data
        }
        /// Mean and largest step between neighbours in a row, for points x0..<x1, y0..<y1 (3 pixels each).
        func edge(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int) -> (mean: Double, top: Int) {
            var sum = 0, count = 0, top = 0
            for y in (y0 * 3)..<min(y1 * 3, height) {
                for x in (x0 * 3)..<min(x1 * 3, width - 1) {
                    let step = abs(Int(pixels[y * width + x + 1]) - Int(pixels[y * width + x]))
                    sum += step; count += 1; top = max(top, step)
                }
            }
            return (count == 0 ? 0 : Double(sum) / Double(count), top)
        }
    }

    /// The generated picture as the viewer shows it, kept with the run's logs.
    private func keep(_ name: String) {
        let shots = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/shots")
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("viewer-\(name).png"))
    }

    private func screen() -> Grey { Grey(XCUIScreen.main.screenshot().image) }

    /// Percent of the edge contrast of `base`, in bands of 10 points from the top of the screen.
    private func report(_ tag: String, _ now: Grey, _ base: Grey) {
        for (name, x0, x1) in [("left", 4, 20), ("middle", 130, 270), ("right", 382, 398)] {
            let bands = stride(from: 0, to: now.height / 3 - 10, by: 10).map { y -> String in
                let b = base.edge(x0, x1, y, y + 10).mean
                return b < 1 ? "-" : String(Int((now.edge(x0, x1, y, y + 10).mean / b * 100).rounded()))
            }
            print("PROBE \(tag) \(name): \(bands.joined(separator: " "))")
        }
    }

    private func upload(_ data: Data, _ me: TestServer) throws -> String {
        var request = URLRequest(url: URL(string: me.base + "/_matrix/media/v3/upload?filename=bild.png")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(me.token)", forHTTPHeaderField: "Authorization")
        request.setValue("image/png", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let done = expectation(description: "upload"); var result: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in result = data; done.fulfill() }.resume()
        wait(for: [done], timeout: 60)
        let json = try JSONSerialization.jsonObject(with: result ?? Data()) as? [String: Any]
        return try XCTUnwrap(json?["content_uri"] as? String)
    }

    func testPictureUnderTheBars() throws {
        continueAfterFailure = true
        let rig = try RedDotsRig(self, room: "Bilder")
        let trees = FileManager.default.temporaryDirectory.appendingPathComponent("trees")
        try? FileManager.default.createDirectory(at: trees, withIntermediateDirectories: true)
        for (look, kind) in [("dark", "plain"), ("dark", "fixed"), ("light", "plain"), ("light", "fixed")] {
            let image = picture(dark: look == "dark"), original = Grey(image)
            let content: [String: Any] = ["msgtype": "m.image", "body": "bild.png", "filename": "bild.png", "url": try upload(image.pngData()!, rig.anna),
                "info": ["w": Int(Self.size.width), "h": Int(Self.size.height), "mimetype": "image/png"]]
            _ = try rig.anna.sendContent(content, in: rig.room)
            let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_EDGE_PROBE": kind, "IPHONEBLOG_APPEARANCE": look, "IPHONEBLOG_PROBE_DIR": trees.path])
            let all = app.descendants(matching: .any).matching(identifier: "timeline-image.loaded")
            guard all.firstMatch.waitForExistence(timeout: 240) else { XCTFail("no picture in the room"); continue }
            sleep(5)
            all.allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY }!.tap()
            sleep(3); let early = screen()
            sleep(12); let rest = screen(); keep("\(look)-\(kind)-rest")
            print("PROBE \(look) \(kind) screen \(rest.width)x\(rest.height) bars", app.navigationBars.allElementsBoundByIndex.map(\.frame), app.toolbars.allElementsBoundByIndex.map(\.frame))
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.tap(); sleep(6); let off = screen()
            middle.tap(); sleep(6); let on = screen()
            middle.doubleTap(); sleep(5); middle.doubleTap(); sleep(8); let zoomed = screen()
            let tag = "\(look) \(kind)"
            report("\(tag) bars-off/original", off, original)
            report("\(tag) early/bars-off", early, off)
            report("\(tag) rest/bars-off", rest, off)
            report("\(tag) bars-on/bars-off", on, off)
            report("\(tag) zoomed-in-and-out/bars-off", zoomed, off)
        }
        for file in (try? FileManager.default.contentsOfDirectory(at: trees, includingPropertiesForKeys: nil)) ?? [] {
            let lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n")
            for line in lines where ["Pocket", "SCROLL", "EFFECT", "NavigationBar", "Toolbar", "ImageView"].contains(where: line.contains) {
                print("PROBE tree \(file.lastPathComponent) \(line.trimmingCharacters(in: .whitespaces).prefix(300))")
            }
        }
    }

    /// Does this simulator draw the blur under a bar at all? The same page, scrolled alike, with the soft edge and with none.
    func testThisSimulatorDrawsTheBlur() {
        continueAfterFailure = true
        for kind in ["hidden", "soft", "plain"] {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "me", "IPHONEBLOG_EDGE_PROBE": kind, "IPHONEBLOG_EDGE_ROWS": "8", "IPHONEBLOG_APPEARANCE": "dark"], fresh: true)
            let row = app.buttons["me.page.notifications"]
            guard row.waitForExistence(timeout: 240) else { XCTFail("no row"); continue }
            row.tap(); sleep(6)
            for step in 0...4 {
                if step > 0 {
                    let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6))
                    from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -24)), withVelocity: .slow, thenHoldForDuration: 0.3)
                    sleep(3)
                }
                let now = screen()
                // Beside the back button, left of the title: only the rows' text lies there.
                let bands = stride(from: 50, to: 260, by: 10).map { String(now.edge(66, 130, $0, $0 + 10).top) }
                print("PROBE page \(kind) \(step) \(app.staticTexts["probe"].label): \(bands.joined(separator: " "))")
            }
        }
    }

    // MARK: contrast of name, date and arrow against what lies behind them

    /// WCAG contrast in a rectangle of the screen (points): the median is the ground, the far end of the brightness is the glyph.
    private func contrast(_ image: UIImage, _ rect: CGRect) -> (ratio: Double, ground: Double) {
        let cg = image.cgImage!, scale = 3.0
        let part = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !part.isEmpty, let cut = cg.cropping(to: part) else { return (0, 0) }
        var data = [UInt8](repeating: 0, count: cut.width * cut.height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        }
        func linear(_ byte: UInt8) -> Double { let v = Double(byte) / 255; return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let light = stride(from: 0, to: data.count, by: 4).map { 0.2126 * linear(data[$0]) + 0.7152 * linear(data[$0 + 1]) + 0.0722 * linear(data[$0 + 2]) }.sorted()
        func at(_ share: Double) -> Double { light[Int(share * Double(light.count - 1))] }
        func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        let ground = at(0.5)
        return (max(ratio(at(0.98), ground), ratio(at(0.02), ground)), ground)
    }

    private func flat(_ grey: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            UIColor(white: grey, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: Self.size))
        }
    }

    /// Opens a flat picture of each kind and prints the contrast of everything that lies on it at the top.
    private func contrasts(_ rounds: [(look: String, grey: CGFloat, kind: String, tint: String)]) throws {
        continueAfterFailure = true
        let rig = try RedDotsRig(self, room: "Bilder")
        for round in rounds {
            let content: [String: Any] = ["msgtype": "m.image", "body": "bild.png", "filename": "bild.png", "url": try upload(flat(round.grey).pngData()!, rig.anna),
                "info": ["w": Int(Self.size.width), "h": Int(Self.size.height), "mimetype": "image/png"]]
            _ = try rig.anna.sendContent(content, in: rig.room)
            let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_EDGE_PROBE": round.kind, "IPHONEBLOG_EDGE_TINT": round.tint, "IPHONEBLOG_APPEARANCE": round.look])
            let tag = "contrast app \(round.look), picture \(round.grey < 0.5 ? "black" : "white"), \(round.kind) tint \(round.tint)"
            let all = app.descendants(matching: .any).matching(identifier: "timeline-image.loaded")
            guard all.firstMatch.waitForExistence(timeout: 120) else { print("PROBE \(tag): no picture in the room"); XCTFail("no picture in the room"); continue }
            sleep(4)
            all.allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY }!.tap()
            sleep(6)
            let image = XCUIScreen.main.screenshot().image
            // Name and date as the app lays them out; the arrow is the system's, 8 points to the right, 18 wide.
            // The room's own title can lie in the tree behind the viewer: the date leads to the name right above it.
            let texts = app.staticTexts.allElementsBoundByIndex.map { (label: $0.label, frame: $0.frame) }.filter { $0.frame.minY > 55 && $0.frame.maxY < 120 }
            let found = texts.first { $0.label.range(of: "20[0-9][0-9]", options: .regularExpression) != nil && $0.frame.width < 200 }
            var spots: [(String, CGRect)] = []
            if let date = found, let name = texts.first(where: { $0.frame.minY < date.frame.minY && abs($0.frame.midX - date.frame.midX) < 3 && $0.frame.maxY > date.frame.minY - 6 }) {
                let right = max(name.frame.maxX, date.frame.maxX), middle = (name.frame.minY + date.frame.maxY) / 2
                spots = [("name", name.frame), ("date", date.frame), ("arrow", CGRect(x: right + 8, y: middle - 9, width: 18, height: 18))]
            } else {
                print("PROBE \(tag): texts not found, fixed places", texts.map(\.label))
                spots = [("name", CGRect(x: 163, y: 71, width: 49, height: 12)), ("date", CGRect(x: 151, y: 86, width: 73, height: 11)), ("arrow", CGRect(x: 232, y: 75.5, width: 17.5, height: 17.5))]
            }
            spots += [("close", CGRect(x: 28, y: 74, width: 20, height: 20)), ("info", CGRect(x: 354, y: 74, width: 20, height: 20)),
                      ("ground beside the glass", CGRect(x: 80, y: 74, width: 20, height: 20))]
            let numbers = spots.map { spot -> String in
                let found = contrast(image, spot.1)
                return String(format: "%@ %.2f (ground %.3f, %.0f/%.0f %.0fx%.0f)", spot.0, found.ratio, found.ground, spot.1.minX, spot.1.minY, spot.1.width, spot.1.height)
            }
            print("PROBE \(tag), screen \(image.size): \(numbers.joined(separator: "; "))")
        }
    }

    func testContrastAsItIs() throws {
        try contrasts([("dark", 0.98, "plain", "0"), ("dark", 0.02, "plain", "0"), ("light", 0.98, "plain", "0"), ("light", 0.02, "plain", "0")])
    }

    func testContrastRepaired() throws {
        try contrasts([("dark", 0.98, "fixed", "0.5"), ("dark", 0.02, "fixed", "0.5"), ("light", 0.98, "fixed", "0.5"), ("light", 0.02, "fixed", "0.5")])
    }

    /// Darker glass, on the white picture, which is the hard one.
    func testContrastOfDarkerGlass() throws {
        try contrasts([("dark", 0.98, "fixed", "0.6"), ("dark", 0.98, "fixed", "0.7"), ("dark", 0.98, "fixed", "0.8"), ("dark", 0.98, "fixed", "0.9")])
    }
}
