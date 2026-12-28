"""Offline test of the API 2.18 Readwise Reader app under Lua 5.4 (lupa): a method-style ctx stub
whose net:request answers like Reader's API v3 (reads, and changes PATCHed to its update
endpoint), and records every call (method, URL, body, headers).

  python -I apps/readwise/test_readwise.py
"""
import base64, json, os, re
from urllib.parse import urlparse, parse_qs
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
import subprocess as _sp, sys as _sys                          # src/ -> index.lua first
_sp.run([_sys.executable, '-I', os.path.join(HERE, 'bundle.py')], check=True, stdout=_sp.DEVNULL)
L = lua54.LuaRuntime(unpack_returned_tuples=True)

calls = []          # (method, url, body, headers)
bridge_tokens = {}   # pairing code -> token, returned once then deleted
hl_saves = []       # highlights saved to Reader (the bodies)
state = {'token_ok': True, 'throttle': False}


def doc(i, **kw):
    d = {'id': f'01doc{i:04d}', 'url': f'https://read.readwise.io/read/01doc{i:04d}', 'title': f'Story {i}',
         'author': 'Ann Writer', 'source_url': f'https://www.site{i % 3}.com/post/{i}', 'category': 'article',
         'location': 'new', 'tags': {}, 'site_name': f'Site {i % 3}', 'summary': f'Summary of story {i}.',
         'reading_progress': 0, 'first_opened_at': None, 'saved_at': '2026-10-28T11:00:13.194000+00:00',
         'parent_id': None, 'html_content': None}
    d.update(kw)
    return d


LONG = ''.join(f'<p>Paragraph {k} with some words\n that wrap   across source lines and say a little more.</p>' for k in range(60))
ARTICLE = ('<div><h2>A heading</h2><p>It&rsquo;s &ldquo;quoted&rdquo; &amp; fine.</p><script>var hidden = 1;</script>'
           '<ul><li>first item</li></ul>' + LONG + '</div>')
inbox = [doc(i, reading_progress=0.4 if i == 1 else 0,
             tags={'alpha': {'name': 'alpha', 'type': 'manual'}, 'Beta': {'name': 'Beta', 'type': 'manual'}} if i == 2 else {})
         for i in range(20)]
inbox.insert(3, doc(900, category='highlight', parent_id='01doc0003', title='a highlight'))
docs = {d['id']: d for d in inbox}
later = [doc(40, location='later', title='Later one')]
archive = [doc(50, location='archive', title='Archived one')]
tagged = [doc(60, title='Tagged one', location='later', tags={'Big Ideas': {'name': 'Big Ideas'}})]
for d in later + archive + tagged: docs[d['id']] = d


def answer(method, url, body, headers):
    if url.startswith('http://127.0.0.1:8742/pair/'):   # the pairing bridge
        code = url.rsplit('/', 1)[1]
        if code in bridge_tokens:
            return 200, json.dumps({'token': bridge_tokens.pop(code)})
        return 404, '{}'
    if url == 'https://readwise.io/api/v2/auth/':       # the token check
        return (204, '') if headers.get('Authorization') == 'Token rwTOKEN123456' else (401, '{"detail":"Invalid token."}')
    m = re.fullmatch(r'https://readwise\.io/api/v3/update/(\w+)/', url)
    if m:                                                 # Reader's own update endpoint (API 2.18)
        if method != 'PATCH' or headers.get('Authorization') != 'Token rwTOKEN123456':
            return 405, '{"detail":"Method not allowed."}'
        json.loads(body)
        return 200, json.dumps({'id': m.group(1), 'url': 'https://read.readwise.io/read/' + m.group(1)})
    if url.startswith('https://images.weserv.nl/'):
        return 200, b'\xff\xd8' + b'x' * 50
    if headers.get('Authorization') != 'Token rwTOKEN123456' or not state['token_ok']:
        return 401, '{"detail":"Invalid token."}'
    if url == 'https://readwise.io/api/v3/save/' and method == 'POST':          # a highlight (parent_id)
        b = json.loads(body)
        hl_saves.append(b)
        if state.get('hl') == 'missing':
            return 400, '{"detail":"The passage was not found in the parent document."}'
        return 201, json.dumps({'id': '01hl' + str(len(hl_saves)), 'url': 'https://read.readwise.io/read/01hl'})
    if re.fullmatch(r'https://readwise\.io/api/v3/delete/(\w+)/', url):
        return (204, '') if method == 'DELETE' else (405, '{"detail":"Method not allowed."}')
    if state['throttle']:
        return 429, '{"detail":"Request was throttled."}'
    if state.get('throttle_n'):                          # throttled this many times, then served
        state['throttle_n'] -= 1
        return 429, '{"detail":"Request was throttled."}'
    u = urlparse(url)
    q = {k: v[0] for k, v in parse_qs(u.query).items()}
    if u.path == '/api/v3/tags/':
        return 200, json.dumps({'count': 2, 'nextPageCursor': None, 'results': [{'key': 'zeta', 'name': 'zeta'}, {'key': 'Big Ideas', 'name': 'Big Ideas'}]})
    if u.path == '/api/v3/list/':
        if 'id' in q:
            if q['id'] not in docs:
                return 200, json.dumps({'count': 0, 'nextPageCursor': None, 'results': []})
            d = dict(docs[q['id']])
            html = d.pop('_html', ARTICLE)
            d['html_content'] = html if q.get('withHtmlContent') == 'true' else None
            return 200, json.dumps({'count': 1, 'nextPageCursor': None, 'results': [d]}, ensure_ascii=d.pop('_ascii', False))
        n = int(q['limit'])                                # the rows that fit: 12, or 6 in landscape
        if q.get('tag') == 'Big Ideas':
            return 200, json.dumps({'count': 1, 'nextPageCursor': None, 'results': tagged})
        rows = {'new': inbox, 'later': later, 'archive': archive}.get(q.get('location'), [])
        start = n + 1 if q.get('pageCursor') == 'cur2' else 0
        if q.get('pageCursor') not in (None, 'cur2'):
            return 400, '{"detail":"bad cursor"}'
        page = [{k: v for k, v in d.items() if not k.startswith('_')} for d in rows[start:start + n + 1]]
        return 200, json.dumps({'count': len(rows), 'nextPageCursor': 'cur2' if start == 0 and len(rows) > n + 1 else None, 'results': page})
    return 404, '{"detail":"Not found."}'


