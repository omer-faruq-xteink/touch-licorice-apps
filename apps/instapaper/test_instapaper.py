"""Offline test of the API 2.9 Instapaper app under Lua 5.4 (lupa): a method-style ctx stub whose
net:request answers like the Instapaper API v2 and records every call (method, URL, body, token).

  python instapaper29/test_instapaper29.py
"""
import json, os, re
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
import subprocess as _sp, sys as _sys                          # src/ -> index.lua first
_sp.run([_sys.executable, '-I', os.path.join(HERE, 'bundle.py')], check=True, stdout=_sp.DEVNULL)
L = lua54.LuaRuntime(unpack_returned_tuples=True)

calls = []          # (method, url, body, authorization)
state = {'token_ok': True}


def bm(i, **kw):
    b = {'id': 1000 + i, 'title': f'Story {i}', 'url': f'https://www.site{i % 3}.com/post/{i}',
         'description': f'Description of story {i}.', 'time': 1761300000 + i, 'liked': False,
         'progress': {'percentage': 0, 'timestamp': 0}}
    b.update(kw)
    return b


LONG = ''.join(f'<p>Paragraph {k} with some words\n that wrap   across source lines and say a little more.</p>' for k in range(60))
ARTICLE = ('<div><h2>A heading</h2><p>It&rsquo;s &ldquo;quoted&rdquo; &amp; fine&#8230; caf&#233;&nbsp;bar.</p>'
           '<script>var hidden = 1;</script><style>p{}</style><!-- a comment -->'
           '<ul><li>first item</li><li>second item</li></ul><blockquote>A quote here.</blockquote>'
           '<p></p><h3></h3>' + LONG + '</div>')
PICS = ('<p>Before the pictures.</p>'
        '<img src="https://cdn.example.com/a.jpg" width="1200" height="800" alt="big">'
        '<img src="data:image/gif;base64,R0lG" data-src="//cdn.example.com/lazy.png">'
        '<img src="/icons/star.png" width="16" height="16">'
        '<img src="https://t.example.com/p.gif" width="1" height="1">'
        '<p>Between.</p><figure><img src="img/rel.jpg"></figure><p>After.</p>')
pages = {
    'section=home&limit=12&offset=0': {'bookmarks': [bm(i, progress={'percentage': 0.4 if i == 1 else 0},
                                                       **({'description': 'Long description. ' * 120} if i == 7 else {}))
                                                    for i in range(12)], 'total': 20},
    'section=home&limit=12&offset=12': {'bookmarks': [bm(i) for i in range(12, 20)], 'total': 20},
    'section=folder&limit=12&offset=0&folder_id=77': {'bookmarks': [bm(50, title='In a folder')], 'total': 1},
}


def fake_request(method, url, body, auth):
    calls.append((method, url, body, auth))
    if not state['token_ok']:
        return 401, json.dumps({'error': {'code': 401, 'message': 'Invalid token'}})
    if url.startswith('https://images.weserv.nl/') and 'output=json' in url:       # the original's size
        return (404, 'no') if 'lazy.png' in url else (200, '{"format":"jpeg","width":1200,"height":700}')
    if url.startswith('https://images.weserv.nl/'):
        return (404, 'no') if 'lazy.png' in url else (200, b'\xff\xd8' + b'x' * 50)
    path = url.split('/api/2', 1)[1]
    if path == '/folders':
        return 200, json.dumps({'folders': [{'id': 77, 'title': 'Tech'}]})
    if path.startswith('/bookmarks?'):
        q = path.split('?', 1)[1]
        return (200, json.dumps(pages[q])) if q in pages else (404, '{"error":{"message":"no page"}}')
    if path.endswith('/%d/parse' % state.get('parse400', -1)):
        return 400, json.dumps({'error': {'code': 400, 'message': 'parsed content unavailable'}})
    if path.endswith('/%d/parse' % state.get('parse402', -1)):
        return 402, json.dumps({'error': {'code': 402, 'message': 'Payment required'}})
    if path.endswith('/1006/parse'):
        return 200, json.dumps({'content': {'body': PICS}, 'metadata': {}})
    if path.endswith('/1005/parse'):                    # longer than the app keeps
        return 200, json.dumps({'content': {'body': '<p>' + 'çağ öğün ' * 6000 + '</p>'}, 'metadata': {}})
    if path.endswith('/parse'):
        return 200, json.dumps({'content': {'body': ARTICLE, 'direction': 'ltr'}, 'metadata': {'title': 'Parsed', 'author': {'name': 'Ann Writer'}}})
    if method == 'POST' and path.endswith('/highlights'):
        if state.get('hl') == 'limit':
            return 403, json.dumps({'error': {'code': 403, 'message': 'Non-subscribers are limited to 5 highlights per month'}})
        return 200, json.dumps({'id': 501, 'bookmark_id': 1000, 'text': 'x', 'position': 0, 'time': 1})
    if method == 'DELETE' and path.startswith('/highlights/'):
        return 200, ''
    if method == 'POST':
        return 200, '{}'
    return 404, '{}'


L.globals().py_request = fake_request
L.globals().py_json_decode = lambda s: L.table_from(json.loads(s), recursive=True)

