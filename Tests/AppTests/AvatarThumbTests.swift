import Foundation
import XCTest
@testable import iphoneblog

/// Small avatars load as the server's 96 × 96 crop (hub#151, Thorsten 2026-12-23: "Ja, beide"),
/// larger ones keep the old copy, and a crop once loaded comes from the disk.
final class AvatarThumbTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("avatar-crops-\(UUID().uuidString)")
        ThumbStub.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func store() -> AvatarThumbStore {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ThumbStub.self]
        return AvatarThumbStore(folder: folder, session: URLSession(configuration: config))
    }

    /// The timeline's 32 pt at 3x (96), read receipts and our 20 and 28 pt avatars take the crop;
    /// a 36 pt avatar at 3x (108) and anything not square keep the old copy.
    func testOnlySquareAvatarsOfAtMost96PixelsTakeTheCrop() {
        XCTAssertTrue(AvatarThumb.serves(width: 96, height: 96), "timeline, 32 pt at 3x")
        XCTAssertTrue(AvatarThumb.serves(width: 48, height: 48), "read receipt, 16 pt at 3x")
        XCTAssertTrue(AvatarThumb.serves(width: 84, height: 84), "our 28 pt avatar")
        XCTAssertFalse(AvatarThumb.serves(width: 108, height: 108), "36 pt at 3x would be drawn blurred")
        XCTAssertFalse(AvatarThumb.serves(width: 96, height: 72), "not square: a picture, not an avatar")
        XCTAssertFalse(AvatarThumb.serves(width: 0, height: 0))
    }

    func testTheCropsAddress() {
        XCTAssertEqual(AvatarThumb.path(for: "mxc://example.org/AbC123"),
                       "/_matrix/client/v1/media/thumbnail/example.org/AbC123?width=96&height=96&method=crop")
        XCTAssertNil(AvatarThumb.path(for: "https://example.org/a.png"))
        XCTAssertNil(AvatarThumb.path(for: "mxc://example.org"))
        XCTAssertNil(AvatarThumb.path(for: "mxc://example.org/a/b"))
    }

    /// Loaded once, the crop comes from the disk, also after a new start (a new store).
    func testACropIsLoadedOnceAndThenKeptOnDisk() async {
        let path = "/_matrix/client/v1/media/thumbnail/example.org/face"
        ThumbStub.answers[path] = (200, Data("crop".utf8))
        let first = await store().load("mxc://example.org/face", homeserver: "https://hs.example.org", token: "t")
        XCTAssertEqual(first, Data("crop".utf8))
        XCTAssertEqual(ThumbStub.requests, [path + "?width=96&height=96&method=crop"])
        XCTAssertEqual(ThumbStub.authorization, "Bearer t")
        let again = await store().load("mxc://example.org/face", homeserver: "https://hs.example.org", token: "t")
        XCTAssertEqual(again, Data("crop".utf8))
        XCTAssertEqual(ThumbStub.requests.count, 1, "a kept crop was downloaded again")
    }

    /// Several avatars of one person drawn at once share one download.
    func testOneDownloadForAvatarsLoadingTogether() async {
        ThumbStub.answers["/_matrix/client/v1/media/thumbnail/example.org/same"] = (200, Data("x".utf8))
        let store = store()
        async let a = store.load("mxc://example.org/same", homeserver: "https://hs.example.org", token: "t")
        async let b = store.load("mxc://example.org/same", homeserver: "https://hs.example.org", token: "t")
        let both = await [a, b]
        XCTAssertEqual(both, [Data("x".utf8), Data("x".utf8)])
        let downloads = await store.downloads
        XCTAssertEqual(downloads, 1)
    }

    /// A refused answer or no token gives nil (the caller then loads as before), and nothing is kept.
    func testAFailedCropGivesNilAndKeepsNothing() async {
        ThumbStub.answers["/_matrix/client/v1/media/thumbnail/example.org/gone"] = (404, Data("{}".utf8))
        let refused = await store().load("mxc://example.org/gone", homeserver: "https://hs.example.org", token: "t")
        XCTAssertNil(refused)
        let noToken = await store().load("mxc://example.org/face", homeserver: "https://hs.example.org", token: nil)
        XCTAssertNil(noToken)
        XCTAssertEqual(ThumbStub.requests.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "a refused answer was kept")
    }

    /// Both places that draw avatars ask for the crop: our lists (AvatarStore) and Element X's
    /// timeline, through the loader that ChatKit's client proxy uses.
    func testBothAvatarPathsUseTheCrop() throws {
        // CI may run the bundle on another Mac than the one that built it: build.sh passes its root.
        let root = ProcessInfo.processInfo.environment["IPHONEBLOG_SOURCE_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let store = try String(contentsOf: root.appendingPathComponent("App/Sources/Screens/MemberAvatar.swift"), encoding: .utf8)
        XCTAssertTrue(store.contains("AvatarThumb.serves(width: UInt(pixels), height: UInt(pixels))"))
        XCTAssertTrue(store.contains("await AvatarThumb.load(url,"))
        XCTAssertTrue(store.contains("AvatarThumb.clear()"), "signing out must drop the last account's crops")
        let services = try String(contentsOf: root.appendingPathComponent("Vendor/ElementX/Shim/ChatKitServices.swift"), encoding: .utf8)
        XCTAssertTrue(services.contains("mediaLoader = AvatarThumbLoader(base: MediaLoader(client: client), client: client)"))
        XCTAssertTrue(services.contains("source.mimeType == nil && AvatarThumb.serves(width: width, height: height)"))
    }
}

/// Answers by path and records each request (path and query).
final class ThumbStub: URLProtocol {
    nonisolated(unsafe) static var answers: [String: (Int, Data)] = [:]
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var authorization: String?
    private static let lock = NSLock()

    static func reset() {
        answers = [:]
        requests = []
        authorization = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.lock.lock()
        Self.requests.append(url.path + (url.query.map { "?" + $0 } ?? ""))
        Self.authorization = request.value(forHTTPHeaderField: "Authorization")
        let (status, data) = Self.answers[url.path] ?? (500, Data())
        Self.lock.unlock()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
