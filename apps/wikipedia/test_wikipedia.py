"""Offline test of the Wikipedia app (gamekit harness with a stand-in network that answers like
the MediaWiki API, and ctx.json): search, results, an article laid out in pages with headings,
paging, a random article, the language choice in the request, the articles kept for offline
reading, long articles in parts (also when the JSON decoder gives up on them), errors shown.

  python -I apps/wikipedia/test_wikipedia.py
"""
import json, os, re, sys, urllib.parse
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

g = Game(HERE)
L = g.L
requests = []
ARTICLE = ('Istanbul is the largest city in Turkey.\n\n== History ==\nByzantium was founded by Greek colonists.\n\n'
           '=== Ottoman period ===\nThe city became the Ottoman capital in 1453.\n\n' +
           '\n\n'.join(f'Paragraph {k}: ' + 'word ' * 60 for k in range(30)))
mode = {'fail': False, 'long': False, 'huge': False, 'cut': False, 'ascii': False}


def to_lua(v):
    if isinstance(v, dict):
        return L.table_from({k: to_lua(x) for k, x in v.items()})
    if isinstance(v, list):
        return L.table_from([to_lua(x) for x in v])
    return v


def answer(url):
    q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
    host = urllib.parse.urlsplit(url).netloc
    if mode['fail']:
        return {'status': 503, 'body': 'busy'}
    if q.get('list') == 'search':
        body = {'query': {'search': [{'title': 'Istanbul', 'snippet': 'the largest <span class="searchmatch">city</span> &amp; port'},
                                     {'title': 'Istanbul Airport', 'snippet': 'airport'}]}}
    elif q.get('generator') == 'random':
        body = {'query': {'pages': [{'title': 'Random Topic', 'extract': 'A random article.\n\n== Part ==\nText.'}]}}
    else:
        text = ARTICLE if not mode['long'] else 'x ' * 40000
        if mode['huge']:
            text = 'Mustafa Kemal Atatürk "Gazi" \\ ilk cumhurbaşkanı. 😀\n\n== Hayatı ==\n' + 'Selanik’te doğdu. ' * 12000
        body = {'normalized': [{'from': 'x', 'to': 'Mustafa Kemal Atatürk', 'title': 'wrong one'}],
                'query': {'pages': [{'pageid': 1, 'title': q.get('titles', '?'), 'extract': text}]}}
    raw = json.dumps(body, ensure_ascii=mode['ascii'])
    if mode['cut']:
        raw = raw[:15000]
    return {'status': 200, 'body': raw, 'host': host}


def request(self, opts, fn):
    url = opts['url']
    requests.append((url, dict(opts['headers'])))
    resp = answer(url)
    L.globals().pending_resp = to_lua(resp)
    L.globals().pending_fn = fn
    return L.table_from({'cancel': lambda self: None})


net = L.table_from({'request': request, 'keep_wifi': lambda self, ms: None})
L.globals().ctx.net = net
def decode(self, s):
    if len(s) > 100000:
        raise ValueError('too big for the decoder')        # as the reader's decoder gave up
    return to_lua(json.loads(s))


L.globals().ctx.json = L.table_from({'decode': decode})
L.globals().ctx.storage.remove = lambda self, n: L.globals().store.__setitem__(n, None)
answer_now = L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r) end end')
A = lambda: g.api


def type_text(s):
    L.eval('inputs[#inputs]')(L.globals().ctx, s)


