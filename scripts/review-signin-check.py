#!/usr/bin/env python3
"""Sign in once as Apple's review account, the way the app does, and check what Apple will see.

    REVIEW_ACCOUNT_USER=… REVIEW_ACCOUNT_PASSWORD=… scripts/review-signin-check.py

(#331, Thorsten 2026-12-10: "Wire up the reviewer in CI".) The app's sign-in, step by step:
MAS's authorize with the app's client and PKCE, WordPress's sign-in page on www, back through
MAS (its consent page, and on the first sign-in its account page) to the app's redirect. Then it
checks three things:

  1. the code becomes a Matrix token (MAS knows the account and the app),
  2. whoami names the account's chat ID (the chat account exists and is linked to WordPress),
  3. WordPress's episode route answers 200 with that token (Gold, as Apple must see #one).

It posts nothing anywhere, and at the end it revokes the token, so no session is left behind.
It never prints the password or a token; on a failure it prints the step, the address without
its query, the page title and the form's field names.
"""
import base64
import hashlib
import html.parser
import http.cookiejar
import json
import os
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request

ISSUER = os.environ.get("OAUTH_ISSUER_URL", "https://auth.iphoneblog.de/")
CLIENT_ID = os.environ.get("OAUTH_CLIENT_ID", "01M7GHM07J2V93A0P3Z0MBM60C")
REDIRECT = os.environ.get("OAUTH_REDIRECT_URI", "de.iphoneblog.chat:/oauth/callback")
HOMESERVER = os.environ.get("MATRIX_HOMESERVER_URL", "https://chat.iphoneblog.de").rstrip("/")
BLOG = os.environ.get("BLOG_URL", "https://www.iphoneblog.de").rstrip("/")
HOSTS = {"auth.iphoneblog.de", "www.iphoneblog.de", "chat.iphoneblog.de", "iphoneblog.de"}
AGENT = "iphoneblog-review-check/1 (+https://github.com/Philipp-solutions-de/iphoneblog-matrix-ios)"


def fail(step, message):
    print(f"FAIL {step}: {message}")
    sys.exit(1)


def bare(url):
    """An address without its query: codes, states and redirect targets stay out of the log."""
    parts = urllib.parse.urlsplit(url)
    return f"{parts.scheme}://{parts.netloc}{parts.path}" if parts.netloc else f"{parts.scheme}:{parts.path}"


class Forms(html.parser.HTMLParser):
    """The page's title and its POST forms: action, hidden and submit fields, other field names."""

    def __init__(self):
        super().__init__()
        self.title, self.forms, self._in_title, self._form = "", [], False, None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "title":
            self._in_title = True
        elif tag == "form" and (a.get("method") or "get").lower() == "post":
            self._form = {"action": a.get("action") or "", "fields": {}, "names": [], "submits": []}
            self.forms.append(self._form)
        elif self._form is not None and tag in ("input", "button", "select", "textarea") and a.get("name"):
            kind = (a.get("type") or ("submit" if tag == "button" else "text")).lower()
            self._form["names"].append(a["name"])
            if kind == "submit":
                self._form["submits"].append((a["name"], a.get("value") or ""))
            elif kind in ("hidden", "checkbox") and (kind == "hidden" or "checked" in a):
                self._form["fields"][a["name"]] = a.get("value") or ""

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False
        elif tag == "form":
            self._form = None

    def handle_data(self, data):
        if self._in_title:
            self.title += data.strip()


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


jar = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect())


def fetch(url, data=None, headers=None):
    """One request, no redirects followed: (status, location, body, final url)."""
    host = urllib.parse.urlsplit(url).hostname or ""
    if host not in HOSTS:
        fail("address", f"refusing to go to {bare(url)}")
    request = urllib.request.Request(url, data=data, headers={"User-Agent": AGENT, **(headers or {})})
    try:
        with opener.open(request, timeout=30) as response:
            return response.status, response.headers.get("Location"), response.read().decode("utf-8", "replace"), url
    except urllib.error.HTTPError as error:
        return error.code, error.headers.get("Location"), error.read().decode("utf-8", "replace"), url


def walk(url, data=None, steps=12):
    """Follow redirects and the pages on the way until the app's redirect: returns its query."""
    for _ in range(steps):
        status, location, body, here = fetch(url, data)
        data = None
        if location:
            url = urllib.parse.urljoin(here, location)
            if url.startswith(REDIRECT):
                return dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
            continue
        if status != 200:
            fail("sign-in", f"{status} at {bare(here)}")
        return status, here, body
    fail("sign-in", f"more than {steps} redirects, last at {bare(url)}")


def meaning(status):
    """What a refused #one answer says: a server error is not a refusal."""
    if status >= 500:
        return "a server error on live, not an answer about membership"
    if status in (401, 403):
        return "refused: not a #one member on live, or the token was not accepted"
    return "an unexpected answer"