L.execute(r'''
drawn, store = {}, {}
local gmt = {}
images_drawn = 0
img_calls = {}
gmt.__index = function(_, k) return function(_, ...) if k == 'image' then images_drawn = images_drawn + 1; local _im, ix, iy = ...; img_calls[#img_calls + 1] = { x = ix, y = iy } end if k == 'text' then local x, y, s, o = ...; drawn[#drawn + 1] = { s = s, x = x, y = y } end end end
gg = setmetatable({}, gmt)
local function M(t)
  local out = {}
  for k, f in pairs(t) do
    if type(f) == 'function' then out[k] = function(self, ...) assert(self == out, 'method call expected for ' .. k); return f(...) end
    else out[k] = f end
  end
  return out
end
pending, inputs = {}, {}
fake_ms = 1000
local function font(name, lh) local f = M({ measure = function(s) return #s * 10 end }); f.name = name; f.line_height = lh; return f end
ctx = {
  invalidate = function() end, state = {},
  storage = M({ write = function(n, d) store[n] = d; return true end, read = function(n) if store[n] then return store[n] end return nil, 'not_found' end,
                   remove = function(n) store[n] = nil; return true end,
                   list = function() local t = {} for k in pairs(store) do t[#t + 1] = k end return t end }),
  fonts = { small = font('small', 20), medium = font('medium', 24), large = font('large', 30) },
  input = M({ text = function(opts, fn) inputs[#inputs + 1] = fn end }),
  clock = M({ millis = function() return fake_ms end, epoch = function() return 1761400000 end, now = function() return { epoch_sec = 1761400000 } end }),
  qr = M({ encode = function(t) return setmetatable({}, { __index = { width = 33, height = 33, release = function() end } }) end }),
  net = M({ keep_wifi = function() end, request = function(opts, fn)
    local st, body = py_request(opts.method, opts.url, opts.body, opts.headers and opts.headers['Authorization'])
    pending[#pending + 1] = function() fn(ctx, { status = st, body = body, headers = {} }) end
    return M({ cancel = function() end })
  end }),
  json = M({ decode = function(s) return py_json_decode(s) end }),
  budget = M({ extend = function() extends = (extends or 0) + 1; return true end }),   -- counted: long work asks for time
  capabilities = { image_decode = true },
  image = M({ decode = function(b) decoded = (decoded or 0) + 1; return setmetatable({}, { __index = { width = 456, height = 304, release = function() end } }) end }),
}
function flush() for _ = 1, 50 do local p = pending; pending = {}; if #p == 0 then return end; for _, f in ipairs(p) do f() end end end
''')
L.execute(f"dofile([[{os.path.join(HERE, 'index.lua').replace(os.sep, '/')}]])")
g = L.globals()
tap = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); on_input(ctx, {type='pointer', phase='up', gesture='tap', x=x, y=y}) end")
long_press = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='up', gesture='long', x=x, y=y}) end")
key = L.eval("function(k) fake_ms = fake_ms + 300; on_input(ctx, {type='key', key=k}) end")
draw = L.eval("function() drawn = {}; on_draw(ctx, gg); return drawn end")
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

# no token -> settings; the token typed in the firmware keyboard is saved
g.on_load(g.ctx)
t = texts()
assert 'Access token (instapaper.com/developers)' in t and 'on the SD card over USB.' in t, t
# a copy from the store has a store-issued app_id: the note names its own folder
L.execute("ctx.files = ctx.files or {}; old_fpath = ctx.files.path; ctx.files.path = '/AppFiles/u-85cf001e'")
assert 'token=... in XTApps/u-85cf001e/files/config.txt' in texts(), texts()
L.execute("ctx.files.path = old_fpath")
tap(100, TOP + 20 + 24 + 10)
g.inputs[1](g.ctx, '  tok123456789  ')
g.inputs = L.table()
assert g.store['config.txt'] == 'token=tok123456789\nsize=default\nimages=0\nscreen=portrait\nhlsync=manual', g.store['config.txt']
assert 'tok1...6789' in texts()
tap(*BAR(0))                                             # Back: the token was typed in, so it is tried at once
assert calls[-1][:2] == ('GET', 'https://www.instapaper.com/api/2/folders') and calls[-1][3] == 'Bearer tok123456789', calls[-1]
g.flush()
t = texts()
assert 'Instapaper' in t and 'Archive' in t and 'Folders' in t and 'signed in with an access token' in t, t

# Unread: section=home, 12 rows with site, day saved and progress
tap(*MENU(0)); g.flush()
assert calls[-1][1].endswith('/bookmarks?section=home&limit=12&offset=0'), calls[-1]
t = texts()
assert 'Story 0' in t and 'Story 11' in t, t
assert any(x.startswith('site1.com  2025-10-24  40%') for x in t), t       # 1761300001 s = 2025-10-24
# Next past the last row: offset 12 is appended
tap(*BAR(2)); g.flush()
assert calls[-1][1].endswith('offset=12'), calls[-1]
t = texts()
assert 'Story 12' in t and 'Story 19' in t and any('13-20 / 20' in x for x in t), t
tap(*BAR(1))                                             # back to the first screen

# long press: the description, and Prev / Open / Archive / Next
long_press(100, row_y(2))
t = texts()
assert 'Description of story 2.' in t and 'Archive' in t and 'Open' in t and 'Close' not in t, t
assert 'Back' not in t and 'Reload' not in t and not any(x.startswith('Unread  ') for x in t), t   # bar hidden
open_y = recs()['Open'][1]
key('back')
long_press(100, row_y(7))                                 # a very long description: same box, cut with "…"
t = texts()
assert recs()['Open'][1] == open_y and any(x.endswith(' …') for x in t), t
key('back')
assert 'Story 0' in texts()