def fake_request(method, url, body, headers):
    h = dict(headers.items()) if headers else {}
    calls.append((method, url, body, h))
    return answer(method, url, body, h)


L.globals().py_request = fake_request
L.globals().py_json_decode = lambda s: L.table_from(json.loads(s), recursive=True)
L.globals().py_b64 = lambda s: base64.b64encode(s.encode()).decode()
_rand_counter = [0]
def _rand_bytes(n):                        # deterministic, a different value on each call
    _rand_counter[0] += 1
    c = _rand_counter[0]
    return bytes(((c + i) % 256 for i in range(n)))
L.globals().py_rand_bytes = _rand_bytes

L.execute(r'''
drawn, store = {}, {}
local gmt = {}
gmt.__index = function(_, k) return function(_, ...) if k == 'text' then local x, y, s, o = ...; drawn[#drawn + 1] = { s = s, x = x, y = y } end end end
gg = setmetatable({}, gmt)
local function M(t)
  local out = {}
  for k, f in pairs(t) do
    if type(f) == 'function' then out[k] = function(self, ...) assert(self == out, 'method call expected for ' .. k); return f(...) end
    else out[k] = f end
  end
  return out
end
pending, inputs, input_opts = {}, {}, {}
timers, qr_calls = {}, {}
function fire_timers() local due, keep = {}, {}; for i, t in ipairs(timers) do if t.at <= fake_ms then due[#due + 1] = t.fn else keep[#keep + 1] = t end end; timers = keep; for _, f in ipairs(due) do f() end end
files, extends, saved_sizes = {}, 0, {}       -- AppFiles (API 2.18 save), budget:extend calls
fake_ms = 1000
local function font(name, lh) local f = M({ measure = function(s) return #s * 10 end }); f.name = name; f.line_height = lh; return f end
ctx = {
  invalidate = function() end, state = {}, api = { major = 2, minor = 18 },
  after = function(_, ms, fn) timers[#timers + 1] = { at = fake_ms + ms, fn = fn }; return true end,
  storage = M({ write = function(n, d) store[n] = d; return true end, read = function(n) if store[n] then return store[n] end return nil, 'not_found' end,
                   remove = function(n) store[n] = nil; return true end,
                   list = function() local t = {} for k in pairs(store) do t[#t + 1] = k end return t end }),
  fonts = { small = font('small', 20), medium = font('medium', 24), large = font('large', 30) },
  input = M({ text = function(opts, fn) inputs[#inputs + 1] = fn; input_opts[#input_opts + 1] = opts end }),
  base64 = M({ encode = function(s) return py_b64(s) end }),
  random = M({ bytes = function(n) return py_rand_bytes(n) end }),
  clock = M({ millis = function() return fake_ms end }),
  qr = M({ encode = function(t) qr_calls[#qr_calls + 1] = t; return setmetatable({}, { __index = { width = 33, height = 33, release = function() end } }) end }),
  net = M({ keep_wifi = function() end, request = function(opts, fn)
    local st, body = py_request(opts.method, opts.url, opts.body, opts.headers)
    local res = { ok = true, status = st, body = body, headers = {}, bytes = #body }
    if opts.save and st >= 200 and st < 300 then                 -- the body goes to the file, whole
      assert(opts.save.to == 'files', 'save to files expected')
      files[opts.save.name] = body; saved_sizes[#saved_sizes + 1] = #body; res.body = ''; res.saved = true
    elseif #body > 131072 then res.body = body:sub(1, 131072); res.err = 'limit_exceeded' end
    pending[#pending + 1] = function() fn(ctx, res) end
    return M({ cancel = function() end })
  end }),
  json = M({ decode = function(s) return py_json_decode(s) end }),
  budget = M({ extend = function() extends = extends + 1; return true end }),
  files = M({ path = '/AppFiles/readwise',
              exists = function(n) return files[n] ~= nil end,
              read = function(n, off, len) local s = files[n]; if not s then return nil, 'not_found' end
                                           off = off or 0; return s:sub(off + 1, len and off + len or #s) end,
              write = function(n, d) files[n] = d; return true end,
              remove = function(n) files[n] = nil; return true end,
              list = function() local t = {} for k, v in pairs(files) do t[#t + 1] = { name = k, size = #v } end return t end }),
  capabilities = { image_decode = true },
  image = M({ decode = function(b) return setmetatable({}, { __index = { width = 456, height = 304, release = function() end } }) end }),
}
function flush() for _ = 1, 50 do local p = pending; pending = {}; if #p == 0 then return end; for _, f in ipairs(p) do f() end end end
''')
SRC = os.path.join(HERE, 'index.lua').replace(os.sep, '/')
L.execute(f"dofile([[{SRC}]])")
g = L.globals()
tap = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); on_input(ctx, {type='pointer', phase='up', gesture='tap', x=x, y=y}) end")
long_press = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='up', gesture='long', x=x, y=y}) end")
key = L.eval("function(k) fake_ms = fake_ms + 300; on_input(ctx, {type='key', key=k}) end")
draw = L.eval("function() drawn = {}; on_draw(ctx, gg); return drawn end")
advance = L.eval("function(ms) fake_ms = fake_ms + ms; fire_timers() end")
def settle(limit_ms=180000):
    # virtual time, 1 s at a time, until no request is pending and no timer is due;
    # the app chains its steps through ctx:after, so one flush alone never finishes them
    for _ in range(limit_ms // 1000):
        advance(1000); g.flush()
        if len(g.pending) == 0 and len(g.timers) == 0:
            return
    raise AssertionError('did not settle: pending=%s timers=%s' % (len(g.pending), len(g.timers)))
texts = lambda: [str(v.s) for v in draw().values()]
def recs():
    return {str(r.s): (int(r.x), int(r.y)) for r in draw().values()}
def tap_label(label):
    x, y = recs()[label]
    tap(x + 5, y + 5)
TOP = 56
row_y = lambda i: TOP + 26 + i * 58 + 5
BAR = lambda i: (4 + i * 118 + 10, 20)
MENU = lambda i: (100, 100 + i * 70 + 10)
SET = lambda i: (100, TOP + 20 + i * 96 + 24 + 10)
def type_in(value):
    g.inputs[len(g.inputs)](g.ctx, value)
def writes():
    return [c for c in calls if '/api/v3/update/' in c[1]]
def page_ind():
    for x in texts():
        m = re.fullmatch(r'(\d+)/(\d+)', x)
        if m: return int(m.group(1)), int(m.group(2))
    raise AssertionError(texts())

# no token: Settings; the token typed in is saved; Back asks the tag list (Wi-Fi comes up with it)
g.on_load(g.ctx)
t = texts()
assert 'Access token (readwise.io/access_token)' in t and 'config.txt over USB.' in t, t
tap(*SET(0)); type_in('  rwTOKEN123456  ')
assert g.store['config.txt'] == 'token=rwTOKEN123456\nbridge=\nsize=default\nimages=0\nscreen=portrait\nhlsync=manual', g.store['config.txt']
assert 'rwTO...3456' in texts()
tap(*BAR(0))
assert calls[-1][:2] == ('GET', 'https://readwise.io/api/v3/tags/') and calls[-1][3]['Authorization'] == 'Token rwTOKEN123456', calls[-1]
g.flush()
t = texts()
assert all(x in t for x in ('Readwise Reader', 'Inbox', 'Later', 'Shortlist', 'Archive', 'Feed', 'Tags', 'Settings')), t
assert 'changes go straight to Readwise' in t, t

# Inbox: location=new, 12 rows (the highlight left out), site, day, progress, unseen
tap(*MENU(0)); g.flush()
assert calls[-1][1] == 'https://readwise.io/api/v3/list/?limit=12&location=new', calls[-1]
t = texts()
assert 'Story 0' in t and 'Story 11' in t and 'a highlight' not in t, t
assert 'Site 1  2026-10-28  40%  · unseen' in t, t
# Next past the last row: the next page by its cursor, appended
tap(*BAR(2)); g.flush()
assert calls[-1][1].endswith('&location=new&pageCursor=cur2'), calls[-1]
t = texts()
assert 'Story 12' in t and 'Story 19' in t and any('13-20 / 20' in x for x in t), t
tap(*BAR(1))

# preview: summary, tags, the actions
long_press(100, row_y(2))
t = texts()
assert 'Summary of story 2.' in t and 'Tags: alpha, Beta' in t, t
assert all(x in t for x in ('Prev', 'Open', 'Archive', 'Next', 'Later', 'Tags')), t
key('back')

# opening reads and keeps the position (and marks it seen)
tap(100, row_y(1)); g.flush()
assert [c[1] for c in calls[-2:]] == ['https://readwise.io/api/v3/list/?id=01doc0001&withHtmlContent=true', 'https://readwise.io/api/v3/update/01doc0001/'], calls[-2:]
now, total = page_ind()
assert total >= 4 and now == int(0.4 * total) + 1, (now, total)            # Reader's own progress
for _ in range(now - 1): key('left')
t = texts()
assert 'Site 1 Ann Writer 2026-10-28' in t and 'A heading' in t and not any('hidden' in x for x in t), t
assert [json.loads(w[2]) for w in writes()] == [{'seen': True}] and writes()[-1][1].endswith('/01doc0001/'), writes()
for _ in range(now): key('right')                                           # one page past where it opened
key('back')
assert str(g.store['pos.txt']).startswith('01doc0001 0.'), g.store['pos.txt']
pos_page = now + 1
tap(100, row_y(1)); g.flush()                                               # from the card, at the page kept
assert 'cached' in texts() and page_ind()[0] == pos_page, (page_ind(), pos_page)
key('back')

key('back'); g.flush()
assert 'changes go straight to Readwise' in texts()

# Archive from the preview: PATCHed to Reader, the preview moves on, the row goes
tap(*MENU(0)); g.flush()
long_press(100, row_y(0))
tap_label('Archive'); g.flush()
m, url, body, h = writes()[-1]
assert (m, url) == ('PATCH', 'https://readwise.io/api/v3/update/01doc0000/') and json.loads(body) == {'location': 'archive'}, writes()[-1]
assert h['Authorization'] == 'Token rwTOKEN123456' and h['Content-Type'] == 'application/json', h
assert 'Summary of story 1.' in texts(), texts()
# Later, from the second row
tap_label('Later'); g.flush()
assert json.loads(writes()[-1][2]) == {'location': 'later'} and writes()[-1][1].endswith('/01doc0001/')
assert 'Summary of story 2.' in texts()
key('back')
t = texts()
assert 'Story 0' not in t and 'Story 1' not in t and 'Story 2' in t, t

# Tags: the keyboard opens with the current tags; the answer replaces them
long_press(100, row_y(0))
tap_label('Tags')
assert g.input_opts[len(g.input_opts)].text == 'alpha, Beta', g.input_opts[len(g.input_opts)].text
type_in(' Beta, say "hi" ,new,beta,, ')
g.flush()
assert json.loads(writes()[-1][2]) == {'tags': ['Beta', 'say "hi"', 'new']}, writes()[-1][2]
t = texts()
assert 'Tags: Beta, new, say "hi"' in t and 'tags: Beta, new, say "hi"' in t, t
tap_label('Tags'); type_in('')
g.flush()
assert json.loads(writes()[-1][2]) == {'tags': []} and 'tags removed' in texts()
key('back')

# opening an unseen document marks it seen (after it loaded); the end has the actions
n = len(writes())
tap(100, row_y(1)); g.flush()
assert json.loads(writes()[-1][2]) == {'seen': True} and writes()[-1][1].endswith('/01doc0003/') and len(writes()) == n + 1, writes()[n:]
for _ in range(page_ind()[1]): key('right')
t = texts()
assert 'Source:' in t and 'Archive' in t and 'Later' in t and 'Tags' in t, t
tap_label('Archive'); g.flush()
assert json.loads(writes()[-1][2]) == {'location': 'archive'} and writes()[-1][1].endswith('/01doc0003/')
t = texts()
assert 'Story 3' not in t and 'Back' in t, t                                 # back on the list, gone
assert 'a01doc0003.txt' not in str(g.store['cache_idx.txt']) and g.store['a01doc0003.txt'] is None
# a document opened again is not marked a second time
n = len(writes())
tap(100, row_y(0)); g.flush(); key('back'); tap(100, row_y(0)); g.flush(); key('back')
assert len(writes()) == n + 1, writes()[n:]

# the archive offers Inbox and Later; Later: the moves take it off the list
key('back'); tap(*MENU(3)); g.flush()
assert calls[-1][1].endswith('location=archive')
long_press(100, row_y(0))
t = texts()
assert 'Inbox' in t and 'Later' in t and 'Archive' not in t, t
tap_label('Inbox'); g.flush()
assert json.loads(writes()[-1][2]) == {'location': 'new'}
assert 'Archived one' not in texts()

# Later offers Archive and Inbox
key('back'); tap(*MENU(1)); g.flush()
long_press(100, row_y(0))
t = texts()
assert 'Archive' in t and 'Inbox' in t and 'Later' not in t, t
key('back')

# Tags: Reader's tag list, then the documents with that tag; a move keeps it in the tag's list
key('back'); tap(*MENU(5)); g.flush()
assert calls[-1][1] == 'https://readwise.io/api/v3/tags/'
t = texts()
assert t.index('Big Ideas') < t.index('zeta'), t
tap(100, row_y(0)); g.flush()
assert calls[-1][1] == 'https://readwise.io/api/v3/list/?limit=12&tag=Big%20Ideas', calls[-1]
long_press(100, row_y(0))
assert 'Tags: Big Ideas' in texts()
tap_label('Archive'); g.flush()
t = texts()
assert 'Tagged one' in t and 'Inbox' in t and 'Archive' not in t, t        # still here, now archived
key('back')
assert g.store['l_tag_Big_20Ideas_1.txt'] is not None

# big documents (an EPUB is a whole book, a PDF too): the answer is saved to a file (it may be
# megabytes; a body is cut at 128 KB) and read in parts of about 45 KB of HTML, each ending after a
# closing tag, with \uXXXX escapes, surrogate pairs and escapes across the 32 KB reads. Next on
# the last page (or the Next part button) opens the next part from the kept file, Prev on the
# first page the end of the one before; the part is kept with the position; a missing file is
# fetched again. A PDF without text shows its summary.
para = lambda k: f'<p>Para {k}: Ünïcödé “quoted” \\ back 😀 tab\tend{k}.</p>\n'
N_PARAS = 30000
BOOK = ''.join(para(k) for k in range(N_PARAS))                         # about 2 MB as JSON
book = doc(70, title='A long book', category='epub', location='later', _html=BOOK, _ascii=True)
pdf = doc(71, title='A scanned PDF', category='pdf', location='later', _html=None, summary='What the PDF is about.')
gone = doc(72, title='Deleted meanwhile', location='later')
later.extend([book, pdf, gone])
docs.update({d['id']: d for d in (book, pdf)})                          # 72 is not in Reader any more
for k in list(g.store.keys()):
    if str(k).startswith('l_later'): g.store[k] = None
copy_text = lambda name: str(g.store[name]).split('\n', 7)[7]
copy_part = lambda name: str(g.store[name]).split('\n', 7)[5]
def paras(text):
    # the paragraphs of a part, each checked whole
    found = [int(m) for m in __import__('re').findall(r'Para (\d+): ', text)]
    for k in found:
        assert f'Para {k}: Ünïcödé “quoted” \\ back 😀 tab end{k}.' in text, (k, text[:300])
    return found
key('back'); tap(*MENU(1)); g.flush()
assert 'A long book' in texts(), texts()
before, n_calls = int(g.extends), len(calls)
tap(100, row_y(1)); g.flush()
assert calls[-1][1] == 'https://readwise.io/api/v3/update/01doc0070/' and '01doc0070&withHtmlContent=true' in calls[-2][1], calls[-2:]
assert int(g.saved_sizes[len(g.saved_sizes)]) > 1500000
assert g.files['doc_01doc0070.json'] is not None and str(g.store['books.txt']) == '01doc0070', g.store['books.txt']
assert int(g.extends) > before                                         # the long work got its time
first = paras(copy_text('a01doc0070.txt'))
assert first == list(range(len(first))) and 300 < len(first) < 900, (len(first), first[:3])
assert copy_part('a01doc0070.txt').startswith('1 ') and '\ufffd' not in copy_text('a01doc0070.txt')
assert any('part 1' in x for x in texts()), texts()
seen, part, downloads = list(first), 1, len([c for c in calls if 'withHtmlContent' in c[1]])
while True:                                             # Next past each part's last page: the next part
    now, total = page_ind()
    for _ in range(total - now): key('right')
    t = texts()
    if part == 1: assert 'Next part (2)  >' in t, t
    if 'Next part (%d)  >' % (part + 1) not in t:
        break
    key('right'); g.flush()
    part += 1
    name = f'a01doc0070p{part}.txt'
    got = paras(copy_text(name))
    assert got and got[0] == seen[-1] + 1, (part, seen[-1], got[:2])   # nothing lost, nothing twice
    seen += got
    part_first = got[0]
    assert page_ind()[0] == 1 and any(f'part {part}' in x for x in texts()), texts()
assert seen == list(range(N_PARAS)) and part > 30, (part, len(seen))
assert len([c for c in calls if 'withHtmlContent' in c[1]]) == downloads    # all from the kept file
assert copy_part(f'a01doc0070p{part}.txt') == f'{part} -'                  # the last part
# Prev on the first page of a part: the end of the part before
for _ in range(page_ind()[0] - 1): key('left')
key('left'); g.flush()
assert page_ind()[0] == page_ind()[1] and 'Next part (%d)  >' % part in texts(), texts()
key('right'); g.flush()                                                     # and on again
assert page_ind()[0] == 1 and any(f'part {part}' in x for x in texts())
key('right')
key('back')
assert str(g.store['pos.txt']).splitlines()[-1].startswith('01doc0070 0.') and str(g.store['pos.txt']).endswith(f' {part}'), g.store['pos.txt']
# opened again: the part read last, at its page
tap(100, row_y(1)); g.flush()
on_page = [int(m) for x in texts() for m in __import__('re').findall(r'^Para (\d+):', x)]
assert page_ind()[0] == 2 and on_page and min(on_page) >= part_first, (page_ind(), on_page[:3])
key('back')
# the kept file gone (and the offline copy of part 3): fetched again, the same part
g.files['doc_01doc0070.json'] = None
g.store['a01doc0070p3.txt'] = None
old3 = None
g.store['pos.txt'] = str(g.store['pos.txt']).rsplit('\n', 1)[0] + '\n01doc0070 0.0000 3'
tap(100, row_y(1)); g.flush()
assert len([c for c in calls if 'withHtmlContent' in c[1]]) == downloads + 1
got = paras(copy_text('a01doc0070p3.txt'))
assert got and any('part 3' in x for x in texts()), texts()
key('back')
tap(100, row_y(2)); g.flush()
text = copy_text('a01doc0071.txt')
assert text == 'What the PDF is about.\n\n(Readwise sends no text for this PDF. Open it in Readwise Reader.)', text
assert 'What the PDF is about.' in texts() and g.files['doc_01doc0071.json'] is None, texts()
key('back')
tap(100, row_y(3)); g.flush()
assert any('not found in Reader' in x for x in texts()) and g.store['a01doc0072.txt'] is None, texts()
key('back')
# deleting the offline copies (Settings, two taps) removes the kept files too, also a stray one
g.files['doc_01docstray.json'] = '{"a": 1}'
assert g.files['doc_01doc0070.json'] is not None
key('back'); key('back'); tap(*MENU(7))
x, y = recs()[[v for v in texts() if v.startswith('Recently opened copies')][0]]
tap(x + 5, y + 30); tap(x + 5, y + 30)
assert g.files['doc_01doc0070.json'] is None and g.files['doc_01docstray.json'] is None and str(g.store['books.txt']) == ''
assert not [k for k in g.store.keys() if str(k).startswith('a01doc') and g.store[k] is not None]
key('back'); tap(*MENU(1)); g.flush()
tap(100, row_y(1)); g.flush()                                               # opens again: fetched anew
assert g.files['doc_01doc0070.json'] is not None
key('back')
# archiving the book removes every part's offline copy and its file
long_press(100, row_y(1)); tap_label('Archive'); g.flush()
assert not [k for k in g.store.keys() if str(k).startswith('a01doc0070') and g.store[k] is not None]
assert g.files['doc_01doc0070.json'] is None and str(g.store['books.txt']) == ''
key('back')
del later[1:]
for k in list(g.store.keys()):
    if str(k).startswith('l_later'): g.store[k] = None

# errors: Reader's rate limit, a rejected token
key('back'); tap(*MENU(1)); g.flush()
state['throttle'] = True
tap(*BAR(3)); g.flush()
assert any('too many requests' in x for x in texts()), texts()
state['throttle'] = False
state['token_ok'] = False
for k in list(g.store.keys()):
    if str(k).startswith('l_'): g.store[k] = None
key('back'); tap(*MENU(4)); g.flush()
t = texts()
assert 'Could not load this list.' in t and any('token rejected (401)' in x for x in t), t
state['token_ok'] = True

# a config.txt written on Windows (CR LF) still works
g.store['config.txt'] = 'token=rwTOKEN123456\r\nhost=rss.example.workers.dev\r\nsize=default\r\n'   # an old host= line is ignored
L.execute(f"dofile([[{SRC}]])")
g = L.globals()
g.pending = L.table()
g.on_load(g.ctx); g.flush()
assert calls[-1][3]['Authorization'] == 'Token rwTOKEN123456', calls[-1]
assert 'changes go straight to Readwise' in texts() and not any('ERR' in x for x in texts())

# Settings: the token, text size, images, offline copies; no Worker fields any more
key('back'); tap(*MENU(7))
t = texts()
assert 'Access token (readwise.io/access_token)' in t and 'Text size (articles and previews)' in t, t
assert not any('Worker' in x for x in t), t
key('back')

# offline articles (tools/gamekit/offline.lua): kept, read without network, a move waits, rate limit
L.execute("""
net_down = false
local real_request = ctx.net.request
ctx.net.request = function(self, opts, fn)
  if net_down then
    local f = fn
    pending[#pending + 1] = function() f(ctx, { error = 'no_network' }) end
    return { cancel = function() end }
  end
  return real_request(self, opts, fn)
end
""")
def offline_ids(): return [ln.split('\t')[0] for ln in str(g.store['offline.txt'] or '').split('\n') if ln]
def docs_asked(since): return [c[1].split('id=')[1].split('&')[0] for c in calls[since:] if '/list/?id=' in c[1]]
assert 'Offline articles (0)' in texts(), texts()
tap(*MENU(0)); g.flush()
long_press(100, row_y(5))                                    # Story 5's preview: Offline keeps it
n = len(calls)
tap_label('Offline'); g.flush()
assert offline_ids() == ['01doc0005'] and str(g.store['o01doc0005.txt']).startswith('IPA3\nStory 5\n'), offline_ids()
assert 'Remove offline' in texts() and docs_asked(n) == ['01doc0005'], (texts(), calls[n:])
key('back'); key('back')
L.execute("net_down = true")
tap_label('Offline articles (1)')
n = len(calls)
tap(100, row_y(0)); g.flush()
assert 'offline' in texts() and any(x.startswith('Paragraph ') for x in texts()), texts()
assert not [c for c in calls[n:] if '/list/' in c[1]], calls[n:]           # (marking it seen may try, quietly)
for _ in range(80): key('right')
key('back'); g.flush()
assert str(g.store['offline.txt']).split('\t')[1] == '1', g.store['offline.txt']
long_press(100, row_y(0))
tap_label('Archive'); g.flush()                              # no network: the move waits, the copy goes
assert g.store['o01doc0005.txt'] is None and offline_ids() == [] and str(g.store['actions.txt']) == 'archive 01doc0005', g.store['actions.txt']
L.execute("net_down = false")
L.execute(f"dofile([[{SRC}]])")
g = L.globals(); g.pending = L.table(); g.on_load(g.ctx); g.flush()
n = len(calls)
assert not calls[n:]                                          # no request at start (no Wi-Fi yet)
tap(*MENU(0)); g.flush()                                     # a menu row: Wi-Fi comes up, what waited goes
assert any(c[0] == 'PATCH' and c[1].endswith('/update/01doc0005/') and '"archive"' in c[2] for c in calls[n:]), calls[n:]
assert str(g.store['actions.txt']) == ''
key('back')
# Download newest 5 from Inbox: Reader's rate limit makes it wait a minute, then it goes on
long_press(*MENU(0))
state['throttle_n'] = 1
n = len(calls)
tap_label('Download newest 5'); g.flush()
assert any('limit=5&location=new' in c[1] for c in calls[n:]), calls[n:]
settle()                       # the rate limit waits a minute, then the download runs on
assert len(offline_ids()) == 5 and 'Close' in texts() and any('5 new' in x for x in texts()), (offline_ids(), texts())
tap_label('Close')
# a tag's long press downloads from that tag; Delete all empties the list
tap(*MENU(5)); g.flush()
long_press(100, row_y(0)); n = len(calls)
tap_label('Download newest 5'); g.flush()
assert any('limit=5&tag=Big%20Ideas' in c[1] for c in calls[n:])
settle()                       # the download runs on, one timer step at a time
assert '01doc0060' in offline_ids(), calls[n:]
tap_label('Close'); key('back')
assert 'Offline articles (6)' in texts(), texts()
long_press(*MENU(6)); tap_label('Delete all (6)'); tap_label('Tap again: delete all (6)')
assert 'Offline articles (0)' in texts() and g.store['o01doc0060.txt'] is None, texts()

# landscape (API 2.18): Settings offers Screen; turning gives 800 x 480, two menu columns, 6 rows
# a list page (Reader is asked for 6), and an open article laid out again at the same place
L.execute("""
ctx.screen = { width = 480, height = 800, orientation = 'portrait' }
function ctx.screen.set_orientation(self, o)
  assert(self == ctx.screen)
  if o == 'landscape' then self.width, self.height, self.orientation = 800, 480, 'landscape'
  else self.width, self.height, self.orientation = 480, 800, 'portrait' end
  return true
end
""")
L.execute(f"dofile([[{SRC}]])")
g = L.globals()
g.pending = L.table()
g.on_load(g.ctx); g.flush()
key('back') if 'Settings' not in texts() else None
tap(*MENU(7))
assert 'Screen (turns the app)' in texts() and 'portrait   (tap to change)' in texts(), texts()
x, y = recs()['portrait   (tap to change)']
tap(x + 5, y + 5)
assert 'screen=landscape' in str(g.store['config.txt']) and int(g.ctx.screen.width) == 800
t = texts()
assert 'landscape   (tap to change)' in t and 'no Worker is needed.' not in t, t      # two columns, no note
def overflow():
    """texts that run past the right edge, or into the next column (10 px a character here)"""
    return [(str(r.s), int(r.x)) for r in draw().values() if int(r.x) + 10 * len(str(r.s)) > (400 if int(r.x) < 400 else 800) - 8]
assert not overflow(), overflow()
key('back')
# the menu in two columns: Later is the second cell of the first row
mx, my = recs()['Later']
assert mx > 400 and my < 200, (mx, my)
tap(mx + 5, my + 5); g.flush()
assert 'limit=6&location=later' in calls[-1][1], calls[-1]
key('back')
x, y = recs()['Inbox']; tap(x + 5, y + 5); g.flush()
assert calls[-1][1].startswith('https://readwise.io/api/v3/list/?limit=6&location=new'), calls[-1]
t = texts()
assert 'Story 5' in t and 'Story 6' not in t and any('1-6 / ' in v for v in t), t
assert not [(str(r.s), int(r.x)) for r in draw().values() if int(r.x) + 10 * len(str(r.s)) > 800], texts()
tap(100, TOP + 26 + 2 * 58 + 5); g.flush()                                  # row 3: an article
now, total = page_ind()
key('right'); key('right')
share = (page_ind()[0] - 1) / page_ind()[1]
# back to portrait from Settings: the article is laid out again at about the same share
key('back'); key('back'); tap_label('Settings')
x, y = recs()['landscape   (tap to change)']; tap(x + 5, y + 5)
assert int(g.ctx.screen.width) == 480 and 'screen=portrait' in str(g.store['config.txt'])
assert not any('ERR' in v for v in texts()), texts()
# a restart in landscape turns the app in on_load
g.store['config.txt'] = str(g.store['config.txt']).replace('screen=portrait', 'screen=landscape')
L.execute(f"dofile([[{SRC}]])")
g = L.globals()
g.pending = L.table()
g.on_load(g.ctx); g.flush()
assert int(g.ctx.screen.width) == 800 and not any('ERR' in v for v in texts()), texts()

# the optional AI questions (tools/gamekit/ai.lua, aiui.lua)
_sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import ai_reader_test  # noqa: E402
import textsize_reader_test  # noqa: E402
import highlights_reader_test  # noqa: E402
ai_reader_test.run(globals(), 'Inbox', 'readwise')
textsize_reader_test.run(globals(), 'Inbox', 'readwise')
highlights_reader_test.run(globals(), 'Inbox', 'readwise')
import offline_wifi_test  # noqa: E402
offline_wifi_test.run(globals(), ['Offline articles'], 'readwise', 'Inbox')

# highlights sent to Readwise: Settings (manual / automatic), the box's Send, a passage Reader
# cannot find, a changed note sent again (not deleted first), removing a sent one deletes it there
def hl_restart(extra):
    cfgl = re.sub(r'\nhlsync=[^\n]*', '', str(L.globals().store['config.txt'])) + extra
    L.globals().store['config.txt'] = cfgl
    L.execute(f"dofile([[{SRC}]])")
    L.execute('hsetup()')
    gl = L.globals()
    gl.pending = L.table()
    gl.on_load(gl.ctx)
    gl.flush()
    return gl


def hl_texts():
    return [str(v.s) for v in L.globals().hdraw().values() if v.k == 'text']


def hl_tap_label(label):
    r = {str(v.s): (int(v.x), int(v.y)) for v in L.globals().hdraw().values() if v.k == 'text'}
    assert label in r, (label, list(r))
    tap(r[label][0] + 5, r[label][1] + 5)
    g.flush()


def hl_open():
    for _ in range(4):
        key('back')
    hl_tap_label('Inbox')
    tap(100, row_y(0)); g.flush()


def hl_make(k):
    lines = sorted([(str(v.s), int(v.x), int(v.y)) for v in L.globals().hdraw().values() if v.k == 'text' and 100 < int(v.y) < 700
                    and int(v.x) <= 40 and len(str(v.s).split()) >= 4], key=lambda t: t[2])
    s, x, y = lines[2]
    ws = s.split(' ')
    i = len(' '.join(ws[:k])) + (1 if k else 0)
    x, y = x + i * 10 + len(ws[k]) * 5, y + 5
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, x, y, 'long' if ph == 'up' else None)
    g.flush()
    return x, y, ws[k]


