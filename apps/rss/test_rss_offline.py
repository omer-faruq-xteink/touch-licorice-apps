"""Offline reading in the RSS app (lupa): keep CommaFeed (two accounts) and local articles from
the preview, read them without a network, queued read marks, Delete read / all, and the Offline
menu (feed tree, Each, Only unread, Download now).

  python -I apps/rss/test_rss_offline.py
"""
import gzip, json, os, subprocess, sys
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
subprocess.run([sys.executable, '-I', os.path.join(HERE, 'bundle.py')], check=True)
L = lua54.LuaRuntime(unpack_returned_tuples=True)
LIMIT = 131072


def rss(title, items, link='https://site.example/'):
    body = ''.join(f'<item><title>{t}</title><link>{l}</link><guid>{g}</guid><pubDate>{d}</pubDate>'
                   f'<description>{s}</description>{c}</item>' for t, l, g, d, s, c in items)
    return f'<?xml version="1.0"?><rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>{title}</title><link>{link}</link>{body}</channel></rss>'


def feed_items(prefix, n, host, text=True):
    return [(f'{prefix} story {i}', f'https://{host}/{i}', f'{prefix}{i}', f'Fri, {10 + i} Nov 2026 12:00:00 GMT', f'{prefix} summary {i}',
             f'<content:encoded><![CDATA[<p>{prefix} full text {i}.</p>]]></content:encoded>' if text else '') for i in range(1, n + 1)]


FEEDS = {
    'https://a.example/rss': rss('A feed', feed_items('A', 3, 'a.example')),
    'https://b.example/rss': rss('B feed', feed_items('B', 8, 'b.example')),
    'https://c.example/rss': rss('C feed', feed_items('C', 2, 'c.example', text=False)),
}
NEWS = """<?xml version="1.0"?><opml version="2.0"><head><title>News</title></head><body>
<outline text="Tech"><outline text="A feed" xmlUrl="https://a.example/rss"/><outline text="B feed" xmlUrl="https://b.example/rss"/></outline>
<outline text="C feed" xmlUrl="https://c.example/rss"/></body></opml>"""
ACCOUNTS = [{'id': '1', 'label': 'Work'}, {'id': '2', 'label': 'Home'}]


def cf_item(i, title, read=False):
    return {'id': str(i), 'title': title, 'feed': 'News', 'date': '2026-11-27 08:00', 'read': read, 'excerpt': title + ' summary'}


CF = {   # (acct, path start) -> answer
    ('1', '/api/list?kind=unread'): {'title': 'Unread', 'page': 1, 'has_more': False, 'items': [cf_item(101, 'Work one'), cf_item(102, 'Work two')]},
    ('2', '/api/list?kind=unread'): {'title': 'Unread', 'page': 1, 'has_more': False, 'items': [cf_item(201, 'Home one')]},
}
ARTICLES = {'101': 'Work one text.', '102': 'Work two text.', '201': 'Home one text.\n\n' + ('more words ' * 400)}
for _n in range(301, 331):
    ARTICLES[str(_n)] = f'Story {_n} text.'

requests = []
state = {'fail_article': {}}


def respond(url, headers):
    requests.append(url)
    if url in FEEDS:
        return 200, FEEDS[url].encode(), {}, 0
    if url.startswith('https://w.example.dev'):
        path = url[len('https://w.example.dev'):]
        acct = (path.split('acct=')[1].split('&')[0]) if 'acct=' in path else '1'
        if path.split('?')[0] == '/api':
            return 200, json.dumps({'title': 'CommaFeed', 'accounts': ACCOUNTS}).encode(), {}, 0
        for (a, start), body in sorted(CF.items(), key=lambda kv: -len(kv[0][1])):
            if a == acct and all(part in path for part in start.split('*')):
                return 200, json.dumps(dict(body, accounts=ACCOUNTS)).encode(), {}, 0
        if path.startswith('/api/article/'):
            aid = path.split('/api/article/')[1].split('?')[0]
            if aid in state['fail_article']:
                return state['fail_article'][aid], b'{"error":"busy"}', {}, 0
            if aid in ARTICLES:
                art = {'id': aid, 'title': f'Title {aid}', 'feed': 'News', 'date': '2026-11-27 08:00',
                       'url': f'https://n.example/{aid}', 'text': ARTICLES[aid]}
                if aid == '102' and 'images=1' in path:          # with Images on: a picture's place and address
                    art['text'] += '\n\n[[img:1]]\n\nAfter the picture.'
                    art['images'] = [{'n': 1, 'w': 456, 'h': 300, 'src': 'https://images.weserv.nl/?url=PIC&w=456&h=300'}]
                return 200, json.dumps(art).encode(), {}, 0
        if path.startswith('/api/mark/'):
            return 200, b'{"ok":true}', {}, 0
    return 404, b'not found', {}, 0


