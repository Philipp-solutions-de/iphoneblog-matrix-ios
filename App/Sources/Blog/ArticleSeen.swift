import WebKit

/// The Blog list's side of ArticleReads (ios#414): the page says when an article's card, once on
/// screen, has left it upwards, and the app marks the unread cards with a dot.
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
      var seen = new WeakSet(), sent = {}, unread = {};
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
      function dots() {
        cards().forEach(function (c) {
          var dot = c.el.querySelector('.iphoneblog-unread');
          if (unread[c.key] && !dot) {
            var title = c.el.querySelector('.phantom-title, .post__title, h1, h2') || c.el;
            dot = document.createElement('span');
            dot.className = 'iphoneblog-unread';
            dot.setAttribute('role', 'img');
            dot.setAttribute('aria-label', 'Ungelesen');
            title.insertBefore(dot, title.firstChild);
          } else if (!unread[c.key] && dot) {
            dot.remove();
          }
        });
      }
      var queued = false;
      function soon() {
        if (queued) return;
        queued = true;
        requestAnimationFrame(function () { queued = false; check(); });
      }
      var style = document.createElement('style');
      style.textContent = '.iphoneblog-unread{display:inline-block;width:.5em;height:.5em;border-radius:50%;'
        + 'background:#0F7D78;margin-right:.35em;vertical-align:.12em}'
        + '@media(prefers-color-scheme:dark){.iphoneblog-unread{background:#3DB8B1}}';
      (document.head || document.documentElement).appendChild(style);
      window.addEventListener('scroll', soon, { passive: true });
      window.addEventListener('resize', soon);
      window.iphoneblogArticles = {
        unread: function (keys) { unread = {}; keys.forEach(function (k) { unread[k] = true; }); dots(); }
      };
      check();
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)

    static func install(in configuration: WKWebViewConfiguration) {
        configuration.userContentController.addUserScript(script)
        configuration.userContentController.add(Handler(), name: handlerName)
    }

    /// The dots: the unread articles' path keys (DiscussionStore.key).
    static func showUnread(_ keys: Set<String>, in webView: WKWebView) {
        let list = keys.sorted()
        webView.callAsyncJavaScript("if (window.iphoneblogArticles) window.iphoneblogArticles.unread(keys);",
                                    arguments: ["keys": list], in: nil, in: .page, completionHandler: nil)
    }

    private final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let raw = body["passed"] as? String,
                  let url = URL(string: raw) else { return }
            MainActor.assumeIsolated { ArticleReads.current?.read(article: url, opened: false) }
        }
    }
}
