#!/usr/bin/env python3
"""The blog API for the App Store screenshots, with no member in it (V15).

Usage: store-blog-api.py <live blog api url> <dir> <port>

Copies the live list of articles (threads.json: titles, pictures, teasers, all public) into
<dir>, empties what could name a real member (`last_repliers`, reply counts), and serves it on
127.0.0.1:<port> until killed. links.json is empty and media/ answers 404, so no real
discussion reaches a shot: the signed-in shots get theirs from the store server's
invented cast (scripts/store-seed.py). The one thread file served is the staged discussion's
(IPHONEBLOG_TEST_ARTICLE_ROOT): its article, read from the root post on the store server, so the
discussion shows the article's title over it. scripts/store-screenshots.sh starts and stops it,
with build/store-homeserver.env in the environment.
"""

import http.server
import json
import os
import pathlib
import urllib.parse
import sys
import urllib.request

LIVE, DIR, PORT = sys.argv[1].rstrip("/"), pathlib.Path(sys.argv[2]), int(sys.argv[3])
DIR.mkdir(parents=True, exist_ok=True)

with urllib.request.urlopen(LIVE + "/threads.json", timeout=30) as response:
    feed = json.load(response)
for thread in feed.get("threads", []):
    thread["last_repliers"] = []
    thread["reply_count"] = 0
    thread.pop("latest_reply_ts", None)
# One page: the shots show the first screen.
feed.pop("next", None)
(DIR / "threads.json").write_text(json.dumps(feed, ensure_ascii=False))
(DIR / "links.json").write_text(json.dumps({"generated_ts": feed.get("generated_ts", 0), "links": {}}))


def store(path, token=None, body=None, method=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(os.environ["IPHONEBLOG_TEST_HOMESERVER"] + path, data=data, method=method)
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        request.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


# The staged discussion's article, as the article bot put it on its root post (store-seed.py).
root = os.environ.get("IPHONEBLOG_TEST_ARTICLE_ROOT", "").strip("'")
if root:
    token = store("/_matrix/client/v3/login", body={
        "type": "m.login.password", "identifier": {"type": "m.id.user", "user": os.environ["IPHONEBLOG_TEST_USER"]},
        "password": os.environ["IPHONEBLOG_TEST_PASSWORD"]})["access_token"]
    alias = urllib.parse.quote(os.environ["IPHONEBLOG_BLOG_ALIAS"], safe="")
    room = store(f"/_matrix/client/v3/directory/room/{alias}")["room_id"]
    event = store(f"/_matrix/client/v3/rooms/{urllib.parse.quote(room, safe='')}/event/{urllib.parse.quote(root, safe='')}", token)
    article = event["content"]["de.iphoneblog.article"]
    store("/_matrix/client/v3/logout", token, body={})
    (DIR / "threads").mkdir(exist_ok=True)
    (DIR / "threads" / f"{root}.json").write_text(json.dumps({
        "root": {"root_event_id": root, "title": article["title"], "link": article["link"],
                 "image_url": article.get("image_url"), "teaser": article.get("teaser"),
                 "published_ts": article["published_ts"], "reply_count": 0, "last_repliers": []},
        "replies": [], "next": None}, ensure_ascii=False))


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(DIR), **kwargs)

    def log_message(self, *args):
        pass


print(f"store blog api: http://127.0.0.1:{PORT}", flush=True)
http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
