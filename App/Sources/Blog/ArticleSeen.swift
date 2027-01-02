import WebKit

/// The Blog list's side of ArticleReads (ios#414): the page says when an article's card, once on
/// screen, has left it upwards. The page shows nothing of it: no mark on unread cards (hub#183).
///
/// A card is an `<article>` with the theme's discussion link (`a[data-app-discussion]`, its
/// `data-url` the permalink; the UI tests' fixture has the permalink only in the link's `url=`).
/// On a single article's page its own card is not reported: opening it read it already.
@MainActor
enum ArticleSeen {
    static let handlerName = "iphoneblogArticles"

    static let script = WKUserScript(source: """
    (function () {
      if (window.iphoneblogArticles) return;
      var seen = new WeakSet(), sent = {};
      function link(card) {
        var a = card.querySelector('a[data-app-discussion]');
        if (!a) return '';
        var raw = a.getAttribute('data-url');
        if (!raw) {
          var m = (a.getAttribute('href') || '').match(/[?&]url=([^&]+)/);
          raw = m ? decodeURIComponent(m[1]) : '';
        }
        return raw;
      }
      function key(url) {
        try {
          var path = decodeURIComponent(new URL(url, location.href).pathname).toLowerCase();
          while (path.endsWith('//')) path = path.slice(0, -1);
          return path.endsWith('/') ? path : path + '/';
        } catch (e) { return ''; }
      }
      function cards() {
        var own = key(location.href);
        return Array.from(document.querySelectorAll('article')).map(function (el) {
          var url = link(el);
          return url ? { el: el, url: url, key: key(url) } : null;
        }).filter(function (c) { return c && c.key && c.key !== own; });
      }
      function check() {
        var height = window.innerHeight;
        cards().forEach(function (c) {
          var r = c.el.getBoundingClientRect();
          if (r.bottom > 0 && r.top < height) { seen.add(c.el); return; }
          if (r.bottom <= 0 && seen.has(c.el) && !sent[c.key]) {
            sent[c.key] = true;
            try { window.webkit.messageHandlers.\(handlerName).postMessage({ passed: c.url }); } catch (e) {}
          }
        });
      }
      var queued = false;
      function soon() {
        if (queued) return;
        queued = true;
        requestAnimationFrame(function () { queued = false; check(); });
      }
      window.addEventListener('scroll', soon, { passive: true });
      window.addEventListener('resize', soon);
      window.iphoneblogArticles = true;
      check();
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)

    static func install(in configuration: WKWebViewConfiguration) {
        configuration.userContentController.addUserScript(script)
        configuration.userContentController.add(Handler(), name: handlerName)
    }

    private final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let raw = body["passed"] as? String,
                  let url = URL(string: raw) else { return }
            MainActor.assumeIsolated { ArticleReads.current?.read(article: url, opened: false) }
        }
    }
}