# open the article with 40 % progress: HTML turned into styled text, resumed mid-article
n = len(calls)
tap(100, row_y(1)); g.flush()
assert calls[-1][1].endswith('/bookmarks/1001/parse') and len(calls) == n + 1, calls[n:]
import re
def page_ind():
    for x in texts():
        m = re.fullmatch(r'(\d+)/(\d+)', x)
        if m: return int(m.group(1)), int(m.group(2))
    raise AssertionError(texts())
page_now, pages_total = page_ind()
assert pages_total >= 4, pages_total
assert page_now == int(0.4 * pages_total) + 1, (page_now, pages_total)
BAR_LABELS = {'Back', 'Prev', 'Next'}
def article_lines():
    for _ in range(pages_total): key('left')
    out = []
    for k in range(pages_total):
        out += [x for x in texts() if x not in BAR_LABELS and not re.fullmatch(r'\d+/\d+', x)]
        if k < pages_total - 1: key('right')
    return out
lines = article_lines()
text = chr(10).join(lines)
assert 'A heading' in lines and 'site1.com Ann Writer 2025-10-24' in lines, lines[:8]
assert '• first item' in lines and '• second item' in lines, lines[:20]
assert 'It’s “quoted” & fine… café bar.' in lines, lines[:20]
assert 'hidden' not in text and 'p{}' not in text and 'comment' not in text and 'A quote here.' in lines
assert 'Paragraph 3 with some words that wrap across source' in text.replace(chr(10), ' '), 'source line breaks must be spaces'
assert '#' not in text
# Back after paging on (now on the last page): the progress goes to Instapaper
key('back'); g.flush()
m, url, body, auth = calls[-1]
assert m == 'POST' and url.endswith('/bookmarks/1001') and '"percentage":' in body and '"timestamp":1761400000' in body, calls[-1]
p_sent = json.loads(body)['progress']['percentage']
assert 0.4 < p_sent <= 1, p_sent
# opened again: from the cache, no request; Back without paging sends nothing
n = len(calls)
tap(100, row_y(1)); g.flush()
assert len(calls) == n and 'cached' in texts(), calls[n:]
key('back'); g.flush()
assert len(calls) == n

# the end of the article: Source QR, then Star and Archive
tap(100, row_y(3)); g.flush()
for _ in range(page_ind()[1]): key('right')
t = texts()
assert 'Source:' in t and 'Archive' in t and 'Star' in t, t
tap_label('Star'); g.flush()
assert calls[-1][0] == 'POST' and calls[-1][1].endswith('/bookmarks/1003/like'), calls[-1]
assert 'Starred' in texts()
tap_label('Archive'); g.flush()
assert any(c[0] == 'POST' and c[1].endswith('/bookmarks/1003/move') and c[2] == '{"section":"archive"}' for c in calls[-2:]), calls[-2:]
t = texts()
assert 'Story 3' not in t and 'Story 4' in t and 'Back' in t, t                          # back on the list, gone
assert not any(c[1].endswith('/bookmarks/1003') for c in calls[-2:]), 'archived: no progress to send'
assert g.store['a1003.txt'] is None and 'a1003.txt' not in str(g.store['cache_idx.txt']), 'archived: its offline copy goes'
assert 'a1001.txt' in str(g.store['cache_idx.txt']) and g.store['a1001.txt'] is not None

# archive from the preview: it moves on to the next story, the archived one leaves the list
long_press(100, row_y(0))
assert 'Description of story 0.' in texts()
tap_label('Archive'); g.flush()
assert calls[-1][1].endswith('/bookmarks/1000/move'), calls[-1]
assert 'Description of story 1.' in texts(), texts()
key('back')
assert 'Story 0' not in texts() and 'Story 1' in texts()

# folders: the list of folders, then a folder's bookmarks
key('back')
tap(*MENU(3)); g.flush()
assert calls[-1][1].endswith('/folders') and 'Tech' in texts(), texts()
tap(100, row_y(0)); g.flush()
assert calls[-1][1].endswith('/bookmarks?section=folder&limit=12&offset=0&folder_id=77'), calls[-1]
assert 'In a folder' in texts()

# a wrong token: the list says why
state['token_ok'] = False
tap(*BAR(3)); g.flush()
t = texts()
assert 'In a folder' in t and any(x.startswith('offline: token rejected (401)') for x in t), t   # the saved copy
for k in list(g.store.keys()):
    if str(k).startswith('l_'): g.store[k] = None
tap(*BAR(3)); g.flush()
t = texts()
assert 'In a folder' in t and 'token rejected (401): see Settings' in t, t     # rows stay, the status says why
# a list never loaded and nothing saved: the screen says why
key('back'); tap(*MENU(1)); g.flush()
t = texts()
assert 'Could not load this list.' in t and any('token rejected (401)' in x for x in t), t
state['token_ok'] = True

