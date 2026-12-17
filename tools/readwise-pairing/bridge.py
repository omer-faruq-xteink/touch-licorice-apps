#!/usr/bin/env python3
"""Pairing bridge for the Readwise app's "Pair by QR code" screen (Xteink X4 Pro).

The reader shows a QR code for http://<this-machine>:8742/pair?code=ABCDEF. You scan it
with your phone, paste your Readwise token (from https://readwise.io/access_token) into the
page, and the reader picks the token up by polling GET /pair/ABCDEF. No typing on the reader.

  python3 tools/readwise-pairing/bridge.py [--host 0.0.0.0] [--port 8742] [--ttl-seconds 600]

Then, over USB, add one line to XTApps/readwise/files/config.txt on the reader:

  bridge=http://<laptop-ip>:8742

The bridge prints the line with the laptop's LAN address at startup. Run it only on a
network you trust (your home Wi-Fi): it serves plain HTTP on the LAN, the token is held in
memory only, single-use (deleted the moment the reader fetches it), and expires after
--ttl-seconds. The token is never written to disk and never logged.

Only the Python standard library is used.
"""

import argparse
import html
import json
import re
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

CODE_RE = re.compile(r"^[A-Z2-9]{6}$")          # what the reader generates
TOKEN_MAX = 512                                  # Readwise tokens are far shorter


def lan_addresses():
    """IPv4 addresses this machine is reachable at on the LAN, best first."""
    addrs = []
    try:                                        # the address used for outbound traffic
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        addrs.append(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in addrs and not ip.startswith("127."):
                addrs.append(ip)
    except socket.gaierror:
        pass
    return addrs or ["127.0.0.1"]


class Store:
    """One pending token per pairing code, in memory only."""

    def __init__(self, ttl_seconds):
        self.ttl = ttl_seconds
        self.lock = threading.Lock()
        self.tokens = {}                        # code -> (token, expires_at)

    def put(self, code, token):
        with self.lock:
            self.tokens[code] = (token, time.time() + self.ttl)

    def take(self, code):
        """Return the token for code, deleting it; None when absent or expired."""
        with self.lock:
            item = self.tokens.pop(code, None)
            if item is None:
                return None, "missing"
            token, expires = item
            if time.time() > expires:
                return None, "expired"
            return token, "ok"

    def sweep(self):
        with self.lock:
            now = time.time()
            for code in [c for c, (_, e) in self.tokens.items() if now > e]:
                del self.tokens[code]


PAGE = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Pair Readwise on your Xteink reader</title>
<style>body{{font:16px/1.5 system-ui,sans-serif;max-width:34em;margin:2em auto;padding:0 1em}}
input{{width:100%;box-sizing:border-box;padding:.6em;font-size:16px}}button{{padding:.6em 1.2em;font-size:16px;margin-top:.8em}}
code{{background:#eee;padding:.1em .3em}}</style>
<h1>Pair Readwise</h1>
<p>Code: <code>{code}</code></p>
<p>Paste your Readwise access token from
<a href="https://readwise.io/access_token">readwise.io/access_token</a>
(logged in there already). The reader picks it up within a few seconds; the token is kept
in memory only, used once, and never logged.</p>
<form method=post action="/pair?code={code}">
<input name=token type=text autocomplete=off placeholder="Your Readwise token" required>
<button type=submit>Send to reader</button></form>
"""

DONE = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Pair Readwise</title>
<style>body{{font:16px/1.5 system-ui,sans-serif;max-width:34em;margin:2em auto;padding:0 1em}}</style>
<h1>Token received</h1>
<p>The reader will pick it up within a few seconds and show “Paired”. You can close this page.</p>
"""

INDEX = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Readwise pairing bridge</title>
<style>body{{font:16px/1.5 system-ui,sans-serif;max-width:34em;margin:2em auto;padding:0 1em}}</style>
<h1>Readwise pairing bridge</h1>
<p>On the reader, open <b>Settings → Pair by QR code</b> and scan the code it shows.
If you opened this page by hand, add <code>?code=ABCDEF</code> with the code from the reader.</p>
<p>Run only on a network you trust: plain HTTP on the LAN, tokens held in memory only.</p>
"""


def make_handler(store):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            # Never log a token: only the method, path (without any token) and status.
            super().log_message(fmt, *args)

        def _send(self, status, body, ctype="text/html; charset=utf-8"):
            data = body.encode()
            self.send_response(status)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)

        def _code(self):
            q = parse_qs(urlparse(self.path).query)
            code = (q.get("code") or [""])[0].upper()
            return code if CODE_RE.match(code) else None

        def do_GET(self):
            parsed = urlparse(self.path)
            if parsed.path == "/":
                store.sweep()
                self._send(200, INDEX)
                return
            if parsed.path == "/pair":
                code = self._code()
                if code is None:
                    self._send(400, "<h1>Bad code</h1><p>Open the pairing page from the QR code on the reader.</p>")
                    return
                self._send(200, PAGE.format(code=html.escape(code)))
                return
            m = re.fullmatch(r"/pair/([A-Z2-9]{6})", parsed.path or "")
            if m:
                token, why = store.take(m.group(1))
                if token is None:
                    self._send(410 if why == "expired" else 404,
                               json.dumps({"error": why}), "application/json")
                else:
                    self._send(200, json.dumps({"token": token}), "application/json")
                return
            self._send(404, "<h1>Not found</h1>")

        def do_POST(self):
            store.sweep()
            if urlparse(self.path).path != "/pair":
                self._send(404, "<h1>Not found</h1>")
                return
            code = self._code()
            if code is None:
                self._send(400, "<h1>Bad code</h1><p>Open the pairing page from the QR code on the reader.</p>")
                return
            length = int(self.headers.get("Content-Length") or 0)
            if length > 4096:
                self._send(413, "<h1>Too large</h1>")
                return
            fields = parse_qs(self.rfile.read(length).decode("utf-8", "replace"))
            token = (fields.get("token") or [""])[0].strip()
            if not token or len(token) > TOKEN_MAX or any(c.isspace() for c in token):
                self._send(400, "<h1>That does not look like a token</h1>"
                                "<p>Paste the token from readwise.io/access_token, without spaces.</p>")
                return
            store.put(code, token)              # the token itself is never logged
            self.log_message("paired code %s (token stored, %ds)", code, store.ttl)
            self._send(200, DONE)

    return Handler


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--host", default="0.0.0.0", help="bind address (default: 0.0.0.0, LAN only)")
    ap.add_argument("--port", type=int, default=8742)
    ap.add_argument("--ttl-seconds", type=int, default=600,
                    help="how long a submitted token waits for the reader (default: 600)")
    args = ap.parse_args()
    store = Store(args.ttl_seconds)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(store))
    print(f"Readwise pairing bridge on port {args.port} (tokens: memory only, single-use, "
          f"expire after {args.ttl_seconds}s)")
    for ip in lan_addresses():
        print(f"  on the reader's config.txt, over USB: bridge=http://{ip}:{args.port}")
    print("Open Settings -> Pair by QR code on the reader and scan the code it shows.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