def describe(here, page):
    forms = "; ".join(f"{bare(urllib.parse.urljoin(here, f['action']))} {sorted(set(f['names']))}" for f in page.forms)
    return f"{bare(here)}, title '{page.title}', forms: {forms or 'none'}"


def main():
    user = os.environ.get("REVIEW_ACCOUNT_USER", "")
    password = os.environ.get("REVIEW_ACCOUNT_PASSWORD", "")
    if not user or not password:
        fail("secrets", "REVIEW_ACCOUNT_USER and REVIEW_ACCOUNT_PASSWORD must be set")

    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    device = "REVIEWCHECK" + secrets.token_hex(5).upper()
    state = secrets.token_urlsafe(16)
    query = urllib.parse.urlencode({
        "client_id": CLIENT_ID, "response_type": "code", "redirect_uri": REDIRECT, "state": state,
        "scope": f"openid urn:matrix:org.matrix.msc2967.client:api:* urn:matrix:org.matrix.msc2967.client:device:{device}",
        "code_challenge": challenge, "code_challenge_method": "S256",
    })

    # 1. MAS sends the reader on to WordPress's sign-in page.
    answer = walk(ISSUER.rstrip("/") + "/authorize?" + query)
    if isinstance(answer, dict):
        fail("sign-in", "MAS answered without asking for a sign-in")
    _, here, body = answer
    page = Forms()
    page.feed(body)
    login = next((f for f in page.forms if {"log", "pwd"} <= set(f["names"])), None)
    if not login:
        fail("sign-in page", describe(here, page))
    fields = dict(login["fields"], log=user, pwd=password)
    answer = walk(urllib.parse.urljoin(here, login["action"]), urllib.parse.urlencode(fields).encode())

    # 2. Pages on the way back (MAS's consent, and its account page on the first sign-in): each
    #    has one form to go on with. A page that asks for the password again means it was refused.
    for _ in range(4):
        if isinstance(answer, dict):
            break
        _, here, body = answer
        page = Forms()
        page.feed(body)
        if any("pwd" in f["names"] or "password" in f["names"] for f in page.forms):
            fail("password", f"the sign-in was refused ({describe(here, page)})")
        # Never the way out: cancel, deny, sign out.
        away = ("cancel", "deny", "logout", "abbrechen", "ablehnen", "abmelden")
        form = next((f for f in page.forms if not any(w in f["action"].lower() for w in away)), None)
        if not form:
            fail("on the way back", describe(here, page))
        print(f"step: {describe(here, page)}")
        fields = dict(form["fields"])
        go = [(n, v) for n, v in form["submits"] if not any(w in f"{n} {v}".lower() for w in away)]
        if go:
            fields[go[0][0]] = go[0][1]
        answer = walk(urllib.parse.urljoin(here, form["action"]), urllib.parse.urlencode(fields).encode())
    if not isinstance(answer, dict):
        fail("on the way back", "no redirect to the app")
    if answer.get("state") != state or "code" not in answer:
        fail("redirect", f"the app's redirect has {sorted(answer)}")

    # 3. The code becomes a token, as the app's SDK does it.
    status, _, body, _ = fetch(ISSUER.rstrip("/") + "/oauth2/token", urllib.parse.urlencode({
        "grant_type": "authorization_code", "code": answer["code"], "redirect_uri": REDIRECT,
        "client_id": CLIENT_ID, "code_verifier": verifier,
    }).encode(), {"Content-Type": "application/x-www-form-urlencoded"})
    if status != 200:
        fail("token", f"{status}")
    token = json.loads(body)["access_token"]
    bearer = {"Authorization": f"Bearer {token}"}
    try:
        # 4. The chat account exists and is the review account's.
        status, _, body, _ = fetch(HOMESERVER + "/_matrix/client/v3/account/whoami", headers=bearer)
        if status != 200:
            fail("whoami", f"{status}")
        chat_id = json.loads(body).get("user_id", "")
        if not chat_id.startswith(f"@{user.lower()}:"):
            fail("whoami", f"the token belongs to {chat_id}, not the review account")
        print(f"ok: signed in through live as {chat_id}")

        # 5. #one is open to it, as Apple must see it: WordPress takes the app's token for episodes.
        status, _, _, _ = fetch(BLOG + "/wp-json/iphoneblog/v1/one/episodes?limit=1", headers=bearer)
        if status != 200:
            fail("#one", f"the episode route answered {status}: {meaning(status)}")
        print("ok: #one episodes answer 200 for the review account")
    finally:
        # 6. No session left behind.
        fetch(ISSUER.rstrip("/") + "/oauth2/revoke", urllib.parse.urlencode(
            {"token": token, "client_id": CLIENT_ID}).encode(),
            {"Content-Type": "application/x-www-form-urlencoded"})
    print("ok: token revoked; nothing was posted")


if __name__ == "__main__":
    main()
