import CryptoKit
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Episode posters, kept so the cover flow shows them at once (Thorsten, 2026-12-02: "faster
/// (cached?) loading"; 2026-12-04: no "loading" while spinning through all 500).
///
/// - **On disk, every poster, small.** Once the list is known, every poster is fetched in the
///   background, four at a time, scaled to the card at 3x (660 × 441) and kept as a small JPEG of
///   about 40 KB in Caches/posters-small: some 20 MB for all. Fetched once; a new launch reads them.
/// - **In memory, the ones around the centre**, decoded off the main thread from the small copy in
///   a few milliseconds: the cover flow keeps 30 either side ready, so a spin never waits.
@MainActor
final class PosterCache {
    static let shared = PosterCache()
    /// The card at 3x.
    static let pixels = CGSize(width: 660, height: 441)

    private let memory = NSCache<NSURL, UIImage>()
    private var loading: [URL: Task<UIImage?, Never>] = [:]
    private var keeping = false
    private let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appending(path: "posters-small", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private init() {
        // About 1.1 MB a decoded poster: all 60 of the cover flow, with room to spare.
        memory.totalCostLimit = 120 * 1024 * 1024
    }

    /// The picture, if it is already in memory.
    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    private func file(_ url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: hash + ".jpg")
    }

    /// The picture from memory, the small copy on disk, or the network (and then kept small).
    func image(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        if let task = loading[url] { return await task.value }
        let file = file(url)
        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) {
            if let image = Self.decode(file) { return image }
            guard await Self.fetchSmall(url, to: file) else { return nil }
            return Self.decode(file)
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            let bytes = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
            memory.setObject(image, forKey: url as NSURL, cost: bytes)
        }
        return image
    }

    /// Decodes these into memory before they come into view.
    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil && loading[url] == nil {
            Task { _ = await image(url) }
        }
    }

    /// Fetches every poster that has no small copy yet, four at a time, in the background.
    func keepOnDisk(_ urls: [URL]) {
        guard !keeping else { return }
        let missing = urls.filter { !FileManager.default.fileExists(atPath: file($0).path) }
        guard !missing.isEmpty else { return }
        keeping = true
        let pairs = missing.map { ($0, file($0)) }
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var next = pairs.makeIterator()
                for _ in 0..<4 {
                    guard let (url, file) = next.next() else { break }
                    group.addTask { _ = await Self.fetchSmall(url, to: file) }
                }
                while await group.next() != nil {
                    guard let (url, file) = next.next() else { continue }
                    group.addTask { _ = await Self.fetchSmall(url, to: file) }
                }
            }
            await MainActor.run { PosterCache.shared.keeping = false }
        }
    }

    /// Fetches the poster, scales it to the card and writes it as a small JPEG.
    nonisolated private static func fetchSmall(_ url: URL, to file: URL) async -> Bool {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: Int(pixels.width),
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary),
              let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(out)
    }

    /// The small copy, decoded now (not on first draw on the main thread).
    nonisolated private static func decode(_ file: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A poster from `PosterCache`: shown in the first frame when it is in memory, without a fade.
struct CachedPoster: View {
    let url: URL
    @State private var image: UIImage?

    init(url: URL) {
        self.url = url
        _image = State(initialValue: PosterCache.shared.cached(url))
    }

    var body: some View {
        // Over a clear base: on an empty Group the task never runs.
        Color.clear.overlay {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .task(id: url) {
            image = PosterCache.shared.cached(url)
            if image == nil { image = await PosterCache.shared.image(url) }
        }
    }
}

/// The full pictures, for the Mediathek carousel, an episode's page and the lock screen: fetched
/// once, decoded off the main thread and kept, so a card and its reflection share one and a card
/// that comes back has it in its first frame. An
/// `AsyncImage` in each fetched the picture again whenever the card came back and left the
/// decoding to the main thread, in the middle of a swipe (hub#155).
@MainActor
final class HeroPosters {
    static let shared = HeroPosters()
    /// Longer than the widest card on an iPad at 2x (about 1,850 pixels); a smaller picture stays as it is.
    nonisolated static let maxPixels = 2048

    private let memory = NSCache<NSURL, UIImage>()
    private var loading: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        // About 3.5 MB a picture of 1250 x 703: the carousel's five several times over.
        memory.totalCostLimit = 60 * 1024 * 1024
    }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func image(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        if let task = loading[url] { return await task.value }
        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return Self.decode(data)
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            memory.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
    }

    /// The picture, decoded now (not on first draw on the main thread).
    nonisolated static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A full picture from `HeroPosters`: there in the first frame when it is in memory, else faded in
/// over the small copy (`CachedPoster`) once loaded.
struct HeroPoster: View {
    let url: URL
    @State private var image: UIImage?

    init(url: URL) {
        self.url = url
        _image = State(initialValue: HeroPosters.shared.cached(url))
    }

    var body: some View {
        // Over a clear base: on an empty Group the task never runs.
        Color.clear.overlay {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .task(id: url) {
            image = HeroPosters.shared.cached(url)
            guard image == nil, let loaded = await HeroPosters.shared.image(url), !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}
