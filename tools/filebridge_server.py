#!/usr/bin/env python3
"""File Bridge server for the Mac side (prototype, standard library only).

The Xteink reader can only be an HTTP client, so this server is the one that listens. Every
request carries `X-PIN: <6 digits>`; anything else gets 401. Endpoints (handoff section 5):

  GET  /hello                          PIN check; name and version
  GET  /outbox                         [{id, name, size, mtime, sent}] of the outbox folder
  GET  /file/<id>                      whole file, or `Range: bytes=a-b` / `a-` -> 206 with Content-Range
  POST /outbox/<id>/ack                the reader has the whole file; it is marked sent
  POST /inbox/<name>?offset=N&total=N  body = one piece; written into <name>.part at offset N.
                                       If N is not the current size of the .part file: 409 with
                                       {"offset": current}, so the reader resumes from there
  POST /inbox/<name>/done              checks the size against total, renames .part to <name>;
                                       409 if a file with that name already exists
  GET  /inbox/<name>/sums              sha256 of each complete 64 KB piece of the .part file, so the
                                       reader can find where its copy and the Mac's copy part ways
  POST /inbox/<name>/truncate?size=N   cuts the .part file back to N bytes (N not past its size)
  GET  /wait?since=<ts>&timeout=<s>    long poll: returns when the outbox changes after `ts`
                                       (ts is a version number the server counts up)

Run:
  python3 -I tools/filebridge_server.py --outbox ~/XteinkOutbox --inbox ~/Downloads/Xteink   (prints a new PIN)
  python3 -I tools/filebridge_server.py --outbox ~/XteinkOutbox --inbox ~/Downloads/Xteink --pin 123456

Tests (offline, no reader needed):
  python3 -I tools/test_filebridge_server.py
"""
import argparse
import hashlib
import hmac
import json
import os
import re
import secrets
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = '0.1.0'
NAME = 'Mac File Bridge'
PIECE = 64 * 1024              # the reader's piece size; sums are per piece of this size
MAX_BODY = 256 * 1024          # the reader sends 64 KB pieces; probe 6 decides the real limit
PART_SUFFIX = '.part'
UNSAFE = re.compile(r'[\x00-\x1f\x7f\\/:*?"<>|~]')


def safe_name(name, max_bytes=120):
    """A name the card accepts: no control characters or / \\ : * ? " < > | ~, no leading dot,
    no trailing dot or space, not a reserved device name, at most max_bytes (cut on a character)."""
    s = UNSAFE.sub('_', name or '')
    s = s.strip('. ')
    stem = s.split('.', 1)[0].upper()
    if stem in ('CON', 'PRN', 'AUX', 'NUL') or re.fullmatch(r'(COM|LPT)\d', stem):
        s = '_' + s
    while len(s.encode('utf-8')) > max_bytes:
        s = s[:-1]
    return s


def _same_file(a, b):
    """True if both files have the same SHA-256 (read in 1 MB blocks)."""
    ha, hb = hashlib.sha256(), hashlib.sha256()
    with open(a, 'rb') as fa, open(b, 'rb') as fb:
        for blk in iter(lambda: fa.read(1 << 20), b''):
            ha.update(blk)
        for blk in iter(lambda: fb.read(1 << 20), b''):
            hb.update(blk)
    return ha.digest() == hb.digest()


