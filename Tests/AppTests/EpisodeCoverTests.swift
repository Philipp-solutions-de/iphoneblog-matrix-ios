import MediaPlayer
import SwiftUI
import XCTest
@testable import iphoneblog

/// A poster as wide as the page is the full picture, not the small copy the cover flow keeps; the
/// small one stands in until the full one is there, and without a connection (ios#601).
///
/// The test picture is stripes two pixels wide, green and magenta. The full picture keeps them; in
/// the small copy, a third of the size, they run together to grey.
@MainActor
final class EpisodeCoverTests: XCTestCase {
    private static let size = CGSize(width: 2048, height: 1152)
    private static let stripes: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 1, green: 0, blue: 1, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0, green: 1, blue: 0, alpha: 1).setFill()
            for x in stride(from: 0, to: size.width, by: 4) { context.fill(CGRect(x: x, y: 0, width: 2, height: size.height)) }
        }
    }()

    private var windows: [UIWindow] = []
    private var players: [EpisodePlayer] = []

    override func setUp() async throws {
        try await super.setUp()
        PosterStub.reset(picture: Self.stripes)
        URLProtocol.registerClass(PosterStub.self)
    }

    override func tearDown() async throws {
        if let player = NowPlaying.current { player.stop() }
        windows.forEach { $0.isHidden = true }
        windows = []
        players = []
        URLProtocol.unregisterClass(PosterStub.self)
        try await super.tearDown()
    }

    // MARK: Pages

    func testThePodcastPageShowsTheFullPicture() async throws {
        let episode = try episode(podcast: true)
        let view = try show(AudioEpisodePage(episode: episode, player: try player(episode)))
        let sharp = try await waitUntil { self.shares(view).stripes > 0.05 }
        XCTAssertTrue(sharp, "the cover stays the small copy: \(shares(view))")
    }

    func testThePodcastPageShowsTheSmallCopyWithoutAConnection() async throws {
        let episode = try episode(podcast: true)
        let poster = try XCTUnwrap(episode.poster)
        let small = await PosterCache.shared.image(poster)
        XCTAssertNotNil(small)
        PosterStub.offline = true
        let view = try show(AudioEpisodePage(episode: episode, player: try player(episode)))
        let asked = try await waitUntil { PosterStub.requests == 2 }
        XCTAssertTrue(asked, "the full picture is asked for once")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertGreaterThan(shares(view).grey, 0.1, "the small copy stays")
    }

    func testTheVideoPagesPictureIsTheFullOne() async throws {
        let episode = try episode(podcast: false)
        let view = try show(EpisodePoster(episode: episode, entry: nil, showsNew: false, corner: 0, full: true))
        let sharp = try await waitUntil { self.shares(view).stripes > 0.05 }
        XCTAssertTrue(sharp, "the picture stays the small copy: \(shares(view))")
    }

    /// The cover flow and the lists: one fetch, for the small copy.
    func testACardKeepsToTheSmallCopy() async throws {
        let view = try show(EpisodePoster(episode: try episode(podcast: false), entry: nil, showsNew: false))
        let shown = try await waitUntil { self.shares(view).grey > 0.1 }
        XCTAssertTrue(shown)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(PosterStub.requests, 1)
        XCTAssertLessThan(shares(view).stripes, 0.01)
    }

    // MARK: Lock screen (the player takes it as `play()` does, which waits for the server's word on access)

    func testTheLockScreenGetsTheFullPicture() async throws {
        let player = try player(try episode(podcast: false))
        NowPlaying.take(player)
        let full = try await waitUntil { self.cover == Self.size }
        XCTAssertTrue(full, "\(String(describing: cover))")
    }

    func testTheLockScreenGetsAPodcastsSquareCover() async throws {
        let player = try player(try episode(podcast: true))
        NowPlaying.take(player)
        let full = try await waitUntil { self.cover == CGSize(width: 1152, height: 1152) }
        XCTAssertTrue(full, "\(String(describing: cover))")
    }

    /// Without a connection the small copy; the full picture with the next start.
    func testTheLockScreenKeepsTheSmallCopyUntilThereIsAConnection() async throws {
        let episode = try episode(podcast: false)
        let poster = try XCTUnwrap(episode.poster)
        _ = await PosterCache.shared.image(poster)
        PosterStub.offline = true
        let player = try player(episode)
        NowPlaying.take(player)
        let small = try await waitUntil { self.cover?.width == PosterCache.pixels.width && PosterStub.requests == 2 }
        XCTAssertTrue(small, "\(String(describing: cover))")

        PosterStub.offline = false
        try await Task.sleep(for: .milliseconds(200))
        NowPlaying.take(player)
        let full = try await waitUntil { self.cover == Self.size }
        XCTAssertTrue(full, "\(String(describing: cover))")
    }

    // MARK: Helpers

    private var cover: CGSize? {
        (MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.bounds.size
    }

    /// An episode with a poster of its own, so no test finds another's picture in a cache.
    private func episode(podcast: Bool) throws -> Episode {
        let id = UUID().uuidString
        let kind = podcast ? #""podcast""# : "null"
        let json = #"{"post_id":1,"number":null,"title":"T","published":"2026-12-05T06:00:00Z","duration_s":1532,"video_id":"\#(id)","poster":"https://\#(PosterStub.host)/\#(id).png","link":null,"notes_html":null,"manifest":null,"files":[],"captions":[],"kind":\#(kind),"week":49}"#
        return try JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    private func player(_ episode: Episode) throws -> EpisodePlayer {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "EpisodeCoverTests"))
        defaults.removePersistentDomain(forName: "EpisodeCoverTests")
        let player = EpisodePlayer(episode: episode, progress: PlaybackProgress(defaults: defaults))
        players.append(player) // the lock screen holds it only weakly
        return player
    }

    private func show(_ view: some View) throws -> UIView {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 800)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        windows.append(window)
        return window
    }

    private func waitUntil(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<50 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(200))
        }
        return condition()
    }

    /// How much of the view is clear green stripes, and how much the grey they run together to.
    private func shares(_ view: UIView) -> (stripes: Double, grey: Double) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = view.traitCollection.displayScale
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            _ = view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
        guard let cg = image.cgImage else { return (0, 0) }
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        data.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                    bytesPerRow: cg.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        var stripes = 0, grey = 0
        for pixel in stride(from: 0, to: data.count, by: 4) {
            let red = Int(data[pixel]), green = Int(data[pixel + 1]), blue = Int(data[pixel + 2])
            if green > 190, red < 90, blue < 90 { stripes += 1 }
            if (90...200).contains(green), abs(red - green) < 50, abs(blue - green) < 50 { grey += 1 }
        }
        let all = Double(cg.width * cg.height)
        return (Double(stripes) / all, Double(grey) / all)
    }
}

/// Answers for the posters' host in the shared session, or fails as without a connection.
private final class PosterStub: URLProtocol {
    static let host = "posters.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var picture = Data()
    nonisolated(unsafe) private static var isOffline = false
    nonisolated(unsafe) private static var count = 0

    static var requests: Int { lock.withLock { count } }
    static var offline: Bool {
        get { lock.withLock { isOffline } }
        set { lock.withLock { isOffline = newValue } }
    }

    static func reset(picture: Data) {
        lock.withLock {
            self.picture = picture
            isOffline = false
            count = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (data, offline) = Self.lock.withLock {
            Self.count += 1
            return (Self.picture, Self.isOffline)
        }
        guard !offline, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
