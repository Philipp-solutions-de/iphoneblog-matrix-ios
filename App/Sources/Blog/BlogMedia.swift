import WebKit

/// The article page's own audio and video and the app's players, as one (Thorsten, 2026-12-06:
/// a podcast played in the article's web player while the mini player showed another, paused).
/// - The page starts an episode the #one tab knows (by the article's address or the file's
///   name): the page's player stops, and the episode plays in the app's player, from where it
///   was left, with the mini player and the lock screen. A video opens its episode page over
///   the article (Back returns to it); a podcast plays on in the mini player, so the reader
///   stays in the article.
/// - The page starts something else (a YouTube embed): the app's players pause.
/// - One of the app's players starts: the page's audio and video pause.
@MainActor
enum BlogMedia {
    static let handlerName = "iphoneblogMedia"
    /// Set by the Blog tab: pushes a video's episode page.
    static var openEpisode: ((Episode) -> Void)?

    /// Reports every play of an audio or video element, in the page and its frames.
    static let script = WKUserScript(source: """
    document.addEventListener('play', function (event) {
      var media = event.target;
      if (!(media instanceof HTMLMediaElement)) return;
      // A muted looping video is a GIF: it plays by itself and must neither pause the app's
      // players nor start an episode (ios#333).
      if (media.tagName === 'VIDEO' && (media.loop || media.hasAttribute('loop'))
          && (media.muted || media.hasAttribute('muted'))) return;
      try {
        window.webkit.messageHandlers.\(handlerName).postMessage({
          src: media.currentSrc || media.src || '',
          time: media.currentTime || 0,
          page: location.href
        });
      } catch (e) {}
    }, true);
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    static func install(in configuration: WKWebViewConfiguration, webView: @escaping () -> WKWebView?) {
        configuration.userContentController.addUserScript(script)
        // Our own bar in place of WebKit's controls (BlogPlayerBar).
        configuration.userContentController.addUserScript(BlogPlayerBar.script)
        BlogPlayerBar.startMirroring(webView)
        configuration.userContentController.add(Handler(webView: webView), name: handlerName)
        // Every page that lives, not only the last one made: the Blog tab's page and an article
        // opened from search are both paused when an app player starts (ios#382).
        pages.append(webView)
        EpisodePlayer.pauseWebMedia = { pauseEveryPage() }
    }

    /// The blog web views installed so far; a page that went away answers nil and is dropped.
    private static var pages: [() -> WKWebView?] = []

    /// Pauses the audio and video of every live blog page.
    static func pauseEveryPage() {
        pages.removeAll { $0() == nil }
        for page in pages { pause(page()) }
    }

    /// Every audio and video of the page, in embeds' frames too.
    static func pause(_ webView: WKWebView?) {
        webView?.pauseAllMediaPlayback(completionHandler: nil)
    }

    fileprivate static func played(src: String, time: Double, page: String, in webView: WKWebView?) {
        // The article is the main page; a play inside an embed's frame reports the frame's address.
        let episodes = EpisodesModel.current
        let episode = episodes?.episode(page: webView?.url, media: URL(string: src))
            ?? episodes?.episode(page: URL(string: page), media: nil)
        // Not an episode, or #one episodes may not start yet in the app (EpisodePlayer.mayStart):
        // the page plays it as the website allows.
        guard let episode, EpisodePlayGate.shared.confirmed else {
            EpisodePlayer.pauseAll()
            return
        }
        pause(webView)
        let player = EpisodePlayers.shared.player(for: episode)
        // The page starts at 0; a place further in was chosen there, else "Weiter ab".
        if time > 2 { player.play(from: time) } else { player.play() }
        if !episode.isAudio { openEpisode?(episode) }
    }

    /// The page's messages; weak to the web view (the controller keeps its handlers).
    private final class Handler: NSObject, WKScriptMessageHandler {
        let webView: () -> WKWebView?
        init(webView: @escaping () -> WKWebView?) { self.webView = webView }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let action = body["action"] as? String {
                let src = body["src"] as? String ?? ""
                let page = body["page"] as? String ?? ""
                let share = (body["share"] as? NSNumber)?.doubleValue
                MainActor.assumeIsolated {
                    BlogPlayerBar.steer(action: action, src: src, page: page, share: share, in: webView())
                }
                return
            }
            let src = body["src"] as? String ?? ""
            let time = (body["time"] as? NSNumber)?.doubleValue ?? 0
            let page = body["page"] as? String ?? ""
            MainActor.assumeIsolated {
                BlogMedia.played(src: src, time: time, page: page, in: webView())
            }
        }
    }
}
