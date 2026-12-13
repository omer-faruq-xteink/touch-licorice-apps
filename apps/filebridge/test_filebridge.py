"""Offline test of the File Bridge receive side: apps/filebridge/index.lua (Lua 5.4 under lupa)
against the real tools/filebridge_server.py on 127.0.0.1. The card is an in-memory folder.

  python3 -I apps/filebridge/test_filebridge.py
"""
import hashlib
import http.client
import json
import os
import shutil
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import filebridge_server as fb  # noqa: E402
from lupa import lua54  # noqa: E402

PIN = '123456'
fails = []


def check(cond, name, info=''):
    print(('ok    ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


# Lua side of the fakes: a folder in memory with the verbs ctx.files has (probes 4 and 5)
LUA_FAKES = r'''
local function store()
  local s = { data = {} }
  function s:exists(n) return self.data[n] ~= nil end
  function s:size(n) local d = self.data[n]; if d == nil then return nil, 'not_found' end; return #d end
  function s:read(n, off, len) local d = self.data[n]; if d == nil then return nil, 'not_found' end; return d:sub(off + 1, off + len) end
  function s:write(n, d) self.data[n] = d; return true end
  function s:append(n, d) self.data[n] = (self.data[n] or '') .. d; return true end
  function s:remove(n) self.data[n] = nil; return true end
  return s
end
card = { Public = store(), Downloads = store(), Documents = store() }
own = store()
ctx = {}
ctx.files = own
ctx.files.folder = function(self, name) return card[name] end
ctx.invalidate = function() end
ctx.clock = { millis = function() return 0 end }
ctx.net = {
  keep_wifi = function() end,
  request = function(self, opts, cb)
    local h = opts.headers or {}
    local resp = py_send(opts.method or 'GET', opts.url, opts.body or '', h['X-PIN'] or '', h['Range'] or '')
    cb(ctx, resp)
    return 'job'
  end,
}
ctx.json = { decode = function(self, s) return py_decode(s) end }
ctx.hash = { sha256 = function(self, s) return py_sha256(s) end }
'''


def run_probe(port, log, state_text=None, target_files=None):
    """Load the app against the bridge on `port`. Returns the Lua runtime (its card and state)."""
    L = lua54.LuaRuntime(unpack_returned_tuples=True, encoding=None)

    def py_send(method, url, body, pin, rng):
        # Lua strings arrive as bytes (encoding=None): text fields become str, the body stays bytes
        method, url, pin, rng = [x.decode('utf-8') if isinstance(x, bytes) else x for x in (method, url, pin, rng)]
        path = '/' + url.split('/', 3)[3]
        headers = {'X-PIN': pin}
        if rng:
            headers['Range'] = rng
        conn = http.client.HTTPConnection('127.0.0.1', port, timeout=30)
        conn.request(method, path, body=body if body else None, headers=headers)
        r = conn.getresponse()
        data = r.read()
        conn.close()
        log.append((method, path, r.status))
        return L.table_from({b'status': r.status, b'body': data})

    def to_lua(v):
        # with encoding=None, Lua keys and strings must be bytes, not str
        if isinstance(v, list):
            return L.table_from([to_lua(x) for x in v])
        if isinstance(v, dict):
            return L.table_from({k.encode('utf-8'): to_lua(x) for k, x in v.items()})
        if isinstance(v, str):
            return v.encode('utf-8')
        return v

    def py_decode(s):
        return to_lua(json.loads(s.decode('utf-8')))

    g = L.globals()
    g.py_send = py_send
    g.py_decode = py_decode
    g.py_sha256 = lambda b: hashlib.sha256(b).digest()
    L.execute(LUA_FAKES)
    if state_text is not None:
        g._st = state_text if isinstance(state_text, bytes) else state_text.encode('utf-8')
        L.execute('own.data["state.txt"] = _st')
    for name, data in (target_files or {}).items():
        g._n = name.encode('utf-8')
        g._d = data
        L.execute('card.Public.data[_n] = _d')
    # the app reads its address and PIN from its own settings file, as on the reader
    g._s = ('host=127.0.0.1:%d\npin=%s\n' % (port, PIN)).encode('utf-8')
    L.execute('own.data["settings.txt"] = _s')
    src = open(os.path.join(HERE, 'index.lua'), encoding='utf-8').read()
    L.execute(src)
    L.execute('on_load(ctx)')
    return L


def main():
    tmp = tempfile.mkdtemp(prefix='fbrecv_')
    outbox = os.path.join(tmp, 'outbox')
    os.makedirs(outbox)
    bridge = fb.Bridge(outbox, os.path.join(tmp, 'inbox'), PIN)
    httpd = fb.serve(bridge, '127.0.0.1', 0)
    port = httpd.server_address[1]
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    try:
        big = os.urandom(200 * 1024)
        small = b'hello from the mac\n'
        with open(os.path.join(outbox, 'big.epub'), 'wb') as f:
            f.write(big)
        with open(os.path.join(outbox, 'note.txt'), 'wb') as f:
            f.write(small)
        big_id = hashlib.sha256(b'big.epub').hexdigest()[:16]
        file_gets = lambda log: [x for x in log if x[0] == 'GET' and x[1].startswith('/file/')]

        # 1. full download of both files, identical, both acknowledged
        log1 = []
        L1 = run_probe(port, log1)
        check(L1.eval('card.Public.data["big.epub"]') == big, 'full download: big file identical')
        check(L1.eval('card.Public.data["note.txt"]') == small, 'full download: small file identical')
        check(len([x for x in file_gets(log1) if x[1].endswith(big_id)]) == 4, 'big file: 4 pieces of 64 KB',
              file_gets(log1))
        acks = [x for x in log1 if x[0] == 'POST' and x[1].endswith('/ack')]
        check(len(acks) == 2 and all(a[2] == 200 for a in acks), 'both files acknowledged', acks)
        sent = {e['name']: e['sent'] for e in bridge.check_version()}
        check(sent.get('big.epub') is True and sent.get('note.txt') is True, 'the Mac marks both as sent')

        # 2. a second run, with the same state, downloads nothing
        state1 = L1.eval('own.data["state.txt"]')
        log2 = []
        run_probe(port, log2, state_text=state1)
        check(not file_gets(log2), 'second run downloads nothing (state says done)', file_gets(log2))

        # 3. resume: 70 KB already on the card, state says the file was started
        bridge2 = fb.Bridge(os.path.join(tmp, 'outbox3'), os.path.join(tmp, 'inbox3'), PIN)
        with open(os.path.join(tmp, 'outbox3', 'big.epub'), 'wb') as f:
            f.write(big)
        httpd3 = fb.serve(bridge2, '127.0.0.1', 0)
        threading.Thread(target=httpd3.serve_forever, daemon=True).start()
        try:
            port3 = httpd3.server_address[1]
            state = '%s\tresume.epub\t%d\t0\n' % (big_id, len(big))
            log3 = []
            L3 = run_probe(port3, log3, state_text=state, target_files={'resume.epub': big[:70 * 1024]})
            check(L3.eval('card.Public.data["resume.epub"]') == big, 'resume: finished file identical')
            ranges = [x for x in file_gets(log3)]
            check(len(ranges) == 3, 'resume: 3 more pieces (from 70 KB), not 4', ranges)
        finally:
            httpd3.shutdown()
            httpd3.server_close()

        # 4. a name already on the card: the new copy gets " (2)", the old file is untouched
        os.makedirs(os.path.join(tmp, 'outbox4'))
        with open(os.path.join(tmp, 'outbox4', 'clash.txt'), 'wb') as f:
            f.write(b'from the mac')
        bridge4 = fb.Bridge(os.path.join(tmp, 'outbox4'), os.path.join(tmp, 'inbox4'), PIN)
        httpd4 = fb.serve(bridge4, '127.0.0.1', 0)
        threading.Thread(target=httpd4.serve_forever, daemon=True).start()
        try:
            L4 = run_probe(httpd4.server_address[1], [], target_files={'clash.txt': b'my own book'})
            check(L4.eval('card.Public.data["clash.txt"]') == b'my own book', 'clash: the existing file is untouched')
            check(L4.eval('card.Public.data["clash (2).txt"]') == b'from the mac', 'clash: new copy is "clash (2).txt"')
        finally:
            httpd4.shutdown()
            httpd4.server_close()
    finally:
        httpd.shutdown()
        httpd.server_close()
        shutil.rmtree(tmp, ignore_errors=True)
    print()
    print('FAILED: %d' % len(fails) if fails else 'all checks passed')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
