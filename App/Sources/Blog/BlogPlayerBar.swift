import WebKit

/// The article's audio and video in the app's own look, not WebKit's grey iOS controls
/// (Thorsten, 2026-12-09: "No iOS native controls please"). App only: the website keeps its
/// player. Each audio becomes a card: a round teal play button, its title, a progress line and
/// the time. Each video keeps its picture, without controls, under a round play button, and gets
/// the same progress line and time below it, with a full-screen button (ios#349).
///
/// The bar only starts things: a play of the element is the existing BlogMedia path, so an
/// episode plays in the app's player (mini player, lock screen). While it does, the app writes
/// the player's state into the bar (`mirror`), and the bar's play button and progress line
/// steer the app's player (`toggle`, `seek`). Media the app does not know plays in the page,
/// and the bar follows the element itself.
@MainActor
enum BlogPlayerBar {
    static let script = WKUserScript(source: """
    (function () {
      if (window.__ipbBar) return;
      window.__ipbBar = true;
      var css = `
        .ipb-hidden { display: none !important; }
        .ipb-bar { display: flex; align-items: center; gap: 12px; margin: 16px 0; padding: 12px 14px;
          border-radius: 16px; background: #F2F3F3; color: #111; font: -apple-system-body;
          font-family: -apple-system, system-ui; -webkit-user-select: none; user-select: none; }
        .ipb-play { flex: none; width: 48px; height: 48px; border-radius: 24px; border: 0; padding: 0;
          background: #0F7D78; color: #fff; display: flex; align-items: center; justify-content: center; }
        .ipb-play svg { width: 20px; height: 20px; fill: #fff; }
        .ipb-main { flex: 1; min-width: 0; }
        .ipb-title { font-size: 15px; font-weight: 600; line-height: 1.25; white-space: nowrap;
          overflow: hidden; text-overflow: ellipsis; }
        .ipb-track { position: relative; height: 18px; margin-top: 4px; }
        .ipb-line { position: absolute; left: 0; right: 0; top: 7px; height: 4px; border-radius: 2px;
          background: rgba(0,0,0,0.12); overflow: hidden; }
        .ipb-fill { height: 100%; width: 0; background: #0F7D78; border-radius: 2px; }
        .ipb-time { display: flex; justify-content: space-between; font-size: 12px; color: #6b6b6b;
          font-variant-numeric: tabular-nums; }
        .ipb-video { position: relative; cursor: pointer; }
        .ipb-bar { cursor: pointer; }
        .ipb-video video { display: block; width: 100%; height: auto; }
        .ipb-video .ipb-play { position: absolute; left: 50%; top: 50%; width: 64px; height: 64px;
          border-radius: 32px; margin: -32px 0 0 -32px; background: rgba(0,0,0,0.55); }
        .ipb-video .ipb-play svg { width: 26px; height: 26px; }
        .ipb-pic { position: relative; }
        .ipb-strip { display: flex; align-items: center; gap: 12px; padding: 6px 2px 0;
          font-family: -apple-system, system-ui; -webkit-user-select: none; user-select: none; }
        .ipb-strip .ipb-main { flex: 1; min-width: 0; }
        .ipb-strip .ipb-track { margin-top: 0; }
        .ipb-full { flex: none; width: 44px; height: 44px; border: 0; padding: 0; background: none;
          display: flex; align-items: center; justify-content: center; }
        .ipb-full svg { width: 22px; height: 22px; fill: #6b6b6b; }
        .ipb-one .ipb-play, .ipb-one .ipb-fill { background: #C4434A; }
        @media (prefers-color-scheme: dark) {
          .ipb-bar { background: #1E2121; color: #f2f2f2; }
          .ipb-play { background: #3DB8B1; }
          .ipb-fill { background: #3DB8B1; }
          .ipb-one .ipb-play, .ipb-one .ipb-fill { background: #EB686E; }
          .ipb-line { background: rgba(255,255,255,0.16); }
          .ipb-time { color: #9a9a9a; }
          .ipb-full svg { fill: #9a9a9a; }
        }`;
      var PLAY = '<svg viewBox="0 0 24 24"><path d="M7 4.5v15l13-7.5z"/></svg>';
      var PAUSE = '<svg viewBox="0 0 24 24"><path d="M6 4h4v16H6zM14 4h4v16h-4z"/></svg>';
      var FULL = '<svg viewBox="0 0 24 24"><path d="M4 4h6v2H6v4H4zM14 4h6v6h-2V6h-4zM4 14h2v4h4v2H4zM18 14h2v6h-6v-2h4z"/></svg>';
      var bars = [];

      function post(message) {
        try { window.webkit.messageHandlers.\(BlogMedia.handlerName).postMessage(message); } catch (e) {}
      }
      function clock(s) {
        if (!isFinite(s) || s < 0) s = 0;
        s = Math.floor(s);
        var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
        var mm = h > 0 ? String(m).padStart(2, '0') : String(m);
        return (h > 0 ? h + ':' : '') + mm + ':' + String(sec).padStart(2, '0');
      }
      function fileName(media) {
        var src = media.currentSrc || media.src || '';
        if (!src) { var source = media.querySelector('source'); if (source) src = source.src; }
        try { return decodeURIComponent(new URL(src, location.href).pathname.split('/').pop()).toLowerCase(); }
        catch (e) { return ''; }
      }
      function title(media) {
        var t = media.getAttribute('title') || media.getAttribute('aria-label');
        if (t) return t;
        var h = document.querySelector('h1');
        return h ? h.textContent.trim() : 'Anhören';
      }
      function show(bar, playing, time, duration) {
        bar.play.innerHTML = playing ? PAUSE : PLAY;
        bar.play.setAttribute('aria-label', playing ? 'Pause' : 'Abspielen');
        if (!bar.fill) return;
        var d = duration > 0 ? duration : 0;
        bar.fill.style.width = (d ? Math.min(100, time / d * 100) : 0) + '%';
        bar.elapsed.textContent = clock(time);
        bar.remaining.textContent = d ? '-' + clock(d - time) : '';
      }
      function local(bar) {
        if (bar.app) return;
        show(bar, !bar.media.paused, bar.media.currentTime, bar.media.duration);
      }

      function enhanceAudio(media) {
        var el = document.createElement('div');
        // #one's articles (single.php marks them .post--one) play in #one's red, the rest in
        // teal (Thorsten, 2026-12-10).
        el.className = document.querySelector('.post--one') ? 'ipb-bar ipb-one' : 'ipb-bar';
        el.innerHTML = '<button class="ipb-play" type="button"></button>' +
          '<div class="ipb-main"><div class="ipb-title"></div>' +
          '<div class="ipb-track"><div class="ipb-line"><div class="ipb-fill"></div></div></div>' +
          '<div class="ipb-time"><span class="ipb-elapsed">0:00</span><span class="ipb-remaining"></span></div></div>';
        el.querySelector('.ipb-title').textContent = title(media);
        media.parentNode.insertBefore(el, media);
        media.classList.add('ipb-hidden');
        var bar = { media: media, el: el, play: el.querySelector('.ipb-play'), fill: el.querySelector('.ipb-fill'),
                    elapsed: el.querySelector('.ipb-elapsed'), remaining: el.querySelector('.ipb-remaining'),
                    app: false, duration: 0 };
        return bar;
      }

      // The picture under the round button, and below it the audio card's progress line and
      // time with a full-screen button: without them a video could only be paused (ios#349).
      function enhanceVideo(media) {
        var wrap = document.createElement('div');
        wrap.className = document.querySelector('.post--one') ? 'ipb-video ipb-one' : 'ipb-video';
        media.parentNode.insertBefore(wrap, media);
        var pic = document.createElement('div');
        pic.className = 'ipb-pic';
        wrap.appendChild(pic);
        pic.appendChild(media);
        var button = document.createElement('button');
        button.className = 'ipb-play';
        button.type = 'button';
        pic.appendChild(button);
        var strip = document.createElement('div');
        strip.className = 'ipb-strip';
        strip.innerHTML = '<div class="ipb-main"><div class="ipb-track"><div class="ipb-line"><div class="ipb-fill"></div></div></div>' +
          '<div class="ipb-time"><span class="ipb-elapsed">0:00</span><span class="ipb-remaining"></span></div></div>' +
          '<button class="ipb-full" type="button" aria-label="Vollbild">' + FULL + '</button>';
        wrap.appendChild(strip);
        strip.querySelector('.ipb-full').addEventListener('click', function (event) {
          event.preventDefault();
          event.stopPropagation();
          if (media.webkitEnterFullscreen) { media.webkitEnterFullscreen(); }
          else if (media.requestFullscreen) { media.requestFullscreen(); }
        });
        return { media: media, el: wrap, play: button, fill: strip.querySelector('.ipb-fill'),
                 elapsed: strip.querySelector('.ipb-elapsed'), remaining: strip.querySelector('.ipb-remaining'),
                 app: false, duration: 0 };
      }

      // A muted video that loops is the blog's stand-in for a GIF: it plays by itself and has
      // nothing to pause. With the app's button it showed "pause" on every one of them while they
      // ran, as if all were playing (ios#333, hub#89).
      function isGif(media) {
        return media.tagName === 'VIDEO' && (media.loop || media.hasAttribute('loop'))
          && (media.muted || media.hasAttribute('muted'));
      }

      function enhance(media) {
        if (media.dataset.ipb || !media.parentNode) return;
        if (isGif(media)) { media.dataset.ipb = 'gif'; return; }
        media.dataset.ipb = '1';
        media.controls = false;
        media.removeAttribute('controls');
        var bar = media.tagName === 'VIDEO' ? enhanceVideo(media) : enhanceAudio(media);
        function press() {
          if (bar.app) { post({ action: 'toggle', src: fileName(media), page: location.href }); return; }
          if (media.paused) { media.play(); } else { media.pause(); }
        }
        bar.el.querySelector('.ipb-track').addEventListener('click', function (event) {
          event.preventDefault();
          event.stopPropagation();
          var rect = event.currentTarget.getBoundingClientRect();
          var share = Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width));
          if (bar.app) { post({ action: 'seek', src: fileName(media), page: location.href, share: share }); return; }
          if (isFinite(media.duration)) { media.currentTime = share * media.duration; local(bar); }
        });
        // A tap anywhere on a video's picture or an audio's card (but its progress line): a
        // known video opens the app's video page, a known audio plays in the app's mini player
        // (BlogMedia.played, Thorsten 2026-12-09).
        bar.el.addEventListener('click', function (event) {
          if (event.target.closest && event.target.closest('.ipb-track, .ipb-time, .ipb-full')) return;
          event.preventDefault();
          event.stopPropagation();
          press();
        });
        ['play', 'pause', 'timeupdate', 'loadedmetadata', 'ended'].forEach(function (name) {
          media.addEventListener(name, function () { local(bar); });
        });
        // Something put the controls back (a theme script): off again.
        new MutationObserver(function () { if (media.controls) media.controls = false; })
          .observe(media, { attributes: true, attributeFilter: ['controls'] });
        bars.push(bar);
        local(bar);
      }

      function scan(root) {
        (root.querySelectorAll ? root.querySelectorAll('audio, video') : []).forEach(enhance);
      }

      // The app's player, for the bar of the file it plays: `files` are its file names.
      window.__ipbMirror = function (state) {
        bars.forEach(function (bar) {
          var mine = !!state && state.files.indexOf(fileName(bar.media)) >= 0;
          if (mine) {
            bar.app = true;
            show(bar, state.playing, state.time, state.duration);
          } else if (bar.app) {
            bar.app = false;
            local(bar);
          }
        });
      };

      function start() {
        var style = document.createElement('style');
        style.textContent = css;
        document.head.appendChild(style);
        scan(document);
        new MutationObserver(function (records) {
          records.forEach(function (r) { r.addedNodes.forEach(function (n) {
            if (n.tagName === 'AUDIO' || n.tagName === 'VIDEO') enhance(n); else if (n.nodeType === 1) scan(n);
          }); });
        }).observe(document.documentElement, { childList: true, subtree: true });
      }
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    /// Writes the app player's state into the page's bars, twice a second while it plays and
    /// once when it stops: the bar of the file it plays shows it, the others their own element.
    static func startMirroring(_ webView: @escaping () -> WKWebView?) {
        // One timer for every live page: the Blog tab's page and an article opened from search
        // both get the state, and neither is lost when the other goes away (ios#382).
        mirrored.append(Mirrored(webView: webView))
        guard mirror == nil else { return }
        mirror = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { mirrorEveryPage() }
        }
    }

    /// A page the timer writes to, and the state it last wrote there.
    private final class Mirrored {
        let webView: () -> WKWebView?
        var last = ""
        init(webView: @escaping () -> WKWebView?) { self.webView = webView }
    }

    private static var mirror: Timer?
    private static var mirrored: [Mirrored] = []

    private static func mirrorEveryPage() {
        mirrored.removeAll { $0.webView() == nil }
        guard !mirrored.isEmpty else { return }
        let state = currentState()
        for page in mirrored {
            guard let view = page.webView(), view.window != nil, state != page.last else { continue }
            page.last = state
            view.evaluateJavaScript("window.__ipbMirror && window.__ipbMirror(\(state));", completionHandler: nil)
        }
    }

    /// `{files, playing, time, duration}` of the app's player, or `null`.
    private static func currentState() -> String {
        guard let player = EpisodePlayers.shared.nowPlaying, let episode = player.episode else { return "null" }
        let files = episode.files.map { $0.url.lastPathComponent.lowercased() }
        let state: [String: Any] = ["files": files, "playing": player.playing,
                                    "time": (player.position * 2).rounded() / 2, "duration": player.duration]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The bar's play button or progress line, while the app plays that file.
    static func steer(action: String, src: String, page: String, share: Double?, in webView: WKWebView?) {
        let episodes = EpisodesModel.current
        guard let episode = episodes?.episode(page: webView?.url, media: URL(string: "file:///\(src)"))
                ?? episodes?.episode(page: URL(string: page), media: nil) else { return }
        let player = EpisodePlayers.shared.player(for: episode)
        switch action {
        case "toggle":
            player.togglePlay()
        case "seek":
            if let share, player.duration > 0 { player.seek(to: share * player.duration) }
        default:
            break
        }
    }
}