def py_respond(url, headers):
    st, body, hd, total = respond(url, dict(headers.items()) if headers else {})
    return st, body, L.table_from(hd), total


L.globals().py_respond = py_respond
L.globals().py_gunzip = lambda hexs: gzip.decompress(bytes.fromhex(hexs))
L.globals().py_json_decode = lambda s: L.table_from(json.loads(s), recursive=True)


def lua_to_py(v):
    if L.eval('function(t) return type(t) end')(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [lua_to_py(v[i]) for i in range(1, len(keys) + 1)]
    return {str(k): lua_to_py(v[k]) for k in keys}


L.globals().py_json_encode = lambda t: json.dumps(lua_to_py(t) if L.eval('function(t) return type(t) end')(t) == 'table' else t, ensure_ascii=False)
L.execute(r'''
drawn, store, files = {}, {}, {}
local gmt = {}
gmt.__index = function(_, k) return function(_, ...) if k == 'text' then local x, y, s = ...; drawn[#drawn + 1] = { s = s, x = x, y = y } end end end
gg = setmetatable({}, gmt)
local function M(t)
  local out = {}
  for k, f in pairs(t) do
    if type(f) == 'function' then out[k] = function(self, ...) assert(self == out, 'method call expected for ' .. k); return f(...) end
    else out[k] = f end
  end
  return out
end
pending = {}
local function font(name, lh) local f = M({ measure = function(s) return #s * 10 end }); f.name = name; f.line_height = lh; return f end
ctx = {
  invalidate = function() end, state = {},
  storage = M({ write = function(n, d) assert(#d <= 262144, 'file over 256 KB: ' .. n); store[n] = d; return true end,
                read = function(n) if store[n] then return store[n] end return nil, 'not_found' end,
                remove = function(n) store[n] = nil; return true end,
                list = function() local t = {} for k in pairs(store) do t[#t + 1] = k end table.sort(t) return t end }),
  files = M({ list = function() local t = {} for k, v in pairs(files) do t[#t + 1] = { name = k, size = #v } end return t end,
              read = function(n, off, len) local s = files[n]; if not s then return nil, 'not_found' end; return s:sub((off or 0) + 1, (off or 0) + (len or 65536)) end,
              write = function(n, d) files[n] = d; return true end, remove = function(n) files[n] = nil; return true end,
              exists = function(n) return files[n] ~= nil end }),
  fonts = { small = font('small', 20), medium = font('medium', 24), large = font('large', 30) },
  input = M({ text = function(opts, fn) input_opts = opts; pending[#pending + 1] = fn end }),
  net = M({ keep_wifi = function() end, request = function(opts, fn)
    local st, body, headers, total = py_respond(opts.url, opts.headers)
    pending[#pending + 1] = function() fn(ctx, { ok = true, status = st, body = body, headers = headers, bytes = (total > 0 and total or #body) }) end
    return M({ cancel = function() end })
  end }),
  json = M({ decode = function(s) return py_json_decode(s) end, encode = function(t) return py_json_encode(t) end }),
  zlib = M({ decompress = function(b, o) local ok, r = pcall(py_gunzip, (b:gsub('.', function(c) return string.format('%02x', c:byte()) end))); if ok then return r end return nil, 'io_error' end }),
  capabilities = { image_decode = true },
  image = M({ decode = function(b) return setmetatable({}, { __index = { width = 456, height = 300, release = function() end } }) end }),
  qr = M({ encode = function(t) qr_made = t; return setmetatable({}, { __index = { width = 33, height = 33, release = function() end } }) end }),
  base64 = M({ encode = function(s) return 'B64(' .. s .. ')' end }),
  budget = M({ extend = function() return true end }),
}
ctx.files.path = '/AppFiles/rss'
fake_ms = 1000
fake_now = 1793400000
ctx.clock = M({ millis = function() return fake_ms end, now = function() return { epoch_sec = fake_now, offset_minutes = 180, valid = true } end })
function flush() for _ = 1, 200 do local p = pending; pending = {}; if #p == 0 then return end; for _, f in ipairs(p) do f() end end end
''')
L.execute(f"dofile([[{os.path.join(HERE, 'index.lua').replace(os.sep, '/')}]])")
g = L.globals()
tap = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); on_input(ctx, {type='pointer', phase='up', gesture='tap', x=x, y=y}) end")
hold = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='hold', x=x, y=y}); on_input(ctx, {type='pointer', phase='up', gesture='long', x=x, y=y}) end")
key = L.eval("function(k) fake_ms = fake_ms + 300; on_input(ctx, {type='key', key=k}) end")
draw = L.eval("function() drawn = {}; on_draw(ctx, gg); return drawn end")


