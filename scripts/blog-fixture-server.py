#!/usr/bin/env python3
"""A stand-in for the blog and its API for the UI tests (Tests/UITests).

    scripts/blog-fixture-server.py <port> [root-event-id]

/blog/          a long app-view page: twelve articles, each with its "Diskussion" link, and
                "Ältere Artikel" at its end; ?slow=<s> adds a picture that takes s seconds;
                ?wait=<s> the page itself comes s seconds late (20 at most)
/slow-picture   that picture (?s=<seconds>, 20 at most); ?slowfont=<s> a font that takes s seconds
/slow-font      that font (it never comes: 404 after the wait)
/api/links.json the threads that exist (articles 2 and 6 have one)
/api/threads/<root>.json
/article-thread POST as on chat.iphoneblog.de (2026-11-14_interfaces.md): 401 without a token;
                with one, the first call for article 1 makes its thread, later calls return
                the same root with created=false. <root-event-id> is that thread's root, the
                test server's article root when the member test runs.
/issuer/.well-known/openid-configuration
                the sign-in service answers (SessionUITests: the app asks it before it ends a
                session the server refuses); counted in /calls ("issuer_asks")
/calls          how many article-thread calls made a thread and how many found one, how often the
                blog page loaded, and the staff-gate counts below
/video/fx1/      an article video for article 2's card: manifest.json, h264.mp4 (the app's
                sample, with byte ranges as AVPlayer asks) and captions.de.vtt (blog-card-video.md)
/gate/start?rd= a stand-in for beta's staff gate: sets its session cookie and redirects to rd
/gate/reset     POST: a new session token, so every earlier cookie is void
/wp-json/iphoneblog/v1/one/episodes
                the bundled episodes with the gate's cookie; without it 302 to /gate/start,
                as the real gate answers (BlogLoadUITests)
/_iphoneblog/v1/search
                the search API of ADR-0010 (SiteSearchUITests, testScrollSearch): 60 mixed hits
                for any query of two letters or more, chat only with a token, none for "nichts",
                one for "eins" and two for "zwei" (the panel as tall as its hits), a video post
                and an article for "folge" (the post opens its episode page);
                each request is counted in /calls ("search"), with its `room=` values;
                with `room=`, only chat hits, in that room (hub#53)
/2026/12/01/video-im-artikel/
                an article with a video that is no episode, as the blog writes it (controls,
                playsinline, a German captions track, a figure caption); a line under it tells
                the test whether the page plays it itself (BlogVideoUITests, ios#369)
/video/article/ its clip.mp4 and captions.de.vtt
/_iphoneblog/v1/contact-share
                GET and PUT of the contact-share API (infra docs/matrix.md, "Sharing contact
                details", #217): a member's offer with `receive`, PUT {"receive": …} stores it;
                each PUT body goes to /contact-share-state ("puts"). POST /contact-share-fixture
                {"receive": true, "fail_put": false} sets it up; fail_put answers every PUT 500
/20…/           an article page, as a search hit or article 2's "Weiterlesen 2" opens it, with its
                "Kommentare lesen" link; counted in /calls ("article_loads")
/matrix-gate?mode=open|hold|fail
                the app's Matrix requests come through here as an HTTP proxy when a test sets
                IPHONEBLOG_MATRIX_HTTP_PROXY (ThreadEchoUITests): every request is passed on to
                the test server, but a message sent (PUT …/send/…) waits while the mode is "hold"
                and is refused with 403 while it is "fail". Answers the mode and how many sends
                were held, refused and passed on.
"""
import html, http.client, json, os, secrets, sys, threading, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port = int(sys.argv[1])
new_root = sys.argv[2] if len(sys.argv) > 2 else "$madebypost"
ARTICLES = [(i, f"https://www.iphoneblog.de/2026/11/{16 - i:02d}/artikel-{i}/", f"Artikel {i}") for i in range(1, 13)]
ARTICLES[0] = (1, "https://www.iphoneblog.de/2023/02/28/tipp-in-der-reader-darstellung-verschickt-apple-mail-einen-kompletten-web-artikel/", "Artikel 1")
EXISTING = {ARTICLES[1][1]: "$existing", ARTICLES[5][1]: "$existing6"}
made = {}
# The GIF library's stand-in (gif-library.md): a test sets the list with POST /gifs-fixture.
gif_library = {"gifs": [], "last_tags": [], "last_query": ""}
calls = {"gif_lists": 0, "gif_reports": 0, "gif_tag_changes": 0, "gif_lookups": 0, "created": 0, "found": 0, "blog_loads": 0, "gate_starts": 0, "episodes_ok": 0, "episodes_gated": 0}
gate = {"token": secrets.token_hex(16)}
contact_share = {"receive": True, "fail_put": False, "puts": []}
# The proxy's gate for sent messages (/matrix-gate).
matrix_gate = {"mode": "open", "held": 0, "refused": 0, "passed": 0}
matrix_gate_changed = threading.Condition()
FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "App", "Resources", "Fixtures")
EPISODES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "App", "Resources", "Fixtures", "episodes-fixture.json")

