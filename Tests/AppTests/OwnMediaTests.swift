// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
@testable import iphoneblog
import ImageIO
import MatrixRustSDK
import UniformTypeIdentifiers
import XCTest

/// The #two media components (App/Sources/OwnChat/Media): preparing pictures for sending,
/// sizing in a row, cache keys, the loader's caches and the blurhash.
final class OwnMediaTests: XCTestCase {
    // MARK: Preparing pictures

    func testLargePhotoIsResizedTo2560() throws {
        let data = try Self.image(width: 4000, height: 3000, type: .jpeg)
        let prepared = try MediaPreparer.prepareImage(data: data, type: .jpeg)
        XCTAssertEqual(prepared.kind, .image)
        XCTAssertEqual(prepared.width, 2560)
        XCTAssertEqual(prepared.height, 1920)
        XCTAssertEqual(prepared.mimeType, "image/jpeg")
        XCTAssertEqual(prepared.fileURL.pathExtension, "jpg")
        let props = try Self.properties(of: prepared.fileURL)
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 2560)
        XCTAssertEqual(prepared.size, try Data(contentsOf: prepared.fileURL).count)
    }

    func testSmallPhotoKeepsItsSize() throws {
        let data = try Self.image(width: 640, height: 480, type: .jpeg)
        let prepared = try MediaPreparer.prepareImage(data: data, type: .jpeg)
        XCTAssertEqual(prepared.width, 640)
        XCTAssertEqual(prepared.height, 480)
    }

    func testHEICBecomesJPEG() throws {
        guard let data = try? Self.image(width: 800, height: 600, type: .heic) else {
            throw XCTSkip("This simulator cannot write HEIC")
        }
        let prepared = try MediaPreparer.prepareImage(data: data, type: .heic)
        XCTAssertEqual(prepared.mimeType, "image/jpeg")
        XCTAssertEqual(prepared.fileURL.pathExtension, "jpg")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(prepared.fileURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
    }

    func testLocationAndCameraDataAreStripped() throws {
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 53.55, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 9.99, kCGImagePropertyGPSLongitudeRef: "E"]
        let exif: [CFString: Any] = [kCGImagePropertyExifLensModel: "Testobjektiv"]
        let data = try Self.image(width: 1000, height: 800, type: .jpeg,
                                  properties: [kCGImagePropertyGPSDictionary: gps, kCGImagePropertyExifDictionary: exif])
        // The input really carries the location.
        let input = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertNotNil((CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary])

        let prepared = try MediaPreparer.prepareImage(data: data, type: .jpeg)
        let props = try Self.properties(of: prepared.fileURL)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        let outExif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(outExif?[kCGImagePropertyExifLensModel])
        let thumbnail = try XCTUnwrap(prepared.thumbnail)
        XCTAssertNil(try Self.properties(of: thumbnail.fileURL)[kCGImagePropertyGPSDictionary])
    }

    func testRotatedPhotoIsWrittenUpright() throws {
        // Orientation 6: stored 400×200, shown 200×400.
        let data = try Self.image(width: 400, height: 200, type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
        let prepared = try MediaPreparer.prepareImage(data: data, type: .jpeg)
        XCTAssertEqual(prepared.width, 200)
        XCTAssertEqual(prepared.height, 400)
        let props = try Self.properties(of: prepared.fileURL)
        XCTAssertEqual(props[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    func testPNGStaysPNGAndGIFStaysAsItIs() throws {
        let png = try MediaPreparer.prepareImage(data: Self.image(width: 300, height: 300, type: .png), type: .png)
        XCTAssertEqual(png.mimeType, "image/png")
        XCTAssertEqual(png.fileURL.pathExtension, "png")

        let gifData = try Self.animatedGIF()
        let gif = try MediaPreparer.prepareImage(data: gifData, type: .gif)
        XCTAssertEqual(gif.mimeType, "image/gif")
        XCTAssertTrue(gif.isAnimated)
        XCTAssertEqual(try Data(contentsOf: gif.fileURL), gifData)
        XCTAssertEqual(gif.width, 40)
    }

    func testThumbnailAndBlurhashComeAlong() throws {
        let prepared = try MediaPreparer.prepareImage(data: Self.image(width: 3000, height: 1500, type: .jpeg), type: .jpeg)
        let thumbnail = try XCTUnwrap(prepared.thumbnail)
        XCTAssertEqual(thumbnail.width, 800)
        XCTAssertEqual(thumbnail.height, 400)
        XCTAssertEqual(thumbnail.mimeType, "image/jpeg")
        XCTAssertEqual(prepared.blurhash?.count, 28)
    }

    func testFileNamesCarryTheDate() {
        let date = Date(timeIntervalSince1970: 1_796_390_000) // 2026-12-04 in UTC
        let name = MediaPreparer.fileBaseName(prefix: "Bild", date: date)
        XCTAssertTrue(name.hasPrefix("Bild_2026-12-0"), name)
        XCTAssertEqual(name.count, "Bild_2026-12-04_15-30-12".count)
    }

    // MARK: Sizing

    func testDisplaySizeKeepsTheAspectRatio() {
        // Landscape, wider than the row.
        XCTAssertEqual(MediaSizing.displaySize(width: 4000, height: 3000, maxWidth: 280, maxHeight: 360), CGSize(width: 280, height: 210))
        // Portrait, taller than the box.
        XCTAssertEqual(MediaSizing.displaySize(width: 1000, height: 2000, maxWidth: 280, maxHeight: 360), CGSize(width: 180, height: 360))
        // Small pictures are not blown up.
        XCTAssertEqual(MediaSizing.displaySize(width: 120, height: 90, maxWidth: 280, maxHeight: 360), CGSize(width: 120, height: 90))
    }

    func testDisplaySizeForMissingOrOddSizes() {
        // No size in the event: a 4:3 box.
        XCTAssertEqual(MediaSizing.displaySize(width: nil, height: nil, maxWidth: 280, maxHeight: 360), CGSize(width: 280, height: 210))
        XCTAssertEqual(MediaSizing.displaySize(width: 0, height: 100, maxWidth: 280, maxHeight: 360), CGSize(width: 280, height: 210))
        // A thin strip keeps a tappable minimum height.
        XCTAssertEqual(MediaSizing.displaySize(width: 3000, height: 20, maxWidth: 280, maxHeight: 360).height, MediaSizing.minSide)
    }

    func testThumbnailPixelsAreCapped() {
        XCTAssertEqual(MediaSizing.thumbnailPixels(for: CGSize(width: 280, height: 210), scale: 3), CGSize(width: 840, height: 630))
        let big = MediaSizing.thumbnailPixels(for: CGSize(width: 400, height: 400), scale: 3)
        XCTAssertEqual(big.width, MediaLoader.rowPixels)
    }

    func testFitScalesUpAndDown() {
        XCTAssertEqual(MediaSizing.fit(CGSize(width: 100, height: 50), in: CGSize(width: 400, height: 400)), CGSize(width: 400, height: 200))
        XCTAssertEqual(MediaSizing.fit(CGSize(width: 1000, height: 2000), in: CGSize(width: 400, height: 400)), CGSize(width: 200, height: 400))
    }

    // MARK: Cache keys and the loader

    func testCacheKeys() {
        let url = "mxc://localhost/abc"
        XCTAssertEqual(MediaLoader.cacheKey(url: url), url)
        XCTAssertEqual(MediaLoader.cacheKey(url: url, thumbnail: CGSize(width: 840, height: 630.4)), "mxc://localhost/abc#840x630")
        XCTAssertNotEqual(MediaLoader.cacheKey(url: url, thumbnail: CGSize(width: 840, height: 630)),
                          MediaLoader.cacheKey(url: url, thumbnail: CGSize(width: 420, height: 315)))
        XCTAssertEqual(MediaLoader.cacheKey(url: url, thumbnail: .zero), url)
        let name = MediaLoader.diskName(for: url)
        XCTAssertEqual(name.count, 64)
        XCTAssertEqual(name, MediaLoader.diskName(for: url))
        XCTAssertNotEqual(name, MediaLoader.diskName(for: url + "#1x1"))
        XCTAssertNotEqual(MediaLoader.imageKey(url, maxPixels: 1024), MediaLoader.imageKey(url, maxPixels: 1024, animate: false))
    }

    func testSafeFileNames() {
        XCTAssertEqual(MediaLoader.safeFileName("a/b:c.pdf"), "a-b-c.pdf")
        XCTAssertEqual(MediaLoader.safeFileName("  "), "Datei")
        XCTAssertEqual(MediaLoader.safeFileName(".hidden"), "Datei.hidden")
    }

    func testLoaderSharesRequestsAndKeepsBytesOnDisk() async throws {
        let fetcher = CountingFetcher(data: try Self.image(width: 64, height: 48, type: .png))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OwnMediaTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try MediaSource.fromUrl(url: "mxc://localhost/shared")

        let loader = MediaLoader(fetcher: fetcher, diskDirectory: folder)
        async let first = loader.data(for: source)
        async let second = loader.data(for: source)
        let (a, b) = try await (first, second)
        XCTAssertEqual(a, b)
        XCTAssertEqual(fetcher.contentCalls, 1)

        // A new loader (a new launch) finds the bytes on disk.
        let again = MediaLoader(fetcher: fetcher, diskDirectory: folder)
        _ = try await again.data(for: source)
        XCTAssertEqual(fetcher.contentCalls, 1)

        // Thumbnails are their own entries.
        _ = try await again.thumbnailData(for: source, size: CGSize(width: 32, height: 24))
        XCTAssertEqual(fetcher.thumbnailCalls, 1)
    }

    func testLoaderDecodesAndCachesImages() async throws {
        let fetcher = CountingFetcher(data: try Self.image(width: 2000, height: 1000, type: .jpeg))
        let loader = MediaLoader(fetcher: fetcher, diskDirectory: nil)
        let source = try MediaSource.fromUrl(url: "mxc://localhost/decode")
        XCTAssertNil(loader.cachedImage(for: source))
        let image = try await loader.image(for: source, maxPixels: 500)
        XCTAssertEqual(image.size.width * image.scale, 500)
        XCTAssertNotNil(loader.cachedImage(for: source, maxPixels: 500))
        _ = try await loader.image(for: source, maxPixels: 500)
        XCTAssertEqual(fetcher.contentCalls, 1)
    }

    func testAnimatedGIFDecodesAsAnimation() throws {
        let image = try XCTUnwrap(MediaDecoder.decode(try Self.animatedGIF(), maxPixels: 100))
        XCTAssertEqual(image.images?.count, 3)
        XCTAssertEqual(image.duration, 0.6, accuracy: 0.01)
        let still = try XCTUnwrap(MediaDecoder.decode(try Self.animatedGIF(), maxPixels: 100, animate: false))
        XCTAssertNil(still.images)
    }

    // MARK: Sending

    func testBlurhashOfASolidColour() {
        // Mid grey, 8×8. The DC is the colour itself; each AC component, being grey too, has
        // equal red, green and blue. (The basis is sampled at pixel indices, so a flat picture
        // still has small non-zero AC terms, as in the reference encoder.)
        let pixels = [UInt8](repeating: 128, count: 8 * 8 * 4)
        let hash = Blurhash.encode(pixels: pixels, width: 8, height: 8, componentsX: 4, componentsY: 3)
        XCTAssertEqual(hash.count, 28)
        XCTAssertEqual(hash.first, "L") // 4×3 components: 3 + 2×9 = 21 = "L"
        XCTAssertEqual(String(hash.dropFirst(2).prefix(4)), Blurhash.base83((128 << 16) + (128 << 8) + 128, length: 4))
        let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~")
        let ac = Array(hash.dropFirst(6))
        for index in stride(from: 0, to: ac.count, by: 2) {
            let value = digits.firstIndex(of: ac[index])! * 83 + digits.firstIndex(of: ac[index + 1])!
            let (r, g, b) = (value / 361, (value / 19) % 19, value % 19)
            XCTAssertEqual(r, g)
            XCTAssertEqual(g, b)
        }
    }

    /// A double tap on Senden lets one send through, not two.
    func testUploadPreviewSendsOnce() {
        var gate = SendGate()
        XCTAssertFalse(gate.isClosed)
        XCTAssertTrue(gate.pass())
        XCTAssertFalse(gate.pass())
        XCTAssertTrue(gate.isClosed)
    }

    /// A sender that is sending refuses a second send; after it ends, the next one may start.
    @MainActor func testSenderRefusesASecondSendWhileSending() {
        let sender = MediaSender()
        XCTAssertTrue(sender.beginSending())
        XCTAssertEqual(sender.state, .sending(nil))
        XCTAssertFalse(sender.beginSending())
        sender.cancel()
        XCTAssertTrue(sender.beginSending())
    }

    func testThreadRelation() throws {
        let json = MediaSender.threadRelationJSON(root: "$root")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let relation = try XCTUnwrap(object["m.relates_to"] as? [String: Any])
        XCTAssertEqual(relation["rel_type"] as? String, "m.thread")
        XCTAssertEqual(relation["event_id"] as? String, "$root")
        XCTAssertEqual(relation["is_falling_back"] as? Bool, true)
        XCTAssertEqual((relation["m.in_reply_to"] as? [String: Any])?["event_id"] as? String, "$root")
    }

    func testAttachmentInfoForAPicture() throws {
        let prepared = try MediaPreparer.prepareImage(data: Self.image(width: 1200, height: 900, type: .jpeg), type: .jpeg)
        guard case .image(let info, let thumbnailSource) = MediaSender.attachment(for: prepared) else {
            return XCTFail("not an image")
        }
        XCTAssertEqual(info.width, 1200)
        XCTAssertEqual(info.height, 900)
        XCTAssertEqual(info.mimetype, "image/jpeg")
        XCTAssertEqual(info.thumbnailInfo?.width, 800)
        XCTAssertEqual(info.blurhash, prepared.blurhash)
        XCTAssertEqual(thumbnailSource, .file(filename: prepared.thumbnail!.fileURL.path))
    }

    // MARK: Helpers

    /// A test picture with a gradient, encoded as `type`, with extra metadata.
    static func image(width: Int, height: Int, type: UTType, properties: [CFString: Any] = [:]) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [CGColor(red: 0, green: 0.5, blue: 0.5, alpha: 1), CGColor(red: 1, green: 0.4, blue: 0.4, alpha: 1)] as CFArray,
                                  locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let image = try XCTUnwrap(context.makeImage())
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.featureUnsupported)
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.featureUnsupported) }
        return out as Data
    }

    /// A 40×30 GIF with three frames of 0.2 s.
    static func animatedGIF() throws -> Data {
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, 3, nil))
        for shade in [0.2, 0.5, 0.8] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(red: shade, green: 0.3, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    static func properties(of url: URL) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }
}

/// Answers every request with the same bytes and counts them.
private final class CountingFetcher: MediaFetching, @unchecked Sendable {
    let data: Data
    private let lock = NSLock()
    private var content = 0
    private var thumbnails = 0

    init(data: Data) { self.data = data }

    var contentCalls: Int { lock.withLock { content } }
    var thumbnailCalls: Int { lock.withLock { thumbnails } }

    func getMediaContent(mediaSource: MediaSource) async throws -> Data {
        lock.withLock { content += 1 }
        try await Task.sleep(for: .milliseconds(50))
        return data
    }

    func getMediaThumbnail(mediaSource: MediaSource, width: UInt64, height: UInt64) async throws -> Data {
        lock.withLock { thumbnails += 1 }
        return data
    }
}

#endif