def texts():
    return [str(v.s) for v in draw().values()]


def recs():
    return {str(r.s): (int(r.x), int(r.y)) for r in draw().values()}


def tap_label(label):
    r = recs()
    assert label in r, (label, list(r))
    x, y = r[label]
    tap(x + 5, y + 5)


def answer_input(text):
    fn = g.pending[len(g.pending)]
    g.pending[len(g.pending)] = None
    fn(g.ctx, text)
    g.flush()


def menu_row(i):
    tap(100, 100 + (i - 1) * 70 + 10)


row_y = lambda i: 56 + 26 + i * 58 + 5

def tap_prefix(prefix):
    r = recs()
    hits = [k for k in r if k.startswith(prefix)]
    assert hits, (prefix, list(r))
    x, y = r[hits[0]]
    tap(x + 5, y + 5)


def hold_prefix(prefix):
    r = recs()
    hits = [k for k in r if k.startswith(prefix)]
    assert hits, (prefix, list(r))
    x, y = r[hits[0]]
    hold(x + 5, y + 5)



def restart():
    L.execute(f"dofile([[{os.path.join(HERE, 'index.lua').replace(os.sep, '/')}]])")
    gl = L.globals()
    gl.pending = L.table()
    gl.on_load(gl.ctx)
    gl.flush()
    return gl


def store_keys(prefix):
    return sorted(str(k) for k in g.store.keys() if str(k).startswith(prefix))


NET_DOWN = "real_request = real_request or ctx.net.request; ctx.net.request = function(self, opts, fn) pending[#pending + 1] = function() fn(ctx, { ok = false, error = 'network_error' }) end; return { cancel = function() end } end"
NET_UP = "if real_request then ctx.net.request = real_request end"

# set up: a Worker with two CommaFeed accounts, and a collection News on the card
g.files['News.opml'] = NEWS
g.store['config.txt'] = 'host=w.example.dev\ntoken=\nauth=\nfull=0\nsize=default\nimages=0\nscreen=portrait'
g = restart()
t = texts()
assert t[2:8] == ['Work', 'Home', 'My feeds', 'News', 'Offline (0)', 'Settings'], t

# ---- keep from the preview, read offline, queued read marks, delete

# CommaFeed, account Work: long-press an article -> Offline keeps it, without marking it read
tap_label('Work'); g.flush()
tap_label('Unread'); g.flush()
assert 'Work one' in texts(), texts()
hold(100, row_y(0))
tap_label('Offline'); g.flush()
art_req = [u for u in requests if '/api/article/101' in u]
assert art_req and 'mark=1' not in art_req[-1] and 'acct=1' in art_req[-1], art_req
assert store_keys('oc1_101') == ['oc1_101.txt'], store_keys('o')
assert 'Remove offline' in texts(), texts()
key('back'); key('back'); key('back')
assert 'Offline (1)' in texts(), texts()

# account Home
tap_label('Home'); g.flush()
tap_label('Unread'); g.flush()
hold(100, row_y(0))
tap_label('Offline'); g.flush()
assert 'oc2_201.txt' in store_keys('o'), store_keys('o')
key('back'); key('back'); key('back')

