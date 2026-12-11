"""Offline test of Doc. Downloader (gamekit harness, lupa): the links file, Yandex listing and the
stored list, browse and search, downloads, covers, and the screens. Network answers are made up.

  python -I apps/docdownloader/test_docdownloader.py
"""
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'gamekit'))
from harness import Game  # noqa: E402

fails = []
sys.stdout.reconfigure(encoding='utf-8', errors='replace')


def check(cond, name):
    print(('ok    ' if cond else 'FAIL  ') + name)
    if not cond:
        fails.append(name)


STUBS = r'''
-- globals the reader does not have (API section 1); dofile stays for the harness's own loading
collectgarbage, io, load, loadfile, debug = nil, nil, nil, nil, nil
gc_calls = 0
ctx.gc = { collect = function(self) gc_calls = gc_calls + 1 end, count = function(self) return 100000 end }
files_store = {}      -- AppFiles/docdownloader
public_store = {}     -- "Downloads/x/y.epub" -> bytes
timers = {}
net_log = {}
net_open = false
net_answer = function(opts) return { ok = false, err = 'no_network' } end
images = {}
images_alive = 0
ctx.budget = { extend = function(self) return true end }
ctx.after = function(self, ms, fn)
  if math.type(ms) ~= 'integer' or ms < 1 then return nil, 'invalid_argument' end
  local t = { fn = fn }; t.cancel = function() t.dead = true end
  timers[#timers + 1] = t; return t end
function run_timers(max)
  local n = 0
  while #timers > 0 and n < (max or 100000) do
    local t = table.remove(timers, 1); n = n + 1
    if not t.dead then t.fn(ctx) end
  end
  return n
end
local function check_write(d) assert(#d <= 262144, 'a write of more than 262144 bytes') end
function app_files() local n = 0; for _ in pairs(files_store) do n = n + 1 end; return n end
local function quota(n) if files_store[n] == nil and app_files() >= 512 then return false end return true end
ctx.files = {
  path = '/AppFiles/docdownloader',
  list = function(self) local t = {}; for n, b in pairs(files_store) do t[#t + 1] = { name = n, size = #b } end
    table.sort(t, function(a, b) return a.name < b.name end); return t end,
  read = function(self, n, off, len)
    off = off or 0; len = len or 65536
    assert(len <= 65536, 'a read of more than 65536 bytes')
    local b = files_store[n]; if not b then return nil, 'not_found' end
    return b:sub(off + 1, off + len) end,
  write = function(self, n, d) check_write(d); if not quota(n) then return nil, 'limit_exceeded' end files_store[n] = d; return true end,
  append = function(self, n, d) check_write(d); if not quota(n) then return nil, 'limit_exceeded' end files_store[n] = (files_store[n] or '') .. d; return true end,
  remove = function(self, n) files_store[n] = nil; return true end,
  exists = function(self, n) return files_store[n] ~= nil end,
  size = function(self, n) local b = files_store[n]; if not b then return nil, 'not_found' end return #b end,
}
ctx.files.folder = function(self, name)
  local ok = { Downloads = true, Documents = true, Public = true }
  if not ok[name] then return nil, 'invalid_argument' end
  local F = { path = '/' .. name }
  local function key(p)
    assert(#p <= 255, 'path over 255 bytes: ' .. p)
    local segs = 0
    for s in p:gmatch('[^/]+') do segs = segs + 1
      assert(not s:find('[%c\\:%*%?"<>|~]'), 'illegal name: ' .. s)
      assert(s:sub(1, 1) ~= '.' and s:sub(-1) ~= '.' and s:sub(-1) ~= ' ', 'illegal name: ' .. s) end
    assert(segs <= 8, 'more than 8 segments: ' .. p)
    return name .. '/' .. p end
  function F:write(p, d) check_write(d); public_store[key(p)] = d; return true end
  function F:append(p, d) check_write(d); local k = key(p); public_store[k] = (public_store[k] or '') .. d; return true end
  function F:exists(p) return public_store[key(p)] ~= nil end
  function F:size(p) local b = public_store[key(p)]; if not b then return nil, 'not_found' end return #b end
  function F:read(p, off, len) local b = public_store[key(p)]; if not b then return nil, 'not_found' end
    off = off or 0; len = len or 65536; return b:sub(off + 1, off + len) end
  function F:remove(p) public_store[key(p)] = nil; return true end
  function F:mkdir(p) return true end
  return F
end
ctx.net = {
  request = function(self, opts, cb)
    if #opts.url > 1024 then return nil, 'invalid_argument' end
    if net_open then return nil, 'busy' end
    net_open = true
    net_log[#net_log + 1] = opts
    local job = {}
    function job:cancel() job.dead = true; net_open = false end
    ctx:after(1, function()
      if job.dead then return end
      net_open = false
      local res = net_answer(opts)
      if opts.save and res.status and res.status >= 200 and res.status < 300 and res.body then
        if #res.body > 8388608 or (files_store[opts.save.name] == nil and app_files() >= 512) then
          res.saved = false; res.err = 'limit_exceeded'
        else files_store[opts.save.name] = res.body; res.saved = true end
        res.body = ''
      elseif opts.save then res.saved = false end
      res.headers = res.headers or {}
      cb(ctx, res)
    end)
    return job
  end,
}
ctx.image = {
  decode = function(self, data, opts)
    if images_alive >= 8 then return nil, 'limit_exceeded' end
    images_alive = images_alive + 1
    local img = { width = 60, height = 90 }
    function img:release() if not self.gone then self.gone = true; images_alive = images_alive - 1 end end
    images[#images + 1] = img
    return img
  end,
}
ctx.state = {}
ctx.save_state = function() end
ctx.input = { text = function(self, opts, fn)
  -- the reader's rules: max_bytes 1..256, title <= 64 bytes, text <= max_bytes; else nothing opens
  local mb = opts.max_bytes or 64
  if math.type(mb) ~= 'integer' or mb < 1 or mb > 256 then return nil, 'invalid_argument' end
  if opts.title and #opts.title > 64 then return nil, 'invalid_argument' end
  if opts.text and #opts.text > mb then return nil, 'invalid_argument' end
  inputs[#inputs + 1] = { opts = opts, fn = fn }
end }
'''


def lua_value(L, v):
    if isinstance(v, dict):
        return L.table_from({k: lua_value(L, x) for k, x in v.items()})
    if isinstance(v, list):
        return L.table_from([lua_value(L, x) for x in v])
    return v


def with_json(g):
    L = g.L
    def decode(_self, s):
        try:
            return lua_value(L, json.loads(s))
        except Exception:
            return None, 'invalid_argument'
    L.globals().ctx.json = L.table_from({'decode': decode})
    import base64 as b64
    L.globals().ctx.base64 = L.table_from({'encode': lambda _self, s, opts=None: b64.b64encode(str(s).encode('latin-1')).decode()})


def game():
    return Game(HERE, stubs=STUBS, encoding='latin-1', before_load=with_json)


def u(s):
    """a Python str as the Lua byte string the harness (latin-1) passes"""
    return s.encode('utf-8').decode('latin-1')


def py(s):
    return None if s is None else str(s).encode('latin-1').decode('utf-8')


g = game()
L = g.L
run = L.execute
ev = L.eval
M = lambda name: ev(f'__TEST.mods.{name}')  # noqa: E731

# ---------------------------------------------------------------- Task 1: links file
links = M('links')


def parse(text):
    return links.parse(u(text))


def entries(p):
    return [(py(e.service), py(e.title), py(e.url), int(e.line)) for e in p.entries.values()]


p = parse('# my links\nyandex = A | https://disk.yandex.com.tr/d/x\n')
check(entries(p) == [('yandex', 'A', 'https://disk.yandex.com.tr/d/x', 2)], 'links_basic')

p = parse('A|https://disk.yandex.ru/d/1,B@https://yadi.sk/d/2')
check(entries(p) == [('yandex', 'A', 'https://disk.yandex.ru/d/1', 1), ('yandex', 'B', 'https://yadi.sk/d/2', 1)], 'links_legacy')

p = parse('dropbox = C | https://www.dropbox.com/s/abc')
check(entries(p) == [('dropbox', 'C', 'https://www.dropbox.com/s/abc', 1)], 'links_unknown')

p = parse('﻿yandex =  Çalışma notları  |  https://disk.yandex.com.tr/d/q  \r\n\r\n   \r\nyandex=B|https://yadi.sk/i/f\r\n')
check(entries(p) == [('yandex', 'Çalışma notları', 'https://disk.yandex.com.tr/d/q', 1), ('yandex', 'B', 'https://yadi.sk/i/f', 4)], 'links_crlf_bom')

p = parse('nonsense\nyandex = A | https://yadi.sk/d/1')
errs = [(int(e.line), py(e.text)) for e in p.errors.values()]
check(errs == [(1, 'nonsense')] and len(entries(p)) == 1, 'links_bad_line')

