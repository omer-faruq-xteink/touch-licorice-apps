"""Offline test of Web (gamekit harness): Home, Settings and the engine page, searching with each
kind of engine (a stand-in network answers like LangSearch, Marginalia, Brave, Tavily and Keenable), the
engines' errors, More results, the saved lists of past searches, Search again, Back on Home.

  python -I apps/web/test_web.py
"""
import json, os, sys, urllib.parse
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

requests = []
mode = {'brave': 'ok'}


def brave_results(offset):
    return [{'title': f'Brave {offset * 10 + k}', 'url': f'https://b{offset * 10 + k}.example/', 'description': f'snippet {k}'} for k in range(1, 4)]


def answer(opts):
    url = opts['url']
    u = urllib.parse.urlsplit(url)
    q = dict(urllib.parse.parse_qsl(u.query))
    body = json.loads(opts['body']) if opts.get('body') else None
    if u.netloc == 'api.search.brave.com':
        if mode['brave'] == '401':
            return {'status': 401, 'body': '{"error":"bad key"}'}
        return {'status': 200, 'body': json.dumps({'query': {'more_results_available': q.get('offset') == '0'},
                                                   'web': {'results': brave_results(int(q['offset']))}})}
    if u.netloc == 'api2.marginalia-search.com':
        return {'status': 200, 'body': json.dumps({'query': q['query'], 'license': 'CC-BY-NC-SA 4.0',
                                                   'results': [{'url': 'https://m.example/a', 'title': 'Small web page', 'description': 'd'}]})}
    if u.netloc == 'api.tavily.com':
        return {'status': 200, 'body': json.dumps({'results': [{'title': 'Tavily one', 'url': 'https://t.example/', 'content': 'c'}]})}
    if u.netloc == 'api.keenable.ai':
        return {'status': 200, 'body': json.dumps({'query': body['query'], 'mode': 'pro', 'results': [
            {'title': 'Keenable one', 'url': 'https://k.example/', 'snippet': '**bold** [link](https://k.example/x) text'}]})}
    if u.netloc == 'api.langsearch.com':
        return {'status': 200, 'body': json.dumps({'code': 200, 'data': {'webPages': {'value': [
            {'name': 'Lang one', 'url': 'https://l.example/1', 'snippet': 's'}]}}})}
    raise AssertionError(url)


g = Game(HERE)
L = g.L


def to_lua(v):
    if isinstance(v, dict):
        return L.table_from({k: to_lua(x) for k, x in v.items()})
    if isinstance(v, list):
        return L.table_from([to_lua(x) for x in v])
    return v


def to_py(v):
    if L.eval('function(t) return type(t) end')(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [to_py(v[k]) for k in sorted(keys)]
    return {str(k): to_py(v[k]) for k in keys} if keys else []


def request(self, opts, fn):
    o = {'url': opts['url'], 'method': opts['method'], 'body': opts['body'], 'headers': to_py(opts['headers'])}
    requests.append(o)
    L.globals().pending_resp = to_lua(answer(o))
    L.globals().pending_fn = fn
    return L.table_from({'cancel': lambda self: None})


ctx = L.globals().ctx
ctx.net = L.table_from({'request': request, 'keep_wifi': lambda self, ms: None})
ctx.json = L.table_from({'decode': lambda self, s: to_lua(json.loads(s)), 'encode': lambda self, t: json.dumps(to_py(t), ensure_ascii=False)})
L.execute('''
ctx.storage.remove = function(self, n) store[n] = nil; return true end
ctx.files = { path = '/AppFiles/web' }
ctx.input.keyboard_h = 300
ctx.input.edit = function(self, opts) hedit = opts; return { close = function() hedit = nil end } end
ctx.clock.now = function(self) return { year = 2026, month = 12, day = 3, hour = 9, minute = 0, second = 0, epoch_sec = 1796288400 } end
''')
answer_one = L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r); return true end return false end')
hold = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); "
              "for k = 1, 3 do on_input(ctx, {type='pointer', phase='hold', gesture='long', x=x, y=y}) end; "
              "on_input(ctx, {type='pointer', phase='up', x=x, y=y}) end")
back_up = L.eval("function() return on_input(ctx, {type='key', key='back', phase='up'}) end")
g.restart()
A = lambda: g.api


def screen(): return str(A().screen())
def typed(s): L.eval('inputs[#inputs]')(ctx, s)
def texts(): return g.texts()


def search(q):
    g.tap(200, 80)                                   # the search box
    assert L.globals().hedit is not None, 'no docked keyboard'
    L.globals().hedit.on_end(None, q, 'enter')


fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


# ---- Home
t = texts()
check('Home: title, search box, engine', 'Web Browser' in t and 'Search or type an address' in t and 'LangSearch' in t, t)
check('Home: bar', all(b in t for b in ('Bookmarks', 'History', 'Saved', 'Settings')), t)
check('Back on Home is left to the reader', back_up() is False)