# a config.txt written on Windows (CR LF) still gives the right token
g.store['config.txt'] = 'token=winTOKEN\r\nsize=large\r\n'
L.execute(f"dofile([[{os.path.join(HERE, 'index.lua').replace(os.sep, '/')}]])")
g = L.globals()
g.pending = L.table()
g.on_load(g.ctx)
n = len(calls)
tap(*MENU(0))                                            # a menu row brings Wi-Fi up: the token goes along
assert calls[n:] and all(c[3] == 'Bearer winTOKEN' for c in calls[n:]), calls[n:]
g.flush(); key('back')
assert not any('ERR' in x for x in texts())
# a very long article is cut at a word, never inside a UTF-8 character, and ends with an ellipsis
state['token_ok'] = True
for k in list(g.store.keys()):
    if str(k).startswith('l_'): g.store[k] = None
g.on_load(g.ctx); g.flush()
tap(*MENU(0)); g.flush()
tap(100, row_y(5)); g.flush()
total = page_ind()[1]
for _ in range(total): key('right')
body_lines = [x for x in texts() if x not in BAR_LABELS and not re.fullmatch(r'[0-9]+/[0-9]+', x)]
key('left')                                              # the text ends on the page before the source
body_lines = [x for x in texts() if x not in BAR_LABELS and not re.fullmatch(r'[0-9]+/[0-9]+', x)] + body_lines
last = [x for x in body_lines if 'ğ' in x or '…' in x][-1]
assert last.endswith('…') and 'ğ' in last, last
last.encode('utf-8')
# pictures: off by default (no markers, no resizer requests); on, they load for the page on screen
state['token_ok'] = True
n = len(calls)
key('back'); tap(100, row_y(6)); g.flush()
assert not any('weserv' in c[1] for c in calls[n:]), calls[n:]
assert 'Before the pictures.' in texts() and not any('[[img' in x for x in texts()), texts()
key('back'); key('back')
tap(*MENU(5))                                            # Settings -> Images in articles
tap(100, TOP + 20 + 2 * 96 + 24 + 10)
assert g.store['config.txt'].endswith('images=tap\nscreen=portrait\nhlsync=manual'), g.store['config.txt']
assert 'on tap' in texts(), texts()
# Images: on tap - no picture loads until it is tapped; the tap loads that one and does not turn the page
tap(*BAR(0)); g.flush()
tap(*MENU(0)); g.flush()
n = len(calls)
tap(100, row_y(6)); g.flush()
for _ in range(page_ind()[0]):
    key('left')
for _ in range(page_ind()[1]):
    if 'Tap to load the image' in texts():
        break
    key('right'); g.flush()
assert 'Tap to load the image' in texts() and not any('weserv' in c[1] for c in calls[n:]), (texts(), calls[n:])
x, y = recs()['Tap to load the image']
p0 = page_ind()[0]
tap(x + 5, y + 5); g.flush()
assert len([c for c in calls[n:] if 'weserv' in c[1]]) == 1 and page_ind()[0] == p0, (page_ind(), [c[1] for c in calls[n:]])
key('back'); key('back')
tap(*MENU(5))
tap(100, TOP + 20 + 2 * 96 + 24 + 10)
assert g.store['config.txt'].endswith('images=1\nscreen=portrait\nhlsync=manual'), g.store['config.txt']
assert 'automatic' in texts(), texts()
tap(*BAR(0)); g.flush()
tap(*MENU(0)); g.flush()
n = len(calls)
tap(100, row_y(6)); g.flush()
seen_image_text = False
for _ in range(page_ind()[1]):                         # pictures load page by page
    seen_image_text = seen_image_text or '[image]' in texts()
    key('right'); g.flush()
pics = [c[1] for c in calls[n:] if 'weserv' in c[1]]
assert len(pics) == 3, pics                               # big, lazy, relative; no icon, no pixel
assert pics[0] == ('https://images.weserv.nl/?url=https%3A%2F%2Fcdn.example.com%2Fa.jpg&w=456&h=304'
                   '&fit=contain&cbg=white&output=jpg&q=70&filt=greyscale'), pics[0]
assert 'url=https%3A%2F%2Fcdn.example.com%2Flazy.png&w=456&h=342' in pics[1], pics[1]
assert 'url=https%3A%2F%2Fwww.site0.com%2Fpost%2Fimg%2Frel.jpg' in pics[2], pics[2]
assert not any('star.png' in c[1] or 'p.gif' in c[1] for c in calls[n:])
assert seen_image_text, 'the lazy picture failed: [image] in its place'
assert g.images_drawn >= 1
# opened again: from the cache with its pictures
n = len(calls)
key('back'); tap(100, row_y(6)); g.flush()
for _ in range(4): key('left'); g.flush()
assert not any('/parse' in c[1] for c in calls[n:]) and any('weserv' in c[1] for c in calls[n:]), calls[n:]
assert 'Before the pictures.' in texts()
# a long press on a picture: on the whole screen (tools/gamekit/imgview.lua), a double tap zooms,
# Back goes from the zoomed part to the whole picture, then to the article
L.execute('img_calls = {}')
texts()
ix, iy = int(g.img_calls[1].x), int(g.img_calls[1].y)
n = len(calls)
long_press(ix + 20, iy + 20)
assert calls[n][1] == 'https://images.weserv.nl/?url=https%3A%2F%2Fcdn.example.com%2Fa.jpg&output=json', calls[n:]
g.flush()
assert '&w=720&h=480&fit=inside&ro=90&' in calls[-1][1], calls[-1][1]
t = texts()
assert any(x.startswith('Image 1 of ') and x.endswith('(turned)') for x in t) and 'Before the pictures.' not in t, t
L.eval("function(x, y) on_input(ctx, {type='pointer', phase='up', gesture='double_tap', x=x, y=y}) end")(240, 400)
assert '&precrop&' in calls[-1][1], calls[-1][1]
t = texts()
assert not any('ERR' in x for x in t) and 'Loading...' in t, t
g.flush()
assert any(x.endswith('2x') for x in texts())
key('back')
t = texts()
assert not any(x.endswith('2x') for x in t) and any(x.startswith('Image 1 of ') for x in t), t
key('back')
assert 'Before the pictures.' in texts()
# progress that could not be sent waits on the card and goes out at the next start
def restart():
    L.execute(f"dofile([[{os.path.join(HERE, 'index.lua').replace(os.sep, '/')}]])")
    gl = L.globals()
    gl.pending = L.table()
    gl.on_load(gl.ctx)
    return gl

