#!/usr/bin/env python3
"""A stand-in for the account service (MAS) beside a local test Synapse (#653).

    ACCOUNT_SERVICE_SECRET=… scripts/test-account-service.py PORT SYNAPSE_URL

Members sign in in the browser: the app opens the account service's page, the member types name
and password there, and the app takes the answer. This script plays the service for that, with
Python's standard library only and on 127.0.0.1 only. scripts/homeserver.sh oauth starts it.

What the app (the Matrix SDK) and Synapse ask of the real service, and this one answers:

    GET  /.well-known/openid-configuration   the metadata; Synapse hands it on to the app
    POST /oauth2/registration                the app registers itself (dynamic registration)
    GET  /authorize, POST /login             the sign-in page
    POST /oauth2/token                       code or refresh token against tokens
    POST /oauth2/revoke                      signing out
    POST /oauth2/introspect                  Synapse: whose token is this? (shared secret)

It is as strict as the real one where the app could be wrong: a registered client, the exact
redirect address, PKCE with S256, a code good for one use and one minute, refresh tokens that
change on every use. Accounts live in memory. Two more addresses, behind the same secret, are for
the seed: POST /test/account makes an account, POST /test/token gives a token without the page.

It does not prove anything about MAS itself or the blog's own sign-in page. Never put it on a
network. The log has methods, paths and status codes, never a query, a body or a token.
"""
import base64
import hashlib
import hmac
import html
import json
import os
import secrets
import sys
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

API_SCOPES = {"urn:matrix:client:api:*", "urn:matrix:org.matrix.msc2967.client:api:*"}
DEVICE_SCOPES = ("urn:matrix:client:device:", "urn:matrix:org.matrix.msc2967.client:device:")
TOKEN_SECONDS = 300  # as MAS
CODE_SECONDS = 60

PAGE = """<!doctype html>
<html lang="de"><head><meta charset="utf-8"><title>Test-Anmeldung</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>body{font:17px -apple-system;margin:24px}label,input,button{display:block;width:100%%;box-sizing:border-box}
input,button{font:inherit;padding:12px;margin:6px 0 18px}</style></head>
<body><h1>Test-Anmeldung</h1>%(message)s
<form method="post" action="/login" autocomplete="off">
<input type="hidden" name="request" value="%(request)s">
<label for="username">Name</label>
<input id="username" name="username" autocapitalize="none" autocorrect="off" autocomplete="off">
<label for="password">Passwort</label>
<input id="password" name="password" type="password" autocomplete="off">
<button type="submit">Weiter</button></form></body></html>"""


class Refused(Exception):
    def __init__(self, status, error, text=""):
        super().__init__(error)
        self.status, self.body = status, {"error": error, "error_description": text}