# a bar label too wide for the medium font (the reader's font is wider than the test's): the small
# font, the whole word, not "Bookm"
L.execute('''wide_medium = ctx.fonts.medium.measure
  ctx.fonts.medium.measure = function(self, s) return (utf8.len(s) or #s) * 14 end
  bfonts = {}
  bcv = setmetatable({}, { __index = function(_, k) return function(_, ...)
    if k == 'text' then local x, y, s, o = ...; bfonts[s] = (type(o) == 'table' and o.font == ctx.fonts.small) and 'small' or 'other' end
  end end })
  on_draw(ctx, bcv)
  ctx.fonts.medium.measure = wide_medium''')
check('a wide bar label: whole, in the small font', L.eval("bfonts['Bookmarks']") == 'small' and L.eval("bfonts['History']") is not None,
      (L.eval("bfonts['Bookmarks']"), L.eval("bfonts['Bookm']")))
# with the small font as wide as the reader's too, Bookmarks still shows whole: the buttons take
# widths after their labels (Bookmarks wider, Saved narrower)
L.execute('''wide_small = ctx.fonts.small.measure
  ctx.fonts.medium.measure = function(self, s) return (utf8.len(s) or #s) * 14 end
  ctx.fonts.small.measure = function(self, s) return (utf8.len(s) or #s) * 11 end
  bfonts = {}
  on_draw(ctx, bcv)
  ctx.fonts.medium.measure = wide_medium
  ctx.fonts.small.measure = wide_small''')
check('reader-wide fonts: Bookmarks whole', L.eval("bfonts['Bookmarks']") is not None and all(L.eval(f"bfonts['{b}']") is not None for b in ('History', 'Saved', 'Settings')),
      [(k, v) for k, v in L.eval('bfonts').items()])

# Settings: the note that does not fit ends with a hint; a tap on it shows it all
g.tap_label('Settings')
t = texts()
check('Settings note: cut with a hint', any('tap to read all' in x for x in t), t[-8:])
hint = next(x for x in t if 'tap to read all' in x)
p = {str(d.s): (int(d.x), int(d.y)) for d in g.draw()}[hint]
g.tap(p[0] + 5, p[1] + 5)
t = texts()
check('the whole note in a popup, to its end', any('settings.txt there.' in x for x in t) and 'Close' in t, t)
g.tap_label('Close')
g.key('back')

# ---- LangSearch without a key: Settings of the engine, nothing sent
search('tea')
check('no key: engine page with a note', screen() == 'engine' and any('LangSearch needs an API key' in x for x in texts()) and not requests, (screen(), texts()[-3:]))

# ---- Marginalia without a key: the shared key
g.tap_label('Marginalia')
check('engine chosen', str(A().sc().engine) == 'marginalia' and 'engine=marginalia' in g.store['search.txt'])
g.key('back'); g.key('back')                         # engine page -> Settings -> Home
check('back to Home', screen() == 'home', screen())
search('small web')
check('marginalia: public key', requests[-1]['headers']['API-Key'] == 'public' and 'query=small%20web' in requests[-1]['url'], requests[-1])
answer_one()
t = texts()
check('marginalia: results and credit', screen() == 'results' and 'Small web page' in t and any('Marginalia Search' in x for x in t), t)

# ---- Brave with a key
L.execute("store['search.txt'] = 'engine=brave\\nkeep=10\\nbrave.key=BK\\n'")
g.restart()
search('tea')
r = requests[-1]
check('brave: request', r['method'] == 'GET' and 'q=tea' in r['url'] and r['headers']['X-Subscription-Token'] == 'BK', r)
answer_one()
t = texts()
check('brave: three results', all(f'Brave {k}' in t for k in (1, 2, 3)) and '"tea"' in ' '.join(t) or all(f'Brave {k}' in t for k in (1, 2, 3)), t)
tea_file = str(A().RS().file)
check('saved list written', g.store['saved.txt'].startswith(tea_file + '\ttea\tbrave') and tea_file in g.store, g.store['saved.txt'])

# ---- a long press on a result: the preview box
hold(200, A().row_y(1) + 20)
t = texts()
check('preview: title, detail and buttons', A().preview() is not None and 'Brave 1' in t and any('snippet 1' in x for x in t)
      and all(b in t for b in ('Open', 'Bookmark', 'QR code', 'Close')), t)
L.execute('''fills = {}
  fcv = setmetatable({}, { __index = function(_, k) return function(_, ...)
    if k == 'rect' then local x, y, w, h, o = ...; if type(o) == 'table' and o.fill then fills[#fills + 1] = { w = w, h = h, color = o.color } end end
  end end })
  on_draw(ctx, fcv)''')
