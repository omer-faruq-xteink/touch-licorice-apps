"""Test of tools/gamekit/links.lua under Lua 5.4 (lupa): the "[URL]" marks of links in RSS and
Hacker News, their hit test, and the link box (Open / QR code / Close).

  python -I tools/gamekit/test_links.py
"""
import os, re
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
L = lua54.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
drawn, qr_made, qr_released, qr_fail = {}, nil, 0, false
gg = {
  text = function(self, x, y, s, o) drawn[#drawn + 1] = { 'text', x, y, s, o and o.font } end,
  rect = function(self, x, y, w, h, o) drawn[#drawn + 1] = { 'rect', x, y, w, h } end,
  line = function(self) end,
  image = function(self, img, x, y, o) drawn[#drawn + 1] = { 'image', x, y, o and o.w } end,
}
E = {
  font = function(k) return k end,
  small = 'small',
  measure = function(k, s) return #s * (k == 'small' and 6 or 10) end,
  line_h = function(k) return k == 'small' and 20 or 24 end,
  dims = function() return 480, 800 end,
  qr = function(u)
    if qr_fail then return nil end
    qr_made = u
    return setmetatable({}, { __index = { width = 33, height = 33, release = function() qr_released = qr_released + 1 end } })
  end,
  refresh = function() end,
}
''')
Lmod = L.execute(open(os.path.join(HERE, 'links.lua'), encoding='utf-8').read())
g = L.globals()
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


lk = lambda *ps: L.table_from([L.table_from({'t': t, 'u': u}) for t, u in ps])

# prepare: markers -> " [URL]", the highlight text keeps offsets, the table points at "[URL]"
text = 'A new report[[url:1]] is out. See [URL] here and gone[[url:9]] and site[[url:2]].'
shown, hl, at = Lmod.prepare(text, lk(('report', 'https://e.x/r'), ('site', 'https://s.x/')))
check('prepare: marks shown', shown == 'A new report [URL] is out. See [URL] here and gone and site [URL].', shown)
check('prepare: highlight text has the same offsets', len(hl.encode()) == len(shown.encode()) and hl == shown.replace(' [URL] is', '       is').replace('site [URL].', 'site      .'), repr(hl))
offs = sorted(k for k in at.keys())
want = [m.start() + 1 for m in re.finditer(r'\[URL\]', shown)]
check('prepare: the table points at link marks only', offs == [want[0], want[2]] and at[want[0]]['u'] == 'https://e.x/r' and at[want[2]]['t'] == 'site', (offs, want))
check('prepare: a literal [URL] is not a link', Lmod.word(at, want[1]) is None and Lmod.word(at, want[0]) is not None)
s2, h2, a2 = Lmod.prepare('plain text', None)
check('prepare: no links, text unchanged', s2 == 'plain text' and h2 == 'plain text' and len(list(a2.keys())) == 0)
s3, _, _ = Lmod.prepare('cut here[[url:1', lk(('x', 'https://x.x/')))
check('prepare: a cut marker at the end goes', s3 == 'cut here', s3)
s4, _, _ = Lmod.prepare('cut here[[ur…', lk(('x', 'https://x.x/')))
check('prepare: a cut marker before the ellipsis goes', s4 == 'cut here…', s4)

# accept
check('accept: relative made absolute', Lmod.accept('/a/b?c=1', 'https://news.example/x/y') == 'https://news.example/a/b?c=1')
check('accept: relative path', Lmod.accept('z.html', 'https://news.example/x/y') == 'https://news.example/x/z.html')
check('accept: protocol-relative', Lmod.accept('//cdn.example/p', 'https://news.example/') == 'https://cdn.example/p')
check('accept: absolute kept', Lmod.accept('http://o.example/', 'https://news.example/') == 'http://o.example/')
check('accept: mailto, javascript, # and empty dropped', all(Lmod.accept(h, 'https://n.example/') is None for h in ('mailto:a@b.c', 'javascript:void(0)', '#top', '', 'ftp://x/')))
check('accept: relative without a base dropped', Lmod.accept('/a', None) is None)

# draw_line and hit: "[URL]" in the small font, inside the slot the body font gives it
B = Lmod.new(g.E)
link = L.table_from({'t': 'report', 'u': 'https://e.x/r'})
ln = L.table_from({'s': 'A new report [URL] is out.', 'f': 'medium', 'h': 24, 'lk': L.table_from([L.table_from({'a': 14, 'link': link})])})
g.drawn = L.table_from([])
B.draw_line(g.gg, ln, 12, 100)
texts = [(d[2], d[3], d[4], d[5]) for d in g.drawn.values()]
check('draw_line: text before, small mark, text after',
      texts == [(12, 100, 'A new report ', 'medium'), (12 + 130 + (50 - 30) // 2, 104, '[URL]', 'small'), (12 + 180, 100, ' is out.', 'medium')], texts)
ln_plain = L.table_from({'s': 'plain', 'f': 'medium', 'h': 24})
g.drawn = L.table_from([])
B.draw_line(g.gg, ln_plain, 12, 100)
check('draw_line: a line without links is one text', [(d[2], d[4]) for d in g.drawn.values()] == [(12, 'plain')])
L.execute("measured = 0; real_measure = E.measure; E.measure = function(k, s) measured = measured + 1; return real_measure(k, s) end")
B.draw_line(g.gg, ln, 12, 100)
L.execute("measured = 0")
B.draw_line(g.gg, ln, 12, 100)
check('a line drawn again measures nothing (kept from the first time)', g.measured == 0, g.measured)
L.execute("E.measure = real_measure")
rows = L.table_from([L.table_from({'ln': ln, 'x': 12, 'y': 100}), L.table_from({'ln': ln_plain, 'x': 12, 'y': 124})])
hu = lambda x, y: (B.hit(rows, x, y) or {}).get('u') if B.hit(rows, x, y) is None else B.hit(rows, x, y)['u']
check('hit: on the mark', hu(12 + 130 + 25, 110) == 'https://e.x/r')
check('hit: within the margin', hu(12 + 130 - 6, 98) == 'https://e.x/r' and hu(12 + 180 + 6, 126) == 'https://e.x/r')
check('hit: away from the mark', B.hit(rows, 12 + 60, 110) is None and B.hit(rows, 12 + 130 + 25, 140) is None and B.hit(rows, 400, 110) is None)

# the box
check('box closed at first', not B.is_open())
B.open(link)
check('box open', B.is_open() and not B.qr_open())
g.drawn = L.table_from([])
B.draw(g.gg)
strs = [d[4] for d in g.drawn.values() if d[1] == 'text']
check('box shows the link text, the address and three buttons', 'report' in strs and any('e.x/r' in s for s in strs) and {'Open', 'QR code', 'Close'} <= set(strs), strs)
bx = {d[4]: (d[2], d[3]) for d in g.drawn.values() if d[1] == 'text'}
tap_at = lambda label: B.tap(bx[label][0] + 5, bx[label][1] + 5)
r = tap_at('QR code')
check('QR code: the QR view', r is None and B.qr_open(), r)
g.drawn = L.table_from([])
B.draw(g.gg)
imgs = [d for d in g.drawn.values() if d[1] == 'image']
check('QR view draws the image of the address, scaled by whole steps', g.qr_made == 'https://e.x/r' and len(imgs) == 1 and imgs[0][4] % 33 == 0 and imgs[0][4] >= 330, [list(d.values()) for d in imgs])
check('a tap on the QR view returns to the box', B.tap(240, 400) is None and B.is_open() and not B.qr_open())
check('Open', tap_at('Open') == 'open' and B.is_open())
check('Close', tap_at('Close') == 'close' and not B.is_open() and g.qr_released == 1, g.qr_released)
B.open(link)
check('Back closes the box', B.key('back') == 'close' and not B.is_open())
check('a tap outside the panel does nothing', (B.open(link), B.tap(240, 5))[1] is None and B.is_open())
B.close()
g.qr_fail = True
B.open(link)
g.drawn = L.table_from([])
tap_at('QR code')
B.draw(g.gg)
strs = [d[4] for d in g.drawn.values() if d[1] == 'text']
check('a failed QR says so', any('too long for a QR code' in s for s in strs), strs)
B.close()

# E.links (Web): a Links button too, in two rows; RSS and Hacker News pass nothing and keep three
check('without E.links: no Links button', 'Links' not in strs)
L.execute("E2 = {}; for k, v in pairs(E) do E2[k] = v end; E2.links = true")
B2 = Lmod.new(L.globals().E2)
B2.open(link)
g.drawn = L.table_from([])
B2.draw(g.gg)
s2 = [d[4] for d in g.drawn.values() if d[1] == 'text']
b2 = {d[4]: (d[2], d[3]) for d in g.drawn.values() if d[1] == 'text'}
check('with E.links: Open, Links, QR code, Close', {'Open', 'Links', 'QR code', 'Close'} <= set(s2), s2)
check('two rows: Open and Links above QR code and Close', b2['Open'][1] == b2['Links'][1] and b2['QR code'][1] == b2['Close'][1] and b2['QR code'][1] > b2['Open'][1], b2)
check('Links returns links', B2.tap(b2['Links'][0] + 5, b2['Links'][1] + 5) == 'links')
check('Open still returns open', B2.tap(b2['Open'][0] + 5, b2['Open'][1] + 5) == 'open')
check('QR code still works', B2.tap(b2['QR code'][0] + 5, b2['QR code'][1] + 5) is None and B2.qr_open())
B2.close()

# 32-bit safe: no integer literal past 2^31-1
src = open(os.path.join(HERE, 'links.lua'), encoding='utf-8').read()
big = [n for n in re.findall(r'(?<![\w.])(\d{10,})', src) if int(n) > 2147483647]
check('32-bit safe literals', not big, big)

print(f'{len(fails)} failure(s)')
raise SystemExit(1 if fails else 0)
