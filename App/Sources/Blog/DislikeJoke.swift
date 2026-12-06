// TEMPORARY JOKE, REMOVE LATER. Removal: delete this file, DislikeJokeTests.swift and the one
// `DislikeJoke.install` line in BlogTab.swift (GitHub issue #178, "Remove the joke dislike button",
// says the same).

import Foundation
import WebKit

/// A 👎 next to every "Diskussion" in the Blog tab, a joke Thorsten asked for (2026-12-06) and
/// wants only in the app, not on the website. The page is WordPress's HTML, so the app adds the
/// button to it with a user script, as BlogLayout does for the page's width.
///
/// The script and its message handler live in their own content world: the page shares the DOM
/// but cannot see or call the handler. The state is one Bool per post in UserDefaults on this
/// device; nothing is sent anywhere.
enum DislikeJoke {
    static let handlerName = "dislikeJoke"
    static let world = WKContentWorld.world(name: "iphoneblog-dislike-joke")

    /// Adds the script and its handler to the Blog tab's web view.
    @MainActor
    static func install(in controller: WKUserContentController, store: DislikeJokeStore = DislikeJokeStore()) {
        controller.addScriptMessageHandler(Handler(store: store), contentWorld: world, name: handlerName)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: world))
    }

    /// What the script asks, and the answer: `{op: "get", ids: [..]}` → `{id: Bool}`;
    /// `{op: "toggle", id}` → the new Bool. Anything else, or an id that is not a post id: nil.
    static func reply(to body: Any, store: DislikeJokeStore) -> Any? {
        guard let message = body as? [String: Any], let op = message["op"] as? String else { return nil }
        switch op {
        case "get":
            guard let ids = message["ids"] as? [Any], ids.count <= 200 else { return nil }
            var states: [String: Bool] = [:]
            for case let id as String in ids where DislikeJokeStore.isPostID(id) {
                states[id] = store.isOn(id)
            }
            return states
        case "toggle":
            guard let id = message["id"] as? String, DislikeJokeStore.isPostID(id) else { return nil }
            return store.toggle(id)
        default:
            return nil
        }
    }

    private final class Handler: NSObject, WKScriptMessageHandlerWithReply {
        let store: DislikeJokeStore
        init(store: DislikeJokeStore) { self.store = store }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
            replyHandler(DislikeJoke.reply(to: message.body, store: store), nil)
        }
    }

    /// Only in the app view (`app=1`), only where "Diskussion" is. The post id comes from
    /// `<article id="post-123">` on a list and `<body class="postid-123">` on an article.
    static let script = """
    (function () {
      if (!/[?&]app=1(&|$)/.test(location.search)) return;
      var lines = document.querySelectorAll('article.post .post__discussion');
      if (!lines.length || document.getElementById('iphoneblog-dislike-joke')) return;
      var handler = window.webkit && window.webkit.messageHandlers.\(handlerName);
      if (!handler) return;

      var style = document.createElement('style');
      style.id = 'iphoneblog-dislike-joke';
      style.textContent =
        '.dislike-joke{display:inline-flex;align-items:center;gap:.3em;min-width:44px;min-height:44px;' +
        'margin:6px 0 6px .6em;padding:0 .7em;font:inherit;color:inherit;background:none;' +
        'border:1px solid currentColor;border-radius:999px;opacity:.6;vertical-align:middle;' +
        '-webkit-tap-highlight-color:transparent}' +
        '.dislike-joke[aria-pressed="true"]{opacity:1;background:rgba(235,104,110,.18);border-color:#EB686E}' +
        '.dislike-joke__count:empty{display:none}' +
        '@media (prefers-reduced-motion:no-preference){' +
        '.dislike-joke.is-wobbling .dislike-joke__thumb{display:inline-block;animation:dislike-joke-wobble .45s ease}' +
        '@keyframes dislike-joke-wobble{0%,100%{transform:none}25%{transform:rotate(-18deg) scale(1.3)}' +
        '50%{transform:rotate(14deg) translateY(2px)}75%{transform:rotate(-8deg)}}}';
      (document.head || document.documentElement).appendChild(style);

      function postId(article) {
        var m = /^post-(\\d+)$/.exec(article.id || '');
        if (m) return m[1];
        m = /(?:^|\\s)postid-(\\d+)(?:\\s|$)/.exec(document.body.className);
        return m ? m[1] : '';
      }
      function show(button, on) {
        button.setAttribute('aria-pressed', on ? 'true' : 'false');
        button.querySelector('.dislike-joke__count').textContent = on ? '1' : '';
      }

      var buttons = [];
      lines.forEach(function (line) {
        var id = postId(line.closest('article.post'));
        if (!id) return;
        var button = document.createElement('button');
        button.type = 'button';
        button.className = 'dislike-joke';
        button.setAttribute('aria-label', 'Gefällt mir nicht');
        button.setAttribute('data-dislike-post', id);
        button.innerHTML = '<span class="dislike-joke__thumb" aria-hidden="true">👎</span><span class="dislike-joke__count"></span>';
        show(button, false);
        button.addEventListener('click', function () {
          handler.postMessage({ op: 'toggle', id: id }).then(function (on) {
            if (on === null || on === undefined) return;
            show(button, on);
            button.classList.remove('is-wobbling');
            void button.offsetWidth;
            if (on) button.classList.add('is-wobbling');
          });
        });
        line.appendChild(button);
        buttons.push(button);
      });

      handler.postMessage({ op: 'get', ids: buttons.map(function (b) { return b.getAttribute('data-dislike-post'); }) })
        .then(function (states) {
          buttons.forEach(function (b) { show(b, !!(states && states[b.getAttribute('data-dislike-post')])); });
        });
    })();
    """
}

/// One Bool per post, on this device only.
struct DislikeJokeStore {
    static let prefix = "dislikeJoke.post."
    var defaults: UserDefaults = .standard

    func isOn(_ postID: String) -> Bool { defaults.bool(forKey: Self.prefix + postID) }

    /// Turns the post's 👎 on or off and returns the new state.
    @discardableResult
    func toggle(_ postID: String) -> Bool {
        let on = !isOn(postID)
        if on { defaults.set(true, forKey: Self.prefix + postID) } else { defaults.removeObject(forKey: Self.prefix + postID) }
        return on
    }

    /// WordPress post ids are digits; anything else never becomes a key.
    static func isPostID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 20 && id.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