orig = '# comment\nyandex = A | https://yadi.sk/d/1\n'
p = parse(orig)
added = py(links.add(p, 'yandex', u('Yeni başlık'), 'https://disk.yandex.com.tr/d/n'))
p2 = parse(added)
check([e[1] for e in entries(p2)] == ['A', 'Yeni başlık'], 'links_add')
back = py(links.remove(p2, 2))
check(back == orig, 'links_add_remove')
check(py(links.service_of('https://disk.yandex.com.tr/d/x')) == 'yandex' and links.service_of('https://example.com/x') is None,
      'links_service_of')

# ---------------------------------------------------------------- Task 2: Yandex listing, stored list
from urllib.parse import urlsplit, parse_qs, quote  # noqa: E402

LINK = 'https://disk.yandex.com.tr/d/TESTLINK'
FILE_LINK = 'https://yadi.sk/i/ONEFILE'
TREE = {
    '/': {'dirs': ['Kitaplar', 'Пушкин'], 'files': [('a.txt', 10), ('Işık notları.epub', 380000)]},
    '/Kitaplar': {'dirs': [], 'files': [(f'f{i:03d}.epub', 1000 + i) for i in range(450)]},
    '/Пушкин': {'dirs': [], 'files': [('пушкин.epub', 2000)]},
}
yd = {'fail_at': None, 'gone': False, 'calls': 0}


def resp(status, obj):
    body = json.dumps(obj, ensure_ascii=False).encode('utf-8').decode('latin-1')
    return L.table_from({'ok': True, 'status': status, 'body': body, 'bytes': len(body)})


def yandex(opts):
    url = str(opts.url)
    parts = urlsplit(url)
    q = {k: v[0] for k, v in parse_qs(parts.query.encode('latin-1').decode('utf-8')).items()}
    yd['calls'] += 1
    if yd['gone']:
        return resp(404, {'error': 'DiskNotFoundError', 'description': 'Resource not found.'})
    if q.get('public_key') == FILE_LINK:
        return resp(200, {'type': 'file', 'name': 'doc.pdf', 'size': 1234, 'path': '/'})
    path = q.get('path', '/')
    off, limit = int(q.get('offset', 0)), int(q.get('limit', 20))
    if yd['fail_at'] == (path, off):
        return resp(429, {'error': 'TooManyRequestsError'})
    d = TREE[path]
    base = '' if path == '/' else path
    items = [{'name': n, 'type': 'dir', 'path': f'{base}/{n}'} for n in d['dirs']]
    items += [{'name': n, 'type': 'file', 'size': s, 'path': f'{base}/{n}'} for n, s in d['files']]
    return resp(200, {'type': 'dir', 'path': path, 'name': path.rsplit('/', 1)[-1] or 'root',
                      '_embedded': {'items': items[off:off + limit], 'total': len(items), 'limit': limit, 'offset': off}})


L.globals().net_answer = yandex
Y, S = M('yandex'), M('store')

url = py(Y.list_url(LINK, u('/Пушкин'), 0))
q = parse_qs(urlsplit(url).query)
check(url.startswith('https://cloud-api.yandex.net/v1/disk/public/resources?') and q['public_key'] == [LINK]
      and q['path'] == ['/Пушкин'] and q['limit'] == ['200'] and 'fields' in q and ' ' not in url and 'П' not in url,
      'urls_encoded')
dq = parse_qs(urlsplit(py(Y.download_url(LINK, u('/a b.epub')))).query)
check(dq['path'] == ['/a b.epub'] and 'path' not in parse_qs(urlsplit(py(Y.download_url(FILE_LINK, '!doc.pdf'))).query),
      'urls_download')

run('crawl_done, crawl_err, crawl_prog = nil, nil, 0')
crawl = ev('''function(link, key)
  crawl_done, crawl_err = nil, nil
  return __TEST.mods.yandex.crawl(ctx, link, key, function(n) crawl_prog = n end,
    function(ok, err) crawl_done, crawl_err = ok, err end)
end''')

yd['calls'] = 0
crawl(LINK, 'k1')
ev('run_timers')()
check(L.globals().crawl_done is True and int(S.count(L.globals().ctx, 'k1')) == 453 and yd['calls'] == 5, 'crawl_pages')
listing = ''.join(py(L.globals().files_store[py(S.file(L.globals().ctx, 'k1'))]) or '')
check('/Kitaplar/f449.epub\t1449\t\tf449 epub\n' in listing and '/Пушкин/пушкин.epub\t2000\t\tпушкин epub\n' in listing, 'crawl_store_format')

# one request at a time: the fake net answers busy to a second open request, so a crawl that
# overlaps would fail; it finished, and the log shows strictly sequential requests
check(L.globals().net_open is False, 'crawl_one_at_a_time')

crawl(FILE_LINK, 'k2')
ev('run_timers')()
check(L.globals().crawl_done is True and int(S.count(L.globals().ctx, 'k2')) == 1
      and '!doc.pdf\t1234\t\tdoc pdf\n' == py(L.globals().files_store[py(S.file(L.globals().ctx, 'k2'))]), 'crawl_single_file')

yd['fail_at'] = ('/Kitaplar', 200)
crawl(LINK, 'k1')
ev('run_timers')()
check(L.globals().crawl_done is False and py(L.globals().crawl_err) == 'rate_limited'
      and int(S.count(L.globals().ctx, 'k1')) == 453, 'crawl_fail_keeps_old')
yd['fail_at'] = None

yd['gone'] = True
crawl(LINK, 'k3')
ev('run_timers')()
check(L.globals().crawl_done is False and py(L.globals().crawl_err) == 'link_gone' and S.count(L.globals().ctx, 'k3') is None,
      'crawl_error_answer')
yd['gone'] = False

S.remove(L.globals().ctx, 'k1')
check(not any(str(k).startswith('list-k1') for k in L.globals().files_store.keys()), 'store_remove')

# ---------------------------------------------------------------- Task 3: browse and search
B = M('browse')
ctx = L.globals().ctx
crawl(LINK, 'k4')
ev('run_timers')()


def files_of(r):
    return [r.file(i) for i in range(1, int(r.nfiles) + 1)]


def folder(key, d):
    r = B.folder(ctx, key, u(d))
    return ([(py(x.name), int(x.count)) for x in r.dirs.values()],
            [(py(x.name), py(x.path), int(x.size)) for x in files_of(r)])


dirs, files = folder('k4', '/')
check(dirs == [('Kitaplar', 450), ('Пушкин', 1)] and files == [('a.txt', '/a.txt', 10), ('Işık notları.epub', '/Işık notları.epub', 380000)],
      'folder_root')
dirs, files = folder('k4', '/Kitaplar')
check(dirs == [] and len(files) == 450 and files[0][0] == 'f000.epub', 'folder_nested')
dirs, files = folder('k2', '/')
check(dirs == [] and files == [('doc.pdf', '!doc.pdf', 1234)], 'folder_single_file')


def search(key, query, mx=200):
    res, trunc = B.search(ctx, key, u(query), mx)
    return [(py(x.name), py(x.dir)) for x in res.values()], trunc


r, _ = search('k4', 'ISIK')
check(r == [('Işık notları.epub', '/')], 'search_fold')
r, _ = search('k4', 'ПУШКИН')
check(r == [('пушкин.epub', '/Пушкин')], 'search_cyrillic')
r, _ = search('k4', 'notları ışık')
check(r == [('Işık notları.epub', '/')], 'search_words_any_order')
r, trunc = search('k4', 'epub', 200)
check(len(r) == 200 and trunc is True, 'search_cap')
r, trunc = search('k4', 'zzz')
check(r == [] and not trunc, 'search_none')

# a line that crosses the 64 KB read boundary is found once
S.begin(ctx, 'kb')
for i in range(1000):
    name = 'target-xyz.epub' if i == 655 else f'pad{i:04d}.epub'
    path = '/' + ('d' * (90 - len(name))) + '/' + name
    S.add(ctx, 'kb', u(path), 1)
S.commit(ctx, 'kb')
r, _ = search('kb', 'xyz')
check(len(r) == 1 and r[0][0] == 'target-xyz.epub', 'chunk_boundary')

# a folder index is written while listing: each folder's place in the list and its counts per type
idx = py(L.globals().files_store[py(S.dirs_file(ctx, 'k4'))])
check('/\t2\t' in idx and '/Kitaplar\t450\t' in idx and 'epub:450' in idx and '/Пушкин\t1\t' in idx, 'store_dirs_index')
# a big folder parses only the rows it shows; search jumps to the matches
run('__TEST.mods.browse.stats.parsed = 0')
r = B.folder(ctx, 'k4', u('/Kitaplar'))
parsed_view = int(ev('__TEST.mods.browse.stats.parsed'))
first = r.file(1)
check(int(r.nfiles) == 450 and parsed_view == 0 and py(first.name) == 'f000.epub', 'folder_lazy_rows')
run('__TEST.mods.browse.stats.parsed = 0')
res, _ = B.search(ctx, 'k4', u('f449'), 50)
check(len(res) == 1 and int(ev('__TEST.mods.browse.stats.parsed')) <= 2, 'search_jumps_to_matches')
run('__TEST.mods.browse.stats.parsed = 0')
r = B.folder(ctx, 'k4', u('/'))
check(int(ev('__TEST.mods.browse.stats.parsed')) <= 2, 'folder_root_parses_only_its_files')

