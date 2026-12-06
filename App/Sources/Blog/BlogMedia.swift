import WebKit

/// The article page's own audio and video and the app's players, as one (Thorsten, 2026-12-06:
/// a podcast played in the article's web player while the mini player showed another, paused).
/// - The page starts an episode the #one tab knows (by the article's address or the file's
///   name): the page's player stops, and the episode plays in the app's player, from where it
///   was left, with the mini player and the lock screen.
/// - The page starts something else (a YouTube embed): the app's players pause.
/// - One of the app's players starts: the page's audio and video pause.
@MainActor
enum BlogMedia {
    static let handlerName = "iphoneblogMedia"

    /// Reports every play of an audio or video element, in the page and its frames.
    static let script = WKUserScript(source: """
    document.addEventListener('play', function (event) {
      var media = event.target;
      if (!(media instanceof HTMLMediaElement)) return;
      try {
        window.webkit.messageHandlers.\(handlerName).postMessage({
          src: media.currentSrc || media.src || '',
          time: media.currentTime || 0,
          page: location.href
        });
      } catch (e) {}
    }, true);
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    private static let pauseScript = "document.querySelectorAll('audio, video').forEach(function (m) { m.pause(); });"

    static func install(in configuration: WKWebViewConfiguration, webView: @escaping () -> WKWebView?) {
        configuration.userContentController.addUserScript(script)
        configuration.userContentController.add(Handler(webView: webView), name: handlerName)
        EpisodePlayer.pauseWebMedia = { pause(webView()) }
    }

    static func pause(_ webView: WKWebView?) {
        webView?.evaluateJavaScript(pauseScript, in: nil, in: .page, completionHandler: nil)
    }

    fileprivate static func played(src: String, time: Double, page: String, in webView: WKWebView?) {
        let episode = EpisodesModel.current?.episode(page: URL(string: page) ?? webView?.url, media: URL(string: src))
        guard let episode else {
            EpisodePlayer.pauseAll()
            return
        }
        pause(webView)
        let player = EpisodePlayers.shared.player(for: episode)
        // The page starts at 0; a place further in was chosen there, else "Weiter ab".
        if time > 2 { player.play(from: time) } else { player.play() }
    }

    /// The page's messages; weak to the web view (the controller keeps its handlers).
    private final class Handler: NSObject, WKScriptMessageHandler {
        let webView: () -> WKWebView?
        init(webView: @escaping () -> WKWebView?) { self.webView = webView }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            let src = body["src"] as? String ?? ""
            let time = (body["time"] as? NSNumber)?.doubleValue ?? 0
            let page = body["page"] as? String ?? ""
            MainActor.assumeIsolated {
                BlogMedia.played(src: src, time: time, page: page, in: webView())
            }
        }
    }
}
