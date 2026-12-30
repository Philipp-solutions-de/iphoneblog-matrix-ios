import AVFoundation
import UniformTypeIdentifiers
import XCTest

/// Whoever sends a picture, a GIF, a video or a file from further up sees it at the end of the room or
/// thread, as after a text (ios#688): the list stayed where it was, and it looked as if nothing had
/// gone out.
final class SentFilesUITests: NewestMessageTestCase {
    private static let size = "UICTContentSizeCategoryL"

    func testASentFileShowsInTheRoom() throws {
        var room = try makeRoom(readUpTo: 5)
        let app = try open(room, Self.size)
        try sendEachKind(app, &room)
    }

    func testASentFileShowsInTheThread() throws {
        var room = try makeRoom(readUpTo: Self.count)
        let root = room.newest
        // From here on the room's list is the thread's.
        room.ids = try (1...Self.count).map { try room.other.send("Antwort \($0) \(room.stamp)", in: room.id, thread: root) }
        try room.me.readReceipt(room.ids[4], in: room.id, thread: root)
        let app = try open(room, Self.size, thread: root)
        try sendEachKind(app, &room)
    }

    /// "GIFs aus dem Chat" sends without the strip above the composer.
    func testAGIFFromTheLibraryShowsInTheRoom() throws {
        var room = try makeRoom(readUpTo: 5)
        _ = try gifLibrary(room.me, tagged: ["jubeln"], untagged: false)
        let app = try open(room, Self.size, ["IPHONEBLOG_GIFS_URL": "\(gifFixture)/gifs"])
        goUp(app)
        openGIFPicker(app)
        let tile = app.buttons["GIF: jubeln"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20), "no GIF in the picker")
        tile.tap()
        try checkSent(app, &room, "m.image", "GIF from the library")
    }

    // MARK: Steps

    private func sendEachKind(_ app: XCUIApplication, _ room: inout Room) throws {
        let kinds: [(name: String, msgtype: String, item: [String: Any])] = [
            ("picture", "m.image", [UTType.png.identifier: try XCTUnwrap(Self.stripes(0).pngData())]),
            ("GIF", "m.image", [UTType.gif.identifier: try gif()]),
            ("video", "m.video", [UTType.mpeg4Movie.identifier: try movie()]),
            ("file", "m.file", [UTType.pdf.identifier: pdf()]),
        ]
        for kind in kinds {
            goUp(app)
            UIPasteboard.general.items = [kind.item]
            // On a wide iPad the thread's room stands at its left, with a field and a Senden of its own.
            let threads = app.textViews["Antworten…"].firstMatch
            let composer = RedDotsRig.isPad && threads.exists ? threads : app.textViews["room-message_composer"].firstMatch
            composer.press(forDuration: 1.2)
            let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Einsetzen", "Paste"])).firstMatch
            XCTAssertTrue(paste.waitForExistence(timeout: 10), "\(kind.name): no paste in the composer's menu")
            paste.tap()
            XCTAssertTrue(app.buttons["composer.attachment"].firstMatch.waitForExistence(timeout: 60), "\(kind.name): not in the strip")
            XCTAssertTrue(app.buttons["room.jumpToEnd"].exists, "\(kind.name): the list is at its end before Senden")
            let send = app.buttons.matching(identifier: "room-send_button")
            (send.allElementsBoundByIndex.max { $0.frame.minX < $1.frame.minX } ?? send.firstMatch).tap()
            try checkSent(app, &room, kind.msgtype, kind.name)
        }
    }

    /// Towards older messages until the end is out of sight.
    private func goUp(_ app: XCUIApplication) {
        let toEnd = app.buttons["room.jumpToEnd"]
        if toEnd.waitForExistence(timeout: 5) { return }
        for _ in 0..<4 { app.swipeDown() }
        XCTAssertTrue(toEnd.waitForExistence(timeout: 10), "the list did not leave its end")
    }

    private func checkSent(_ app: XCUIApplication, _ room: inout Room, _ msgtype: String, _ name: String) throws {
        room.ids.append(try XCTUnwrap(try room.me.sent(msgtype, in: room.id, besides: room.ids), "\(name): not on the server"))
        try check(app, room, shows: room.ids.count, name)
    }

    // MARK: What is sent

    /// Black and white, so that `isDrawn` sees it.
    private static func stripes(_ shift: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160), format: format).image { context in
            for n in 0..<6 {
                ((n + shift) % 2 == 0 ? UIColor.black : .white).setFill()
                context.fill(CGRect(x: n * 40, y: 0, width: 40, height: 160))
            }
        }
    }

    private func gif() throws -> Data {
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        for n in 0..<2 {
            CGImageDestinationAddImage(file, try XCTUnwrap(Self.stripes(n).cgImage),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.5]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return data as Data
    }

    private func pdf() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200)).pdfData { context in
            context.beginPage()
            Self.stripes(0).draw(at: .zero)
        }
    }

    /// One second, still.
    private func movie() throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: 240, AVVideoHeightKey: 160])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 240, kCVPixelBufferHeightKey as String: 160,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "no video: \(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(frames.pixelBufferPool), &made)
        let buffer = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 240, height: 160, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
        try XCTUnwrap(context).draw(try XCTUnwrap(Self.stripes(0).cgImage), in: CGRect(x: 0, y: 0, width: 240, height: 160))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for n in 0..<30 {
            XCTAssertTrue(waitUntil(timeout: 5) { input.isReadyForMoreMediaData }, "the video takes no frame")
            XCTAssertTrue(frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30)))
        }
        input.markAsFinished()
        let done = expectation(description: "the video is written")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 30)
        return try Data(contentsOf: url)
    }
}