# names are folded once while listing; search and folders only compare the stored keys
run('''fold_calls = 0
local f = __TEST.mods.fold
local orig = f.fold
f.fold = function(s) fold_calls = fold_calls + 1; return orig(s) end''')
r, _ = search('k4', 'ISIK')
check(r == [('Işık notları.epub', '/')] and int(L.globals().fold_calls) == 1, 'search_uses_stored_keys')
run('fold_calls = 0')
dirs, files = folder('k4', '/Kitaplar')
check(len(files) == 450 and int(L.globals().fold_calls) == 0, 'folder_uses_stored_keys')
# a list stored before keys existed still works (folded on the fly)
L.globals().files_store['list-old.txt'] = 'a 2\n'
L.globals().files_store['list-old-a.txt'] = u('/Eski/Çiçek.epub\t10\n/Eski/b.txt\t5\n')
r, _ = search('old', 'cicek')
check(r == [('Çiçek.epub', '/Eski')], 'old_list_format')

res, _ = B.search(ctx, 'k4', u('epub'), 500, None, u('/Kitaplar'))
check(len(res) == 450 and all(py(x.path).startswith('/Kitaplar/') for x in res.values()), 'search_in_folder')
res, _ = B.search(ctx, 'k4', u('epub'), 500, None, u('/'))
check(len(res) == 452, 'search_from_top_is_everywhere')

# ---------------------------------------------------------------- Task 4: downloader
D = M('download')
MB = 1024 * 1024