# a feed on the reader: News / Tech / A feed
tap_label('News')
tap_label('Tech/  (2 feeds)')
tap_label('A feed'); g.flush()
hold(100, row_y(0))
assert 'A story 3' in texts(), texts()
tap_label('Offline'); g.flush()
assert len(store_keys('ol')) == 1, store_keys('o')
key('back'); key('back'); key('back'); key('back')
assert 'Offline (3)' in texts(), texts()

# without a network: the Offline menu, its articles, opened from the card
L.execute(NET_DOWN)
tap_label('Offline (3)')
t = texts()
for label in ['Articles (3)', 'Choose feeds (0 chosen)', 'Each: 10', 'Only unread: on', 'Download now']:
    assert label in t, (label, t)
tap_label('Articles (3)')
t = texts()
assert t.index('A story 3') < t.index('Home one') < t.index('Work one'), t      # newest kept first
tap_label('Home one'); g.flush()
t = ' '.join(texts())
assert 'Home one text.' in t, t
assert 'read c2_201' in str(g.store['actions.txt']), g.store['actions.txt']
for _ in range(8):
    key('right')                                      # to the last page
key('back')                                           # progress kept: read to the end
t = texts()
assert any(s.endswith('100%') for s in t), t
tap_label('A story 3'); g.flush()
assert 'A full text 3.' in ' '.join(texts()), texts()
key('back'); key('back')
assert 'Articles (3)' in texts(), texts()
key('back')
L.execute(NET_UP)

# back online: the queued read mark goes out with its account
n = len(requests)
g = restart()
assert not [u for u in requests[n:] if '/api/mark/' in u], requests[n:]     # no Wi-Fi at start
tap_label('Home'); g.flush()                                # a menu row: Wi-Fi comes up, what waited goes
marks = [u for u in requests[n:] if '/api/mark/201' in u]
assert marks and 'read=1' in marks[0] and 'acct=2' in marks[0], requests[n:]
assert str(g.store['actions.txt'] or '') == '', g.store['actions.txt']
key('back')

# with the network up too: an offline article sends nothing (no request brings Wi-Fi up); its read
# mark waits and goes once the network answers again (here: an account's Unread)
tap_label('Offline (3)')
tap_label('Articles (3)')
n = len(requests)
tap_label('Home one'); g.flush()
assert requests[n:] == [] and str(g.store['actions.txt'] or '').startswith('read '), (requests[n:], g.store['actions.txt'])
queued = str(g.store['actions.txt'])
for _ in range(8):
    key('right')                                      # read to the end again, as before
key('back'); key('back'); key('back')
assert 'Offline (3)' in texts(), texts()
tap_label('Home'); tap_label('Unread'); g.flush()
assert any('/api/mark/201' in u for u in requests[n:]) and str(g.store['actions.txt'] or '') == '', (queued, requests[n:])
key('back'); key('back')

# long-press Offline: Delete read, then Delete all (each after a second tap)
hold_prefix('Offline (3)')
tap_label('Delete read (2)')                          # Home one (to its last page) and A story 3 (one page)
tap_label('Tap again: delete read (2)')
assert 'Offline (1)' in texts(), texts()
hold_prefix('Offline (1)')
tap_label('Delete all (1)')
tap_label('Tap again: delete all (1)')
assert 'Offline (0)' in texts() and store_keys('oc') + store_keys('ol') == [], (texts(), store_keys('o'))

# the old offline copies are now "recently opened copies"
tap_label('Settings')
assert any(s.startswith('Recently opened copies') for s in texts()), texts()
key('back')
print('rss offline: keep from the preview, read offline, queued marks, delete OK')

# ---- the Offline menu: the feed tree, Each, Only unread, Download now

def row_label(prefix):
    hits = [s for s in texts() if s.startswith(prefix)]
    assert hits, (prefix, texts())
    return hits[0]


def tick(prefix):                                     # the tick box at the row's left
    r = recs()
    label = row_label(prefix)
    tap(30, r[label][1] + 5)


tap_label('Offline (0)')
tap_label('Choose feeds (0 chosen)')
t = texts()
for label in ['Work  >', 'Home  >', 'My feeds  >', 'News  >']:
    assert label in t, (label, t)
