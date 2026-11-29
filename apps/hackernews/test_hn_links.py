"""Links in Hacker News: "[URL]" marks after link text in the article (Worker links=1) and in
comments, the link box (Open / QR code / Close), a page opened from a link with Back, older Workers.

  python -I apps/hackernews/test_hn_links.py
"""
import json, os, urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'test_hackernews.py'), encoding='utf-8').read()
exec(_src.split("# the list: HN's order")[0])            # the harness: answer(), g, A, row, answer_all

fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)[:400]))
    if not cond:
        fails.append(name)


_answer = answer
links_mode = {'on': True}


def answer(url):                                          # noqa: F811  (the request stub calls this name)
    u = urllib.parse.urlsplit(url)
    q = dict(urllib.parse.parse_qsl(u.query))
    if u.netloc == 'w.example' and links_mode['on'] and q.get('links') == '1':
        if q['url'] == 'https://www.example.com/lisp?x=1':
            body = {'url': q['url'], 'source': 'diffbot', 'text': 'Lisp has a report[[url:1]] out.\n\n' + 'More text. ' * 300,
                    'links': [{'t': 'report', 'u': 'https://e.x/r'}]}
        else:
            body = {'url': q['url'], 'source': 'diffbot', 'text': 'Linked page with more[[url:1]].',
                    'links': [{'t': 'more', 'u': 'https://e.x/more'}]}
        return {'status': 200, 'body': json.dumps(body)}
    return _answer(url)


ITEMS[50000101]['url'] = 'https://show.example/x'
ITEMS[201]['text'] += '<p><a data-href="https://track.example/" href="https://g.example/">g</a>/' + 'p' * 80
ITEMS[202]['text'] = 'See <a href="https://d.example/">d</a>.'
ITEMS[50000101]['text'] = 'Try <a href="https://t.example/">this</a> now.'
g.store['settings.txt'] = 'host=https://w.example/\ntoken=tok\n'
g.restart()
answer_all()
L.execute("qr_made = nil; ctx.qr = { encode = function(self, u) qr_made = u; return { width = 33, height = 33, release = function() end } end }")


def marks():
    return [(int(r.x), int(r.y)) for r in g.draw() if str(r.s) == '[URL]']


def where(label):
    for r in g.draw():
        if str(r.s) == label:
            return int(r.x), int(r.y)
    return None


def tap_label(label):
    p = where(label)
    assert p, (label, g.texts())
    g.tap(p[0] + 5, p[1] + 5)


g.tap(100, row(1)); answer_all()
check('the article asks links=1', any('/api/read?' in r and 'links=1' in r for r in requests), requests[-3:])
ms = marks()
t = g.texts()
check('a mark after the link text', len(ms) == 1 and any(x.endswith('report ') for x in t), (ms, t[:14]))
L.execute('''fsm = {}
  fcv = setmetatable({}, { __index = function(_, k) return function(_, ...)
    if k == 'text' then local x, y, s, o = ...; if s == '[URL]' then fsm[#fsm + 1] = (type(o) == 'table' and o.font == ctx.fonts.small) end end
  end end })''')
L.execute('fsm = {}; on_draw(ctx, fcv)')
check('the mark in the small font', L.eval('fsm[1]') is True)

g.tap(ms[0][0] + 10, ms[0][1] + 6)
t = g.texts()
check('a tap on the mark opens the box', 'Open' in t and 'QR code' in t and 'Close' in t and any('e.x/r' in x for x in t), t)
tap_label('QR code')
qt = g.texts()
check('QR code', L.eval('qr_made') == 'https://e.x/r' and any('Tap to go back' in x for x in qt), L.eval('qr_made'))
g.tap(240, 400)
g.key('back')
check('Back closes the box', 'Open' not in g.texts() and str(A().screen()) == 'story')

g.tap(400, 500)
check('a tap away from the mark turns the page', A().S().page == 2, A().S().page)
g.tap(50, 500)

g.tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open'); answer_all()
check('Open reads the link through the Worker', '/api/read?' in requests[-1] and 'url=https%3A%2F%2Fe.x%2Fr' in requests[-1] and 'links=1' in requests[-1], requests[-1])
t = g.texts()
check('the page: its title, text and own mark, Back / Prev / Next only', 'report' in t and any('Linked page with more' in x for x in t)
      and len(marks()) == 1 and 'Back' in t and not any('comments' in x for x in t), t)