def hl_box(x, y):
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, x, y, 'long' if ph == 'up' else None)


g = hl_restart('\nhlsync=auto')
assert 'hlsync=auto' in str(g.store['config.txt'])
hl_open()
n = len(hl_saves)
x, y, w = hl_make(1)
assert len(hl_saves) == n + 1 and hl_saves[-1]['content'] == w and hl_saves[-1]['parent_id'].startswith('01doc') \
    and hl_saves[-1]['notes'] == '', hl_saves[-1:]
assert '\t01hl' in str(g.store['highlights.txt']), g.store['highlights.txt']
hl_box(x, y)
assert 'Sent to Readwise' in hl_texts() and 'Remove highlight' in hl_texts(), hl_texts()
# a note: the highlight goes again with it, nothing deleted
c0 = len(calls)
hl_tap_label('Add note')
L.globals().hedit.on_end(None, 'Worth keeping.', 'enter'); g.flush()
assert hl_saves[-1]['notes'] == 'Worth keeping.' and hl_saves[-1]['content'] == w, hl_saves[-1]
assert not any('/delete/' in c[1] for c in calls[c0:]), calls[c0:]
hl_box(x, y)
assert 'Sent to Readwise' in hl_texts(), hl_texts()
c0 = len(calls)
hl_tap_label('Remove highlight'); hl_tap_label('Tap again: remove')
assert any(c[0] == 'DELETE' and c[1] == 'https://readwise.io/api/v3/delete/01hl%d/' % len(hl_saves) for c in calls[c0:]), calls[c0:]

