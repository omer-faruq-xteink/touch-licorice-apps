"""Links in RSS articles: "[URL]" marks after link text (Worker links=1, or feeds read on the
reader), the link box (Open / QR code / Close), Open with Back, and older Workers.

  python -I apps/rss/test_rss_links.py
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'test_rss.py'), encoding='utf-8').read()
exec(_src.split("responses['/api/list?kind=unread'] =")[0])     # the harness: ctx stub, tap, key, draw

fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)[:400]))
    if not cond:
        fails.append(name)


def marks():
    return [(int(r.x), int(r.y)) for r in draw().values() if str(r.s) == '[URL]']


def where(label):
    for r in draw().values():
        if str(r.s) == label:
            return int(r.x), int(r.y)
    return None


def tap_label(label):
    p = where(label)
    assert p, (label, texts())
    tap(p[0] + 5, p[1] + 5)


LONG = ' '.join(['filler'] * 900)
responses['/api/list?kind=unread'] = {'title': 'Unread', 'page': 1, 'has_more': False, 'items': [
    {'id': '201', 'title': 'Linked', 'feed': 'Feed', 'date': '', 'read': False, 'excerpt': 'x'},
    {'id': '202', 'title': 'Old Worker', 'feed': 'Feed', 'date': '', 'read': False, 'excerpt': 'x'},
    {'id': '203', 'title': 'Stray marker', 'feed': 'Feed', 'date': '', 'read': False, 'excerpt': 'x'}]}
responses['/api/article/201'] = {'id': '201', 'title': 'Linked', 'feed': 'Feed', 'date': '', 'url': 'https://e.x/a',
    'text': 'A new report[[url:1]] is out.\n\n# Big[[url:2]] news\n\n> quoted site[[url:1]] here\n\n' + LONG,
    'links': [{'t': 'report', 'u': 'https://e.x/r'}, {'t': 'Big', 'u': 'https://e.x/big'}]}
responses['/api/article/202'] = {'id': '202', 'title': 'Old Worker', 'feed': 'Feed', 'date': '', 'text': 'Old worker text.'}
responses['/api/article/203'] = {'id': '203', 'title': 'Stray marker', 'feed': 'Feed', 'date': '', 'text': 'Plain[[url:4]] text.'}
responses['url=https%3A%2F%2Fe.x%2Fr'] = {'url': 'https://e.x/r', 'source': 'instaparser',
    'text': 'Linked page text with more[[url:1]].', 'links': [{'t': 'more', 'u': 'https://e.x/more'}]}
responses['url=https%3A%2F%2Fe.x%2Fmore'] = {'url': 'https://e.x/more', 'source': 'instaparser', 'text': 'Deep page.'}

g.on_load(g.ctx)
tap(100, 100 + 70 + 10)                 # Settings
tap(100, 56 + 20 + 24 + 10); g.pending[1](g.ctx, 'rss.example.workers.dev'); g.pending = L.table()
tap(100, 56 + 20 + 96 + 24 + 10); g.pending[1](g.ctx, 'secret'); g.pending = L.table()
tap(100, 20)                            # Back
tap(100, 100 + 10)                      # CommaFeed
tap(100, 100 + 10); g.flush()           # Unread
row_y = lambda i: 56 + 26 + i * 58 + 5

tap(100, row_y(0)); g.flush()
check('the article asks links=1', 'api/article/201?' in requests[-1] and 'links=1' in requests[-1], requests[-1])
t = texts()
ms = marks()
check('marks drawn in the small font after link text', len(ms) == 3 and 'A new report ' in t and ' is out.' in t
      and all(str(r.f) == 'small' for r in draw().values() if str(r.s) == '[URL]'), (ms, t[:12]))

tap(ms[0][0] + 10, ms[0][1] + 6)
t = texts()
check('a tap on a mark opens the box', 'Open' in t and 'QR code' in t and 'Close' in t and any('e.x/r' in x for x in t) and 'report' in t, t)
tap_label('QR code')
t = texts()
check('QR code shows the address as a QR', g.qr_made == 'https://e.x/r' and any('Tap to go back' in x for x in t), (g.qr_made, t))
tap(240, 400)
check('a tap returns to the box', 'Open' in texts())
key('back')
check('Back closes the box', 'Open' not in texts() and 'A new report ' in texts())

tap(ms[1][0] + 10, ms[1][1] + 6)
check('a mark in a heading', any('e.x/big' in x for x in texts()), texts())
tap_label('Close')
tap(ms[2][0] + 10, ms[2][1] + 6)
check('a mark in a quote', any('e.x/r' in x for x in texts()) and 'Open' in texts(), texts())
tap_label('Close')

tap(400, 600)
check('a tap away from a mark turns the page', any(x.startswith('2/') for x in texts()), texts()[:6])
tap(50, 600)
check('and back', any(x.startswith('1/') for x in texts()))

tap(ms[0][0] + 10, ms[0][1] + 6)
tap_label('Open'); g.flush()
check('Open reads the page through the Worker with links=1',
      '/api/read?' in requests[-1] and 'url=https%3A%2F%2Fe.x%2Fr' in requests[-1] and 'links=1' in requests[-1], requests[-1])
t = texts()
check('the page shows with its own marks', any('Linked page text with more' in x for x in t) and len(marks()) == 1, t)
m2 = marks()[0]
tap(m2[0] + 10, m2[1] + 6); tap_label('Open'); g.flush()
check('a second Open', 'Deep page.' in texts(), texts())
key('back')
check('Back returns to the first page', any('Linked page text with more' in x for x in texts()), texts())
key('back')
t = texts()
check('Back again returns to the article', 'A new report ' in t and any(x.startswith('1/') for x in t), t)
key('back')
check('Back again leaves to the list', 'Old Worker' in texts(), texts())

tap(100, row_y(1)); g.flush()
t = texts()
check('an older Worker: no marks, no error', 'Old worker text.' in t and not marks() and not any('ERR' in x for x in t), t)
key('back')
tap(100, row_y(2)); g.flush()
t = texts()
check('a marker without its link shows as plain text', 'Plain text.' in t and not marks(), t)
key('back')

# a slow Open: the full-text chain may take more than 30 s
tap(100, row_y(0)); g.flush()
ms = marks()
tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open')
L.execute("fake_ms = fake_ms + 45000")
texts(); tap(5, 700)
g.flush()
check('Open waits for a slow full-text chain (60 s)', any('Linked page text with more' in x for x in texts()), texts())
key('back'); key('back')

# an Open answered after the article was left, and the article opened again: the article stays
tap(100, row_y(0)); g.flush()
ms = marks()
tap(ms[0][0] + 10, ms[0][1] + 6); tap_label('Open')     # not answered yet
key('back')                                               # to the list
tap(100, row_y(0)); g.flush()
t = texts()
check('a late Open answer does not replace the article opened again', 'A new report ' in t and not any('Linked page' in x for x in t), t[:10])
key('back')

print(f'{len(fails)} failure(s)')
raise SystemExit(1 if fails else 0)