class Bridge:
    """The state behind the handlers: folders, PIN, the outbox version counter and the sent set."""

    def __init__(self, outbox, inbox, pin):
        self.outbox = os.path.abspath(os.path.expanduser(outbox))
        self.inbox = os.path.abspath(os.path.expanduser(inbox))
        self.pin = pin
        os.makedirs(self.outbox, exist_ok=True)
        os.makedirs(self.inbox, exist_ok=True)
        self.lock = threading.Condition()
        self.sent = set()          # ids acknowledged by the reader
        self.version = 0
        self._signature = None
        self.inbox_locks = {}      # per target name, so two uploads of one name do not interleave

    # --- outbox -------------------------------------------------------------

    def _entries(self):
        out = []
        for name in sorted(os.listdir(self.outbox)):
            if name.startswith('.') or name.endswith(PART_SUFFIX):
                continue
            path = os.path.join(self.outbox, name)
            if not os.path.isfile(path):
                continue
            st = os.stat(path)
            fid = hashlib.sha256(name.encode('utf-8')).hexdigest()[:16]
            out.append({'id': fid, 'name': name, 'size': st.st_size,
                        'mtime': int(st.st_mtime), 'sent': fid in self.sent})
        return out

    def check_version(self):
        """Count up the version whenever the outbox listing (or its sent flags) changes."""
        entries = self._entries()
        sig = json.dumps([(e['id'], e['size'], e['mtime'], e['sent']) for e in entries])
        with self.lock:
            if sig != self._signature:
                self._signature = sig
                self.version += 1
                self.lock.notify_all()
        return entries

    def find(self, fid):
        for e in self._entries():
            if e['id'] == fid:
                return os.path.join(self.outbox, e['name']), e
        return None, None

    def ack(self, fid):
        path, _ = self.find(fid)
        if path is None:
            return False
        self.sent.add(fid)
        self.check_version()
        return True

    def wait(self, since, timeout):
        """Block until the version passes `since` or `timeout` seconds pass. A file copied into the
        outbox shows up only when someone looks, so the outbox is checked every half second."""
        deadline = time.time() + timeout
        while True:
            self.check_version()
            with self.lock:
                if self.version > since:
                    return self.version, True
                left = deadline - time.time()
                if left <= 0:
                    return self.version, False
                self.lock.wait(min(left, 0.5))

    # --- inbox --------------------------------------------------------------

    def _inbox_lock(self, name):
        with self.lock:
            return self.inbox_locks.setdefault(name, threading.Lock())

    def piece(self, name, offset, total, data):
        """Write one piece at `offset`. Returns (status, body dict)."""
        part = os.path.join(self.inbox, name + PART_SUFFIX)
        with self._inbox_lock(name):
            current = os.path.getsize(part) if os.path.exists(part) else 0
            if offset != current:
                return 409, {'error': 'offset', 'offset': current}
            with open(part, 'ab') as f:
                f.write(data)
            size = current + len(data)
            return 200, {'ok': True, 'size': size, 'total': total}

    def sums(self, name):
        """{piece, size, sums, final}: sha256 of each complete piece of the .part file, plus, if the
        finished file already exists, its size and sha256 of every piece (the last one may be short)."""
        part = os.path.join(self.inbox, name + PART_SUFFIX)
        target = os.path.join(self.inbox, name)
        with self._inbox_lock(name):
            out = {'piece': PIECE, 'size': 0, 'sums': [], 'final': None}
            if os.path.exists(part):
                size = os.path.getsize(part)
                out['size'] = size
                with open(part, 'rb') as f:
                    out['sums'] = [hashlib.sha256(f.read(PIECE)).hexdigest() for _ in range(size // PIECE)]
            if os.path.isfile(target):
                fsize = os.path.getsize(target)
                with open(target, 'rb') as f:
                    fsums = []
                    while True:
                        blk = f.read(PIECE)
                        if not blk:
                            break
                        fsums.append(hashlib.sha256(blk).hexdigest())
                out['final'] = {'size': fsize, 'sums': fsums}
            return 200, out

    def truncate(self, name, size):
        part = os.path.join(self.inbox, name + PART_SUFFIX)
        with self._inbox_lock(name):
            if not os.path.exists(part):
                return 404, {'error': 'no_part'}
            cur = os.path.getsize(part)
            if size < 0 or size > cur:
                return 409, {'error': 'size', 'offset': cur}
            with open(part, 'r+b') as f:
                f.truncate(size)
            return 200, {'ok': True, 'size': size}

    def done(self, name, total):
        part = os.path.join(self.inbox, name + PART_SUFFIX)
        target = os.path.join(self.inbox, name)
        with self._inbox_lock(name):
            if not os.path.exists(part):
                return 404, {'error': 'no_part'}
            size = os.path.getsize(part)
            if total is not None and size != total:
                return 409, {'error': 'size', 'offset': size}
            if os.path.exists(target):
                # an identical copy already landed (e.g. a repeated send): the .part is only clutter
                if os.path.getsize(target) == size and _same_file(part, target):
                    os.remove(part)
                    return 409, {'error': 'exists', 'same': True}
                return 409, {'error': 'exists', 'same': False}
            os.replace(part, target)
            return 200, {'ok': True, 'name': name, 'size': size}


def make_handler(bridge):
    class Handler(BaseHTTPRequestHandler):
        server_version = 'FileBridge/' + VERSION
        protocol_version = 'HTTP/1.1'

        def log_message(self, fmt, *args):
            sys.stderr.write('%s %s\n' % (self.address_string(), fmt % args))

        # --- helpers
        def _send(self, status, body=None, headers=None):
            raw = b'' if body is None else json.dumps(body).encode('utf-8')
            self.send_response(status)
            if body is not None:
                self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(raw)))
            for k, v in (headers or {}).items():
                self.send_header(k, v)
            self.end_headers()
            if raw:
                self.wfile.write(raw)

        def _authorised(self):
            got = self.headers.get('X-PIN', '')
            if hmac.compare_digest(got.encode('utf-8'), bridge.pin.encode('utf-8')):
                return True
            self._send(401, {'error': 'pin'})
            return False

        def _route(self):
            url = urllib.parse.urlsplit(self.path)
            return url.path, urllib.parse.parse_qs(url.query)

        def _body(self):
            n = int(self.headers.get('Content-Length', '0') or 0)
            if n > MAX_BODY:
                self.close_connection = True
                return None
            return self.rfile.read(n) if n else b''

        # --- verbs
        def do_GET(self):
            if not self._authorised():
                return
            path, q = self._route()
            if path == '/hello':
                return self._send(200, {'name': NAME, 'version': VERSION})
            if path == '/outbox':
                return self._send(200, bridge.check_version())
            if path == '/wait':
                since = int(q.get('since', ['0'])[0] or 0)
                timeout = min(float(q.get('timeout', ['25'])[0]), 60.0)
                version, changed = bridge.wait(since, timeout)
                return self._send(200, {'ts': version, 'changed': changed,
                                        'outbox': bridge.check_version() if changed else None})
            if path.startswith('/file/'):
                return self._file(path[len('/file/'):])
            parts = path.strip('/').split('/')
            if len(parts) == 3 and parts[0] == 'inbox' and parts[2] == 'sums':
                name = safe_name(urllib.parse.unquote(parts[1]))
                if not name:
                    return self._send(400, {'error': 'name'})
                status, out = bridge.sums(name)
                return self._send(status, out)
            return self._send(404, {'error': 'not_found'})

        def _file(self, fid):
            full, entry = bridge.find(fid)
            if full is None:
                return self._send(404, {'error': 'not_found'})
            size = entry['size']
            rng = self.headers.get('Range')
            start, end = 0, size - 1
            status = 200
            if rng:
                # only "bytes=a-b" and "bytes=a-" (suffix ranges "bytes=-n" are not used by the reader)
                m = re.fullmatch(r'bytes=(\d+)-(\d*)', rng.strip())
                if not m:
                    return self._send(416, None, {'Content-Range': 'bytes */%d' % size})
                start = int(m.group(1))
                end = int(m.group(2)) if m.group(2) else size - 1
                end = min(end, size - 1)
                if start > end or start >= size:
                    return self._send(416, None, {'Content-Range': 'bytes */%d' % size})
                status = 206
            length = end - start + 1 if size else 0
            self.send_response(status)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', str(length))
            self.send_header('Accept-Ranges', 'bytes')
            if status == 206:
                self.send_header('Content-Range', 'bytes %d-%d/%d' % (start, end, size))
            self.end_headers()
            with open(full, 'rb') as f:
                f.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = f.read(min(65536, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)

        def do_POST(self):
            if not self._authorised():
                return
            path, q = self._route()
            parts = path.strip('/').split('/')
            if len(parts) == 3 and parts[0] == 'outbox' and parts[2] == 'ack':
                if bridge.ack(parts[1]):
                    return self._send(200, {'ok': True})
                return self._send(404, {'error': 'not_found'})
            if len(parts) == 2 and parts[0] == 'inbox':
                name = safe_name(urllib.parse.unquote(parts[1]))
                if not name:
                    return self._send(400, {'error': 'name'})
                body = self._body()
                if body is None:
                    return self._send(413, {'error': 'too_large', 'max': MAX_BODY})
                try:
                    offset = int(q.get('offset', ['0'])[0])
                    total = int(q['total'][0]) if 'total' in q else None
                except ValueError:
                    return self._send(400, {'error': 'query'})
                status, out = bridge.piece(name, offset, total, body)
                return self._send(status, out)
            if len(parts) == 3 and parts[0] == 'inbox' and parts[2] == 'truncate':
                name = safe_name(urllib.parse.unquote(parts[1]))
                try:
                    size = int(q['size'][0])
                except (KeyError, ValueError, IndexError):
                    return self._send(400, {'error': 'query'})
                status, out = bridge.truncate(name, size)
                return self._send(status, out)
            if len(parts) == 3 and parts[0] == 'inbox' and parts[2] == 'done':
                name = safe_name(urllib.parse.unquote(parts[1]))
                total = int(q['total'][0]) if 'total' in q else None
                status, out = bridge.done(name, total)
                return self._send(status, out)
            return self._send(404, {'error': 'not_found'})

        def do_PUT(self):
            self._send(405, {'error': 'method'})

        do_PATCH = do_PUT
        do_DELETE = do_PUT

    return Handler


def serve(bridge, host, port):
    httpd = ThreadingHTTPServer((host, port), make_handler(bridge))
    return httpd


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--outbox', required=True, help='folder whose files the reader downloads')
    ap.add_argument('--inbox', required=True, help='folder where uploads from the reader land')
    ap.add_argument('--pin', help='6 digits the reader sends in X-PIN (default: a new random PIN each start)')
    ap.add_argument('--host', default='0.0.0.0')
    ap.add_argument('--port', type=int, default=8080)
    a = ap.parse_args(argv)
    if a.pin is None:
        a.pin = '%06d' % secrets.randbelow(1000000)
        generated = True
    else:
        generated = False
        if not re.fullmatch(r'\d{6}', a.pin):
            ap.error('--pin must be 6 digits')
    bridge = Bridge(a.outbox, a.inbox, a.pin)
    httpd = serve(bridge, a.host, a.port)
    print('File Bridge %s on %s:%d, outbox %s, inbox %s' % (VERSION, a.host, a.port, bridge.outbox, bridge.inbox))
    print('PIN: %s  (%s)' % (a.pin, 'new for this start' if generated else 'from --pin'), flush=True)
    print('Enter this PIN on the reader. It changes each time the server starts unless you pass --pin.', flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


if __name__ == '__main__':
    main()