class Service:
    def __init__(self, port, synapse, secret):
        self.base = f"http://127.0.0.1:{port}"
        self.synapse, self.secret = synapse.rstrip("/"), secret
        self.lock = threading.Lock()
        self.accounts = {}  # name -> password
        self.clients = {}   # client id -> redirect addresses
        self.requests = {}  # a sign-in page that is open -> its request
        self.codes = {}     # code -> (request, name, end)
        self.access = {}    # access token -> session
        self.refresh = {}   # refresh token -> session

    def metadata(self):
        b = self.base
        return {
            "issuer": b + "/",
            "authorization_endpoint": b + "/authorize",
            "token_endpoint": b + "/oauth2/token",
            "registration_endpoint": b + "/oauth2/registration",
            "revocation_endpoint": b + "/oauth2/revoke",
            "introspection_endpoint": b + "/oauth2/introspect",
            "account_management_uri": b + "/account/",
            "response_types_supported": ["code"],
            "response_modes_supported": ["query", "fragment"],
            "grant_types_supported": ["authorization_code", "refresh_token"],
            "code_challenge_methods_supported": ["S256"],
            "token_endpoint_auth_methods_supported": ["none"],
        }

    def tell_synapse(self, what, body):
        request = urllib.request.Request(
            f"{self.synapse}/_synapse/mas/{what}", json.dumps(body).encode(), method="POST",
            headers={"Authorization": f"Bearer {self.secret}", "Content-Type": "application/json"})
        # No proxy, whatever the environment says: this is always the server next door.
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(request, timeout=20):
            pass

    # --- the app

    def register(self, body):
        redirects = body.get("redirect_uris")
        if not isinstance(redirects, list) or not redirects or not body.get("client_uri"):
            raise Refused(400, "invalid_client_metadata", "redirect_uris or client_uri missing")
        client = "test" + secrets.token_hex(8)
        with self.lock:
            self.clients[client] = redirects
        return {**body, "client_id": client, "client_id_issued_at": int(time.time())}

    def authorize(self, query):
        """Checks the app's request and returns the id its sign-in page carries."""
        if query.get("redirect_uri") not in self.clients.get(query.get("client_id"), []):
            raise Refused(400, "invalid_client", "unknown client or another redirect address")
        scopes = query.get("scope", "").split()
        devices = [s for s in scopes if s.startswith(DEVICE_SCOPES)]
        if query.get("response_type") != "code" or not query.get("state"):
            raise Refused(400, "invalid_request", "response_type or state")
        if query.get("code_challenge_method") != "S256" or not query.get("code_challenge"):
            raise Refused(400, "invalid_request", "PKCE with S256 is required")
        if not API_SCOPES & set(scopes) or len(devices) != 1:
            raise Refused(400, "invalid_scope", "the Matrix API and one device")
        page = secrets.token_urlsafe(16)
        with self.lock:
            self.requests[page] = query
        return page

    def login(self, form):
        """The address back into the app, or None for a wrong name or password."""
        name, page = form.get("username", ""), form.get("request", "")
        with self.lock:
            if page not in self.requests:
                raise Refused(400, "invalid_request", "this page is no longer valid")
            right = self.accounts.get(name)
            given = form.get("password", "")
            if right is None or not hmac.compare_digest(right.encode(), given.encode()):
                return None
            query, code = self.requests.pop(page), secrets.token_urlsafe(24)
            self.codes[code] = (query, name, time.time() + CODE_SECONDS)
        answer = urllib.parse.urlencode({"code": code, "state": query["state"]})
        mark = "#" if query.get("response_mode") == "fragment" else "?"
        return query["redirect_uri"] + mark + answer

    def new_tokens(self, session):
        access, refresh = "mat_" + secrets.token_urlsafe(24), "mar_" + secrets.token_urlsafe(24)
        session = {**session, "end": time.time() + TOKEN_SECONDS}
        with self.lock:
            self.access[access] = self.refresh[refresh] = session
        return {"access_token": access, "refresh_token": refresh, "token_type": "Bearer",
                "expires_in": TOKEN_SECONDS, "scope": session["scope"]}

    def open_session(self, name, client, scope):
        device = next(s.split(":device:", 1)[1] for s in scope.split() if s.startswith(DEVICE_SCOPES))
        self.tell_synapse("upsert_device", {"localpart": name, "device_id": device})
        return self.new_tokens({"name": name, "client": client, "scope": scope, "device": device})

    def token(self, form):
        if form.get("grant_type") == "authorization_code":
            with self.lock:
                query, name, end = self.codes.pop(form.get("code", ""), ({}, "", 0))
            challenge = base64.urlsafe_b64encode(
                hashlib.sha256(form.get("code_verifier", "").encode()).digest()).rstrip(b"=").decode()
            if (time.time() > end or challenge != query["code_challenge"]
                    or form.get("client_id") != query["client_id"]
                    or form.get("redirect_uri") != query["redirect_uri"]):
                raise Refused(400, "invalid_grant")
            return self.open_session(name, query["client_id"], query["scope"])
        if form.get("grant_type") == "refresh_token":
            with self.lock:
                session = self.refresh.get(form.get("refresh_token", ""))
                if session is None or session["client"] != form.get("client_id"):
                    raise Refused(400, "invalid_grant")
                del self.refresh[form["refresh_token"]]
            return self.new_tokens(session)
        raise Refused(400, "unsupported_grant_type")

    def revoke(self, form):
        with self.lock:
            token = form.get("token", "")
            session = self.access.get(token) or self.refresh.get(token)
            if session is None:
                return {}
            for tokens in (self.access, self.refresh):
                for key in [k for k, s in tokens.items() if s["device"] == session["device"]]:
                    del tokens[key]
        self.tell_synapse("delete_device", {"localpart": session["name"], "device_id": session["device"]})
        return {}

    # --- Synapse and the seed

    def introspect(self, form):
        with self.lock:
            session = self.access.get(form.get("token", ""))
        if session is None or time.time() > session["end"]:
            return {"active": False}
        return {"active": True, "scope": session["scope"], "username": session["name"],
                "sub": session["name"], "device_id": session["device"],
                "expires_in": int(session["end"] - time.time())}

    def make_account(self, body):
        self.tell_synapse("provision_user", {"localpart": body["name"], "set_displayname": body["display_name"]})
        with self.lock:
            self.accounts[body["name"]] = body["password"]
        return {}

    def seed_token(self, body):
        return self.open_session(body["name"], "seed", "urn:matrix:client:api:* urn:matrix:client:device:SEED")


