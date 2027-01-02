#!/usr/bin/env python3
"""Tests scripts/testflight-feedback.rb against a small server with made-up answers.

Checks that every request is a GET, that no name or email is asked for, that the log carries
counts only (also when Apple answers with an error), and that the file opens with the private
key and with no other.
"""
import base64
import http.server
import json
import os
import pathlib
import re
import subprocess
import tempfile
import threading
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
SECRETS = ["made-up comment", "Erika", "erika@example.org", "sub-id", "app-id", "/pictures/", "made-up crash", "iPhone99"]
requests, mode = [], {"fail": None}


def bundle(app):
    return re.search(r'^BUNDLE_ID="?([^"\n]+)', (ROOT / f"brand/{app}.env").read_text(), re.M).group(1)


class Apple(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, code, body, kind="application/json"):
        body = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        auth = self.headers.get("Authorization", "")
        requests.append(("GET", url.path, query, auth))
        here = f"http://127.0.0.1:{self.server.server_port}"
        if mode["fail"] and mode["fail"] in url.path:
            return self.answer(403, {"errors": [{"detail": "made-up comment app-id"}]})
        if url.path.startswith("/pictures/"):
            return self.answer(404 if "gone" in url.path else 200, b"\x89PNG made-up", "image/png")
        if not auth.startswith("Bearer ") or auth.count(".") != 2:
            return self.answer(401, {})
        if url.path == "/v1/apps":
            wanted = query["filter[bundleId]"]
            return self.answer(200, {"data": [{"id": "app-id-other", "attributes": {"bundleId": wanted + ".x"}},
                                              {"id": "app-id-" + wanted, "attributes": {"bundleId": wanted}}]})
        if url.path.endswith("/crashLog"):
            return self.answer(200, {"data": {"attributes": {"logText": "made-up crash ü"}}})
        live = bundle("live") in url.path
        shots = url.path.endswith("betaFeedbackScreenshotSubmissions")
        if live and not shots:
            return self.answer(200, {"data": [], "links": {}})
        # email and tester come although nobody asked: they must not reach the file.
        page = query.get("cursor", "1")
        item = {"id": "sub-id-" + page, "attributes": {
            "comment": f"made-up comment {page} äöü", "email": "erika@example.org", "firstName": "Erika",
            "deviceModel": "iPhone99,1", "osVersion": "27.2", "createdDate": "2026-12-24T10:00:00Z"},
            "relationships": {"build": {"data": {"id": "b1", "type": "builds"}}}}
        if shots:
            item["attributes"]["screenshots"] = [{"url": f"{here}/pictures/a"}, {"url": f"{here}/pictures/gone"}]
        more = {"next": f"{here}{url.path}?cursor=2"} if shots and not live and page == "1" else {}
        self.answer(200, {"data": [item], "links": more, "included": [
            {"type": "builds", "id": "b1", "attributes": {"version": "1096"}},
            {"type": "betaTesters", "id": "t1", "attributes": {"firstName": "Erika"}}]})

    def refuse(self):
        requests.append((self.command, self.path, {}, ""))
        self.answer(405, {})

    do_POST = do_PATCH = do_DELETE = do_PUT = refuse


def openssl(*args, **options):
    return subprocess.run(["openssl", *args], capture_output=True, **options)


def certificate(folder, name):
    made = openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=test", "-days", "2",
                   "-keyout", str(folder / f"{name}.key"), "-out", str(folder / f"{name}.pem"))
    assert made.returncode == 0, made.stderr


def main():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Apple)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with tempfile.TemporaryDirectory() as name:
        folder = pathlib.Path(name)
        certificate(folder, "right")
        certificate(folder, "wrong")
        p8 = openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256").stdout
        env = {**os.environ, "ASC_API": f"http://127.0.0.1:{server.server_port}", "ASC_KEY_ID": "K",
               "ASC_ISSUER_ID": "I", "ASC_KEY_P8_BASE64": base64.b64encode(p8).decode(),
               "FEEDBACK_CERT": str(folder / "right.pem")}
        output = folder / "feedback.cms"

        def run():
            done = subprocess.run([str(ROOT / "scripts/testflight-feedback.rb"), str(output)], env=env,
                                  capture_output=True, text=True, timeout=120)
            log = done.stdout + done.stderr
            for secret in SECRETS:
                assert secret not in log, f"the log shows {secret!r}"
            return done.returncode, log

        code, log = run()
        assert code == 0, log
        assert log == ("beta: 2 with screenshots, 1 crashes; 3 files read, 2 missing\n"
                       "live: 1 with screenshots, 0 crashes; 1 files read, 1 missing\nencrypted\n"), log

        assert {r[0] for r in requests} == {"GET"}
        for _, path, query, auth in requests:
            asked = ",".join(v for k, v in query.items() if k.startswith("fields") or k == "include")
            assert not re.search("email|tester|name", asked, re.I), asked
            assert not (path.startswith("/pictures/") and auth), "the key went to a picture's server"

        raw = output.read_bytes()
        for secret in SECRETS:
            assert secret.encode() not in raw, f"the file shows {secret!r}"
        opened = openssl("cms", "-decrypt", "-binary", "-inform", "DER", "-inkey", str(folder / "right.key"), "-in", str(output))
        assert opened.returncode == 0, opened.stderr
        wrong = openssl("cms", "-decrypt", "-binary", "-inform", "DER", "-inkey", str(folder / "wrong.key"),
                        "-recip", str(folder / "wrong.pem"), "-in", str(output))
        assert wrong.returncode != 0 and b"made-up" not in wrong.stdout, "another key opens the file"
        subprocess.run(["tar", "xf", "-", "-C", str(folder)], input=opened.stdout, check=True)
        text = (folder / "beta/screenshots.json").read_text()
        assert "Erika" not in opened.stdout.decode("latin-1") and "erika@" not in opened.stdout.decode("latin-1")
        items = json.loads(text)
        assert [i["comment"] for i in items] == ["made-up comment 1 äöü", "made-up comment 2 äöü"]
        assert items[0]["build"] == "1096" and items[0]["pictures"] == ["screenshot-001-1.png", "missing (HTTP 404)"]
        assert (folder / "beta/screenshot-001-1.png").read_bytes().startswith(b"\x89PNG")
        assert (folder / "beta/crash-001.crash").read_text() == "made-up crash ü"

        # An error at Apple: red, nothing written, and nothing of the answer in the log.
        output.unlink()
        for fail in ["/v1/apps", "betaFeedbackCrashSubmissions"]:
            mode["fail"] = fail
            code, log = run()
            assert code != 0 and "HTTP 403" in log and not output.exists(), log
        mode["fail"] = None
        env["ASC_API"] = "http://127.0.0.1:1"
        code, log = run()
        assert code != 0 and not output.exists(), log
    print("test-testflight-feedback: all good")


if __name__ == "__main__":
    main()
