"""Stands in for Somme Cloud and GitHub's sign-in page while the phone app's
test runs: `scripts/phone-test.sh` starts it. It lets anyone in, and holds
nothing.

    phone-test-cloud.py <address> <port> <the account's database> <another server>

Signing in the first time gives an account whose database is on <another
server>, a real one with a real certificate that does not know the account.
Every other time gives <the account's database>.
"""

import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

# The phones that want alerts, by the session they came with.
phones = {}

address, port, near, far = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]


class Cloud(BaseHTTPRequestHandler):
    def answer(self, body, status=200):
        raw = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/v1/auth/github":
            return self.answer({"clientId": "phone-test"})
        if url.path == "/far" or url.path == "/near":
            # GitHub, for someone who is signed in there and said yes before.
            asked = {name: values[0] for name, values in parse_qs(url.query).items()}
            self.send_response(302)
            self.send_header("Location", asked["redirect_uri"] + "?" + urlencode({"code": url.path[1:], "state": asked["state"]}))
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if url.path == "/test/phones":
            return self.answer(list(phones.values()))
        self.answer({"error": "no such page"}, 404)

    def body(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def do_PUT(self):
        phones[self.headers["Authorization"]] = json.loads(self.body())
        self.answer({}, 200)

    def do_POST(self):
        body = self.body()
        if self.path == "/v1/sessions/github":
            return self.answer({"token": json.loads(body)["code"], "login": "somme-test", "name": "Somme Test", "avatarUrl": None})
        if self.path == "/v1/sync/credentials":
            url = far if self.headers["Authorization"] == "Bearer far" else near
            return self.answer({"url": url, "token": "phone-test", "expiresAt": int((time.time() + 3600) * 1000)})
        self.answer({"error": "no such page"}, 404)

    def do_DELETE(self):
        # Signing out, or no more alerts: either way the phone is let go.
        self.body()
        phones.pop(self.headers["Authorization"], None)
        self.answer({})


ThreadingHTTPServer((address, port), Cloud).serve_forever()
