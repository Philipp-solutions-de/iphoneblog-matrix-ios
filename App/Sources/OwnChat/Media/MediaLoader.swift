// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// Loads Matrix media through the SDK client for the #two chat.
//
// Three layers: decoded images in memory (NSCache), raw bytes on disk (Caches/OwnMedia), and
// the SDK. A request already in flight is shared, not sent twice. Decoding and scaling run in
// a detached task, never on the main thread, so a row draws a ready bitmap.

import CryptoKit
import Foundation
import ImageIO
import MatrixRustSDK
import UIKit
import UniformTypeIdentifiers

/// The SDK calls MediaLoader needs. `Client` conforms; tests and previews can fake it.
protocol MediaFetching: AnyObject, Sendable {
    func getMediaContent(mediaSource: MediaSource) async throws -> Data
    func getMediaThumbnail(mediaSource: MediaSource, width: UInt64, height: UInt64) async throws -> Data
}

extension Client: MediaFetching {}

final class MediaLoader: @unchecked Sendable {
    /// The longest side, in pixels, a timeline row ever needs: 320 pt at 3x is 960.
    static let rowPixels: CGFloat = 1024
    /// The longest side the viewer decodes a picture at (a 48 MP photo is never decoded whole).
    static let viewerPixels: CGFloat = 4096

    private let fetcher: MediaFetching
    private let client: Client?
    private let images = NSCache<NSString, UIImage>()
    private let disk: URL?
    private let inFlight = InFlight()

    /// - Parameters:
    ///   - client: the signed-in SDK client.
    ///   - diskDirectory: where raw bytes are kept; nil keeps nothing on disk.
    convenience init(client: Client, diskDirectory: URL? = MediaLoader.defaultDiskDirectory) {
        self.init(fetcher: client, client: client, diskDirectory: diskDirectory)
    }

    init(fetcher: MediaFetching, client: Client? = nil, diskDirectory: URL?) {
        self.fetcher = fetcher
        self.client = client
        disk = diskDirectory
        images.totalCostLimit = 96 * 1024 * 1024
        if let diskDirectory {
            try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        }
    }

    static var defaultDiskDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("OwnMedia", isDirectory: true)
    }

    // MARK: Keys

    /// The cache key of a source at a thumbnail size (nil: the original).
    /// The mxc URL names the media; an encrypted file has its own mxc too.
    static func cacheKey(url: String, thumbnail size: CGSize? = nil) -> String {
        guard let size, size.width > 0, size.height > 0 else { return url }
        return "\(url)#\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    /// The file name on disk for a key: a SHA-256, so any URL makes a safe name.
    static func diskName(for key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The key of a decoded image: the bytes' key plus the pixel size it was decoded at.
    static func imageKey(_ key: String, maxPixels: CGFloat, animate: Bool = true) -> String {
        "\(key)@\(Int(maxPixels))" + (animate ? "" : "-still")
    }

    // MARK: Bytes

    /// The original bytes of a source (encrypted media comes back decrypted).
    func data(for source: MediaSource) async throws -> Data {
        let fetcher = fetcher
        return try await bytes(key: Self.cacheKey(url: source.url())) {
            try await fetcher.getMediaContent(mediaSource: source)
        }
    }

    /// The server's thumbnail of a source, at least `size` pixels (the server picks the nearest).
    func thumbnailData(for source: MediaSource, size: CGSize) async throws -> Data {
        let fetcher = fetcher
        return try await bytes(key: Self.cacheKey(url: source.url(), thumbnail: size)) {
            try await fetcher.getMediaThumbnail(mediaSource: source, width: UInt64(size.width.rounded()),
                                                height: UInt64(size.height.rounded()))
        }
    }

    private func bytes(key: String, fetch: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let data = readDisk(key) { return data }
        let data = try await inFlight.run(key: key, fetch)
        writeDisk(key, data)
        return data
    }

    private func readDisk(_ key: String) -> Data? {
        guard let disk else { return nil }
        return try? Data(contentsOf: disk.appendingPathComponent(Self.diskName(for: key)))
    }

    private func writeDisk(_ key: String, _ data: Data) {
        guard let disk else { return }
        try? data.write(to: disk.appendingPathComponent(Self.diskName(for: key)), options: .atomic)
    }

    // MARK: Images

    /// A decoded image already in memory, for drawing without a placeholder flash.
    func cachedImage(for source: MediaSource, thumbnail size: CGSize? = nil, maxPixels: CGFloat = MediaLoader.rowPixels,
                     animate: Bool = true) -> UIImage? {
        images.object(forKey: Self.imageKey(Self.cacheKey(url: source.url(), thumbnail: size), maxPixels: maxPixels, animate: animate) as NSString)
    }

    /// The picture decoded off the main thread, no larger than `maxPixels` on its long side.
    /// With `thumbnail`, the server's thumbnail at that size; else the original.
    /// An animated GIF comes back as an animated UIImage unless `animate` is false.
    func image(for source: MediaSource, thumbnail size: CGSize? = nil, maxPixels: CGFloat = MediaLoader.rowPixels,
               animate: Bool = true) async throws -> UIImage {
        let key = Self.cacheKey(url: source.url(), thumbnail: size)
        let imageKey = Self.imageKey(key, maxPixels: maxPixels, animate: animate)
        if let image = images.object(forKey: imageKey as NSString) { return image }
        let data: Data
        if let size {
            data = try await thumbnailData(for: source, size: size)
        } else {
            data = try await self.data(for: source)
        }
        let image = try await Task.detached(priority: .userInitiated) {
            guard let image = MediaDecoder.decode(data, maxPixels: maxPixels, animate: animate) else { throw MediaLoaderError.notAnImage }
            return image
        }.value
        images.setObject(image, forKey: imageKey as NSString, cost: MediaDecoder.cost(of: image))
        return image
    }

    // MARK: Files

    /// The media as a file in a temporary folder, named `filename`, for QuickLook and sharing.
    /// `progress` gets 0...1 while the bytes come down when the size is known, and 1 at the end.
    /// Plain media streams from the server with progress; encrypted media, or any failure,
    /// goes through the SDK in one piece.
    func file(for source: MediaSource, filename: String, progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OwnMediaFiles", isDirectory: true)
            .appendingPathComponent(Self.diskName(for: source.url()), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(Self.safeFileName(filename))
        if FileManager.default.fileExists(atPath: target.path) {
            progress?(1)
            return target
        }
        if let cached = readDisk(Self.cacheKey(url: source.url())) {
            try cached.write(to: target, options: .atomic)
        } else if let downloaded = try? await download(source, progress: progress) {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: downloaded, to: target)
        } else {
            try await data(for: source).write(to: target, options: .atomic)
        }
        progress?(1)
        return target
    }

    /// A file name without path separators, never empty.
    static func safeFileName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty || cleaned.hasPrefix(".") ? "Datei" + cleaned : cleaned
    }

    /// The authenticated media download (Matrix 1.11) to a temporary file, with progress.
    /// Nil for encrypted media and for anything but a 200.
    private func download(_ source: MediaSource, progress: (@Sendable (Double) -> Void)?) async throws -> URL? {
        guard let client, !source.toJson().contains("\"key\""),
              let mxc = URL(string: source.url()), mxc.scheme == "mxc", let server = mxc.host else { return nil }
        let token = try client.session().accessToken
        var base = client.homeserver()
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/_matrix/client/v1/media/download/\(server)\(mxc.path)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let watcher = DownloadProgress(report: progress)
        let (file, response) = try await URLSession.shared.download(for: request, delegate: watcher)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return file
    }

    /// Empties the memory cache and the files on disk.
    func clear() {
        images.removeAllObjects()
        if let disk {
            try? FileManager.default.removeItem(at: disk)
            try? FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        }
    }
}