state['token_ok'] = True
g.store['progress.txt'] = None
g = restart(); g.flush()
key('back')                                                  # out of whatever screen we were on
tap(*MENU(0)); g.flush()
tap(100, row_y(2)); g.flush()                                # Story 2, from the start
key('right'); key('right')
n = len(calls)
L.execute("on_leave()")                                      # the app is left from inside the article
assert len(calls) == n, calls[n:]                            # nothing sent on the way out
saved = str(g.store['progress.txt'])
assert saved.startswith('1002 0.') and saved.endswith(' 1761400000'), saved
L.execute("ctx.clock = nil")                                 # a later start: the old timestamp must stay
g = restart()
n = len(calls)
g.flush()
assert len(calls) == n, calls[n:]                            # no request at start: no Wi-Fi yet
tap(*MENU(0))
assert calls[n][1].endswith('/folders'), calls[n:]           # a menu row: Wi-Fi comes up with the folder request ...
g.flush()
posts = [c for c in calls[n:] if c[0] == 'POST']             # ... and the kept progress goes once it answers
assert posts, calls[n:]
m, url, body, _ = posts[0]
assert m == 'POST' and url.endswith('/bookmarks/1002') and '"timestamp":1761400000' in body, posts[0]
key('back')
assert '"percentage":' + saved.split()[1] in body, (body, saved)
assert str(g.store['progress.txt']) == '', g.store['progress.txt']          # sent: nothing left
L.execute("ctx.clock = { millis = function() return fake_ms end, epoch = function() return 1761400000 end, now = function() return { epoch_sec = 1761400000 } end }")
L.execute("for k, f in pairs(ctx.clock) do local fn = f; ctx.clock[k] = function(self, ...) return fn(...) end end")

# a request that fails on Back keeps the position for the next start
tap(*MENU(0)); g.flush()
tap(100, row_y(3)); g.flush()
key('right')
state['token_ok'] = False
key('back'); g.flush()
assert str(g.store['progress.txt']).startswith('1003 '), g.store['progress.txt']
assert 'progress kept, sent next time' in texts(), texts()
state['token_ok'] = True
g = restart(); g.flush()
n = len(calls)
tap(*MENU(0)); g.flush()
assert any(c[0] == 'POST' and c[1].endswith('/bookmarks/1003') for c in calls[n:]), calls[n:]
key('back')
assert str(g.store['progress.txt']) == ''

# offline copies: the latest 100 stay; Settings deletes them all after a second tap
g.store['cache_idx.txt'] = '\n'.join('a%d.txt' % (5000 + i) for i in range(100))
for i in range(100): g.store['a%d.txt' % (5000 + i)] = 'old'
g = restart(); g.flush()
key('back')
tap(*MENU(0)); g.flush()
tap(100, row_y(1)); g.flush()
idx = str(g.store['cache_idx.txt']).split('\n')
assert len(idx) == 100 and idx[-1].startswith('a1001') and 'a5000.txt' not in idx and g.store['a5000.txt'] is None, idx[:2]
assert g.store['a5001.txt'] == 'old'
key('back'); key('back')
tap(*MENU(5))
assert 'Recently opened copies (the latest 100 stay)' in texts(), texts()
row = TOP + 20 + 3 * 96 + 24 + 10
assert any(x.startswith('100 ') for x in texts()), texts()
tap(100, row)
assert 'Tap again to delete 100' in texts() and g.store['a5001.txt'] == 'old'
tap(100, row)
assert any(x.startswith('0 ') for x in texts()) and 'offline copies deleted' in texts(), texts()
assert g.store['a5001.txt'] is None and str(g.store['cache_idx.txt']) == ''
assert g.store['config.txt'] is not None and g.store['progress.txt'] is not None

# offline articles: kept on the card apart from the recently opened copies, read without network
L.execute("""
net_down, net_fail_n = false, 0
local real_request = ctx.net.request
ctx.net.request = function(self, opts, fn)
  local hit = net_fail_n > 0
  if hit then net_fail_n = net_fail_n - 1 end
  if net_down or hit then
    local f = fn
    pending[#pending + 1] = function() f(ctx, { error = 'no_network' }) end
    return { cancel = function() end }
  end
  return real_request(self, opts, fn)
end
function step1() local p = pending; pending = {}; for _, f in ipairs(p) do f() end end
""")
pages['section=home&limit=5&offset=0'] = {'bookmarks': [bm(i) for i in range(5)], 'total': 20}
pages['section=folder&limit=5&offset=0&folder_id=77'] = {'bookmarks': [bm(50, title='In a folder')], 'total': 1}
def parses(since):
    return [c[1].split('/bookmarks/')[1].split('/')[0] for c in calls[since:] if c[1].endswith('/parse')]
