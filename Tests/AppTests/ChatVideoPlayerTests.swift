import AVFoundation
import SwiftUI
import WebKit
import XCTest
@testable import IBChatKit

/// A video in the chat stops when the reader is no longer with it (hub#252). The video is a file of this test's.
@MainActor
final class ChatVideoPlayerTests: XCTestCase {
    private var window: UIWindow!
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await film(at: folder.appending(path: "film.mp4"))
        try Data("<body><video src='film.mp4' width='160' playsinline muted autoplay loop></video></body>".utf8).write(to: folder.appending(path: "page.html"))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.isHidden = false
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func testItStopsWhenItLeavesTheScreen() async throws {
        let video = try await playing()
        video.removeFromSuperview()
        try await assertStops(video, "after it left the screen")
        try await assertWaitsOnceBack(video)
    }

    /// The same however long it was away: WebKit goes on with a video that it stopped itself.
    func testItWaitsForTheReaderOnceBack() async throws {
        for away in [Duration.milliseconds(50), .milliseconds(150), .seconds(1)] {
            let video = try await playing()
            video.removeFromSuperview()
            try await Task.sleep(for: away)
            try await assertWaitsOnceBack(video)
            video.removeFromSuperview()
        }
    }

    func testItStopsInTheBackground() async throws {
        let video = try await playing()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
        try await assertStops(video, "in the background")
    }

    func testItStopsForACall() async throws {
        let video = try await playing()
        func post(_ type: AVAudioSession.InterruptionType) {
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                                            userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
        }
        post(.ended)
        try await Task.sleep(for: .milliseconds(500))
        try await assertPlays(video, "the end of a call is no reason to stop")
        post(.began)
        try await assertStops(video, "for a call")
    }

    func testOneVideoAtATime() async throws {
        let first = try await playing()
        let second = try await playing()
        ChatVideoWebView.pauseAll(but: second)
        try await assertStops(first, "for the other one")
        try await assertPlays(second, "the one that starts stopped too")
        ChatKitLinks.pauseVideos()
        try await assertStops(second, "for one of the app's own players")
    }

    func testItPlaysOnIntoFullScreenAndBack() async throws {
        let video = try await playing()
        _ = try await video.evaluateJavaScript("document.body.webkitRequestFullscreen(); 0")
        try await assertPlaysOn(video, .inFullscreen, "into full screen")
        _ = try await video.evaluateJavaScript("document.webkitExitFullscreen(); 0")
        try await assertPlaysOn(video, .notInFullscreen, "back from full screen")
    }

    /// YouTube's notice comes a while after its page, and stands hidden in one that plays.
    func testAVideoThatMayNotPlayHereSaysSo() async throws {
        let video = ChatVideoWebView(startsPlaying: true)
        var refused = 0
        video.refused = { refused += 1 }
        video.frame = CGRect(x: 20, y: 120, width: 320, height: 180)
        window.addSubview(video)
        video.navigationDelegate = nil
        video.loadHTMLString("<body><yt-interstitial-view-model style='display:none'>Video nicht verfügbar</yt-interstitial-view-model></body>", baseURL: nil)
        // WebKit's first page of a run can take a slow Mac 20 s.
        let isThere = await waitUntil(60) { await self.answers(video, "document.readyState === 'complete' && !!document.querySelector('yt-interstitial-view-model')") }
        XCTAssertTrue(isThere, "the test's page does not load")
        // Time for a word that must not come.
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(refused, 0, "a hidden notice counts")
        _ = try await video.evaluateJavaScript("document.querySelector('yt-interstitial-view-model').style.display = 'block'; 0")
        _ = await waitUntil(10) { refused > 0 }
        XCTAssertEqual(refused, 1)
    }

    // MARK: Helpers

    private func playing() async throws -> ChatVideoWebView {
        let video = ChatVideoWebView(startsPlaying: true)
        video.frame = CGRect(x: 20, y: 120, width: 320, height: 180)
        window.addSubview(video)
        video.navigationDelegate = nil // which lets nothing but YouTube's page in
        video.loadFileURL(folder.appending(path: "page.html"), allowingReadAccessTo: folder)
        if await waitUntil(60, { await self.position(video) > 0.2 }) { return video }
        throw XCTestError(.timeoutWhileWaiting, userInfo: [NSLocalizedDescriptionKey: "the test's video does not play"])
    }

    private func assertStops(_ video: ChatVideoWebView, _ when: String, line: UInt = #line) async throws {
        for _ in 0..<30 {
            if await isPaused(video) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the video plays on \(when)", line: line)
    }

    private func assertWaitsOnceBack(_ video: ChatVideoWebView, line: UInt = #line) async throws {
        window.addSubview(video)
        try await Task.sleep(for: .seconds(1))
        let stands = await isPaused(video)
        XCTAssertTrue(stands, "it started again by itself", line: line)
    }

    private func assertPlaysOn(_ video: ChatVideoWebView, _ state: WKWebView.FullscreenState, _ when: String, line: UInt = #line) async throws {
        _ = await waitUntil(15) { video.fullscreenState == state }
        XCTAssertEqual(video.fullscreenState, state, "it did not go \(when)", line: line)
        try await Task.sleep(for: .seconds(1))
        try await assertPlays(video, "the video stopped on its way \(when)", line: line)
    }

    /// It goes on from where it is now.
    private func assertPlays(_ video: ChatVideoWebView, _ what: String, line: UInt = #line) async throws {
        let stands = await isPaused(video), from = await position(video)
        XCTAssertFalse(stands, what, line: line)
        let goesOn = await waitUntil(5) { await self.position(video) != from }
        XCTAssertTrue(goesOn, what, line: line)
    }

    private func waitUntil(_ seconds: Double, _ condition: @MainActor () async -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await condition()
    }

    private func answers(_ video: ChatVideoWebView, _ script: String) async -> Bool {
        (try? await video.evaluateJavaScript(script)) as? Bool ?? false
    }

    private func isPaused(_ video: ChatVideoWebView) async -> Bool {
        await answers(video, "document.querySelector('video').paused")
    }

    private func position(_ video: ChatVideoWebView) async -> Double {
        (try? await video.evaluateJavaScript("(document.querySelector('video') || {}).currentTime || 0")) as? Double ?? 0
    }

    private func film(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for n in 0..<100 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(pictures.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