def blob(n, seed):
    block = bytes((i * 7 + seed) % 251 for i in range(4096))
    return (block * (n // 4096 + 1))[:n]


DATA = {'/small.epub': blob(300000, 1), '/big.pdf': blob(20 * MB + 12345, 2)}
dl = {'range': True, 'redirect': 0, 'log': []}


def server(opts):
    url = str(opts.url)
    parts = urlsplit(url)
    if url.startswith('https://cloud-api.yandex.net/v1/disk/public/resources/download'):
        q = {k: v[0] for k, v in parse_qs(parts.query.encode('latin-1').decode('utf-8')).items()}
        return resp(200, {'href': 'https://dl.example/get?p=' + quote(q.get('path', '!')), 'method': 'GET'})
    if parts.netloc in ('dl.example', 'dl2.example'):
        path = parse_qs(parts.query)['p'][0]
        hops = int(parse_qs(parts.query).get('hop', ['0'])[0])
        if hops < dl['redirect']:
            loc = f'https://dl2.example/get?p={quote(path)}&hop={hops + 1}' if not dl.get('noloc') else None
            h = L.table_from({'location': loc} if loc else {})
            return L.table_from({'ok': True, 'status': 302, 'body': '', 'headers': h})
        data = DATA[path]
        rng = opts.headers and opts.headers['Range']
        dl['log'].append(str(rng) if rng else None)
        if rng and dl['range']:
            a, b = (int(x) for x in str(rng)[6:].split('-'))
            body, st = data[a:b + 1], 206
            if dl.get('short'):
                body = body[:-10]
        else:
            body, st = data, 200
        return L.table_from({'ok': True, 'status': st, 'body': body.decode('latin-1'), 'bytes': len(body)})
    return yandex(opts)


L.globals().net_answer = server
SET = L.table_from({'folder': 'Downloads', 'subfolder': True})


def job(path, size, title='Kurs'):
    name = path.rsplit('/', 1)[-1]
    return L.table_from({'key': 'k4', 'link': LINK, 'title': u(title), 'path': u(path), 'name': u(name), 'size': size})


def state(path):
    s = D.state(u(path))
    return (py(s.status), py(s.saved_path), py(s.err)) if s else None


def pub(p):
    v = L.globals().public_store[u(p)]
    return None if v is None else str(v).encode('latin-1')


D.enqueue(ctx, job('/small.epub', len(DATA['/small.epub'])), SET)
ev('run_timers')()
check(state('/small.epub') == ('done', 'Downloads/Kurs/small.epub', None) and pub('Downloads/Kurs/small.epub') == DATA['/small.epub']
      and L.globals().files_store['part.tmp'] is None, 'small_file')

D.enqueue(ctx, job('/small.epub', len(DATA['/small.epub'])), SET)
ev('run_timers')()
check(state('/small.epub')[1] == 'Downloads/Kurs/small (2).epub' and pub('Downloads/Kurs/small (2).epub') == DATA['/small.epub'], 'clash')

dl['redirect'] = 2
D.enqueue(ctx, job('/small.epub', len(DATA['/small.epub']), 'R'), SET)
ev('run_timers')()
check(state('/small.epub')[0] == 'done' and pub('Downloads/R/small.epub') == DATA['/small.epub'], 'redirect_follow')
dl['redirect'] = 6
D.enqueue(ctx, job('/small.epub', len(DATA['/small.epub']), 'R2'), SET)
ev('run_timers')()
check(state('/small.epub')[0] == 'error' and pub('Downloads/R2/small.epub') is None, 'redirect_loop')
dl['redirect'], dl['noloc'] = 1, True
D.enqueue(ctx, job('/small.epub', len(DATA['/small.epub']), 'R3'), SET)
ev('run_timers')()
check(state('/small.epub')[0] == 'error', 'redirect_no_location')
dl['redirect'], dl['noloc'] = 0, False

big = len(DATA['/big.pdf'])
dl['log'] = []
D.enqueue(ctx, job('/big.pdf', big, 'B'), SET)
ev('run_timers')()
check(state('/big.pdf')[0] == 'done' and pub('Downloads/B/big.pdf') == DATA['/big.pdf']
      and dl['log'] == ['bytes=0-8388607', 'bytes=8388608-16777215', f'bytes=16777216-{big - 1}'], 'big_file_parts')

# leave during part 2, come back: continues at part 2
dl['log'] = []
D.enqueue(ctx, job('/big.pdf', big, 'C'), SET)
while len(dl['log']) < 2:
    ev('run_timers')(1)
D.cancel_all(ctx)
ev('run_timers')()
check(pub('Downloads/C/big.pdf') == DATA['/big.pdf'][:8 * MB], 'cancel_keeps_parts')
dl['log'] = []
D.enqueue(ctx, job('/big.pdf', big, 'C'), SET)
ev('run_timers')()
check(dl['log'][0] == 'bytes=8388608-16777215' and pub('Downloads/C/big.pdf') == DATA['/big.pdf'], 'resume_parts')

dl['range'] = False
D.enqueue(ctx, job('/big.pdf', big, 'N'), SET)
ev('run_timers')()
check(state('/big.pdf')[0] == 'error' and py(D.state(u('/big.pdf')).err) == 'no_range' and pub('Downloads/N/big.pdf') is None, 'no_range')
dl['range'] = True

n1 = py(D.safe_name(u('a/b:c?.epub')))
n2 = py(D.safe_name(u('.gizli. ')))
long_name = 'Ж' * 150 + '.epub'
n3 = py(D.safe_name(u(long_name)))
check(n1 == 'a_b_c_.epub' and n2 == 'gizli' and n3.endswith('.epub') and len(n3.encode()) <= 120
      and n3.encode('utf-8').decode('utf-8') == n3, 'names_sanitized')
DATA['/' + long_name] = blob(5000, 3)
D.enqueue(ctx, job('/' + long_name, 5000, 'T' * 200), SET)
ev('run_timers')()
check(state('/' + long_name)[0] == 'done', 'long_names_saved')

# two jobs run one after another
DATA['/one.txt'], DATA['/two.txt'] = blob(1000, 4), blob(2000, 5)
D.enqueue(ctx, job('/one.txt', 1000, 'Q'), SET)
D.enqueue(ctx, job('/two.txt', 2000, 'Q'), SET)
check(state('/two.txt')[0] == 'queued', 'queue_waits')
ev('run_timers')()
check(pub('Downloads/Q/one.txt') == DATA['/one.txt'] and pub('Downloads/Q/two.txt') == DATA['/two.txt'], 'queue_order')

SET2 = L.table_from({'folder': 'Documents', 'subfolder': False})
D.enqueue(ctx, job('/one.txt', 1000), SET2)
ev('run_timers')()
check(pub('Documents/one.txt') == DATA['/one.txt'], 'no_subfolder')

# ---------------------------------------------------------------- Task 5: covers
C = M('covers')
cv = {'stale': set(), 'log': [], 'sizes': [], 'limit429': 0}


def cover_server(opts):
    url = str(opts.url)
    parts = urlsplit(url)
    q = {k: v[0] for k, v in parse_qs(parts.query.encode('latin-1').decode('utf-8')).items()}
    if parts.netloc == 'prev.example':
        cv['log'].append('img ' + q['p'])
        cv['sizes'].append(q.get('size'))
        if q['p'] in cv['stale'] and 'fresh' not in q:
            return L.table_from({'ok': True, 'status': 403, 'body': '', 'headers': L.table_from({})})
        return L.table_from({'ok': True, 'status': 200, 'body': 'JPEG' + q['p'].encode('utf-8').decode('latin-1')})
    if url.startswith('https://cloud-api.yandex.net/') and 'preview_size' in q:
        path = q.get('path', '/')
        if path in TREE:
            cv['log'].append('folder ' + path)
            d = TREE[path]
            base = '' if path == '/' else path
            items = [{'path': f'{base}/{n}', 'preview': f'https://prev.example/preview?p={quote(base + "/" + n)}&size=S'} for n, _ in d['files']]
            off, limit = int(q.get('offset', 0)), int(q.get('limit', 20))
            return resp(200, {'_embedded': {'items': items[off:off + limit], 'total': len(items)}})
        cv['log'].append('meta ' + path + ' ' + q['preview_size'])
        if cv['limit429'] > 0:
            cv['limit429'] -= 1
            return resp(429, {'error': 'TooManyRequestsError'})
        fresh = '&fresh=1' if path in cv['stale'] else ''
        return resp(200, {'name': path.rsplit('/', 1)[-1], 'preview': f'https://prev.example/preview?p={quote(path)}&size={q["preview_size"]}{fresh}'})
    return server(opts)


L.globals().net_answer = cover_server


def items(paths):
    return L.table_from([L.table_from({'path': u(p), 'name': u(p.rsplit('/', 1)[-1])}) for p in paths])


ROOT_FILES = ['/a.txt', '/Işık notları.epub']
KIT = [f'/Kitaplar/f{i:03d}.epub' for i in range(10)]
alive = ev('function() return images_alive end')


def show(paths, where, d=None, mode='folders'):
    C.set_mode(u(mode))
    cv['log'] = []
    C.show(ctx, LINK, 'k4', u(d) if d else None, items(paths), u(where))
    ev('run_timers')()
    return [p for p in paths if C.image(u(p)) is not None]


check(show(ROOT_FILES, 'folder', '/', 'off') == [] and cv['log'] == [], 'covers_off')
check(show(ROOT_FILES, 'search', None, 'folders') == [] and cv['log'] == [], 'covers_folders_only')
check(show(ROOT_FILES, 'folder', '/', 'search') == [] and cv['log'] == [], 'covers_search_mode_skips_folders')
got = show(ROOT_FILES, 'folder', '/')
check(got == ROOT_FILES and cv['log'] == ['folder /', 'img /a.txt', 'img /Işık notları.epub'], 'covers_folder_one_request_each')
C.release_all()
check(alive() == 0, 'covers_release_all')
got = show(ROOT_FILES, 'folder', '/')
check(got == ROOT_FILES and not any(x.startswith('img') for x in cv['log']), 'covers_cache_hit')
got = show(['/Пушкин/пушкин.epub'], 'search', None, 'all')
check(got == ['/Пушкин/пушкин.epub'] and cv['log'] == ['meta /Пушкин/пушкин.epub S', 'img /Пушкин/пушкин.epub'], 'covers_search_meta')
got = show(KIT, 'folder', '/Kitaplar')
check(alive() == 8 and got == KIT[:8] and sum(x.startswith('img') for x in cv['log']) == 8, 'covers_limit')
cv['stale'] = {'/Kitaplar/f100.epub'}
C.release_all()
got = show(['/Kitaplar/f100.epub'], 'folder', '/Kitaplar')
check(got == ['/Kitaplar/f100.epub'] and 'meta /Kitaplar/f100.epub S' in cv['log'], 'covers_stale_url')
cv['stale'] = set()
cv['log'], cv['sizes'] = [], []
C.page(ctx, LINK, 'k4', items(['/a.txt'])[1])
ev('run_timers')()
# the folder's small-cover address is reused with size=L: no file-info request to the API
check(C.page_image() is not None and cv['log'] == ['img /a.txt'] and cv['sizes'] == ['L']
      and not any('/a.txt' in str(k) and str(k).endswith('-L.jpg') for k in L.globals().files_store.keys()), 'covers_page_reuses_folder_preview')
C.page_done()
cv['log'], cv['limit429'] = [], 1
C.page(ctx, LINK, 'kx', items(['/a.txt'])[1])
ev('run_timers')()
check(C.page_image() is not None and cv['log'] == ['meta /a.txt L', 'meta /a.txt L', 'img /a.txt'], 'covers_page_retries_429')
C.page_done()
# a small cover hit by 429 is tried again, not given up for the session
C.release_all()
cv['log'], cv['limit429'] = [], 1
C.set_mode('all')
C.show(ctx, LINK, 'kx', None, items(['/Пушкин/пушкин.epub']), 'search')
ev('run_timers')()
check(C.image(u('/Пушкин/пушкин.epub')) is not None and cv['log'].count('meta /Пушкин/пушкин.epub S') == 2, 'covers_retry_429')
# an empty saved cover is fetched again
C.release_all()
ckey = [str(k) for k in L.globals().files_store.keys() if str(k).startswith('cov-kx-')][0]
L.globals().files_store[ckey] = ''
cv['log'] = []
C.show(ctx, LINK, 'kx', None, items(['/Пушкин/пушкин.epub']), 'search')
ev('run_timers')()
check(C.image(u('/Пушкин/пушкин.epub')) is not None and any(x.startswith('img') for x in cv['log'])
      and len(L.globals().files_store[ckey]) > 0, 'covers_empty_cache_refetched')
C.release_all()
C.set_mode('folders')

# ---------------------------------------------------------------- Task 6: screens
DATA['/a.txt'] = blob(10, 9)
L.globals().files_store['links.txt'] = 'yandex = Kurs | ' + LINK + '\n'
L.globals().net_answer = cover_server
g.restart()
api = g.api
stt = lambda: api.state()  # noqa: E731
inp = ev('function() return inputs[#inputs] end')
hold = ev("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); on_input(ctx, {type='pointer', phase='hold', x=x, y=y}); return on_input(ctx, {type='pointer', phase='up', x=x, y=y}) end")
back_up = ev("function() return on_input(ctx, {type='key', key='back', phase='up'}) end")
texts = lambda: [py(t) for t in g.texts()]  # noqa: E731
def tap_text(t):
    r = {py(k): v for k, v in g.recs().items()}
    assert t in r, (t, list(r))
    g.tap(r[t][0] + 3, r[t][1] + 5)

t = texts()
check('Yandex' in t and 'Kurs' in t and 'Not listed yet: tap to list' in t, 'ui_links_screen')
check('Add link' not in t and 'Google Drive' not in t and 'WebDAV' not in t, 'ui_links_one_list_no_tabs')
ry_title, ry_label = rec_y = ({py(k): v for k, v in g.recs().items()}['Kurs'][1], {py(k): v for k, v in g.recs().items()}['Yandex'][1])
check(abs(ry_title - ry_label) <= 6, 'ui_links_service_beside_title')
tap_text('Kurs')
check(py(stt().screen) == 'listing', 'ui_open_starts_listing')
ev('run_timers')()
check(py(stt().screen) == 'link' and int(stt().rows) == 4 and py(stt().msg) == 'Listed: 453 files.', 'ui_pick_service_title')
t = texts()
check('Kitaplar' in t and 'a.txt' in t and 'Search all 453 files…' in t, 'ui_first_open_lists')

tap_text('Search all 453 files…')
inp().fn(ctx, u('пушкин'))
ev('run_timers')()
t = texts()
check(py(stt().query) == 'пушкин' and 'пушкин.epub' in t and any('Пушкин' in x for x in t if x), 'ui_search_shows_folder_line')
check(back_up() is True and py(stt().query) == '', 'ui_back_clears_search')

cv['log'], cv['sizes'] = [], []
tap_text('a.txt')
ev('run_timers')()
check(py(stt().screen) == 'file' and 'img /a.txt' in cv['log'] and cv['sizes'][-1] == 'L'
      and not any(x.startswith('meta') for x in cv['log']) and 'Download' in texts(), 'ui_tap_file_opens_page')
back_up()
check(py(stt().screen) == 'link', 'ui_back_from_file')

ry = {py(k): v for k, v in g.recs().items()}['a.txt'][1] - 6
g.tap(480 - 36, ry + 48)
ev('run_timers')()
check(pub('Downloads/Kurs/a.txt') == DATA['/a.txt'], 'ui_arrow_downloads')
check('Saved' in texts(), 'ui_row_shows_saved')

tap_text('Kitaplar')
check(py(stt().dir) == '/Kitaplar' and int(stt().rows) == 450, 'ui_open_folder')
t = texts()
check('Search in Kitaplar…' in t, 'ui_search_hint_folder')
tap_text('Search in Kitaplar…')
inp().fn(ctx, u('пушкин'))
check(int(stt().rows) == 0, 'ui_search_only_in_folder')
back_up()
check(py(stt().dir) == '/Kitaplar' and py(stt().query) == '', 'ui_search_back_keeps_folder')
g.key('right')
check(any(x == 'f006.epub' for x in texts()), 'ui_next_page')
back_up(); back_up()
check(py(stt().screen) == 'links', 'ui_back_to_links')
check(back_up() is False, 'ui_back_up_event')

tap_text('Settings')
tap_text('Documents')
sub_off_y = {py(k): v for k, v in g.recs().items()}['A folder for each link'][1] + 30
g.tap(480 - 60, sub_off_y + 20)
check(py(ctx.state.folder) == 'Documents' and ctx.state.subfolder is False, 'ui_settings_persist')
tap_text('Both')
check(py(ctx.state.covers) == 'all', 'ui_settings_covers')
tap_text('Search')
check(py(ctx.state.covers) == 'search', 'ui_settings_covers_search')
tap_text('Both')
check('Add link' in texts(), 'ui_add_link_in_settings')
tap_text('Add link')
check(py(stt().screen) == 'add', 'ui_add_link_opens')
back_up()
check(py(stt().screen) == 'settings', 'ui_add_back_to_settings')
tap_text('Add link')
tap_text('Tap to type a title')
inp().fn(ctx, 'Yeni')
tap_text('Tap to type the link')
inp().fn(ctx, 'https://example.com/x')
before = py(L.globals().files_store['links.txt'])
tap_text('Check and save')
check(py(stt().msg) == 'This is not a Yandex link.' and py(L.globals().files_store['links.txt']) == before, 'ui_add_link_validates')
tap_text('https://example.com/x')
inp().fn(ctx, 'https://disk.yandex.com.tr/d/OTHER')
tap_text('Check and save')
ev('run_timers')()
check(py(stt().screen) == 'links' and 'yandex = Yeni | https://disk.yandex.com.tr/d/OTHER' in py(L.globals().files_store['links.txt']),
      'ui_add_link_saves')

key = py(S.key(LINK))
check(any(str(k).startswith('list-' + key) for k in L.globals().files_store.keys()), 'ui_list_stored')
r = {py(k): v for k, v in g.recs().items()}['• Kurs']
hold(r[0] + 3, r[1] + 5)
check(py(stt().modal) == 'Kurs', 'ui_long_press_menu')
tap_text('Remove')
tap_text('Remove')
check('Kurs' not in py(L.globals().files_store['links.txt']) and
      not any(str(k).startswith('list-' + key) for k in L.globals().files_store.keys()), 'ui_remove_link_deletes_list')
check(stt().err is None and 'ERR' not in ' '.join(x or '' for x in texts()), 'ui_no_errors')

# ---------------------------------------------------------------- final review fixes + file types
C, D, B, S, Y = M('covers'), M('download'), M('browse'), M('store'), M('yandex')   # fresh after restart
covn = lambda: sum(1 for k in L.globals().files_store.keys() if str(k).startswith('cov-'))  # noqa: E731

# C1: the cover cache stays small, so the app folder's 512-file quota is never used up by covers
C.set_mode('folders')
kit_all = [f'/Kitaplar/f{i:03d}.epub' for i in range(450)]
for i in range(0, 280, 8):
    C.show(ctx, LINK, 'k4', u('/Kitaplar'), items(kit_all[i:i + 8]), 'folder')
    ev('run_timers')()
    C.release_all()
check(covn() <= 200, 'covers_cache_cap')

# C1: a full app folder says so
pads = [f'pad-{i}.bin' for i in range(600) if run(f"if app_files() < 512 then files_store['pad-{i}.bin'] = 'x' end") or True]
D.enqueue(ctx, job('/one.txt', 1000, 'Full'), SET)
ev('run_timers')()
check(py(D.state(u('/one.txt')).err) == 'app_folder_full', 'download_app_folder_full')
run("for k in pairs(files_store) do if k:sub(1, 4) == 'pad-' then files_store[k] = nil end end")

# I1: percentages never multiply bytes by 100 (32-bit integers on the reader)
check(int(D.percent(2000000000, 2100000000)) == 95 and int(D.percent(25 * MB, 50 * MB)) == 50 and int(D.percent(5, 0)) == 0, 'percent')

# I2: leaving in the middle of copying a small file leaves no broken file behind
D.enqueue(ctx, job('/small.epub', len(DATA['/small.epub']), 'Mid'), SET)
for _ in range(200):
    if pub('Downloads/Mid/small.epub') is not None:
        break
    ev('run_timers')(1)
partial = pub('Downloads/Mid/small.epub')
D.cancel_all(ctx)
ev('run_timers')()
check(partial is not None and len(partial) < len(DATA['/small.epub']) and pub('Downloads/Mid/small.epub') is None, 'cancel_mid_copy_removes')

# I3: a folder whose address is too long is skipped, the rest is listed
deep = '/' + 'Ж' * 140
TREE['/'] ['dirs'].append('Ж' * 140)
TREE[deep] = {'dirs': [], 'files': [('deep.epub', 5)]}
run('crawl_skipped = nil')
crawl5 = ev("""function(link, key)
  return __TEST.mods.yandex.crawl(ctx, link, key, function() end,
    function(ok, err, n, skipped) crawl_done, crawl_err, crawl_n, crawl_skipped = ok, err, n, skipped end)
end""")
crawl5(LINK, 'k5')
ev('run_timers')()
check(L.globals().crawl_done is True and int(L.globals().crawl_n) == 453 and int(L.globals().crawl_skipped) == 1, 'crawl_skips_long_path')
check(len(py(Y.list_url(LINK, u('/Пушкин/a,b:c'), 0))) < len(py(Y.list_url(LINK, u('/Пушкин/a,b:c'), 0)).replace('/', '%2F')) + 1
      and '/a,b:c' in py(Y.list_url(LINK, u('/a,b:c'), 0)), 'urls_short')
TREE['/']['dirs'].pop()
del TREE[deep]

# I6: a part of the wrong length, or a file whose size changed on the server, is not glued on
big = len(DATA['/big.pdf'])
dl['log'] = []
D.enqueue(ctx, job('/big.pdf', big, 'Z'), SET)
while len(dl['log']) < 2:
    ev('run_timers')(1)
D.cancel_all(ctx)
ev('run_timers')()
DATA['/big.pdf'] = blob(18 * MB + 7, 8)
dl['log'] = []
D.enqueue(ctx, job('/big.pdf', len(DATA['/big.pdf']), 'Z'), SET)
ev('run_timers')()
check(dl['log'][0] == 'bytes=0-8388607' and pub('Downloads/Z/big.pdf') == DATA['/big.pdf'], 'resume_size_changed')
dl['short'] = True
D.enqueue(ctx, job('/big.pdf', len(DATA['/big.pdf']), 'Short'), SET)
ev('run_timers')()
check(py(D.state(u('/big.pdf')).err) == 'changed', 'part_length_checked')
dl['short'] = False

# File types: only the listed extensions; folders count only those; empty = all
def ftypes(*xs):
    return L.table_from({x: True for x in xs})
r = B.folder(ctx, 'k4', '/', ftypes('epub'))
check([(py(d.name), int(d.count)) for d in r.dirs.values()] == [('Kitaplar', 450), ('Пушкин', 1)]
      and [py(f.name) for f in files_of(r)] == ['Işık notları.epub'], 'types_folder')
r = B.folder(ctx, 'k4', '/', ftypes('txt'))
check(len(r.dirs) == 0 and [py(f.name) for f in files_of(r)] == ['a.txt'], 'types_hide_empty_folders')
res, _ = B.search(ctx, 'k4', u('ı'), 50, ftypes('txt'))
check(len(res) == 0, 'types_search')
tset, tnorm = M('links').types(u(' TXT, .epub ,, pdf'))
check(sorted(py(x) for x in tset.keys()) == ['epub', 'pdf', 'txt'] and py(tnorm) == 'txt,epub,pdf'
      and M('links').types(u('  '))[0] is None, 'types_parse')

# I4 + the File types setting through the screens
g.restart()
api = g.api
back_up(); back_up(); back_up()
tap_text('Settings')
tap_text('All file types')
inp().fn(ctx, u('txt, EPUB'))
check(py(ctx.state.types) == 'txt,epub' and 'txt,epub' in texts(), 'ui_types_setting')
back_up()
r = {py(k): v for k, v in g.recs().items()}
row = [k for k in r if k and k.endswith('Yeni')][0]
g.tap(r[row][0] + 3, r[row][1] + 5)
ev('run_timers')()
t = texts()
check('a.txt' in t and 'Işık notları.epub' in t and not any((x or '').startswith('Ж') for x in t), 'ui_types_applied')
ry = {py(k): v for k, v in g.recs().items()}['a.txt'][1] - 6
g.tap(480 - 36, ry + 48)
g.tap(480 - 36, ry + 48)
ev('run_timers')()
check(pub('Documents/a.txt') == DATA['/a.txt'] and pub('Documents/a (2).txt') is None, 'ui_arrow_double_tap')

# ---------------------------------------------------------------- Google Drive
import html as _html  # noqa: E402
GROOT = '1RootFolderAAAAAAAAAAAAAAAAAAAAAA'
GLINK = f'https://drive.google.com/drive/folders/{GROOT}?usp=sharing'
GFILE_LINK = 'https://drive.google.com/file/d/1SingleFileBBBBBBBBBBBBBBBBBBBB/view?usp=sharing'
DTREE = {
    GROOT: [('folder', '1SubFolderCCCCCCCCCCCCCCCCCCCCCCC', 'Ders & Notlar'),
            ('file', '1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD', "Alice's Adventures.epub"),
            ('file', '1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE', 'Büyük kitap.pdf'),
            ('doc', '1GoogleDocFFFFFFFFFFFFFFFFFFFFFFF', 'A Google Doc')],
    '1SubFolderCCCCCCCCCCCCCCCCCCCCCCC': [('file', f'1Many{i:03d}GGGGGGGGGGGGGGGGGGGGGGGG', f'Kitap {i:03d}.epub') for i in range(300)],
}
GDATA = {'1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD': blob(150000, 11), '1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE': blob(9 * MB + 5, 12),
         '1SingleFileBBBBBBBBBBBBBBBBBBBB': blob(4000, 13)}
GNAMES = {'1SingleFileBBBBBBBBBBBBBBBBBBBB': 'Tek dosya.epub'}
gd = {'log': [], 'html': False}


def drive_page(fid):
    out = ['<html><head><title>X</title></head><body><div class="flip-entries">']
    for kind, iid, name in DTREE[fid]:
        href = {'folder': f'https://drive.google.com/drive/folders/{iid}', 'file': f'https://drive.google.com/file/d/{iid}/view?usp=drive_web',
                'doc': f'https://docs.google.com/document/d/{iid}/edit?usp=drive_web'}[kind]
        out.append(f'<div class="flip-entry" id="entry-{iid}" tabindex="0" role="link"><div class="flip-entry-info"><a href="{href}" target="_blank">'
                   f'<div class="flip-entry-visual"><div class="flip-entry-visual-card"><div class="flip-entry-icon"><img src="https://x/128/type/a" alt=""/></div></div></div>'
                   f'<div class="flip-entry-list-icon"><img src="https://x/16/type/a" alt=""/></div><div class="flip-entry-title">{_html.escape(name)}</div></a></div>'
                   f'<div class="flip-entry-last-modified"><div>3:35 am</div></div></div>')
    out.append('</div></body></html>')
    return ''.join(out).encode('utf-8').decode('latin-1')


def drive_server(opts):
    url = str(opts.url)
    parts = urlsplit(url)
    q = {k: v[0] for k, v in parse_qs(parts.query).items()}
    if parts.netloc == 'drive.google.com' and parts.path == '/embeddedfolderview':
        gd['log'].append('list ' + q['id'][:8])
        if q['id'] not in DTREE:
            return L.table_from({'ok': True, 'status': 404, 'body': 'not found', 'headers': L.table_from({})})
        return L.table_from({'ok': True, 'status': 200, 'body': drive_page(q['id']), 'headers': L.table_from({'content-type': 'text/html; charset=utf-8'})})
    if parts.netloc == 'drive.usercontent.google.com':
        fid = q['id']
        rng = opts.headers and opts.headers['Range']
        gd['log'].append('get ' + fid[:8] + ' ' + (str(rng) if rng else '-'))
        if gd['html']:
            return L.table_from({'ok': True, 'status': 200, 'body': '<html>scan</html>', 'headers': L.table_from({'content-type': 'text/html; charset=utf-8'})})
        data = GDATA[fid]
        a, b = (int(x) for x in str(rng)[6:].split('-'))
        if a >= len(data):
            return L.table_from({'ok': True, 'status': 416, 'body': '', 'headers': L.table_from({})})
        b = min(b, len(data) - 1)
        h = {'content-type': 'application/octet-stream', 'content-range': f'bytes {a}-{b}/{len(data)}',
             'content-disposition': f'attachment; filename="{GNAMES.get(fid, "x.bin")}"'.encode('utf-8').decode('latin-1')}
        if gd.get('nocr'):
            del h['content-range']      # the reader keeps 4096 bytes of headers; Drive's are longer
        return L.table_from({'ok': True, 'status': 206, 'body': data[a:b + 1].decode('latin-1'), 'headers': L.table_from(h)})
    if parts.netloc == 'drive.google.com' and parts.path == '/thumbnail':
        gd['log'].append('thumb ' + q['id'][:8] + ' ' + q['sz'])
        return L.table_from({'ok': True, 'status': 302, 'body': '', 'headers': L.table_from({'location': f'https://lh3.example/d/{q["id"]}={q["sz"]}'})})
    if parts.netloc == 'lh3.example':
        fid = parts.path.split('/')[2].split('=')[0]
        if 'Pdf' in fid:
            return L.table_from({'ok': True, 'status': 200, 'body': 'JPEGthumb', 'headers': L.table_from({'content-type': 'image/jpeg'})})
        return L.table_from({'ok': True, 'status': 404, 'body': 'nope', 'headers': L.table_from({})})
    return cover_server(opts)


L.globals().net_answer = drive_server
G = M('gdrive')
links_m = M('links')
check(py(links_m.service_of(GLINK)) == 'gdrive' and py(links_m.service_of(GFILE_LINK)) == 'gdrive', 'gdrive_service_of')
kind, gid = G.parse_link(GLINK)
check(py(kind) == 'folder' and py(gid) == GROOT, 'gdrive_parse_folder_link')
kind, gid = G.parse_link(GFILE_LINK)
check(py(kind) == 'file' and py(gid) == '1SingleFileBBBBBBBBBBBBBBBBBBBB', 'gdrive_parse_file_link')
check(G.parse_link('https://drive.google.com/drive/my-drive') is None, 'gdrive_parse_bad_link')

gcrawl = ev("""function(link, key)
  crawl_done, crawl_err, crawl_n = nil, nil, nil
  return __TEST.mods.gdrive.crawl(ctx, link, key, function() end,
    function(ok, err, n, skipped) crawl_done, crawl_err, crawl_n = ok, err, n end)
end""")
gd['log'] = []
gcrawl(GLINK, 'g1')
ev('run_timers')()
listing = py(L.globals().files_store[py(S.file(ctx, 'g1'))])
check(L.globals().crawl_done is True and int(L.globals().crawl_n) == 302 and gd['log'] == ['list 1RootFol', 'list 1SubFold'], 'gdrive_crawl')
check("/Alice's Adventures.epub\t0\t1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD\talice s adventures epub\n" in listing and '/Ders & Notlar/Kitap 299.epub\t0\t1Many299' in listing
      and 'Google Doc' not in listing, 'gdrive_store_format')
check(len(drive_page('1SubFolderCCCCCCCCCCCCCCCCCCCCCCC')) > 131072, 'gdrive_big_page_over_limit')
r = B.folder(ctx, 'g1', '/')
check([(py(d.name), int(d.count)) for d in r.dirs.values()] == [('Ders & Notlar', 300)]
      and [(py(f.name), py(f.id)) for f in files_of(r)] == [("Alice's Adventures.epub", '1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD'), ('Büyük kitap.pdf', '1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE')],
      'gdrive_folder_ids')
res, _ = B.search(ctx, 'g1', u('kitap 150'), 10)
check(len(res) == 1 and py(res[1].id).startswith('1Many150'), 'gdrive_search_ids')

gcrawl(GFILE_LINK, 'g2')
ev('run_timers')()
check(L.globals().crawl_done is True and py(L.globals().files_store[py(S.file(ctx, 'g2'))]) == '!Tek dosya.epub\t4000\t1SingleFileBBBBBBBBBBBBBBBBBBBB\ttek dosya epub\n', 'gdrive_single_file')
gcrawl('https://drive.google.com/drive/folders/1MissingZZZZZZZZZZZZZZZZZZZZZZZZ', 'g3')
ev('run_timers')()
check(L.globals().crawl_done is False and py(L.globals().crawl_err) == 'link_gone', 'gdrive_missing_folder')


def gjob(fid, name, size=0, title='Drive'):
    return L.table_from({'key': 'g1', 'link': GLINK, 'service': 'gdrive', 'id': fid, 'title': u(title), 'path': u('/' + name), 'name': u(name), 'size': size})


SETD = L.table_from({'folder': 'Downloads', 'subfolder': True})
gd['log'] = []
D.enqueue(ctx, gjob('1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD', "Alice's Adventures.epub"), SETD)
ev('run_timers')()
check(pub("Downloads/Drive/Alice's Adventures.epub") == GDATA['1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD']
      and gd['log'] == ['get 1AliceDD bytes=0-8388607'], 'gdrive_download_small_unknown_size')
gd['log'] = []
D.enqueue(ctx, gjob('1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE', 'Büyük kitap.pdf'), SETD)
ev('run_timers')()
check(pub('Downloads/Drive/Büyük kitap.pdf') == GDATA['1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE']
      and gd['log'] == ['get 1BigPdfE bytes=0-8388607', f'get 1BigPdfE bytes=8388608-{9 * MB + 4}'], 'gdrive_download_big_learns_size')
# without Content-Range (cut off by the reader's header limit): parts until a short one, or 416
gd['nocr'], gd['log'] = True, []
D.enqueue(ctx, gjob('1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE', 'NoCR.pdf', 0, 'NoCR'), SETD)
ev('run_timers')()
check(pub('Downloads/NoCR/NoCR.pdf') == GDATA['1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE']
      and gd['log'] == ['get 1BigPdfE bytes=0-8388607', 'get 1BigPdfE bytes=8388608-16777215'], 'gdrive_no_content_range')
GDATA['1ExactHHHHHHHHHHHHHHHHHHHHHHHHHHHH'] = blob(8 * MB, 14)
gd['log'] = []
D.enqueue(ctx, gjob('1ExactHHHHHHHHHHHHHHHHHHHHHHHHHHHH', 'Exact.bin', 0, 'NoCR'), SETD)
ev('run_timers')()
check(pub('Downloads/NoCR/Exact.bin') == GDATA['1ExactHHHHHHHHHHHHHHHHHHHHHHHHHHHH'] and len(gd['log']) == 2
      and py(D.state(u('/Exact.bin')).status) == 'done', 'gdrive_exact_multiple_416')
gd['nocr'] = False
gd['html'] = True
D.enqueue(ctx, gjob('1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD', 'scan.epub', 0, 'Scan'), SETD)
ev('run_timers')()
check(py(D.state(u('/scan.epub')).err) == 'drive_scan_page' and pub('Downloads/Scan/scan.epub') is None, 'gdrive_scan_page')
gd['html'] = False

C.set_mode('folders')
C.release_all()
gd['log'] = []
gitems = L.table_from([L.table_from({'path': u('/Büyük kitap.pdf'), 'name': u('Büyük kitap.pdf'), 'id': '1BigPdfEEEEEEEEEEEEEEEEEEEEEEEEEE'}),
                       L.table_from({'path': u("/Alice's Adventures.epub"), 'name': u("Alice's Adventures.epub"), 'id': '1AliceDDDDDDDDDDDDDDDDDDDDDDDDDDD'})])
C.show(ctx, GLINK, 'g1', '/', gitems, 'folder', 'gdrive')
ev('run_timers')()
check(C.image(u('/Büyük kitap.pdf')) is not None and C.image(u("/Alice's Adventures.epub")) is None
      and gd['log'] == ['thumb 1BigPdfE w120'], 'gdrive_covers_thumbnail_only_for_pictures_and_pdf')
gd['log'] = []
C.page(ctx, GLINK, 'g1', gitems[1], 'gdrive')
ev('run_timers')()
check(C.page_image() is not None and gd['log'] == ['thumb 1BigPdfE w600'], 'gdrive_page_cover')
C.page_done()
C.release_all()

# ---------------------------------------------------------------- WebDAV (Koofr, Nextcloud, NAS)
import base64 as _b64  # noqa: E402
from urllib.parse import unquote  # noqa: E402
DAV_BASE = 'https://dav.example/dav/Koofr/Books/'
DAV_AUTH = 'Basic ' + _b64.b64encode(b'test@example.com:pa;ss').decode()
DTREE2 = {
    '': [('Alice.epub', 150000), ('Kış Masalları.epub', 2000), ('Alt Klasör/', 0), ('Çok/', 0)],
    'Alt Klasör/': [('deep.pdf', 9 * MB + 5)],
    'Çok/': [(f'Dosya {i:03d} uzun bir isim.epub', 1000 + i) for i in range(600)],
}
DDATA2 = {'Alice.epub': blob(150000, 21), 'Alt Klasör/deep.pdf': blob(9 * MB + 5, 22)}
dv = {'log': [], 'auth': []}


def dav_xml(rel):
    base_path = '/dav/Koofr/Books/' + rel
    out = ['<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns" xmlns:oc="http://owncloud.org/ns">']
    def resp(href, coll, size):
        rt = '<d:resourcetype><d:collection/></d:resourcetype>' if coll else '<d:resourcetype/>'
        ln = '' if coll else f'<d:getcontentlength>{size}</d:getcontentlength>'
        out.append(f'<d:response><d:href>{quote(href)}</d:href><d:propstat><d:prop>{rt}{ln}'
                   f'<d:getlastmodified>Thu, 11 Dec 2026 10:00:00 GMT</d:getlastmodified></d:prop>'
                   f'<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>')
    resp(base_path, True, 0)
    for name, size in DTREE2[rel]:
        resp(base_path + name, name.endswith('/'), size)
    out.append('</d:multistatus>')
    return ''.join(out).encode('utf-8').decode('latin-1')


def dav_server(opts):
    url = str(opts.url)
    parts = urlsplit(url)
    if parts.netloc == 'other.example':
        dv['auth'].append(str(opts.headers['Authorization']) if opts.headers and opts.headers['Authorization'] else None)
        rel = unquote(parts.path[len('/blob/'):])
        data = DDATA2[rel]
        rng = opts.headers and opts.headers['Range']
        if not rng:
            return L.table_from({'ok': True, 'status': 200, 'body': data.decode('latin-1'), 'headers': L.table_from({})})
        a, b = (int(x) for x in str(rng)[6:].split('-'))
        return L.table_from({'ok': True, 'status': 206, 'body': data[a:b + 1].decode('latin-1'), 'headers': L.table_from({})})
    if parts.netloc != 'dav.example':
        return drive_server(opts)
    method = str(opts.method or 'GET')
    auth = opts.headers and opts.headers['Authorization']
    dv['log'].append(method + ' ' + unquote(parts.path))
    if str(auth or '') != DAV_AUTH:
        return L.table_from({'ok': True, 'status': 401, 'body': 'no', 'headers': L.table_from({'www-authenticate': 'Basic realm="x"'})})
    rel = unquote(parts.path)[len('/dav/Koofr/Books/'):]
    if method == 'PROPFIND':
        if rel not in DTREE2:
            return L.table_from({'ok': True, 'status': 404, 'body': '', 'headers': L.table_from({})})
        return L.table_from({'ok': True, 'status': 207, 'body': dav_xml(rel), 'headers': L.table_from({'content-type': 'application/xml; charset=utf-8'})})
    if dv.get('redirect'):
        return L.table_from({'ok': True, 'status': 302, 'body': '', 'headers': L.table_from({'location': 'https://other.example/blob/' + quote(rel)})})
    data = DDATA2[rel]
    rng = opts.headers and opts.headers['Range']
    a, b = (int(x) for x in str(rng)[6:].split('-')) if rng else (0, len(data) - 1)
    b = min(b, len(data) - 1)
    return L.table_from({'ok': True, 'status': 206 if rng else 200, 'body': data[a:b + 1].decode('latin-1'), 'headers': L.table_from({})})


L.globals().net_answer = dav_server
W = M('webdav')
lk = M('links')


def one(text):
    e = lk.parse(u(text)).entries[1]
    return (py(e.service), py(e.title), py(e.url), py(e.user), py(e.password))


check(one('webdav = Koofr kitaplar | https://app.koofr.net/dav/Koofr/Books/ | me@x.com;p;w|x')[:3] == ('webdav', 'Koofr kitaplar', 'https://app.koofr.net/dav/Koofr/Books/'), 'dav_links_basic')
check(one('webdav = K | https://app.koofr.net/dav/Koofr/ | me@x.com;p;w')[3:] == ('me@x.com', 'p;w'), 'dav_links_user_pass')
check(one('webdav = Pub | https://dav.example/pub/')[3:] == (None, None), 'dav_links_no_login')
check(one('webdav = K | https://h/dav/ | user=me | pass=pw')[3:] == ('me', 'pw'), 'dav_links_user_eq')
check(lk.parse(u('Kurs | https://dav.example/x/ | a;b')).errors[1] is not None, 'dav_needs_service_word')
check(one('webdav = K | https://h/dav/ | me;pa,ss')[3:] == ('me', 'pa,ss'), 'dav_password_with_comma')
pp = lk.parse(u('# c\nyandex = A | https://yadi.sk/d/1\n'))
added = py(lk.add(pp, 'webdav', u('Koofr'), 'https://app.koofr.net/dav/Koofr/', u('me@x.com'), u('p;w')))
check(added.endswith('webdav = Koofr | https://app.koofr.net/dav/Koofr/ | me@x.com;p;w\n')
      and py(lk.remove(lk.parse(u(added)), 2)) == '# c\nyandex = A | https://yadi.sk/d/1\n', 'dav_links_add_remove')
nc = W.parse_link(L.table_from({'url': 'https://cloud.example/s/AbCdEf123', 'user': None, 'password': None}))
check(py(nc.base) == 'https://cloud.example/public.php/webdav/' and py(nc.user) == 'AbCdEf123' and py(nc.password) == '', 'dav_nextcloud_share')
nc = W.parse_link(L.table_from({'url': 'https://cloud.example/index.php/s/Tok_1', 'user': None, 'password': None}))
check(py(nc.base) == 'https://cloud.example/public.php/webdav/' and py(nc.user) == 'Tok_1', 'dav_nextcloud_share_index')

DENT = L.table_from({'service': 'webdav', 'url': DAV_BASE, 'user': 'test@example.com', 'password': 'pa;ss'})
dcrawl = ev("""function(e, key)
  crawl_done, crawl_err, crawl_n = nil, nil, nil
  return __TEST.mods.webdav.crawl(ctx, e.url, key, function() end,
    function(ok, err, n) crawl_done, crawl_err, crawl_n = ok, err, n end, e)
end""")
dv['log'] = []
dcrawl(DENT, 'w1')
ev('run_timers')()
listing = py(L.globals().files_store[py(S.file(ctx, 'w1'))])
check(L.globals().crawl_done is True and int(L.globals().crawl_n) == 603, 'dav_crawl')
check('/Kış Masalları.epub\t2000\t\tkis masallari epub\n' in listing and '/Alt Klasör/deep.pdf\t9437189\t\tdeep pdf\n' in listing
      and '/Çok/Dosya 399 uzun bir isim.epub\t1399\t' in listing, 'dav_store_format')
check(all(x.startswith('PROPFIND') for x in dv['log']) and len(dv['log']) == 3, 'dav_one_propfind_per_folder')
check(len(dav_xml('Çok/')) > 131072, 'dav_big_answer_over_limit')
check(not any('pa;ss' in str(v) for k, v in L.globals().files_store.items() if str(k) != 'links.txt'), 'dav_no_password_in_files')
BAD = L.table_from({'service': 'webdav', 'url': DAV_BASE, 'user': 'test@example.com', 'password': 'wrong'})
dcrawl(BAD, 'w2')
ev('run_timers')()
check(L.globals().crawl_done is False and py(L.globals().crawl_err) == 'wrong_login', 'dav_wrong_login')
GONE = L.table_from({'service': 'webdav', 'url': DAV_BASE + 'Yok/', 'user': 'test@example.com', 'password': 'pa;ss'})
dcrawl(GONE, 'w3')
ev('run_timers')()
check(L.globals().crawl_done is False and py(L.globals().crawl_err) == 'link_gone', 'dav_missing_folder')


def djob(path, size, title='Koofr'):
    name = path.rsplit('/', 1)[-1]
    return L.table_from({'key': 'w1', 'link': DAV_BASE, 'service': 'webdav', 'title': u(title), 'path': u(path), 'name': u(name),
                         'size': size, 'user': 'test@example.com', 'password': 'pa;ss'})


D.enqueue(ctx, djob('/Alice.epub', 150000), SETD)
ev('run_timers')()
check(pub('Downloads/Koofr/Alice.epub') == DDATA2['Alice.epub'], 'dav_download_small')
dv['log'] = []
D.enqueue(ctx, djob('/Alt Klasör/deep.pdf', 9 * MB + 5), SETD)
ev('run_timers')()
check(pub('Downloads/Koofr/deep.pdf') == DDATA2['Alt Klasör/deep.pdf'] and dv['log'] == ['GET /dav/Koofr/Books/Alt Klasör/deep.pdf'] * 2, 'dav_download_parts')
# a redirect to another host is followed without the login
dv['redirect'], dv['auth'] = True, []
D.enqueue(ctx, djob('/Alice.epub', 150000, 'Redir'), SETD)
ev('run_timers')()
check(pub('Downloads/Redir/Alice.epub') == DDATA2['Alice.epub'] and dv['auth'] == [None], 'dav_redirect_drops_login')
dv['redirect'] = False
ok = {}
W.check(ctx, DAV_BASE, lambda good, err=None: ok.update(r=(good, py(err))), DENT)
ev('run_timers')()
W.check(ctx, DAV_BASE, lambda good, err=None: ok.update(b=(good, py(err))), BAD)
ev('run_timers')()
check(ok.get('r') == (True, None) and ok.get('b') == (False, 'wrong_login'), 'dav_check')

# a link whose list has no folder index (made by an older build) is listed again when opened
g.restart()
api = g.api
L.globals().net_answer = cover_server
k_old = py(S.key(LINK))
L.globals().files_store['links.txt'] = 'yandex = Eski | ' + LINK + '\n'
L.globals().files_store['list-' + k_old + '.txt'] = 'a 1\n'
L.globals().files_store['list-' + k_old + '-a.txt'] = '/x.epub\t1\t\tx epub\n'
for k in [str(k) for k in L.globals().files_store.keys() if str(k).startswith('dirs-' + k_old)]:
    L.globals().files_store[k] = None
g.restart()
api = g.api
tap_text('Eski')
check(py(stt().screen) == 'listing', 'old_list_relisted_on_open')
ev('run_timers')()
check(py(stt().screen) == 'link' and int(stt().rows) == 4, 'old_list_relisted_view')

# ---------------------------------------------------------------- search all links from the start screen
L.globals().net_answer = dav_server
L.globals().files_store['links.txt'] = ('yandex = Kurs | ' + LINK + '\n' + 'gdrive = Drive kitap | ' + GLINK + '\n'
                                         'yandex = Bos | https://disk.yandex.com.tr/d/NOTLISTED\n')
ctx.state.types = ''
ctx.state.folder = 'Downloads'
ctx.state.subfolder = True
for lk_, k_ in ((LINK, py(S.key(LINK))), (GLINK, py(S.key(GLINK)))):
    for kk in [str(k) for k in L.globals().files_store.keys() if str(k).startswith('list-' + k_) or str(k).startswith('dirs-' + k_)]:
        L.globals().files_store[kk] = None
crawl(LINK, py(S.key(LINK)))
ev('run_timers')()
gcrawl(GLINK, py(S.key(GLINK)))
ev('run_timers')()
g.restart()
api = g.api
t = texts()
check('Search all links…' in t, 'all_search_box')
tap_text('Search all links…')
inp().fn(ctx, u('kitap 00'))
ev('run_timers')()
t = texts()
check(py(stt().screen) == 'all' and 'Kitap 001.epub' in t and any('Drive kitap' in (x or '') and 'Ders & Notlar' in (x or '') for x in t), 'all_search_results_name_link_folder')
check(any('1 link not listed' in (x or '') for x in t), 'all_search_counts_unlisted')
tap_text('Search all links…' if 'Search all links…' in t else 'kitap 00')
inp().fn(ctx, u('f001'))
ev('run_timers')()
t = texts()
check('f001.epub' in t and any('Kurs' in (x or '') and 'Kitaplar' in (x or '') for x in t), 'all_search_other_link')
cv['log'] = []
tap_text('f001.epub')
ev('run_timers')()
check(py(stt().screen) == 'file' and py(stt().cur) == 'Kurs' and any('Kurs' in (x or '') and 'Kitaplar' in (x or '') for x in texts()), 'all_search_opens_file_page')
back_up()
check(py(stt().screen) == 'all', 'all_search_back_to_results')
ry = {py(k): v for k, v in g.recs().items()}['f001.epub'][1] - 6
DATA['/Kitaplar/f001.epub'] = blob(1001, 30)
g.tap(480 - 36, ry + 48)
ev('run_timers')()
check(pub('Downloads/Kurs/f001.epub') == DATA['/Kitaplar/f001.epub'], 'all_search_arrow_downloads_to_its_link')
back_up()
check(py(stt().screen) == 'links', 'all_search_back_to_links')

# a link whose list has no folder index is not searched (it would be slow); the results say to open it
kk = py(S.key(LINK))
saved_dirs = {str(k): L.globals().files_store[k] for k in list(L.globals().files_store.keys()) if str(k).startswith('dirs-' + kk)}
for k in saved_dirs:
    L.globals().files_store[k] = None
run('__TEST.mods.browse.stats.parsed = 0')
tap_text('Search all links…')
inp().fn(ctx, u('f001'))
t = texts()
check(py(stt().screen) == 'all' and any('Searching' in (x or '') for x in t), 'all_search_shows_searching_first')
ev('run_timers')()
t = texts()
check('f001.epub' not in t and '1 link to open once' in ' '.join(x or '' for x in t)
      and int(ev('__TEST.mods.browse.stats.parsed')) == 0, 'all_search_skips_old_lists')
for k, v in saved_dirs.items():
    L.globals().files_store[k] = v
back_up()

# leaving a file's page before its large cover arrives: the late answer is dropped, nothing breaks
C.release_all()
alive_before = int(ev('function() return images_alive end')())
ok_late = True
try:
    C.page(ctx, LINK, 'kx', items(['/a.txt'])[1], 'yandex')
    C.page_done()
    ev('run_timers')()
except Exception as e:
    ok_late = False
    print('   ', e)
check(ok_late and C.page_image() is None and int(ev('function() return images_alive end')()) == alive_before, 'page_left_before_cover_arrives')

print()
print('ALL OK' if not fails else f'{len(fails)} FAILED: {fails}')
sys.exit(1 if fails else 0)