def offline_ids():
    return [ln.split('\t')[0] for ln in str(g.store['offline.txt'] or '').split('\n') if ln]
g = restart(); g.flush()
key('back')
assert 'Offline articles (0)' in texts(), texts()
tap(*MENU(0)); g.flush()
long_press(100, row_y(1))                                    # Story 1's preview: Offline keeps it
assert 'Offline' in texts(), texts()
n = len(calls)
tap_label('Offline'); g.flush()
assert parses(n) == ['1001'] and str(g.store['o1001.txt']).startswith('IPA2\nStory 1\n'), calls[n:]
assert offline_ids() == ['1001'] and 'Remove offline' in texts() and 'saved offline' in texts(), texts()
key('back'); key('back')
assert 'Offline articles (1)' in texts(), texts()
n = len(calls)
L.execute("net_down = true")
tap_label('Offline articles (1)')                            # the list and the article need no network
assert 'Story 1' in texts() and len(calls) == n, texts()
tap(100, row_y(0)); g.flush()
assert len(calls) == n and 'offline' in texts() and any(x.startswith('Paragraph ') for x in texts()), texts()
for _ in range(80): key('right')
key('back'); g.flush()                                       # progress fails: kept for later, and in the index
assert str(g.store['offline.txt']).split('\n')[0].split('\t')[1] == '1', g.store['offline.txt']
assert str(g.store['progress.txt']).startswith('1001 1'), g.store['progress.txt']
long_press(100, row_y(0))
tap_label('Archive'); g.flush()                              # no network: queued, the copy goes at once
assert g.store['o1001.txt'] is None and offline_ids() == [] and str(g.store['actions.txt']) == 'archive 1001', g.store['actions.txt']
assert 'Story 1' not in texts()
L.execute("net_down = false")
g = restart(); g.flush()
n = len(calls)
tap(*MENU(0)); g.flush()                                     # Wi-Fi comes up: what waited goes
assert any(c[0] == 'POST' and c[1].endswith('/bookmarks/1001/move') for c in calls[n:]), calls[n:]
assert str(g.store['actions.txt']) == '', g.store['actions.txt']
key('back')
tap(*MENU(0)); g.flush()
long_press(100, row_y(2)); tap_label('Offline'); g.flush()  # Story 2 kept
key('back'); key('back')
tap_label('Offline articles (1)')
long_press(100, row_y(0))
n = len(calls)
tap_label('Archive'); g.flush()                              # in the offline articles: no request, it waits
assert len(calls) == n and str(g.store['actions.txt']) == 'archive 1002' and offline_ids() == [], (calls[n:], g.store['actions.txt'])
assert 'archive waits for Wi-Fi' in texts(), texts()
key('back'); key('back')
tap(*MENU(0)); g.flush()                                     # the network answers again: what waited goes
assert any(c[0] == 'POST' and c[1].endswith('/bookmarks/1002/move') for c in calls[n:]), calls[n:]
assert str(g.store['actions.txt'] or '') == '', g.store['actions.txt']
key('back')
# Download newest 5 from Unread's long press: only the missing ones are fetched
long_press(*MENU(0))
assert 'Download newest 5' in texts() and 'Download newest 20' in texts(), texts()
n = len(calls)
copied = [i for i in ('1000', '1001', '1002', '1003', '1004') if g.store['a%si.txt' % i] is not None or g.store['a%s.txt' % i] is not None]   # recently opened: no request
tap_label('Download newest 5'); g.flush()
assert any('section=home&limit=5&offset=0' in c[1] for c in calls[n:]), calls[n:]
assert parses(n) == [i for i in ('1000', '1001', '1002', '1003', '1004') if i not in copied] and len(offline_ids()) == 5, (parses(n), copied)
t = texts()
assert 'Close' in t and any('5 new' in x for x in t), t
tap_label('Close')
assert 'Offline articles (5)' in texts(), texts()
# Delete read / Delete all from the Offline row's long press, each after a second tap
g.store['offline.txt'] = str(g.store['offline.txt']).replace('1003\t0', '1003\t0.97')
g = restart(); g.flush(); key('back')
long_press(*MENU(4))
tap_label('Delete read (1)')
assert 'Tap again: delete read (1)' in texts() and len(offline_ids()) == 5, texts()
tap_label('Tap again: delete read (1)')
assert 'Offline articles (4)' in texts() and '1003' not in offline_ids() and g.store['o1003.txt'] is None, texts()
long_press(*MENU(4)); tap_label('Delete all (4)'); tap_label('Tap again: delete all (4)')
assert 'Offline articles (0)' in texts() and g.store['o1000.txt'] is None, texts()
# a network hiccup: the article is tried once more, then skipped, and the download goes on
for k in ('a1000.txt', 'a1000i.txt'): g.store[k] = None
long_press(*MENU(0)); n = len(calls); tap_label('Download newest 5')
L.execute("net_fail_n = 2")                                  # the list answers; 1000 fails, and again
g.step1(); g.flush()
assert '1000' not in offline_ids() and len(offline_ids()) == 4, (parses(n), offline_ids())   # (failed ones never reach the fake)
t = texts()
assert any('4 new' in x for x in t) and '1 could not be saved (no connection).' in t and 'Close' in t, t
tap_label('Close')
long_press(*MENU(4)); tap_label('Delete all (4)'); tap_label('Tap again: delete all (4)')
# an article Instapaper cannot parse (HTTP 400) is skipped at once; the rest are saved
state['parse400'] = 1001
long_press(*MENU(0)); n = len(calls); tap_label('Download newest 5'); g.flush()
assert parses(n).count('1001') == 1 and '1001' not in offline_ids() and len(offline_ids()) == 4, (parses(n), offline_ids())
t = texts()
assert any('4 new' in x for x in t) and '1 could not be saved; the last one:' in t and any(x.startswith('HTTP 400 parsed content') for x in t), t
tap_label('Close'); state['parse400'] = -1
long_press(*MENU(4)); tap_label('Delete all (4)'); tap_label('Tap again: delete all (4)')
# a 402 stops the download and says so
state['parse402'] = 1001
long_press(*MENU(0)); n = len(calls); tap_label('Download newest 5'); g.flush()
assert parses(n) == ['1000', '1001'] and any('402' in x for x in texts()), (parses(n), texts())
tap_label('Close'); state['parse402'] = -1
# Stop: nothing more is asked after the article in flight
long_press(*MENU(0)); n = len(calls); tap_label('Download newest 5')
g.step1()                                                    # the list answers; the first missing article is asked
tap_label('Stop'); g.flush()
assert parses(n) == ['1001'], parses(n)
assert 'Close' in texts()
tap_label('Close')
# a folder's long press downloads from that folder
tap(*MENU(3)); g.flush()
long_press(100, row_y(0)); n = len(calls)
tap_label('Download newest 5'); g.flush()
assert any('folder_id=77' in c[1] and 'limit=5' in c[1] for c in calls[n:]) and parses(n) == ['1050'], calls[n:]
tap_label('Close'); key('back')
assert 'Offline articles (3)' in texts(), texts()
long_press(*MENU(4)); tap_label('Delete all (3)'); tap_label('Tap again: delete all (3)')   # the tests below start clean
assert 'Offline articles (0)' in texts() and '3 offline articles deleted' in texts(), texts()
# Images automatic: still on tap in the offline articles (no picture brings Wi-Fi up unasked)
assert 'images=1' in str(g.store['config.txt']), g.store['config.txt']
tap(*MENU(0)); g.flush()
long_press(100, row_y(6)); tap_label('Offline'); g.flush()
key('back'); key('back')
tap_label('Offline articles (1)'); g.flush()
n = len(calls)
tap(100, row_y(0)); g.flush()
for _ in range(page_ind()[0]):
    key('left')