def page(slow=0, slow_font=0):
    body = []
    for i, link, title in ARTICLES:
        href = "iphoneblog-chat://diskussion?url=" + urllib.parse.quote(link, safe="")
        text = " ".join(["Ein Absatz Text, damit die Seite lang wird."] * 12)
        # Article 2 links to its own page, as a headline does on the blog (#319).
        more = f'<p><a href="{urllib.parse.urlparse(link).path}?app=1">Weiterlesen {i}</a></p>' if i == 2 else ""
        body.append(f'<article><h2>{html.escape(title)}</h2><p>{text}</p>{more}'
                    f'<p class="post__discussion"><a data-app-discussion href="{href}">Diskussion {i}</a></p></article>')
    # slow_font=<s>: the page's font takes s seconds and shows meanwhile in the fallback font
    # (font-display: swap, as on the blog), BlogLoadUITests, ios#534.
    font = ('<style>@font-face{font-family:slowfont;src:url(/slow-font?s=%s) format("woff2");font-display:swap}'
            'body{font-family:slowfont,-apple-system !important}</style>' % slow_font) if slow_font else ''
    # The blog's own viewport, viewport-fit=cover included: with it the page runs under the tab
    # bar unless the app gives it room (#203).
    return ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" '
            'content="minimum-scale=1.0, initial-scale=1, width=device-width, viewport-fit=cover">'
            '<style>body{font:17px -apple-system;margin:16px}@media(prefers-color-scheme:dark){body{background:#111;color:#eee}}'
            'a{color:#0f7d78}</style>' + font + '</head><body class="app-view">' + "".join(body)
            # The page's last link, as the blog's pagination ends a page (BlogLoadUITests, #203).
            + '<p class="nav-previous"><a href="/blog/?app=1&amp;page=2">Ältere Artikel</a></p>'
            # slow=<s>: a picture that takes s seconds, so the page is on screen long before it
            # has loaded (BlogLoadUITests, ios#534).
            + (f'<img src="/slow-picture?s={slow}" width="1" height="1" alt="">' if slow else '')
            + '</body></html>')

SEARCH_KINDS = ["post", "video", "link", "discussion", "one", "post", "chat", "video", "post", "link"]
LABELS = {"post": "Beitrag", "one": "#one", "video": "Video", "link": "Link", "chat": "Chat", "discussion": "Diskussion"}

def episode_hits(word):
    """For "folge": a video post (merged with its video, the first episode of
    episodes-fixture.json) and an article merged with its discussion; the post opens the
    episode page, the article's row the article (its discussion line the discussion)."""
    common = {"t": None, "room_id": None, "event_id": None, "thread_root": None, "room_name": None,
              "sender_name": None, "domain": None, "mentions": None, "published": "2026-11-20T12:00:00Z"}
    video_url = "https://www.iphoneblog.de/2026/11/20/fokus-modi/"
    article_url = "https://www.iphoneblog.de/2026/11/19/artikel-folge/"
    return [
        dict(common, id="post:91234", type="post", label="Beitrag", title=f"Videobeitrag über {word}",
             snippet=f"die <mark>{word}</mark> mit Video", url=video_url, deep_link=video_url, post_id=91234,
             score=0.9, video={"t": 754, "deep_link": video_url + "?t=754", "more": 0},
             # The server marks an episode's post (ADR-0010, "Episodes"); since ios#479 the app
             # takes only this field, so without it the post opened its article.
             episode="video"),
        dict(common, id="post:70001", type="post", label="Beitrag", title=f"Artikel über {word}",
             snippet=f"die <mark>{word}</mark> ohne Video", url=article_url, deep_link=article_url, post_id=70001,
             score=0.8, discussion={"count": 22, "deep_link": "https://chat.iphoneblog.de/#/room/!blog/$folge-reply",
                                    "thread_root": "$existing"}),
    ]