tap_label('News  >')
t = texts()
assert t[-3:] == ['[ ] Whole collection', '[ ] Tech/  >', '[ ] C feed'] or all(x in t for x in ['[ ] Whole collection', '[ ] Tech/  >', '[ ] C feed']), t
tick('[ ] Tech/')
assert '[x] Tech/  >' in texts(), texts()
tap(250, recs()['[x] Tech/  >'][1] + 5)               # the rest of the row opens the folder
assert '[ ] A feed' in texts() and '[ ] B feed' in texts(), texts()
key('back'); key('back')                              # -> News -> the sources of the tree
key('back')                                           # -> the Offline menu
assert 'Choose feeds (1 chosen)' in texts(), texts()
tap_label('Each: 10')
assert 'Each: 20' in texts()
tap_label('Each: 20')
assert 'Each: 5' in texts()

# Download now: each feed of the folder, its newest 5 unread (A story 3 was read: 2 + 5)
n = len(requests)
tap_label('Download now'); g.flush()
assert any(u == 'https://b.example/rss' for u in requests[n:]), requests[n:]
t = texts()
assert 'Saved 7 new, 0 already offline.' in t, t
tap_label('Close')
assert 'Articles (7)' in texts(), texts()

# a chosen collection that is gone since is skipped
sel = json.loads(str(g.store['offsel.txt']))
assert sel['each'] == 5 and sel['unread'] is True and len(sel['sel']) == 1, sel
sel['sel'].append({'src': 'local', 'file': 'Gone.opml', 'title': 'Gone'})
g.store['offsel.txt'] = json.dumps(sel)
g = restart()
tap_label('Offline (7)')
assert 'Choose feeds (2 chosen)' in texts() and 'Each: 5' in texts(), texts()   # kept across a restart
tap_label('Download now'); g.flush()
assert 'Saved 0 new, 7 already offline.' in texts(), texts()
tap_label('Close')

# CommaFeed: categories (with the feeds in them from a newer Worker, or as one list), Starred
CF[('1', '/api/categories')] = {'items': [{'id': '7', 'name': 'Tech', 'depth': 0, 'feeds': 2, 'unread': 3, 'feed_ids': ['10', '11']},
                                          {'id': '9', 'name': 'Phones', 'depth': 1, 'feeds': 1, 'unread': 1},
                                          {'id': '8', 'name': 'Old', 'depth': 0, 'feeds': 1, 'unread': 2}]}
CF[('1', 'kind=feed*id=10')] = {'title': 'F10', 'page': 1, 'has_more': False, 'items': [cf_item(301, 'Ten one'), cf_item(302, 'Ten two')]}
CF[('1', 'kind=feed*id=11')] = {'title': 'F11', 'page': 1, 'has_more': False, 'items': [cf_item(303, 'Eleven one')]}
CF[('1', 'kind=category*id=8')] = {'title': 'Old', 'page': 1, 'has_more': False, 'items': [cf_item(304, 'Old one'), cf_item(305, 'Old two')]}
tap_label('Choose feeds (2 chosen)')
tap_label('Work  >')
t = texts()
for label in ['[ ] Unread (whole account)', '[ ] Starred', 'Categories  >', 'Feeds  >', 'Tags  >']:
    assert label in t, (label, t)
tap_label('Categories  >'); g.flush()
assert any('/api/categories' in u and 'acct=1' in u for u in requests[-3:]), requests[-3:]
t = texts()
assert '[ ] Tech' in t and '[ ]    Phones' in t and '[ ] Old' in t, t
tap_label('[ ] Tech')                                 # no children here: the whole row ticks
tap_label('[ ] Old')
assert '[x] Tech' in texts() and '[x] Old' in texts(), texts()
key('back'); key('back'); key('back')
n = len(requests)
state['fail_article']['305'] = 429
tap_label('Download now'); g.flush()
lists = [u for u in requests[n:] if '/api/list?' in u]
assert any('kind=feed' in u and 'id=10' in u and 'n=5' in u for u in lists), lists
assert any('kind=feed' in u and 'id=11' in u for u in lists), lists
assert any('kind=category' in u and 'id=8' in u and 'read=all' not in u for u in lists), lists
assert not any('kind=category' in u and 'id=7' in u for u in lists), lists
t = ' '.join(texts())
assert 'Saved 4 new' in t and 'HTTP 429' in t, t       # 301 302 303 304, then 305: too many requests
assert all('mark=1' not in u for u in requests[n:] if '/api/article/' in u), requests[n:]
tap_label('Close')

