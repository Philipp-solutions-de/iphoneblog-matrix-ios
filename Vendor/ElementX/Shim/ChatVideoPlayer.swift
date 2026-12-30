//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A YouTube video plays in the chat** (hub#252), where its link's line stood. Apple's link card does not:
// a tap on it opens YouTube. YouTube hears of the reader's wish only once they have tapped the line, through its
// player without cookies, and nothing it stores outlives the player. Every way out of the player (its title,
// its logo) goes where the reader's other links go.

import AVFoundation
import SwiftUI
import WebKit

/// The player, and in its place a notice with a way on when it does not load or its owner lets it play on YouTube only.
struct ChatVideoPlayer: View {
    let page: URL
    /// The link itself, for the way to YouTube.
    let link: URL
    /// The reader has just tapped the line. A player that comes back on screen waits for a tap of its own.
    let startsPlaying: Bool

    private enum Phase { case loading, shown, failed, refused }
    @State private var phase = Phase.loading
    @State private var attempt = 0
    @Environment(\.openURL) private var openURL
    @Environment(\.chatRowTapTaken) private var tapTaken

    /// YouTube's player for the video in the link; nil where the link is none of a YouTube video.
    static func page(_ url: URL, startsPlaying: Bool) -> URL? {
        guard let video = ChatOnlyLink.youTubeVideo(url) else { return nil }
        var parts = URLComponents(string: "https://www.youtube-nocookie.com/embed/\(video.id)")
        parts?.queryItems = [URLQueryItem(name: "playsinline", value: "1"), URLQueryItem(name: "rel", value: "0")]
            + (startsPlaying ? [URLQueryItem(name: "autoplay", value: "1")] : [])
            + (video.start > 0 ? [URLQueryItem(name: "start", value: String(video.start))] : [])
        return parts?.url
    }

    var body: some View {
        ZStack {
            Color.black
            if phase == .failed || phase == .refused {
                // A tap here is not one on the message, which would open its thread.
                notice
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { tapTaken() }
            } else {
                ChatVideoPage(page: page, isTall: link.pathComponents.contains("shorts"), startsPlaying: startsPlaying || attempt > 0,
                              shown: { phase = .shown }, failed: { phase = .failed }, refused: { phase = .refused })
                    .id(attempt)
                if phase == .loading { ProgressView().tint(.white).allowsHitTesting(false) }
            }
        }
    }

    private var notice: some View {
        VStack(spacing: 12) {
            Text(phase == .refused ? ChatKitStrings.videoRefused : ChatKitStrings.videoFails).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
            ViewThatFits {
                HStack(spacing: 10) { ways }
                VStack(spacing: 8) { ways }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1) // the player's frame does not grow
        .padding(12)
    }

    @ViewBuilder private var ways: some View {
        Group {
            if phase == .failed {
                Button(ChatKitStrings.tryAgain) {
                    tapTaken()
                    attempt += 1
                    phase = .loading
                }
                .accessibilityIdentifier("row-link-player-again")
            }
            Button(ChatKitStrings.openVideoPage) { openURL(link) }
                .accessibilityIdentifier("row-link-player-page")
        }
        .font(.callout.weight(.semibold)).buttonStyle(.bordered).tint(.white)
    }
}

private struct ChatVideoPage: UIViewRepresentable {
    let page: URL
    let isTall: Bool
    let startsPlaying: Bool
    let shown: () -> Void
    let failed: () -> Void
    let refused: () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.chatRowTapTaken) private var tapTaken

    func makeUIView(context: Context) -> ChatVideoWebView {
        let web = ChatVideoWebView(startsPlaying: startsPlaying, isTall: isTall)
        updateUIView(web, context: context)
        // The page loaded here; a later look at the row asks for one that does not start by itself.
        web.show(page)
        return web
    }

    func updateUIView(_ web: ChatVideoWebView, context: Context) {
        web.open = { openURL($0) }
        web.tapTaken = tapTaken
        web.shown = shown
        web.failed = failed
        web.refused = refused
    }

    static func dismantleUIView(_ web: ChatVideoWebView, coordinator: ()) {
        web.stopLoading()
        web.pause()
    }
}

/// A web view for one video. It pauses when it leaves the screen (another tab, the room left, the row scrolled
/// away), when the app goes to the background, and for a call; it does not start again by itself.
final class ChatVideoWebView: WKWebView, WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate {
    var open: (URL) -> Void = { _ in }
    var tapTaken: () -> Void = { }
    var shown: () -> Void = { }
    var failed: () -> Void = { }
    var refused: () -> Void = { }

    private static let all = NSHashTable<ChatVideoWebView>.weakObjects()
    private var page: URL?
    private let startsPlaying: Bool
    private var isShown = false
    private var fullScreen: NSKeyValueObservation?
    /// When it last went into full screen or out of it.
    private var fullScreenChange: ContinuousClock.Instant?

    /// All of the chat's videos, or all but the one that starts.
    static func pauseAll(but video: ChatVideoWebView? = nil) {
        for other in all.allObjects where other !== video { other.pause() }
    }