def search_hits(q, signed_in):
    """60 hits of every kind, as search-api answers them; the query is marked in each snippet."""
    word = html.escape(q)
    hits = []
    for i in range(60):
        kind = SEARCH_KINDS[i % len(SEARCH_KINDS)]
        if kind == "chat" and not signed_in:
            continue
        n = i + 1
        url = f"https://www.iphoneblog.de/2026/11/{(n % 28) + 1:02d}/{kind}-{n}/"
        hit = {"id": f"{kind}:{n}", "type": kind, "label": LABELS[kind], "title": f"{LABELS[kind]} {n} über {word}",
               "snippet": f"… und dann hält der <mark>{word}</mark> jetzt zwei Tage, sagt Nummer {n} &amp; noch "
                          f"ein Satz dazu, damit die Zeile umbricht und der <mark>{word}</mark> zweimal vorkommt …",
               "url": url, "deep_link": url, "t": None, "room_id": None, "event_id": None, "thread_root": None,
               "room_name": None, "sender_name": None, "domain": None, "mentions": None, "post_id": 60000 + n,
               "published": f"2026-11-{(n % 20) + 1:02d}T12:00:00Z", "score": round(1 - n / 100, 3)}
        if kind == "video":
            hit.update({"t": 60 * n + 14, "deep_link": url + f"?t={60 * n + 14}"})
        elif kind == "link":
            hit.update({"title": f"Apple-Seite {n} zu {word}", "url": f"https://www.apple.com/de/{word}-{n}/",
                        "deep_link": f"https://www.apple.com/de/{word}-{n}/", "domain": "apple.com", "mentions": 3, "post_id": None})
        elif kind == "discussion":
            hit.update({"title": f"„Artikel 2“", "sender_name": "Jana Sommer", "event_id": f"$reply{n}",
                        "thread_root": "$existing", "deep_link": f"https://chat.iphoneblog.de/#/room/!blog/$reply{n}"})
        elif kind == "chat":
            hit.update({"title": "", "sender_name": "Philip", "room_name": "one-chat", "room_id": "!fixture:iphoneblog.de",
                        "event_id": f"$chat{n}", "deep_link": f"https://chat.iphoneblog.de/#/room/!fixture/$chat{n}", "post_id": None})
        elif kind == "one" and not signed_in:
            hit["locked"] = True
        hits.append(hit)
    return hits

def search(query, headers):
    params = urllib.parse.parse_qs(query)
    q = params.get("q", [""])[0].strip()
    types = [t for t in params.get("types", [""])[0].split(",") if t]
    page, limit = int(params.get("page", ["1"])[0]), int(params.get("limit", ["20"])[0])
    signed_in = headers.get("Authorization", "").startswith("Bearer ")
    rooms = params.get("room", [])
    calls.setdefault("search", []).append({"q": q, "types": types, "page": page, "auth": signed_in, "rooms": rooms})
    if not 1 <= len(q) <= 200 or not 1 <= page <= 5 or not 1 <= limit <= 20:
        return 400, {"code": "search_query"}
    hits = ([] if q.lower() == "nichts" or len(q) < 2
            else episode_hits(html.escape(q)) if q.lower() == "folge" else search_hits(q, signed_in))
    if rooms:
        # As search-api: only those rooms' messages; posts, videos and links carry no room (hub#53).
        hits = [dict(h, room_id=rooms[0], room_name="im-raum") for h in hits if h["type"] == "chat"]
    few = {"eins": 1, "zwei": 2}.get(q.lower())
    if few:
        hits = hits[:few]
    counts = {k: sum(1 for h in hits if h["type"] == k) for k in LABELS}
    if types:
        hits = [h for h in hits if h["type"] in types]
    return 200, {"q": q, "page": page, "total": len(hits), "counts": counts, "took_ms": 3,
                 "hits": hits[(page - 1) * limit:page * limit]}

VIDEO_ARTICLE = "/2026/12/01/video-im-artikel/"