seen = False
for _ in range(page_ind()[1]):
    seen = seen or 'Tap to load the image' in texts()
    key('right'); g.flush()
assert seen and not any('weserv' in c[1] for c in calls[n:]), [c[1] for c in calls[n:]]
key('back'); key('back')
long_press(*MENU(4)); tap_label('Delete all (1)'); tap_label('Tap again: delete all (1)')
g.store['offline.txt'] = '\n'.join('%d\t0\t0\t\t\t\tKept %d\t' % (9000 + i, i) for i in range(200))   # full: 200
g = restart(); g.flush(); key('back')
tap(*MENU(0)); g.flush()
long_press(100, row_y(4)); n = len(calls); tap_label('Offline'); g.flush()
assert parses(n) == [] and 'offline: offline list is full (200)' in texts(), texts()
key('back'); key('back')
long_press(*MENU(4)); tap_label('Delete all (200)'); tap_label('Tap again: delete all (200)')
assert 'Offline articles (0)' in texts(), texts()

# landscape (API 2.18): Settings offers Screen; turning gives 800 x 480, two menu columns, 6 rows
# a list page (the server is asked for 6), nothing past the edges, and back to portrait
L.execute("""
ctx.screen = { width = 480, height = 800, orientation = 'portrait' }
function ctx.screen.set_orientation(self, o)
  if o == 'landscape' then self.width, self.height, self.orientation = 800, 480, 'landscape'
  else self.width, self.height, self.orientation = 480, 800, 'portrait' end
  return true
end
""")
g = restart(); g.flush()
def overflow():
    """texts that run past the right edge, or into the next column (10 px a character here)"""
    return [(str(r.s), int(r.x)) for r in draw().values() if int(r.x) + 10 * len(str(r.s)) > (400 if int(r.x) < 400 else 800) - 8]
if 'Settings' in texts(): tap_label('Settings')
assert 'Screen (turns the app)' in texts(), texts()
x, y = recs()['portrait   (tap to change)']; tap(x + 5, y + 5)
assert 'screen=landscape' in str(g.store['config.txt']) and int(g.ctx.screen.width) == 800
assert 'landscape   (tap to change)' in texts() and not overflow(), overflow()
key('back')
cells = [(str(r.s), int(r.x), int(r.y)) for r in draw().values() if 100 <= int(r.y) < 200]
assert any(x > 400 for _s, x, _y in cells) and any(x < 400 for _s, x, _y in cells), cells     # two columns
first = min(((y, x, s) for s, x, y in cells))[2]
n = len(calls)
tap_label(first); g.flush()
asked = [c[1] for c in calls[n:]]
assert any('limit=6' in u for u in asked), asked
assert not [(str(r.s), int(r.x)) for r in draw().values() if int(r.x) + 10 * len(str(r.s)) > 800], texts()
key('back'); tap_label('Settings')
x, y = recs()['landscape   (tap to change)']; tap(x + 5, y + 5)
assert int(g.ctx.screen.width) == 480 and 'screen=portrait' in str(g.store['config.txt'])
g.store['config.txt'] = str(g.store['config.txt']).replace('screen=portrait', 'screen=landscape')
g = restart(); g.flush()
assert int(g.ctx.screen.width) == 800 and not any('ERR' in v for v in texts()), texts()