g.key('back')
t = g.texts()
check('Back returns to the story', any(x.endswith('report ') for x in t) and A().S().page == 1 and str(A().screen()) == 'story', t[:10])

# comments: the link in a comment
g.tap_label('5 comments'); answer_all()
ms = marks()
check('a mark in a comment; none glued to a word too wide for a line', len(ms) == 1, (ms, g.texts()[:30]))
check('href, not data-href', any('g.example' in str(l.u) for l in L.eval('function() return __TEST.api.level().got[1].links end')().values())
      and not any('track' in str(l.u) for l in L.eval('function() return __TEST.api.level().got[1].links end')().values()))
g.tap(ms[0][0] + 10, ms[0][1] + 6)
check('its box shows the comment link', any('e.example/a' in x for x in g.texts()), g.texts())
tap_label('Open'); answer_all()
check('Open from a comment', any('Linked page with more' in x for x in g.texts()), g.texts())
g.key('back')
check('Back returns to the comments', str(A().screen()) == 'thread' and len(marks()) >= 1, A().screen())
g.key('back')

# an older Worker: no links in the reply
links_mode['on'] = False
g.key('back')
g.tap(100, row(1)); answer_all()
t = g.texts()
check('an older Worker: no marks', not marks() and 'Lisp is a family of languages.' in t, t[:10])

# the stack keeps no laid-out pages (memory); Back lays the story out again
links_mode['on'] = True
g.key('back')
g.tap(100, row(1)); answer_all()
ms = marks()
g.tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open'); answer_all()
st = L.eval('function() return __TEST.api.stack() end')()
check('the stack holds the story without its lines', st is not None and len(st) == 1 and st[1].S.lines is None, st and len(st))
g.key('back')
check('Back lays the story out again', A().S().lines is not None and any(x.endswith('report ') for x in g.texts()))

# a Show HN story: a link in its text opened before the article came; Back gets the article
g.key('back')
g.tap(100, row(2)); answer_one()
ms = marks()
check('a mark in the story text', len(ms) == 1, g.texts()[:12])
g.tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open'); answer_all()
g.key('back'); answer_all()
t = g.texts()
check('Back: the story gets its article, not stuck', not any('Getting the article' in x for x in t) and any('Linked page with more' in x for x in t), t[:14])

# comments read while a link's page shows keep the story's title (their highlights go under it)
g.key('back')
g.tap(100, row(1)); answer_all()
g.tap_label('5 comments'); answer_one()
ms = marks()
g.tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open'); answer_all()
g.key('back'); answer_all()
title = L.eval("function(dk) local d = __TEST.api.hldoc(dk); return d and d.title end")
check('comment docs keep the story title', title('c201') == 'An essay about Lisp', title('c201'))

# AI on: a page opened from a link has an AI button; the AI gets the page (no comments asked)
L.execute("__TEST.api.cfg.aion, __TEST.api.cfg.aiprov, __TEST.api.cfg.aikey = true, 'deepseek', 'sk-test'")
g.key('back'); g.key('back')
g.tap(100, row(1)); answer_all()
ms = marks()
g.tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open'); answer_all()
check('a page has an AI button when AI is on', 'AI' in g.texts() and str(A().screen()) == 'story' and A().S().row.page, g.texts()[-6:])
c = L.eval("function() local a = __TEST.api.AI_content('both'); return a end")()
check('the AI gets the page as a web page, without comments', c is not None and 'web page' in str(c.what) and 'Linked page with more' in str(c.text) and '[[url' not in str(c.text) and c.comments is None,
      c and (c.what, c.text))
tap_label('AI')
t = g.texts()
check('the AI menu offers no questions about comments', str(A().screen()) == 'aimenu' and not any('discussion' in x.lower() or 'comment' in x.lower() for x in t), t)
g.key('back')
L.execute("__TEST.api.cfg.aion = false")

print(f'{len(fails)} failure(s)')
raise SystemExit(1 if fails else 0)