# Only unread off: CommaFeed category and feed lists ask for the read ones too
del state['fail_article']['305']
tap_label('Only unread: on')
assert 'Only unread: off' in texts()
n = len(requests)
tap_label('Download now'); g.flush()
lists = [u for u in requests[n:] if '/api/list?' in u]
assert any('kind=category' in u and 'id=8' in u and 'read=all' in u for u in lists), lists
assert 'Saved 2 new' in ' '.join(texts()), texts()        # Old two, and A story 3 (read)
tap_label('Close')
print('rss offline: feed tree, Each, Only unread, Download now OK')
# Back from the Offline menu (down, then up as the reader sends it): to the sources, not the
# question whether to leave the app (only the up event's answer counts)
backdu = L.eval("function() fake_ms = fake_ms + 300; local a = on_input(ctx, {type='key', key='back', phase='down'}); local b = on_input(ctx, {type='key', key='back', phase='up'}); return a, b end")
_, up = backdu()                                      # we are on the Offline menu
assert up is True and 'Settings' in texts(), (up, texts())
_, up = backdu()                                      # now on the sources: the host may ask
assert up is False, up
tap_label('Settings')
_, up = backdu()
assert up is True and 'Offline (13)' in texts(), (up, texts())

# a list asked online and left before it came does not land in the offline list
tap_label('Work'); g.flush()
tap_label('Unread')                                   # its answer waits
key('back'); key('back')
tap_label('Offline (13)')
tap_label('Articles (13)')
g.flush()
t = texts()
assert 'Work two' not in t and 'Offline articles  1-12 / 13' in t, t
key('back')                                           # -> the Offline menu

# Choose feeds: a tap below the last row on the screen ticks nothing
tap_label('Choose feeds (4 chosen)')
tap_label('News  >')
n_sel = len(json.loads(str(g.store['offsel.txt']))['sel'])
tap(30, 790)
assert len(json.loads(str(g.store['offsel.txt']))['sel']) == n_sel
key('back'); key('back'); key('back')
print('rss offline: Back down / up, late answers, taps below the rows OK')
# highlights (tools/gamekit/highlights.lua): a long CommaFeed article of the Home account
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import highlights_reader_test  # noqa: E402


def open_home_article(ns):
    for _ in range(4):
        key('back')
    tap_label('Home'); ns['g'].flush()
    tap_label('Unread'); ns['g'].flush()
    tap(100, row_y(0)); ns['g'].flush()


# Images on: an offline copy keeps where its pictures are; offline each shows as a frame and
# loads only on a tap
g.store['config.txt'] = str(g.store['config.txt']).replace('images=0', 'images=1')
g = restart()
for _ in range(4):
    key('back')
tap_label('Work'); g.flush()
tap_label('Unread'); g.flush()
hold(100, row_y(1))
assert 'Work two' in texts(), texts()
n = len(requests)
tap_label('Offline'); g.flush()
assert any('/api/article/102' in u and 'images=1' in u for u in requests[n:]), requests[n:]
assert 'weserv' in str(g.store['oc1_102.txt']), g.store['oc1_102.txt']
for _ in range(4):
    key('back')
tap_prefix('Offline (')
tap_prefix('Articles (')
n = len(requests)
tap_label('Work two'); g.flush()
t = texts()
assert 'Tap to load the image' in t and 'After the picture.' in ' '.join(t) and not any('weserv' in u for u in requests[n:]), (t, requests[n:])
for _ in range(4):
    key('back')
g.store['config.txt'] = str(g.store['config.txt']).replace('images=1', 'images=0')
g = restart()
print('rss offline: picture frames in offline copies OK')

highlights_reader_test.run(globals(), 'Home', 'rss', open_home_article)
import offline_wifi_test  # noqa: E402
offline_wifi_test.run(globals(), ['Offline', 'Articles ('], 'rss', 'Home')
print('rss offline tests passed')