# manual: nothing goes until Send in the box
g = hl_restart('\nhlsync=manual')
hl_open()
n = len(hl_saves)
x, y, w = hl_make(2)
assert len(hl_saves) == n, hl_saves[n:]
hl_box(x, y)
hl_tap_label('Send to Readwise')
assert len(hl_saves) == n + 1 and hl_saves[-1]['content'] == w

# a passage Reader cannot find: said plainly, the highlight stays (Send again in its box)
state['hl'] = 'missing'
g = hl_restart('\nhlsync=auto')
hl_open()
x, y, w = hl_make(3)
assert 'Readwise could not find the passage in the document' in hl_texts(), hl_texts()
state['hl'] = None
hl_box(x, y)
assert 'Send to Readwise' in hl_texts(), hl_texts()
key('back')

# Settings: the row and its two values
for _ in range(4):
    key('back')
hl_tap_label('Settings')
r = {str(v.s): (int(v.x), int(v.y)) for v in L.globals().hdraw().values() if v.k == 'text'}
assert any(k.startswith('Send highlights') for k in r), list(r)
val = next(k for k in r if k.startswith('automatic'))
tap(r[val][0] + 5, r[val][1] + 5)
assert 'hlsync=manual' in str(L.globals().store['config.txt']) and any(t.startswith('manual') for t in hl_texts()), hl_texts()
assert all(int(v.y) < 740 for v in L.globals().hdraw().values() if v.k == 'text' and str(v.s) == 'config.txt over USB.'), 'Settings and its note fit above the status line'
print('readwise: highlights to Readwise OK')
# --- Pair by QR code ---
PAIR_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
def pair_code(b):                       # the app's code from 4 random bytes, as in main.lua
    n = ((b[0] * 256 + b[1]) * 256 + b[2]) * 256 + b[3]
    s = ''
    for _ in range(6):
        s = PAIR_CHARS[n % 32] + s
        n //= 32
    return s

