"""Web's page viewer (gamekit harness, network as in test_web.py plus the rss-opds Worker's
/api/read): a result opens as text through the Worker with links=1, a link's box opens the linked
page and Back returns, an address typed on Home opens straight away, no Worker or a Worker error
shows the error and the address's QR code, a highlight goes to Public/MyClippings.txt with the
page title, the page goes into history.txt.

  python -I apps/web/test_web_page.py
"""
import json, os, urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
exec(open(os.path.join(HERE, 'test_web.py'), encoding='utf-8').read().split('# ---- Home')[0])

_answer = answer
worker = {'mode': 'ok'}
PAGE_TEXT = '# Tea\n\nTea is a drink made from leaves, and its history[[url:1]] is long.\n\n' + 'More about tea here. ' * 120


def answer(opts):                                          # noqa: F811  (the request stub calls this name)
    u = urllib.parse.urlsplit(opts['url'])
    q = dict(urllib.parse.parse_qsl(u.query))
    if u.netloc == 'w.example':
        assert u.path == '/k/tok/api/read', u.path
        if worker['mode'] == '403':
            return {'status': 403, 'body': json.dumps({'error': 'blocked by the site'})}
        if q['url'] == 'https://hist.example/':
            return {'status': 200, 'body': json.dumps({'url': q['url'], 'text': 'History page with no links.'})}
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'text': PAGE_TEXT, 'links': [{'t': 'history', 'u': 'https://hist.example/'}]})}
    return _answer(opts)


L.execute("qr_made = nil; ctx.qr = { encode = function(self, u) qr_made = u; return { width = 33, height = 33, release = function() end } end }")
L.execute(r"""
hpublic = {}
hfolder = {
  append = function(self, n, d) hpublic[n] = (hpublic[n] or '') .. d; return true end,
  size = function(self, n) if hpublic[n] then return #hpublic[n] end return nil, 'not_found' end,
  write = function() error('MyClippings.txt must never be rewritten') end,
}
ctx.files.folder = function(self, name) if name == 'Public' then return hfolder end return nil end
function hptr(phase, x, y, gesture) on_input(ctx, { type = 'pointer', phase = phase, x = x, y = y, gesture = gesture }) end
""")
g.store['settings.txt'] = 'host=https://w.example/\ntoken=tok\nsize=medium\n'
g.store['search.txt'] = 'engine=brave\nkeep=10\nbrave.key=BK\n'
g.restart()
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)[:400]))
    if not cond:
        fails.append(name)


def marks():
    return [(int(r.x), int(r.y)) for r in g.draw() if str(r.s) == '[URL]']


def where(label):
    for r in g.draw():
        if str(r.s) == label:
            return int(r.x), int(r.y)
    return None


def answer_all(n=20):
    k = 0
    while answer_one() and k < n:
        k += 1


search('tea'); answer_one()
g.tap(200, A().row_y(1) + 20)                              # Brave 1
r = requests[-1]
check('a result opens through the Worker with links=1', '/k/tok/api/read?' in r['url'] and 'links=1' in r['url'] and 'url=https%3A%2F%2Fb1.example%2F' in r['url'], r['url'])
check('page screen while reading', screen() == 'page' and any('Getting the page' in x for x in texts()), texts())
answer_all()
t = texts()
check('the page: title from the result, text, a mark', 'Brave 1' in t and any(x.startswith('Tea is a drink') for x in t) and len(marks()) == 1, t[:12])
check('in history.txt', 'history.txt' in g.store and g.store['history.txt'].startswith('https://b1.example/\tBrave 1\t2026-12-03'), g.store['history.txt'] if 'history.txt' in g.store else None)

