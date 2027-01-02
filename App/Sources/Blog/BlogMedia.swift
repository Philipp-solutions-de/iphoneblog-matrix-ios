import WebKit

/// The article page's own audio and video and the app's players, as one (Thorsten, 2026-12-06:
/// a podcast played in the article's web player while the mini player showed another, paused).
/// - The page starts an episode the #one tab knows (by the article's address or the file's
///   name): the page's player stops, and the episode plays in the app's player, from where it
///   was left, with the mini player and the lock screen. A video opens its episode page over
///   the article (Back returns to it); a podcast plays on in the mini player, so the reader
///   stays in the article.
/// - The page starts any other video of the article itself (not an embed's frame): it opens the
///   same video page and player as an episode, with the page's captions and picture (Thorsten,
///   2026-12-17, ios#369: "Episodes' player"). The page shows only its picture and a round play
///   button (BlogPlayerBar), whose tap sends the same message without playing in the page.
/// - The page starts something else (a YouTube embed): the app's players pause.
/// - One of the app's players starts: the page's audio and video pause.
@MainActor
enum BlogMedia {
    static let handlerName = "iphoneblogMedia"
    /// Set by the Blog tab: pushes a video's episode page.
    static var openEpisode: ((Episode) -> Void)?

    /// Reports every play of an audio or video element, in the page and its frames. A video
    /// also reports what the app's video page needs: its captions, picture, title and size.
    ///
    /// **The headline of the article a player stands in**, for its title: the blog's front page is a
    /// list of whole articles, each with an `h1`, so the page's first one is the newest article's
    /// (hub#176). A player outside every article has the page's.
    static let script = WKUserScript(source: """
    window.__ipbHeadline = function (media) {
      var article = media.closest ? media.closest('article') : null;
      return (article && article.querySelector('h1')) || document.querySelector('h1');
    };
    window.__ipbPlayed = function (media, tap) {
      var src = media.currentSrc || media.src || '';
      if (!src) { var source = media.querySelector('source'); if (source) src = source.src; }
      var message = { src: src, time: media.currentTime || 0, page: location.href, tap: !!tap };
      if (media.tagName === 'VIDEO') {
        var tracks = [];
        media.querySelectorAll('track').forEach(function (t) {
          if (t.src && (!t.kind || t.kind === 'captions' || t.kind === 'subtitles'))
            tracks.push({ src: t.src, lang: t.srclang || '', label: t.label || '' });
        });
        var figure = media.closest ? media.closest('figure') : null;
        var caption = figure ? figure.querySelector('figcaption') : null;
        var h1 = window.__ipbHeadline(media);
        // In a list the headline links to the article; on the article's own page it does not.
        var link = h1 ? h1.querySelector('a[href]') : null;
        message.article = link ? link.href : '';
        message.video = true;
        message.tracks = tracks;
        message.poster = media.poster || '';
        message.title = (caption && caption.textContent.trim()) || media.getAttribute('title')
          || (h1 && h1.textContent.trim()) || document.title || 'Video';
        message.duration = isFinite(media.duration) ? media.duration : 0;
        message.width = media.videoWidth || 0;
        message.height = media.videoHeight || 0;
      }
      try { window.webkit.messageHandlers.\(handlerName).postMessage(message); } catch (e) {}
    };
    document.addEventListener('play', function (event) {
      var media = event.target;
      if (!(media instanceof HTMLMediaElement)) return;
      // A muted looping video is a GIF: it plays by itself and must neither pause the app's
      // players nor start an episode (ios#333).
      if (media.tagName === 'VIDEO' && (media.loop || media.hasAttribute('loop'))
          && (media.muted || media.hasAttribute('muted'))) return;
      window.__ipbPlayed(media);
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

    fileprivate static func played(src: String, time: Double, page: String, video: [String: Any]?,
                                   in webView: WKWebView?) {
        // The article is the main page; a play inside an embed's frame reports the frame's address.
        let episodes = EpisodesModel.current
        let known = episodes?.episode(page: webView?.url, media: URL(string: src))
            ?? episodes?.episode(page: URL(string: page), media: nil)
        // A video of the article that is no episode: the same video page, as an article video.
        let episode = known ?? video.flatMap { articleVideo($0, src: src, article: webView?.url) }
        // Not an episode, or #one episodes may not start yet in the app (EpisodePlayer.mayStart):
        // the page plays it as the website allows.
        guard let episode, episode.isArticleVideo || EpisodePlayGate.shared.confirmed else {
            // The round button only asked: the page plays it itself, as before.
            if video?["tap"] as? Bool == true { playInPage(src: src, in: webView) }
            EpisodePlayer.pauseAll()
            return
        }
        pause(webView)
        let player = EpisodePlayers.shared.player(for: episode)
        // The page starts at 0; a place further in was chosen there, else "Weiter ab".
        if time > 2 { player.play(from: time) } else { player.play() }
        if !episode.isAudio { openEpisode?(episode) }
    }

    /// The video the round button stands on, played by the page (BlogPlayerBar).
    private static func playInPage(src: String, in webView: WKWebView?) {
        webView?.callAsyncJavaScript("""
            document.querySelectorAll('video').forEach(function (v) {
              var s = v.currentSrc || v.src || (v.querySelector('source') || {}).src || '';
              if (s === src) { v.setAttribute('playsinline', ''); v.play(); }
            });
            """, arguments: ["src": src], in: nil, in: .page, completionHandler: nil)
    }

    /// The article's own video, from its play message: nil for what the app cannot play (a blob
    /// of an embed's player, a data URL).
    static func articleVideo(_ message: [String: Any], src: String, article: URL?) -> Episode? {
        guard !src.isEmpty, let url = URL(string: src, relativeTo: article)?.absoluteURL,
              url.scheme == "https" || url.scheme == "http" else { return nil }
        func absolute(_ raw: Any?) -> URL? {
            guard let raw = raw as? String, !raw.isEmpty else { return nil }
            return URL(string: raw, relativeTo: article)?.absoluteURL
        }
        let captions = (message["tracks"] as? [[String: Any]] ?? []).compactMap { track -> Episode.Caption? in
            guard let file = absolute(track["src"]) else { return nil }
            let label = track["label"] as? String
            return Episode.Caption(lang: (track["lang"] as? String ?? "").lowercased(),
                                   label: label?.isEmpty == false ? label : nil, url: file)
        }
        let seconds = (message["duration"] as? NSNumber)?.doubleValue ?? 0
        let width = (message["width"] as? NSNumber)?.intValue ?? 0
        let height = (message["height"] as? NSNumber)?.intValue ?? 0
        let title = (message["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Video"
        // Its comments are its own article's, also when it was opened from the list (hub#176).
        return Episode(articleVideo: url, title: title, article: absolute(message["article"]) ?? article,
                       poster: absolute(message["poster"]), captions: captions, durationS: seconds.isFinite && seconds > 0 ? Int(seconds.rounded()) : nil,
                       width: width > 0 ? width : nil, height: height > 0 ? height : nil)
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
            // Only the article's own videos: an embed's frame plays by itself.
            let video = message.frameInfo.isMainFrame && body["video"] as? Bool == true ? body : nil
            MainActor.assumeIsolated {
                BlogMedia.played(src: src, time: time, page: page, video: video, in: webView())
            }
        }
    }
}