# a bridge address but no token: the Pair row appears in Settings
bridge_tokens.clear(); calls.clear()
g.store['config.txt'] = ('token=\nbridge=http://127.0.0.1:8742\nsize=default\nimages=0\nscreen=portrait\nhlsync=manual')
g.store['resume.txt'] = None
g.on_load(g.ctx); g.flush()
t = texts()
assert 'Pair by QR code (no typing)' in t, t
tap(*SET(1)); g.flush()
t = texts()
assert 'Pair by QR code' in t, t
qr = [str(v) for v in g.qr_calls.values()]
assert qr[-1].startswith('http://127.0.0.1:8742/pair?code='), qr[-1]   # earlier tests drew article QRs too
code = qr[-1].rsplit('code=', 1)[1]
assert re.fullmatch(r'[A-Z2-9]{6}', code), code
assert code == pair_code(bytes([1, 2, 3, 4])), code   # the stub's first random bytes
assert 'Code: ' + code in t, t
assert not [c for c in calls if '127.0.0.1:8742' in c[1]], calls   # nothing polled yet
# first poll: the bridge has no token yet, so it waits and polls again
advance(5000); g.flush()
assert calls[-1][:2] == ('GET', 'http://127.0.0.1:8742/pair/' + code), calls[-1]
assert 'waiting' in ' '.join(texts()).lower()
n_before = len(calls)
advance(5000); g.flush()
assert len([c for c in calls[n_before:] if '127.0.0.1:8742' in c[1]]) == 1, calls[n_before:]
# the token arrives on the bridge: it is checked with Readwise, then saved
bridge_tokens[code] = 'rwTOKEN123456'
advance(5000); g.flush()
auth = [c for c in calls if c[1] == 'https://readwise.io/api/v2/auth/']
assert len(auth) == 1 and auth[0][3]['Authorization'] == 'Token rwTOKEN123456', auth
cfg = str(g.store['config.txt'])
assert 'token=rwTOKEN123456' in cfg and 'bridge=http://127.0.0.1:8742' in cfg, cfg
assert any('Paired' in x for x in texts())
# New code starts a fresh pairing round with a different code
tap_label('New code'); g.flush()
qr2 = [str(v) for v in g.qr_calls.values()]
assert len(qr2) == len(qr) + 1 and qr2[-1] != qr[-1], qr2[-3:]
code2 = qr2[-1].rsplit('code=', 1)[1]
assert code2 == pair_code(bytes([2, 3, 4, 5])), code2
# a token Readwise rejects is not saved
bridge_tokens[code2] = 'wrongtoken'
advance(5000); g.flush()
assert any('Readwise rejected that token' in x for x in texts()), texts()
assert 'token=rwTOKEN123456' in str(g.store['config.txt']) and 'wrongtoken' not in str(g.store['config.txt']), g.store['config.txt']   # the good token stays, the bad one is not saved
# Back stops the polling: no more bridge requests after the timers fire
key('back')
assert 'Pair by QR code (no typing)' in texts()
n_before = len(calls)
advance(30000); g.flush()
assert not [c for c in calls[n_before:] if '127.0.0.1:8742' in c[1]], calls[n_before:]
# no bridge address: the Pair screen says so and polls nothing
calls.clear()
g.store['config.txt'] = 'token=\nbridge=\nsize=default\nimages=0\nscreen=portrait\nhlsync=manual'   # bridge= empty: load_cfg only sets the keys the file has
g.store['resume.txt'] = None
g.on_load(g.ctx); g.flush()
tap(*SET(1)); g.flush()
assert 'No bridge address set yet.' in texts(), texts()
assert not [c for c in calls if '127.0.0.1' in c[1]], calls
print('readwise: pair by QR code OK')
print('readwise tests passed')