ms = marks()
g.tap(ms[0][0] + 10, ms[0][1] + 6)
check('the link box', 'Open' in texts() and any('hist.example' in x for x in texts()), texts())
p = where('Open'); g.tap(p[0] + 5, p[1] + 5)
answer_all()
check('Open: the linked page', any('History page with no links.' in x for x in texts()) and 'url=https%3A%2F%2Fhist.example%2F' in requests[-1]['url'], texts()[:8])
g.key('back')
check('Back: the first page again', any(x.startswith('Tea is a drink') for x in texts()) and screen() == 'page', texts()[:8])
g.key('back')
check('Back: the results', screen() == 'results', screen())

# a highlight with the page title as its source
g.tap(200, A().row_y(1) + 20); answer_all()
line = next(x for x in texts() if x.startswith('Tea is a drink'))
rr = {str(d.s): (int(d.x), int(d.y)) for d in g.draw()}
x0, y0 = rr[line]
L.globals().hptr('down', x0 + 5, y0 + 5)
L.globals().hptr('hold', x0 + 5, y0 + 5)
L.globals().hptr('move', x0 + 60, y0 + 5)
L.globals().hptr('up', x0 + 60, y0 + 5, 'long')
c = str(L.globals().hpublic['MyClippings.txt'] or '')
check('highlight to MyClippings.txt under the page title', c.startswith('Brave 1 (b1.example)\n- Your Highlight'), c[:120])
g.key('back')

# an address typed on Home opens straight away
g.key('back')
search('en.wikipedia.org/wiki/Tea')
check('an address opens the page', screen() == 'page' and 'url=https%3A%2F%2Fen.wikipedia.org%2Fwiki%2FTea' in requests[-1]['url'], requests[-1]['url'])
answer_all()
check('its title is the page heading', 'Tea' in texts(), texts()[:6])
g.key('back')
check('Back from it: Home', screen() == 'home', screen())

# the Worker refuses: the error and a QR code of the address
worker['mode'] = '403'
search('example.org/paywall'); answer_all()
t = texts()
check('a Worker error shows with the QR code', any('blocked by the site' in x for x in t) and L.eval('qr_made') == 'https://example.org/paywall', (t[:10], L.eval('qr_made')))
g.key('back')
worker['mode'] = 'ok'

# no Worker: say so, and the QR code
g.store['settings.txt'] = 'host=\ntoken=\n'
g.restart()
L.execute("qr_made = nil; qrs = {}; local enc = ctx.qr.encode; ctx.qr.encode = function(self, u) qrs[#qrs + 1] = u; return enc(self, u) end")
n = len(requests)
search('example.net')
t = texts()
GUIDE = 'https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/worker/?for=web'
check('no Worker: nothing is sent', len(requests) == n, len(requests) - n)
check('no Worker: it says why, in plain words', any('needs your own Worker' in x for x in t) or any('own Worker' in x for x in t), t[:10])
check('no Worker: the setup guide as a QR code and its address, on the first page', GUIDE in list(L.eval('qrs').values()) and any('tools/worker' in x for x in t),
      (list(L.eval('qrs').values()), t[:12]))
check('the guide\'s address shows whole, wrapped (no line past the screen)', GUIDE in ''.join(t) and all(len(x) * 10 <= 480 - 16 for x in t if 'github.io' in x or 'tools/worker' in x),
      [x for x in t if 'github' in x or 'worker' in x])
lbl_page = None
for _ in range(3):
    if any('The page itself' in x for x in texts()):
        lbl_page = int(A().PG().page)
        break
    g.tap(400, 500)
# the label is drawn as part of the page's QR block, so they share a page
blk = L.eval("""function() local pg = __TEST.api.PG(); for _, ln in ipairs(pg.lines) do if ln.label then return ln.qr end end end""")()
check('the label and the page\'s QR code are one block, on the same page', lbl_page is not None and blk == 'https://example.net', (lbl_page, blk))
check('no Worker: the page\'s own QR code is drawn', 'https://example.net' in list(L.eval('qrs').values()), list(L.eval('qrs').values()))

g.no_err()
print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