    init(startsPlaying: Bool, isTall: Bool = false) {
        self.startsPlaying = startsPlaying
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // It would play on over the home screen.
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.mediaTypesRequiringUserActionForPlayback = startsPlaying ? [] : .all
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.websiteDataStore = .nonPersistent()
        let refusal = Refusal()
        configuration.userContentController.addUserScript(Refusal.script)
        configuration.userContentController.add(refusal, contentWorld: .defaultClient, name: Refusal.name)
        super.init(frame: .zero, configuration: configuration)
        refusal.video = self
        navigationDelegate = self
        uiDelegate = self
        scrollView.isScrollEnabled = false
        isOpaque = false
        backgroundColor = .black
        accessibilityIdentifier = "row-link-player"
        // A tap on the player is not one on the message, which would open its thread.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leftTheApp), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
        // The app is upright but for a video in full screen.
        fullScreen = observe(\.fullscreenState, options: [.new]) { web, _ in
            MainActor.assumeIsolated {
                web.fullScreenChange = .now
                switch web.fullscreenState {
                case .enteringFullscreen: ChatKitLinks.videoFullScreen?(true, isTall)
                case .notInFullscreen: ChatKitLinks.videoFullScreen?(false, isTall)
                default: break
                }
            }
        }
        Self.all.add(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ page: URL) {
        var page = page
        #if DEBUG
        // UI tests are quiet (docs/ui-tests.md).
        if ProcessInfo.processInfo.environment["IPHONEBLOG_MUTED"] == "1" { page.append(queryItems: [URLQueryItem(name: "mute", value: "1")]) }
        #endif
        self.page = page
        var request = URLRequest(url: page, timeoutInterval: 20)
        // YouTube plays only for a page or an app that says who it is.
        request.setValue("https://\((Bundle.main.bundleIdentifier ?? "app").lowercased())", forHTTPHeaderField: "Referer")
        load(request)
        if startsPlaying { starts() }
    }

    func pause() { pauseAllMediaPlayback(completionHandler: nil) }

    /// One at a time: the app's own players and the chat's other videos make way.
    private func starts() {
        ChatKitLinks.videoStarts?()
        Self.pauseAll(but: self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil else { return }
        Task { [weak self] in
            // Its row was only laid out anew.
            guard self?.window == nil else { return }
            // On its way into full screen, into a window of WebKit's, and back it is in none for a moment, and must play
            // on; WebKit says so only afterwards. Back on screen by then without that, it was away all the same, and
            // WebKit would go on with it.
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, fullscreenState == .notInFullscreen else { return }
            if window == nil || fullScreenChange.map({ .now - $0 > .seconds(1) }) ?? true { pause() }
        }
    }

    @objc private func leftTheApp() { pause() }

    // Posted on any thread.
    @objc private nonisolated func interrupted(_ note: Notification) {
        guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
        Task { @MainActor in pause() }
    }

    @objc private func tapped() {
        tapTaken()
        starts()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // MARK: The page

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        isShown = true
        shown()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // A way out of the player that opened elsewhere fails here as well.
        if !isShown { failed() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame, let status = (response.response as? HTTPURLResponse)?.statusCode, status >= 400 else { return .allow }
        return .cancel // and `didFailProvisionalNavigation`
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url, url != page else { return .allow }
        leave(to: url, action)
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { leave(to: url, action) }
        return nil
    }

    /// Only for a tap of the reader's: the page itself sends nobody away.
    private func leave(to url: URL, _ action: WKNavigationAction) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), action.navigationType == .linkActivated || action.targetFrame == nil else { return }
        open(url)
    }
}

/// YouTube's word that a video does not play here: its owner forbids it, or it is gone. YouTube says so in small
/// print, with the bare code of a link in it, so the app says it in its place. Should YouTube rename its notice,
/// that one stays to be seen.
private final class Refusal: NSObject, WKScriptMessageHandler {
    static let name = "refused"
    static let script = WKUserScript(source: """
        (() => {
            const look = () => {
                const notice = document.querySelector('yt-interstitial-view-model, .ytp-error');
                if (!notice || notice.offsetHeight === 0) return;
                watch.disconnect();
                window.webkit.messageHandlers.refused.postMessage(true);
            };
            const watch = new MutationObserver(look);
            watch.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style', 'hidden'] });
            look();
        })();
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)

    // The web view keeps its handler.
    weak var video: ChatVideoWebView?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { video?.refused() }
}

/// How VoiceOver reads a message's row: as one, but with a video open in it part by part, or nobody could reach
/// the player's buttons.
struct ChatRowAccessibility: ViewModifier {
    let timelineItem: EventBasedTimelineItemProtocol
    let showMenu: () -> Void
    @ObservedObject private var videos = ChatOpenVideos.shared

    func body(content: Content) -> some View {
        if videos.messages.contains(ChatOpenVideos.id(timelineItem)) {
            content
                .accessibilityElement(children: .contain)
                .accessibilityLabel(UserIDText.name(timelineItem.sender.displayName, userID: timelineItem.sender.id))
                .accessibilityActions { Button(L10n.commonMessageActions, action: showMenu) }
        } else {
            content.timelineItemAccessibility(timelineItem, action: showMenu)
        }
    }
}