class Handler(BaseHTTPRequestHandler):
    service = None

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        if url.path == "/.well-known/openid-configuration":
            return self.send_json(200, self.service.metadata())
        if url.path == "/authorize":
            return self.answer(lambda: self.send_page(
                self.service.authorize(dict(urllib.parse.parse_qsl(url.query)))))
        return self.send_json(404, {"error": "not_found"})

    def do_POST(self):
        path = urllib.parse.urlsplit(self.path).path
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        service = self.service
        as_json = {"/oauth2/registration": (service.register, 201), "/test/account": (service.make_account, 200),
                   "/test/token": (service.seed_token, 200)}
        as_form = {"/oauth2/token": service.token, "/oauth2/revoke": service.revoke,
                   "/oauth2/introspect": service.introspect}
        if path.startswith("/test/") or path == "/oauth2/introspect":
            given = self.headers.get("Authorization", "")
            if not hmac.compare_digest(given.encode(), f"Bearer {service.secret}".encode()):
                return self.send_json(401, {"error": "unauthorized"})
        if path in as_json:
            work, status = as_json[path]
            return self.answer(lambda: self.send_json(status, work(json.loads(raw))))
        form = dict(urllib.parse.parse_qsl(raw))
        if path in as_form:
            return self.answer(lambda: self.send_json(200, as_form[path](form)))
        if path == "/login":
            return self.answer(lambda: self.after_login(form))
        return self.send_json(404, {"error": "not_found"})

    def after_login(self, form):
        back = self.service.login(form)
        if back is None:
            return self.send_page(form.get("request", ""), "Name oder Passwort ist falsch.")
        self.send_response(303)
        self.send_header("Location", back)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def answer(self, work):
        try:
            work()
        except Refused as refused:
            self.send_json(refused.status, refused.body)
        except (KeyError, ValueError) as error:
            print(f"{self.path.split('?')[0]}: {type(error).__name__}", flush=True)
            self.send_json(400, {"error": "invalid_request"})

    def send_page(self, request, message=""):
        note = f'<p role="alert">{html.escape(message)}</p>' if message else ""
        self.send_body(200, "text/html; charset=utf-8",
                       (PAGE % {"request": html.escape(request), "message": note}).encode())

    def send_json(self, status, body):
        self.send_body(status, "application/json", json.dumps(body).encode())

    def send_body(self, status, kind, data):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def log_request(self, code="-", size="-"):
        # The path only: codes and states are in the query.
        print(f"{self.log_date_time_string()} {self.command} {self.path.split('?')[0]} {int(code)}", flush=True)

    def log_message(self, *args):
        pass


def main():
    if len(sys.argv) != 3 or not os.environ.get("ACCOUNT_SERVICE_SECRET"):
        sys.exit("usage: ACCOUNT_SERVICE_SECRET=… test-account-service.py PORT SYNAPSE_URL")
    port = int(sys.argv[1])
    Handler.service = Service(port, sys.argv[2], os.environ["ACCOUNT_SERVICE_SECRET"])
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