# the optional AI questions (tools/gamekit/ai.lua, aiui.lua)
_sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import ai_reader_test  # noqa: E402
import textsize_reader_test  # noqa: E402
import highlights_reader_test  # noqa: E402
ai_reader_test.run(globals(), 'Unread', 'instapaper')
textsize_reader_test.run(globals(), 'Unread', 'instapaper')
highlights_reader_test.run(globals(), 'Unread', 'instapaper')
import offline_wifi_test  # noqa: E402
offline_wifi_test.run(globals(), ['Offline articles'], 'instapaper', 'Unread')

# highlights sent to Instapaper: Settings (manual / automatic), the box's Send, the monthly limit,
# removing a sent one deletes it there too
def hl_restart(extra):
    cfgl = re.sub(r'\nhlsync=[^\n]*', '', str(L.globals().store['config.txt'])) + extra
    L.globals().store['config.txt'] = cfgl
    L.execute(f"dofile([[{os.path.join(HERE, 'index.lua').replace(os.sep, '/')}]])")
    L.execute('hsetup()')
    gl = L.globals()
    gl.pending = L.table()
    gl.on_load(gl.ctx)
    gl.flush()
    return gl


def hl_items():
    return list(L.globals().hdraw().values())


def hl_texts():
    return [str(v.s) for v in hl_items() if v.k == 'text']


def hl_tap_label(label):
    r = {str(v.s): (int(v.x), int(v.y)) for v in hl_items() if v.k == 'text'}
    assert label in r, (label, list(r))
    tap(r[label][0] + 5, r[label][1] + 5)


def hl_open():
    for _ in range(4):
        key('back')
    hl_tap_label('Unread'); g.flush()
    tap(100, row_y(0)); g.flush()


def hl_word(k):
    lines = sorted([(str(v.s), int(v.x), int(v.y)) for v in hl_items() if v.k == 'text' and 100 < int(v.y) < 700 and int(v.x) <= 40 and len(str(v.s).split()) >= 4], key=lambda t: t[2])
    s, x, y = lines[2]
    ws = s.split(' ')
    i = len(' '.join(ws[:k])) + (1 if k else 0)
    return x + i * 10 + len(ws[k]) * 5, y + 5, ws[k]


def hl_make(k):
    x, y, w = hl_word(k)
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, x, y, 'long' if ph == 'up' else None)
    g.flush()
    return x, y, w


state['hl'] = 'ok'
g = hl_restart('\nhlsync=auto')
assert 'hlsync=auto' in str(g.store['config.txt'])
hl_open()
n = len(calls)
x, y, w = hl_make(1)
posts = [c for c in calls[n:] if c[0] == 'POST' and c[1].endswith('/bookmarks/1000/highlights')]
assert len(posts) == 1, calls[n:]
body = json.loads(posts[0][2])
assert body['text'] == w and body['position'] >= 0, body
assert 'Sent to Instapaper' in hl_texts(), hl_texts()
for ph in ('down', 'hold', 'up'):
    L.globals().hptr(ph, x, y, 'long' if ph == 'up' else None)
assert 'Sent to Instapaper' in hl_texts() and 'Remove highlight' in hl_texts(), hl_texts()
n = len(calls)
hl_tap_label('Remove highlight'); hl_tap_label('Tap again: remove'); g.flush()
assert any(c[0] == 'DELETE' and c[1].endswith('/highlights/501') for c in calls[n:]), calls[n:]

# manual: nothing goes until Send in the box
g = hl_restart('\nhlsync=manual')
hl_open()
n = len(calls)
x, y, w = hl_make(2)
assert not any(c[1].endswith('/highlights') for c in calls[n:]), calls[n:]
for ph in ('down', 'hold', 'up'):
    L.globals().hptr(ph, x, y, 'long' if ph == 'up' else None)
hl_tap_label('Send to Instapaper'); g.flush()
assert any(c[0] == 'POST' and c[1].endswith('/bookmarks/1000/highlights') for c in calls[n:]), calls[n:]

# the monthly limit: said plainly, the highlight stays
state['hl'] = 'limit'
g = hl_restart('\nhlsync=auto')
hl_open()
hl_make(3)
assert 'Instapaper: 5 highlights a month without Premium' in hl_texts(), hl_texts()
state['hl'] = 'ok'

# Settings: the row and its two values
for _ in range(4):
    key('back')
hl_tap_label('Settings')
r = {str(v.s): (int(v.x), int(v.y)) for v in hl_items() if v.k == 'text'}
lab = next(k for k in r if k.startswith('Send highlights'))
val = next(k for k in r if k.startswith('automatic'))
tap(r[val][0] + 5, r[val][1] + 5)
assert 'hlsync=manual' in str(L.globals().store['config.txt']) and any(t.startswith('manual') for t in hl_texts()), hl_texts()
print('instapaper: highlights to Instapaper OK')
# opening and laying out articles asked for more time than a callback's 1000 ms
assert int(L.globals().extends or 0) > 0, L.globals().extends
print('instapaper29 tests passed')