big = [f for f in L.eval('fills').values() if f.w > 300 and f.h > 300]
check('preview: its background is white (color 0), not black', big and all(f.color == 0 for f in big), [(f.w, f.h, f.color) for f in big])
check('preview: the results behind it are not drawn', 'Brave 2' not in texts() and 'Brave 3' not in texts(), texts())
check('preview: no bottom buttons under it', not any(b in texts() for b in ('Again', 'Prev', 'Next', 'Back')), texts())
check('preview: a Links button', 'Links' in texts(), texts())
g.tap_label('Close')
check('preview closed', A().preview() is None)

# ---- More results: Next past the end asks offset=1
n = len(requests)
g.tap_label('Next')
check('more: offset 1', len(requests) == n + 1 and 'offset=1' in requests[-1]['url'], requests[-1]['url'])
answer_one()
check('more: appended', [str(x.title) for x in A().RS()['items'].values()] == ['Brave 1', 'Brave 2', 'Brave 3', 'Brave 11', 'Brave 12', 'Brave 13'])
check('more: saved with both pages', 'Brave 13' in g.store[tea_file])

# ---- a 401
mode['brave'] = '401'
g.key('back')
search('coffee')
answer_one()
check('401: key refused', any('Brave: key refused' in x for x in texts()), texts()[-4:])
mode['brave'] = 'ok'

# ---- a saved list opens with no request after a restart
g.restart()
t = texts()
check('Home lists past searches', 'tea' in t, t)
n = len(requests)
g.tap_label('tea')
check('saved list: no request', len(requests) == n and screen() == 'results' and 'Brave 13' in str(A().RS()['items'][6].title), (len(requests) - n, screen()))

# ---- Search again
g.tap_label('Again')
check('again: a request', len(requests) == n + 1 and 'offset=0' in requests[-1]['url'])
answer_one()
check('again: replaced', len(list(A().RS()['items'].values())) == 3)

# ---- Tavily chosen in Settings, key typed
g.key('back')
g.tap_label('Settings')
g.tap_label('Search engine')
g.tap_label('Tavily')
g.tap_label('API key')
typed('TK')
check('tavily: key saved', 'tavily.key=TK' in g.store['search.txt'], g.store['search.txt'])
g.key('back'); g.key('back')
search('tea')
r = requests[-1]
check('tavily: POST', r['method'] == 'POST' and r['url'] == 'https://api.tavily.com/search' and json.loads(r['body'])['query'] == 'tea'
      and r['headers']['Authorization'] == 'Bearer TK', r)
answer_one()
check('tavily: result', 'Tavily one' in texts())

# ---- Keenable chosen in Settings, no key: the keyless endpoint
g.key('back')
g.tap_label('Settings')
g.tap_label('Search engine')
g.tap_label('Keenable')
check('keenable: chosen, key option says keyless', str(A().sc().engine) == 'keenable' and any('(none: keyless)' in x for x in texts()), texts()[-6:])
check('keenable: the note says queries are logged', any('logs the queries' in x for x in texts()), texts()[-3:])
g.key('back'); g.key('back')
n = len(requests)
search('tea')
r = requests[-1]
check('keenable: keyless POST with the title header', len(requests) == n + 1 and r['method'] == 'POST' and r['url'] == 'https://api.keenable.ai/v1/search/public'
      and r['headers']['X-Keenable-Title'] == 'Web (touch-licorice-apps)' and 'X-API-Key' not in r['headers']
      and json.loads(r['body'])['snippet_max_length'] == 300, r)
answer_one()
check('keenable: result, markdown out', 'Keenable one' in texts() and any('bold link text' in x for x in texts()), texts())

# ---- Keep searches lowered: old lists go
L.execute("store['search.txt'] = 'engine=brave\\nkeep=10\\nbrave.key=BK\\n'")
g.restart()
for q in ('one', 'two', 'three'):
    search(q); answer_one(); g.key('back')
files = [f for f in ('r1.txt', 'r2.txt', 'r3.txt', 'r4.txt', 'r5.txt') if f in g.store]
g.tap_label('Settings')
for _ in range(4):                                   # 10 -> 20 -> 30 -> 5 -> 10 ... stop at 5
    if 'keep=5' in g.store['search.txt']:
        break
    g.tap_label('Keep searches')
check('keep 5', 'keep=5' in g.store['search.txt'], g.store['search.txt'])
idx = g.store['saved.txt'].strip().split('\n')
check('keep 5: at most 5 lists, files gone', len(idx) <= 5 and sum(1 for f in ('r1.txt', 'r2.txt', 'r3.txt', 'r4.txt', 'r5.txt', 'r6.txt', 'r7.txt') if f in g.store) == len(idx), (idx, files))

g.no_err()
print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
