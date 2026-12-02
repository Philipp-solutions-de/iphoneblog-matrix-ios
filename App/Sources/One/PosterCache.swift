import SwiftUI
import UIKit

/// Episode posters, kept so the cover flow shows them at once (Thorsten, 2026-12-02: "faster
/// (cached?) loading"). Decoded pictures stay in memory; the files stay on disk in a URLCache
/// of their own, so a new launch reads them from there and not from the network. AsyncImage
/// kept neither: every appearance asked the network again and faded the picture in.
@MainActor
final class PosterCache {
    static let shared = PosterCache()

    private let memory = NSCache<NSURL, UIImage>()
    private var loading: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 200 * 1024 * 1024,
                                   directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                                       .appending(path: "posters", directoryHint: .isDirectory))
        // A poster's file does not change under its address: the disk copy is good without asking.
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    private init() { memory.countLimit = 120 }

    /// The picture, if it is already in memory.
    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    /// The picture from memory, disk or network, decoded off the main thread at screen size.
    func image(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        if let task = loading[url] { return await task.value }
        let session = session
        let task = Task<UIImage?, Never> {
            guard let (data, _) = try? await session.data(from: url) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 1280, height: 720))
            }.value
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    /// Loads the posters before they come into view.
    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil && loading[url] == nil {
            Task { _ = await image(url) }
        }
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