def video_article():
    # The blog's markup for an uploaded clip (iphoneblog-video.php), its German track marked
    # `default` as the app view writes it (iphoneblog-app-view.php), and switched on by script
    # as well, as a page that forces captions on would. The app opens it in its own video page,
    # where the captions follow the app's setting, not the page. The line under it says whether
    # the page played it, showed controls, and how the page has its track (tracks=showing).
    state = """<script>
    function forceCaptions(v) {
      for (var i = 0; i < v.textTracks.length; i++) v.textTracks[i].mode = 'showing';
    }
    document.addEventListener('DOMContentLoaded', function () {
      var v = document.querySelector('video');
      forceCaptions(v);
      v.addEventListener('loadedmetadata', function () { forceCaptions(v); });
      v.addEventListener('play', function () { forceCaptions(v); });
    });
    setInterval(function () {
      var v = document.querySelector('video');
      var t = v.textTracks[0];
      document.getElementById('state').textContent = 'Videozustand controls=' + (v.controls ? 1 : 0)
        + ' strip=' + document.querySelectorAll('.ipb-strip').length
        + ' playing=' + (v.paused ? 0 : 1) + ' time=' + Math.floor(v.currentTime)
        + ' tracks=' + (t ? t.mode : 'none');
    }, 250);
    </script>"""
    return ('<!doctype html><html><head><meta charset="utf-8">'
            '<meta name="viewport" content="minimum-scale=1.0, initial-scale=1, width=device-width, viewport-fit=cover">'
            '<style>body{font:17px -apple-system;margin:16px}video{width:100%;height:auto}</style></head>'
            '<body class="app-view"><article><h1>Video im Artikel</h1><p>Text vor dem Video.</p>'
            '<figure class="wp-block-video"><video width="1280" height="720" preload="metadata" controls playsinline '
            'src="/video/article/clip.mp4"><track src="/video/article/captions.de.vtt" label="Deutsch" srclang="de" '
            'kind="captions" default/></video><figcaption>Der Clip zum Artikel</figcaption></figure>'
            '<p id="state">Videozustand</p><p>Text nach dem Video.</p></article>' + state + '</body></html>')

def article(path):
    # The article's own "Kommentare lesen", as the theme prints it under a single article; the app
    # hides it and shows the comments under the page (#319).
    href = "iphoneblog-chat://diskussion?url=" + urllib.parse.quote("https://www.iphoneblog.de" + path, safe="")
    # Post 6 is long, as a real review, and its picture takes its height only after the load
    # (ios#368: the page's end is found after it has grown).
    long = ""
    if "/post-6/" in path:
        long = ('<div id="pic" style="height:0;background:#4a948d"></div>'
                + "".join(f"<p>Absatz {n}: Richtig schwierig ist das alles nicht, aber lang.</p>" for n in range(40))
                + '<script>setTimeout(() => { document.getElementById("pic").style.height = "600px" }, 1500)</script>')
    # Post 6 has the theme's viewport too: the page runs under the bars (viewport-fit=cover).
    viewport = ("minimum-scale=1.0, initial-scale=1, width=device-width, viewport-fit=cover" if long else "width=device-width")
    return ('<!doctype html><html><head><meta charset="utf-8">'
            f'<meta name="viewport" content="{viewport}"></head>'
            f'<body class="app-view"><article><h1>Artikel unter {html.escape(path)}</h1><p>Text.</p>{long}'
            f'<p class="post__discussion"><a class="discussion" data-app-discussion href="{href}">Kommentare lesen</a></p>'
            '</article></body></html>')

def thread(root):
    title = next((t for _, l, t in ARTICLES if EXISTING.get(l) == root or made.get(l) == root), "Artikel")
    replies = [] if root == new_root else [{"event_id": "$r1", "ts": 1763290000000, "sender_name": "Jana Sommer", "body": "Guter Punkt."}]
    # Article 2's card has a video (blog-card-video.md); the others have none.
    # The others' links lead to this server's own article page, so a tap on the card loads that.
    article_link = next((l for _, l, _ in ARTICLES if EXISTING.get(l) == root or made.get(l) == root), None)
    video = None
    link = f"http://127.0.0.1:{port}{urllib.parse.urlparse(article_link).path}" if article_link else None
    if root == "$existing":
        base = f"http://127.0.0.1:{port}/video/fx1/"
        video = {"id": "fx1", "manifest_url": base + "manifest.json", "poster_url": None,
                 "captions_url": base + "captions.de.vtt", "duration_ms": 10000, "width": 1280, "height": 720}
        link = ARTICLES[1][1]
    return {"root": {"root_event_id": root, "title": title, "link": link, "image_url": None,
                     # As long as the bot makes them: 200 characters at most.
                     "teaser": f"{title} in einem Satz: Das neue Gerät ist leichter, sein Akku hält länger und die Kamera "
                               "sieht nachts mehr. Was das im Alltag bringt, zeigt der Test nach zwei Wochen ohne Ladegerät …",
                     "published_ts": 1763290000000, "reply_count": len(replies), "latest_reply_ts": None,
                     "last_repliers": [], "video": video}, "replies": replies, "next": None}