enum MediaLoaderError: Error {
    case notAnImage
}

/// Hands a download task's progress to a closure.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: (@Sendable (Double) -> Void)?
    private var observation: NSKeyValueObservation?

    init(report: (@Sendable (Double) -> Void)?) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let report else { return }
        observation = task.progress.observe(\.fractionCompleted) { progress, _ in
            report(progress.fractionCompleted)
        }
    }
}

/// Requests in flight by key: a second caller waits for the first one's result.
private actor InFlight {
    private var tasks: [String: Task<Data, Error>] = [:]

    func run(key: String, _ fetch: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let task = tasks[key] { return try await task.value }
        let task = Task { try await fetch() }
        tasks[key] = task
        defer { tasks[key] = nil }
        return try await task.value
    }
}

/// Image decoding off the main thread: still pictures as ready bitmaps, GIFs as animations.
enum MediaDecoder {
    /// At most this many frames of an animation are kept; the rest are dropped evenly.
    static let maxFrames = 120

    static func decode(_ data: Data, maxPixels: CGFloat, animate: Bool = true) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let count = CGImageSourceGetCount(source)
        if animate, count > 1 { return animated(source, count: count, maxPixels: maxPixels) }
        guard let frame = thumbnail(source, index: 0, maxPixels: maxPixels) else { return nil }
        return UIImage(cgImage: frame)
    }

    /// One frame, upright, decoded at no more than `maxPixels` on its long side.
    static func thumbnail(_ source: CGImageSource, index: Int, maxPixels: CGFloat) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixels)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    private static func animated(_ source: CGImageSource, count: Int, maxPixels: CGFloat) -> UIImage? {
        let step = max(1, Int((Double(count) / Double(maxFrames)).rounded(.up)))
        var frames: [UIImage] = []
        var duration: Double = 0
        for index in stride(from: 0, to: count, by: step) {
            guard let frame = thumbnail(source, index: index, maxPixels: maxPixels) else { continue }
            frames.append(UIImage(cgImage: frame))
            duration += frameDuration(source, index: index) * Double(step)
        }
        guard let first = frames.first else { return nil }
        if frames.count == 1 { return first }
        return UIImage.animatedImage(with: frames, duration: max(duration, 0.1))
    }

    /// A GIF frame's delay; browsers treat delays under 20 ms as 100 ms, and so do we.
    static func frameDuration(_ source: CGImageSource, index: Int) -> Double {
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let png = props?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
            ?? (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
            ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }

    static func cost(of image: UIImage) -> Int {
        let frames = max(1, image.images?.count ?? 1)
        return Int(image.size.width * image.scale * image.size.height * image.scale * 4) * frames
    }
}

#endif
