"""Web: the links of home and list pages (the Worker's linklist=1, gamekit harness as
test_web_page.py): pages are asked with linklist=1; a page with no text shows only its links, a
short one its text then "Links on this page"; a tap on one opens it and Back returns; the page
Menu jumps to them; a long article has no such list.

  python -I apps/web/test_web_linklist.py
"""
import json, os, urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'test_web_page.py'), encoding='utf-8').read()
exec(_src.split("search('tea'); answer_one()")[0])

_answer_ll = answer
LL = [{'t': f'Section {k}', 'u': f'https://home.example/s{k}'} for k in range(1, 31)] + [{'t': 'Elsewhere', 'u': 'https://other.example/'}]


def answer(opts):                                          # noqa: F811
    u = urllib.parse.urlsplit(opts['url'])
    q = dict(urllib.parse.parse_qsl(u.query))
    if u.netloc == 'w.example' and q.get('url', '').rstrip('/') == 'https://home.example':
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'source': 'links', 'text': '', 'linklist': LL})}
    if u.netloc == 'w.example' and q.get('url', '').rstrip('/') == 'https://short.example':
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'source': 'x', 'text': 'A short welcome text.', 'linklist': LL[:3]})}
    if u.netloc == 'w.example' and q.get('url', '').startswith('https://home.example/s'):
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'text': 'Inside ' + q['url'].rsplit('/', 1)[1] + '.'})}
    return _answer_ll(opts)


search('home.example')
r = requests[-1]
check('pages are asked with linklist=1', 'linklist=1' in r['url'] and 'links=1' in r['url'], r['url'])
answer_all()
t = texts()
check('no text: the links only', 'Links on this page' in t and 'Section 1' in t and not any('No page text' in x for x in t), t[:12])
check('a link row shows its site', any('home.example' in x for x in t), t[:14])
p = where('Section 2')
n = len(requests)
g.tap(440, p[1] + 5)                                      # the empty end of the row: not the link
check('a tap past the link text does not open it', len(requests) == n and 'QR code' not in texts(), texts()[-6:])
pg_after = int(A().PG().page)
if pg_after != 1:                                          # it turned the page: come back
    g.tap_label('Prev')
g.tap(p[0] + 5, p[1] + 5)
t = texts()
check('a tap on a row: the link box, Open / Links / QR code / Close', len(requests) == n and all(b in t for b in ('Open', 'Links', 'QR code', 'Close'))
      and any('home.example/s2' in x for x in t), t[-10:])
g.key('back')                                             # close the box
# a long press on a row: the box opens, and lifting that finger does not press the button under it
p = where('Section 2')
n = len(requests)
L.globals().hptr('down', p[0] + 5, p[1] + 5)
for _ in range(3):
    L.globals().hptr('hold', p[0] + 5, p[1] + 5, 'long')
check('long press: the box is open', 'Links' in texts() and 'QR code' in texts(), texts()[-8:])
box = {str(d.s): (int(d.x), int(d.y)) for d in g.draw()}
L.globals().hptr('up', box['Open'][0] + 5, box['Open'][1] + 5, 'long')   # the same finger lifted over a button
check('the lift of that press does not tap the box', len(requests) == n and 'QR code' in texts(), (len(requests) - n, texts()[-6:]))
p = where('Open'); g.tap(p[0] + 5, p[1] + 5)
check('Open opens that link','url=https%3A%2F%2Fhome.example%2Fs2' in requests[-1]['url'] and 'linklist=1' in requests[-1]['url'], requests[-1]['url'])
answer_all()
check('the linked page', any('Inside s2.' in x for x in texts()), texts()[:6])
g.key('back')
check('Back: the links page again', 'Links on this page' in texts() and screen() == 'page', texts()[:6])
for _ in range(10):                                       # later pages of the list (a tap on a row opens it)
    if 'Elsewhere' in texts():
        break
    g.tap_label('Next')
check('the list goes on over pages', 'Elsewhere' in texts(), texts()[-8:])
g.key('back')

# a short text: the text, then its links; the Menu jumps to them
search('short.example'); answer_all()
t = texts()
check('short text: text then links', 'A short welcome text.' in t and 'Links on this page' in t and t.index('A short welcome text.') < t.index('Links on this page'), t[:12])
g.tap_label('Menu')
check('Menu: Links on this page', 'Links on this page' in texts(), texts())
g.tap_label('Links on this page')
check('the Menu item shows the links', 'Section 1' in texts(), texts()[:10])
g.key('back')

# the preview's Links: only the page's links, asked with linklist=always, even for a long article
_answer_ll2 = answer


def answer(opts):                                          # noqa: F811
    u = urllib.parse.urlsplit(opts['url'])
    q = dict(urllib.parse.parse_qsl(u.query))
    if u.netloc == 'w.example' and q.get('linklist') == 'always' and q.get('url') == 'https://b1.example/':
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'source': 'x', 'text': 'A long article. ' * 300, 'linklist': LL[:5]})}
    return _answer_ll2(opts)


search('tea'); answer_one()
hold(200, A().row_y(1) + 20)
g.tap_label('Links')
r = requests[-1]
check('Links asks linklist=always', 'linklist=always' in r['url'] and 'url=https%3A%2F%2Fb1.example%2F' in r['url'], r['url'])
answer_all()
t = texts()
check('Links: the list only, not the article', 'Links on this page' in t and 'Section 1' in t and not any('A long article' in x for x in t), t[:10])
p = where('Section 3'); g.tap(p[0] + 5, p[1] + 5)
p = where('Links'); g.tap(p[0] + 5, p[1] + 5)
check('the box\'s Links: that page\'s links, linklist=always', 'url=https%3A%2F%2Fhome.example%2Fs3' in requests[-1]['url'] and 'linklist=always' in requests[-1]['url'], requests[-1]['url'])
answer_all()
check('a links-only page again (this one has none: it says so)', any('No links found on this page' in x for x in texts()), texts()[:6])
g.key('back')
check('Back: the links list again', 'Links on this page' in texts() and screen() == 'page', texts()[:6])
g.key('back')
check('Back: the results', screen() == 'results', screen())
g.key('back')

# a long article: no list, and no Menu item
search('tea'); answer_one()
g.tap(200, A().row_y(1) + 20); answer_all()
check('a long article: no links list', 'Links on this page' not in ' '.join(texts()), texts()[:8])
pg_before = int(A().PG().page)
g.tap(400, 500)                                           # read on to page 2
pg_reading = int(A().PG().page)
g.tap_label('Menu')
check('Menu: Links on this page on an article too', 'Links on this page' in texts(), texts())
g.tap_label('Links on this page')
r = requests[-1]
check('it opens the links as a new page (linklist=always)', 'linklist=always' in r['url'] and 'url=https%3A%2F%2Fb1.example%2F' in r['url'] and screen() == 'page', r['url'])
answer_all()
check('the links page', 'Links on this page' in texts() and 'Section 1' in texts(), texts()[:8])
g.key('back')
check('Back: the article, at the same place', int(A().PG().page) == pg_reading and pg_reading > pg_before and 'Links on this page' not in ' '.join(texts()), (int(A().PG().page), pg_reading))
g.key('back')

g.no_err()
print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