class Handler(BaseHTTPRequestHandler):
    def matrix_proxy(self):
        """A request for the test server, sent to this server as a proxy (absolute URL)."""
        target = urllib.parse.urlparse(self.path)
        body = self.rfile.read(int(self.headers.get("Content-Length", 0) or 0))
        if self.command == "PUT" and "/send/" in target.path:
            with matrix_gate_changed:
                if matrix_gate["mode"] == "hold":
                    matrix_gate["held"] += 1
                matrix_gate_changed.wait_for(lambda: matrix_gate["mode"] != "hold")
                refuse = matrix_gate["mode"] == "fail"
                matrix_gate["refused" if refuse else "passed"] += 1
            if refuse:
                return self.send(403, {"errcode": "M_FORBIDDEN", "error": "fixture: matrix-gate fail"})
        connection = http.client.HTTPConnection(target.hostname, target.port or 80, timeout=120)
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("proxy-connection", "connection", "keep-alive")}
        path = target.path + (f"?{target.query}" if target.query else "")
        try:
            connection.request(self.command, path, body=body or None, headers=headers)
            answer = connection.getresponse()
            data = answer.read()
        except OSError as error:
            return self.send(502, {"errcode": "M_UNKNOWN", "error": f"fixture proxy: {error}"})
        finally:
            connection.close()
        self.send_response(answer.status)
        for name, value in answer.getheaders():
            if name.lower() not in ("transfer-encoding", "connection", "content-length", "keep-alive"):
                self.send_header(name, value)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_DELETE(self):
        if self.path.startswith("http://"):
            return self.matrix_proxy()
        return self.send(404, {})

    def do_OPTIONS(self):
        if self.path.startswith("http://"):
            return self.matrix_proxy()
        return self.send(404, {})

    def send(self, status, body, kind="application/json", headers=()):
        data = body if isinstance(body, bytes) else body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.startswith("http://"):
            return self.matrix_proxy()
        parsed = urllib.parse.urlparse(self.path)
        path = urllib.parse.unquote(parsed.path)
        if path.startswith("/blog"):
            calls["blog_loads"] += 1
            query = urllib.parse.parse_qs(parsed.query)
            # wait=<s>: the page itself comes s seconds late, the app shows its spinner (ios#540).
            time.sleep(min(float(query.get("wait", ["0"])[0]), 20))
            slow, slow_font = float(query.get("slow", ["0"])[0]), float(query.get("slowfont", ["0"])[0])
            return self.send(200, page(slow, slow_font), "text/html; charset=utf-8")
        if path == "/slow-font":
            time.sleep(min(float(urllib.parse.parse_qs(parsed.query).get("s", ["0"])[0]), 20))
            # Not a font: the page keeps its fallback, as when a font fails.
            return self.send(404, "", "text/plain")
        if path == "/slow-picture":
            time.sleep(min(float(urllib.parse.parse_qs(parsed.query).get("s", ["0"])[0]), 20))
            # A 1×1 transparent GIF.
            gif = bytes.fromhex("47494638396101000100800000000000ffffff21f90401000000002c00000000010001000002024401003b")
            return self.send(200, gif, "image/gif")
        if path == "/matrix-gate":
            mode = urllib.parse.parse_qs(parsed.query).get("mode", [None])[0]
            with matrix_gate_changed:
                if mode in ("open", "hold", "fail"):
                    matrix_gate["mode"] = mode
                    matrix_gate_changed.notify_all()
                return self.send(200, dict(matrix_gate))
        if path == "/gate/start":
            calls["gate_starts"] += 1
            target = urllib.parse.parse_qs(parsed.query).get("rd", ["/blog/?app=1"])[0]
            return self.send(302, "", "text/plain", [("Location", target), ("Set-Cookie", f"fixture_gate={gate['token']}; Path=/")])
        if path == "/wp-json/iphoneblog/v1/one/episodes":
            if f"fixture_gate={gate['token']}" in self.headers.get("Cookie", ""):
                calls["episodes_ok"] += 1
                with open(EPISODES, encoding="utf-8") as fixture:
                    return self.send(200, fixture.read())
            calls["episodes_gated"] += 1
            return self.send(302, "", "text/plain", [("Location", "/gate/start?rd=" + urllib.parse.quote(self.path, safe=""))])
        if path == "/_iphoneblog/v1/contact-share":
            if not self.headers.get("Authorization", "").startswith("Bearer "):
                return self.send(401, {"errcode": "M_MISSING_TOKEN", "error": "a Matrix access token is needed"})
            return self.send(200, {"member": True, "fields": ["email", "phone"], "email": "tester@example.org",
                                   "receive": contact_share["receive"]})
        if path == "/contact-share-state":
            return self.send(200, contact_share)
        if path == "/_iphoneblog/v1/search":
            status, answer = search(parsed.query, self.headers)
            return self.send(status, answer)
        if path == VIDEO_ARTICLE:
            return self.send(200, video_article(), "text/html; charset=utf-8")
        if path == "/video/article/clip.mp4":
            return self.send_file(os.path.join(FIXTURES, "sample-video.mp4"), "video/mp4")
        if path == "/video/article/captions.de.vtt":
            with open(os.path.join(FIXTURES, "sample-captions.de.vtt"), encoding="utf-8") as vtt:
                return self.send(200, vtt.read(), "text/vtt; charset=utf-8")
        if path.startswith("/20"):
            calls.setdefault("article_loads", []).append(self.path)
            return self.send(200, article(path), "text/html; charset=utf-8")
        if path == "/api/links.json":
            return self.send(200, {"generated_ts": 0, "links": {**EXISTING, **made}})
        if path.startswith("/api/threads/") and path.endswith(".json"):
            root = path[len("/api/threads/"):-5]
            known = set(EXISTING.values()) | set(made.values())
            return self.send(200, thread(root)) if root in known else self.send(404, {})
        if path == "/video/fx1/manifest.json":
            return self.send(200, {"files": [{"name": "h264.mp4", "codecs": "avc1.640028", "width": 1280, "height": 720,
                                              "media": None, "list": True}]})
        if path == "/video/fx1/captions.de.vtt":
            with open(os.path.join(FIXTURES, "sample-captions.de.vtt"), encoding="utf-8") as vtt:
                return self.send(200, vtt.read(), "text/vtt; charset=utf-8")
        if path == "/video/fx1/h264.mp4":
            calls["card_video_plays"] = calls.get("card_video_plays", 0) + 1
            return self.send_file(os.path.join(FIXTURES, "sample-video.mp4"), "video/mp4")
        if path == "/gifs":
            calls["gif_lists"] += 1
            query = urllib.parse.parse_qs(parsed.query)
            q = (query.get("q") or [""])[0].lower()
            gif_library["last_query"] = q
            gifs = [g for g in gif_library["gifs"] if all(w in " ".join(g["tags"]) for w in q.split())]
            return self.send(200, {"gifs": gifs, "total": len(gifs), "next": None})
        if path == "/gifs/lookup":
            calls["gif_lookups"] += 1
            sha = (urllib.parse.parse_qs(parsed.query).get("sha256") or [""])[0]
            known = next((g for g in gif_library["gifs"] if g["id"] == sha), None)
            return self.send(200, {"id": sha, "known": known is not None, "listed": known is not None, "reported": False,
                                   "tags": known["tags"] if known else [], "needs_tag": not (known and known["tags"])})
        if path == "/gifs-state":
            return self.send(200, gif_library)
        if path == "/issuer/.well-known/openid-configuration":
            calls["issuer_asks"] = calls.get("issuer_asks", 0) + 1
            return self.send(200, {})
        if path == "/calls":
            return self.send(200, calls)
        self.send(404, {})

    def send_file(self, path, kind):
        """A file with byte ranges, as AVPlayer reads a video."""
        with open(path, "rb") as f:
            data = f.read()
        start, end = 0, len(data) - 1
        ranged = self.headers.get("Range", "")
        if ranged.startswith("bytes="):
            first, _, last = ranged[6:].partition("-")
            start = int(first) if first else 0
            end = min(int(last), len(data) - 1) if last else len(data) - 1
        chunk = data[start:end + 1]
        self.send_response(206 if ranged else 200)
        self.send_header("Content-Type", kind)
        self.send_header("Accept-Ranges", "bytes")
        if ranged:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.send_header("Content-Length", str(len(chunk)))
        self.end_headers()
        self.wfile.write(chunk)

    def gif_tags(self, replace):
        gid = urllib.parse.urlparse(self.path).path.split("/")[2]
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        tags = [t.lower() for t in body.get("tags", [])]
        calls["gif_tag_changes"] += 1
        gif_library["last_tags"] = tags
        for g in gif_library["gifs"]:
            if g["id"] == gid:
                g["tags"] = tags if replace else g["tags"] + [t for t in tags if t not in g["tags"]]
        return self.send(200, {"id": gid, "tags": tags})

    def do_PATCH(self):
        if self.path.startswith("http://"):
            return self.matrix_proxy()
        if urllib.parse.urlparse(self.path).path.endswith("/tags"):
            return self.gif_tags(replace=True)
        return self.send(404, {})

    def do_PUT(self):
        if self.path.startswith("http://"):
            return self.matrix_proxy()
        if urllib.parse.urlparse(self.path).path != "/_iphoneblog/v1/contact-share":
            return self.send(404, {})
        if not self.headers.get("Authorization", "").startswith("Bearer "):
            return self.send(401, {"errcode": "M_MISSING_TOKEN", "error": "a Matrix access token is needed"})
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        contact_share["puts"].append(body)
        if contact_share["fail_put"]:
            return self.send(500, {"errcode": "M_UNKNOWN", "error": "fixture: fail_put"})
        if not isinstance(body.get("receive"), bool):
            return self.send(400, {"errcode": "M_BAD_JSON", "error": "receive must be true or false"})
        contact_share["receive"] = body["receive"]
        return self.send(200, {"receive": contact_share["receive"]})

    def do_POST(self):
        if self.path.startswith("http://"):
            return self.matrix_proxy()
        path = urllib.parse.urlparse(self.path).path
        if path == "/contact-share-fixture":
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            contact_share.update(receive=body.get("receive", True), fail_put=body.get("fail_put", False), puts=[])
            return self.send(200, {})
        if path == "/gifs-fixture":
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            gif_library["gifs"] = body.get("gifs", [])
            gif_library["last_tags"] = []
            return self.send(200, {})
        if path.startswith("/gifs/") and path.endswith("/tags"):
            return self.gif_tags(replace=False)
        if path.startswith("/gifs/") and path.endswith("/report"):
            gid = path.split("/")[2]
            calls["gif_reports"] += 1
            gif_library["gifs"] = [g for g in gif_library["gifs"] if g["id"] != gid]
            return self.send(200, {"id": gid, "removed": True})
        if urllib.parse.urlparse(self.path).path == "/gate/reset":
            gate["token"] = secrets.token_hex(16)
            return self.send(200, {})
        if urllib.parse.urlparse(self.path).path == "/article-root":
            # A test's own thread for an article: {"article": 4, "root": "$…"} (DiscussionUITests),
            # or for an episode's post: {"url": "https://…", "root": "$…"} (EpisodePageUITests).
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            EXISTING[body.get("url") or ARTICLES[int(body["article"]) - 1][1]] = body["root"]
            return self.send(200, {})
        if urllib.parse.urlparse(self.path).path != "/article-thread":
            return self.send(404, {})
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if not self.headers.get("Authorization", "").startswith("Bearer "):
            return self.send(401, {"errcode": "M_MISSING_TOKEN", "error": "a Matrix access token is needed"})
        url = body.get("url", "")
        if url in EXISTING:
            calls["found"] += 1
            return self.send(200, {"root_event_id": EXISTING[url], "created": False})
        if url != ARTICLES[0][1]:
            return self.send(404, {"errcode": "M_NOT_FOUND", "error": "no published post"})
        created = url not in made
        made[url] = new_root
        calls["created" if created else "found"] += 1
        self.send(200, {"post_id": 43432, "link": url, "room_id": "!blog", "root_event_id": new_root, "created": created})

    def log_message(self, *args):
        pass

ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