def bar(k):           # 1 Back, 2 Prev, 3 Next, 4 Search / Clear
    bw = (480 - 16 - 18) // 4
    g.tap(8 + (k - 1) * (bw + 6) + bw // 2, 30)


t = g.texts()
assert 'Wikipedia' in t and 'Search' in t and 'Random article' in t and 'Read before (0)' in t and 'Language: English' in t, t

# search: the keyboard, the request (language, User-Agent), the results without HTML
g.tap_label('Search')
type_text('istanbul')
answer_now()
url, headers = requests[-1]
assert url.startswith('https://en.wikipedia.org/w/api.php?') and 'list=search' in url and 'srsearch=istanbul' in url, url
assert 'XteinkLicoriceWikipedia' in headers['User-Agent']
assert str(A().screen()) == 'results'
t = g.texts()
assert 'Istanbul' in t and 'the largest city & port' in t, t

# open a result: plain-text extract, headings, several pages
g.tap(100, 64 + 8 + 10)
answer_now()
assert 'titles=Istanbul' in requests[-1][0] and 'explaintext=1' in requests[-1][0]
assert str(A().screen()) == 'article'
art = A().art()
assert int(art.pages) >= 3, art.pages
t = g.texts()
assert 'Istanbul' in t and 'History' in t and 'Ottoman period' in t, t
assert '1/' + str(art.pages) in t
bar(3); assert int(A().art().page) == 2
g.tap(400, 400); assert int(A().art().page) == 3          # tap the right part: next page
g.tap(40, 400); assert int(A().art().page) == 2           # the left third: back

# highlights (tools/gamekit/highlights.lua): long press, drag, lift; the clipping; the underline;
# a note from the box (no Ask AI: the app has none); Back closes the box, not the article
man = json.load(open(os.path.join(HERE, 'manifest.json'), encoding='utf-8'))
assert man['api'] == '2.33' and 'folders' in man['permissions'] and man['version'] == '1.2.0', man
L.execute(r"""
hpublic = {}
ctx.files = ctx.files or {}
ctx.files.folder = function(self, name) if name == 'Public' then return {
  append = function(self, n, d) hpublic[n] = (hpublic[n] or '') .. d; return true end,
  size = function(self, n) if hpublic[n] then return #hpublic[n] end return nil, 'not_found' end,
  write = function() error('MyClippings.txt must never be rewritten') end } end return nil end
ctx.clock.now = function(self) return { year = 2026, month = 11, day = 29, hour = 9, minute = 5, second = 7, weekday = 0, epoch_sec = 1795942000, valid = true } end
ctx.input = ctx.input or {}
ctx.input.keyboard_h = 300
ctx.input.edit = function(self, opts) hedit = opts; return { close = function() end } end
function hptr(phase, x, y, gesture) on_input(ctx, { type = 'pointer', phase = phase, x = x, y = y, gesture = gesture }) end
""")


def clips():
    v = L.globals().hpublic['MyClippings.txt']
    return str(v) if v is not None else ''


def word_at(text_line, k):
    r = {str(d.s): (int(d.x), int(d.y)) for d in g.draw()}
    x, y = r[text_line]
    ws = text_line.split(' ')
    i = len(' '.join(ws[:k])) + (1 if k else 0)
    return x + i * 10 + len(ws[k]) * 5, y + 5


def long_press(x, y, x2=None):
    for ph, px in (('down', x), ('hold', x)) + ((('move', x2),) if x2 is not None else ()):
        L.globals().hptr(ph, px, y)
    L.globals().hptr('up', x2 if x2 is not None else x, y, 'long')


line = next(t for t in g.texts() if t.startswith('Paragraph') and len(t.split()) >= 5)
x1, y1 = word_at(line, 1)
x2, _ = word_at(line, 3)
want = ' '.join(line.split()[1:4])
long_press(x1, y1, x2)
assert '\twen:Istanbul\t' in '\t' + str(g.store['highlights.txt']) and want in str(g.store['highlights.txt']), g.store['highlights.txt']
c = clips()
assert c.startswith('Istanbul (Wikipedia en)\n- Your Highlight at ') and '| Added on Sunday, 29 November 2026 09:05:07\n\n' + want + '\n==========\n' in c, c
assert any(int(r.h) == 2 and r.fill for r in g.rects()), 'underlined'
assert int(A().art().page) == 2 and str(A().screen()) == 'article'
long_press(x1, y1)
t = g.texts()
assert 'Add note' in t and 'Remove highlight' in t and not any(s.startswith('Ask AI') for s in t), t
g.tap_label('Add note')
L.globals().hedit.on_end(None, 'Founded 1453?', 'enter')
assert clips().endswith('\n\nFounded 1453?\n==========\n') and '- Your Note at ' in clips(), clips()[-160:]
long_press(x1, y1)
assert 'Edit note' in g.texts()
g.key('back')
assert 'Edit note' not in g.texts() and str(A().screen()) == 'article' and int(A().art().page) == 2
# over the page: lift on its last word, the next page shows with the banner, a tap there ends it
body = sorted([(int(d.y), str(d.s)) for d in g.draw() if int(d.x) == 12 and 64 < int(d.y) < 800 - 40 and str(d.s).strip()])
last = body[-1][1]
lx, ly = word_at(last, len(last.split()) - 1)
n_clips = clips().count('==========')
long_press(lx, ly)
assert int(A().art().page) == 3 and any('The highlight goes on' in s for s in g.texts()), (A().art().page, g.texts()[:3])
first = sorted([(int(d.y), str(d.s)) for d in g.draw() if int(d.x) == 12 and 64 < int(d.y) < 760 and len(str(d.s).split()) >= 2])[0][1]
fx, fy = word_at(first, 1)
g.tap(fx, fy)
entry = clips().split('==========\n')[-2]
assert clips().count('==========') == n_clips + 1 and entry.rstrip('\n').endswith(' '.join(first.split()[:2])), entry[-120:]
assert not any('The highlight goes on' in s for s in g.texts()) and int(A().art().page) == 3
g.no_err()
print('wikipedia: highlights OK')
bar(1); assert str(A().screen()) == 'results'
bar(1); assert str(A().screen()) == 'home'

# kept for offline reading
assert 'Read before (1)' in g.texts()
files = [k for k in g.store.keys() if str(k).startswith('a_en_')]
assert len(files) == 1 and str(g.store[files[0]]).startswith('Istanbul\n')
mode['fail'] = True
g.tap_label('Read before (1)')
g.tap(100, 64 + 8 + 10)
assert str(A().screen()) == 'article' and 'Istanbul' in g.texts()      # no network needed
bar(1); bar(1)
mode['fail'] = False

# random article; a language from the list, then one typed in
g.tap_label('Random article')
answer_now()
assert 'generator=random' in requests[-1][0] and 'Random Topic' in g.texts()
bar(1)
g.tap_label('Language: English')
g.tap_label('tr')
assert 'Language: Türkçe' in g.texts() and 'lang=tr' in g.store['settings.txt']
g.tap_label('Search'); type_text('kedi'); answer_now()
assert requests[-1][0].startswith('https://tr.wikipedia.org/'), requests[-1][0]
bar(1)
g.tap_label('Language: Türkçe'); g.tap_label('Other'); type_text('EO ')
assert 'Language: eo' in g.texts()
g.tap_label('Text size: medium')
assert 'Text size: large' in g.texts()

# a failing request is reported; a long article is cut
mode['fail'] = True
g.tap_label('Random article'); answer_now()
assert any('HTTP 503' in s for s in g.texts()), g.texts()
mode['fail'] = False
mode['long'] = True
g.tap_label('Search'); type_text('long'); answer_now()
g.tap(100, 64 + 8 + 10); answer_now()
assert any('Part 1. Next: part 2.' in str(ln.s) for ln in A().art().lines.values())
mode['long'] = False
bar(1); bar(1)

# a reply too big for the JSON decoder: read straight from the text (UTF-8, quotes, \\, emoji)
for ascii_ in (False, True):
    mode['huge'], mode['ascii'] = True, ascii_
    g.tap_label('Search'); type_text('ataturk'); answer_now()
    g.tap(100, 64 + 8 + 10); answer_now()
    assert str(A().screen()) == 'article', (ascii_, A().status())
    lines = [str(ln.s) for ln in A().art().lines.values()]
    assert 'Atatürk "Gazi" \\ ilk cumhurbaşkanı. 😀' in ' '.join(lines), lines[:6]
    assert 'Hayatı' in lines and any('Part 1. Next: part 2.' in l for l in lines)
    # past the last page: part 2 is fetched and starts where part 1 ended; back again
    first_part = ' '.join(lines)
    pages = int(A().art().pages)
    for _ in range(pages):
        bar(3)
    answer_now()
    assert int(A().art().part) == 2 and int(A().art().page) == 1
    second = ' '.join(str(ln.s) for ln in A().art().lines.values())
    assert 'Selanik’te doğdu.' in second and 'Gazi' not in second, second[:300]
    assert 'Part 2. Next: part 3.' in second
    bar(2); answer_now()
    assert int(A().art().part) == 1 and int(A().art().page) == int(A().art().pages)
    bar(1); bar(1)
# a reply cut short: what came is shown, and said so
mode['cut'] = True
g.tap_label('Search'); type_text('ataturk'); answer_now()
g.tap(100, 64 + 8 + 10); answer_now()
lines = [str(ln.s) for ln in A().art().lines.values()]
assert str(A().screen()) == 'article' and any('did not arrive' in l for l in lines), lines[-3:]
mode['cut'] = mode['huge'] = mode['ascii'] = False
bar(1); bar(1)
g.restart()
assert 'Read before (3)' in g.texts() and 'Language: eo' in g.texts(), g.texts()    # Istanbul in en and in eo (kept once each), Random Topic

# offline packs: a small pack in wiki2pack.py's format, three files sorted by title
titles = sorted([f'Article {k:03d}' for k in range(300)] + ['Ankara', 'Apple', 'Zebra', 'Éclair'],
                key=lambda t: t.encode('utf-8').lower())
files, index = {}, []
for k in range(3):
    part = titles[k * 102:(k + 1) * 102]
    files[f'wen_a{k:03d}.txt'] = ''.join(f'{t}\t{t} is an article.\\nSecond line.\n' for t in part)
    index.append(f'wen_a{k:03d}.txt\t{part[0]}\t{part[-1]}\t{len(part)}')
for fn, text in files.items():
    g.store[fn] = text
g.store['wen_shards.tsv'] = '\n'.join(index) + '\n'
g.store['wen_info.txt'] = 'name=Test pack\nlang=en\narticles=304\nshards=3\n'
g.L.globals().ctx.storage.list = lambda self: g.L.table_from([k for k in g.store.keys()])
g.store['source.txt'] = None
g.restart()
assert str(A().screen()) == 'sources', A().screen()
t = g.texts()
assert 'Test pack' in t and any('304 articles' in x for x in t) and any(x.startswith('Online') for x in t), t
g.tap(100, 64 + 8 + 76 + 10)                       # the pack
assert str(A().screen()) == 'home' and A().source() is not None
assert any('Test pack' in x and 'offline' in x for x in g.texts())
# search by the start of a title, across a file boundary, letters folded
g.tap_label('Search'); type_text('article 10')
assert str(A().screen()) == 'results'
found = [str(r.title) for r in A().results().values()]
assert found == [f'Article {k}' for k in range(100, 110)], found
assert not requests or 'article 10' not in requests[-1][0]                # no network
g.tap(100, 64 + 8 + 10)
assert str(A().screen()) == 'article' and 'Article 100' in g.texts() and 'Article 100 is an article.' in g.texts()
bar(1); bar(1)
g.tap_label('Search'); type_text('ap')
assert [str(r.title) for r in A().results().values()] == ['Apple']
bar(1)
g.tap_label('Search'); type_text('zz')
assert len(list(A().results().values())) == 0 and 'No title starts with that.' in g.texts()
bar(1)
# random, then read before: from the pack, and Forget leaves the pack alone
g.tap_label('Random article')
assert str(A().screen()) == 'article'
bar(1)
before = [k for k in g.store.keys() if str(k).startswith('wen_')]
g.tap_label('Read before (5)')
assert 'Test pack' in g.texts()
bar(4); g.tap_label('Forget')
assert [k for k in g.store.keys() if str(k).startswith('wen_')] == before
bar(1)
# back to the sources: online again, remembered after a restart
g.tap_label('Online and other packs')
assert str(A().screen()) == 'sources'
g.tap(100, 64 + 8 + 10)
assert A().source() is None and any('wikipedia.org' in x for x in g.texts())
g.restart()
assert str(A().screen()) == 'home' and A().source() is None
# the pack in the user folder (ctx.files, AppFiles/<app_id>) instead of the private files: read
# in 64 KB pieces, so a file over 64 KB comes back whole
user = {}
for k in [k for k in list(g.store.keys()) if str(k).startswith('wen_')]:
    user[str(k)] = g.store[k]
    g.store[k] = None
long_text = 'x' * 70000
user['wen_a000.txt'] = f'Aardvark\tAardvark {long_text}\\nend.\n' + user['wen_a000.txt']
user['wen_shards.tsv'] = user['wen_shards.tsv'].replace('wen_a000.txt\t', 'wen_a000.txt\tAardvark\t', 1)
user['wen_shards.tsv'] = '\n'.join(l if not l.startswith('wen_a000.txt\tAardvark\t') else
                                  '\t'.join([l.split('\t')[0], 'Aardvark'] + l.split('\t')[3:]) for l in user['wen_shards.tsv'].split('\n'))
reads = []
def f_read(self, name, off=0, ln=65536):
    reads.append((str(name), off, ln))
    t = user.get(str(name))
    return None if t is None else t.encode('utf-8')[off:off + min(ln, 65536)].decode('utf-8', 'ignore')
g.L.globals().ctx.files = g.L.table_from({'exists': lambda self, n: str(n) in user, 'read': f_read,
                                          'list': lambda self: g.L.table_from([g.L.table_from({'name': n, 'size': len(t)}) for n, t in user.items()]),
                          'path': '/AppFiles/u-1234abcd'})
g.store['source.txt'] = None
g.restart()
assert str(A().screen()) == 'sources' and 'Test pack' in g.texts(), g.texts()
g.tap(100, 64 + 8 + 76 + 10)
g.tap_label('Search'); type_text('aardvark')
assert [str(r.title) for r in A().results().values()] == ['Aardvark'], list(A().results().values())
assert any(n == 'wen_a000.txt' and off == 65536 for n, off, _l in reads), reads[-4:]      # read in two pieces
g.tap(100, 64 + 8 + 10)
assert str(A().screen()) == 'article' and 'Aardvark' in g.texts(), g.texts()[:3]   # 70 KB, whole
bar(1); bar(1)
g.tap_label('Search'); type_text('article 10')
assert [str(r.title) for r in A().results().values()][:2] == ['Article 100', 'Article 101']
bar(1)
# Back acts on its release (only the up event's answer counts): results -> home -> the sources; on the
# sources it is left to the host, which offers to exit
back = lambda phase: g.L.eval(f"on_input(ctx, {{type='key', key='back', phase='{phase}'}})")
g.tap_label('Search'); type_text('article 10')
assert str(A().screen()) == 'results'
assert back('down') is True and str(A().screen()) == 'results'
assert back('up') is True and str(A().screen()) == 'home'
assert back('down') is True and back('up') is True and str(A().screen()) == 'sources'
assert back('down') is True and back('up') is False and str(A().screen()) == 'sources'
# no packs anywhere: the home screen says where they go
user.clear()
g.L.execute("source_name = nil")
g.store['source.txt'] = None
g.restart()
t = g.texts()
assert 'Offline packs (wiki2pack.py) go in' in t and '/AppFiles/u-1234abcd' in t, t
# without packs home is the outermost screen: Back there is left to the host
assert str(A().screen()) == 'home'
assert back('down') is True and back('up') is False and str(A().screen()) == 'home'
g.no_err()
print('wikipedia tests passed')
