"""Offline test of Hacker News (gamekit harness with a stand-in network that answers like HN's
Firebase API, Algolia's search and the rss-opds Worker's /api/read, and ctx.json): lists in HN's
order with titles from one Algolia search, paging that loads more, the last list kept, a story
with its text or the article through the Worker (and the Worker's errors), comments level by
level loaded while reading, replies and back, search, settings, ids read from the raw JSON, and
the draw-command count.

  python -I apps/hackernews/test_hackernews.py
"""
import json, os, re, sys, urllib.parse
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

NOW = 1793070000
BIG = 50242939                         # an id above 2^24: must not go through a float
requests = []
mode = {'worker': 'ok'}

TOP = [BIG] + list(range(50000101, 50000160))            # 60 ids; 50000105 is a job Algolia leaves out
ITEMS = {
    BIG: {'by': 'pg', 'descendants': 5, 'id': BIG, 'kids': [201, 202, 203], 'score': 512, 'time': NOW - 3 * 3600,
          'title': 'An essay about Lisp', 'type': 'story', 'url': 'https://www.example.com/lisp?x=1'},
    50000101: {'by': 'dang', 'descendants': 0, 'id': 50000101, 'score': 50, 'time': NOW - 600, 'type': 'story',
               'title': 'Ask HN: What are you reading?', 'text': 'Books <i>and</i> papers.<p>Second &#x27;para&#x27;.'},
    50000102: {'by': 'x', 'descendants': 40, 'id': 50000102, 'kids': list(range(400, 440)), 'score': 9, 'time': NOW - 86400 * 2,
               'title': 'A long thread', 'type': 'story', 'url': 'https://long.example/'},
    201: {'by': 'alice', 'id': 201, 'kids': [301, 302], 'parent': BIG, 'time': NOW - 3600, 'type': 'comment',
          'text': 'It&#x27;s good.<p>See <a href="https:&#x2F;&#x2F;e.example&#x2F;a">https:&#x2F;&#x2F;e.example&#x2F;a</a> &gt; here'
                  '<p>&gt; quoted text<p><pre><code>  code line 1\n  code line 2\n</code></pre>'},
    202: {'deleted': True, 'id': 202, 'parent': BIG, 'time': NOW - 3000, 'type': 'comment'},
    203: {'by': 'bob', 'id': 203, 'parent': BIG, 'time': NOW - 120, 'type': 'comment',
          'text': 'A link without spaces: https://very.long.example/' + 'path/' * 30},
    301: {'by': 'carol', 'id': 301, 'parent': 201, 'time': NOW - 1000, 'type': 'comment', 'text': 'Agreed.'},
    302: {'by': 'dave', 'id': 302, 'parent': 201, 'time': NOW - 900, 'type': 'comment', 'text': 'Not quite.', 'dead': True},
}
for k in range(400, 440):
    ITEMS[k] = {'by': f'user{k}', 'id': k, 'time': NOW - 500, 'type': 'comment', 'text': f'Comment {k}. ' + 'Words go on here. ' * 12}


FY = [(80000001, 'Rust 2.0 is out', 'https://spam.example/a'), (80000002, 'Writing a Lua VM in Rust', 'https://blog.example/lua'),
      (80000003, 'Lua tables explained', 'https://lua.example/t'), (80000004, 'Why Rust won', 'https://news.example/r'),
      (80000005, 'Gardening tips', 'https://g.example/')]


def hit(i):
    it = ITEMS.get(i, {})
    return {'objectID': str(i), 'title': it.get('title', f'Story number {i} with a title long enough to need two lines here'),
            'url': it.get('url', None if i == 50000101 else f'https://site{i % 7}.example/post'), 'points': it.get('score', i % 300),
            'num_comments': it.get('descendants', i % 50), 'author': it.get('by', 'someone'), 'created_at_i': it.get('time', NOW - 7200)}


def answer(url):
    u = urllib.parse.urlsplit(url)
    q = dict(urllib.parse.parse_qsl(u.query))
    if u.netloc == 'hacker-news.firebaseio.com':
        if u.path.endswith('stories.json'):
            return {'status': 200, 'body': json.dumps(TOP)}
        i = int(re.search(r'item/(\d+)\.json', u.path).group(1))
        return {'status': 200, 'body': json.dumps(ITEMS.get(i))}
    if u.netloc == 'hn.algolia.com':
        assert q['attributesToHighlight'] == '[]'
        if 'optionalWords' in q:                          # For you: any topic word in the title
            words = q['query'].replace('"', ' ').lower().split()
            hits = [{'objectID': str(i), 'title': t, 'url': u_, 'points': 50, 'num_comments': 3, 'author': 'a',
                     'created_at_i': NOW - 3600} for i, t, u_ in FY if any(w in t.lower().split() for w in words)]
            return {'status': 200, 'body': json.dumps({'hits': hits, 'nbPages': 3, 'page': int(q['page'])})}
        if 'query' in q:
            page = int(q['page'])
            hits = [hit(70000000 + page * 24 + k) for k in range(24)]
            return {'status': 200, 'body': json.dumps({'hits': hits, 'nbPages': 2, 'page': page})}
        ids = [int(x) for x in re.findall(r'story_(\d+)', q['tags'])]
        hits = [hit(i) for i in reversed(ids) if i != 50000105]
        return {'status': 200, 'body': json.dumps({'hits': hits})}
    if u.netloc == 'w.example':
        assert u.path == '/k/tok/api/read', u.path
        if mode['worker'] == 'old':
            return {'status': 404, 'body': json.dumps({'error': 'not found'})}
        if mode['worker'] == 'none':
            return {'status': 501, 'body': json.dumps({'error': 'no full-text service configured'})}
        body = {'url': q['url'], 'source': 'diffbot',
                'text': '# The essay\n\nLisp is a family of languages.\n\n> A quote.\n\n' + ('[[img:1]]\n\n' if 'images' in q else '')
                        + 'More text. ' * 300 + ('\n\n[[img:2]]\n\nThe end.' if 'images' in q else '')}
        if 'images' in q and mode.get('weserv'):
            body['images'] = [{'n': 1, 'w': 456, 'h': 304, 'src': 'https://images.weserv.nl/?url=https%3A%2F%2Fimg.example%2Fr%3Fu%3D1&w=456&h=304'},
                              {'n': 2, 'w': 300, 'h': 200, 'src': 'https://img.example/r?u=2'}]
        elif 'images' in q:
            body['images'] = [{'n': 1, 'w': 456, 'h': 304, 'src': 'https://img.example/r?u=1'} if not mode.get('tall') else
                              {'n': 1, 'w': 456, 'h': 640, 'src': 'https://img.example/r?u=1&w=456&h=640'},
                              {'n': 2, 'w': 300, 'h': 200, 'src': 'https://img.example/r?u=2'}]
        return {'status': 200, 'body': json.dumps(body)}
    if u.netloc == 'images.weserv.nl':                    # the resizer: the original's size, or a copy
        if 'output=json' in url:
            return {'status': 200, 'body': '{"format":"jpeg","width":1200,"height":700}'}
        return {'status': 200, 'body': b'\xff\xd8\xff\xe0 fake jpeg'}
    if u.netloc == 'img.example':
        if q['u'] == '2':
            return {'status': 404, 'body': 'gone'}
        return {'status': 200, 'body': b'\xff\xd8\xff\xe0 fake jpeg'}
    raise AssertionError(url)


g = Game(HERE)
L = g.L


def to_lua(v):
    if isinstance(v, dict):
        return L.table_from({k: to_lua(x) for k, x in v.items()})
    if isinstance(v, list):
        return L.table_from([to_lua(x) for x in v])
    return v


def request(self, opts, fn):
    requests.append(opts['url'])
    L.globals().pending_resp = to_lua(answer(opts['url']))
    L.globals().pending_fn = fn
    return L.table_from({'cancel': lambda self: None})


def decode(self, s):
    v = json.loads(s)
    if isinstance(v, (dict, list)):
        # numbers as the reader's 32-bit Lua may give them: large ids rounded like a float32 would
        def rnd(x, key=None):
            if isinstance(x, dict):
                return {k: (rnd(y, k) if k in ('id', 'kids', 'parent') else float(y) if k == 'time' else y) for k, y in x.items()}
            if isinstance(x, list):
                return [rnd(y, key) for y in x]
            if isinstance(x, int) and x > 2 ** 24:
                return float(x) + 3
            return x
        return to_lua(rnd(v))
    return v


ctx = L.globals().ctx
ctx.net = L.table_from({'request': request, 'keep_wifi': lambda self, ms: None})
ctx.json = L.table_from({'decode': decode})
L.execute('extends = 0')
ctx.budget = L.eval("{ extend = function() extends = extends + 1; return true end }")   # counted: long work asks for time
L.execute("decoded, released = 0, 0; ctx.capabilities = { image_decode = true }; ctx.image = { decode = function(self, b) decoded = decoded + 1; "
          "return { width = 456, release = function() released = released + 1 end } end }")
L.execute(f"ctx.clock.now = function(self) return {{ epoch_sec = {NOW}, hour = 12, minute = 0, second = 0 }} end")
answer_one = L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r); return true end return false end')
hold = L.eval("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); "
              "for k = 1, 3 do on_input(ctx, {type='pointer', phase='hold', gesture='long', x=x, y=y}) end; "
              "on_input(ctx, {type='pointer', phase='up', x=x, y=y}) end")
swipe = L.eval("function(g) on_input(ctx, {type='pointer', phase='up', gesture=g, x=200, y=400}) end")
A = lambda: g.api
g.restart()                                               # on_load again, with the network in place


def answer_all(limit=100):
    n = 0
    while answer_one() and n < limit:
        n += 1
    return n


def typed(s): L.eval('inputs[#inputs]')(ctx, s)
def row(k): return 64 + (k - 1) * 78 + 20
def lst(): return A().L()
def titles(): return [str(r.title) for r in lst().rows.values()]
def screen(): return str(A().screen())
def page_text(): return ' '.join(g.texts())


# the list: HN's order from Firebase, titles from one Algolia search (a job left out)
assert requests[-1].endswith('/v0/topstories.json') and 'Loading top stories...' in g.texts()
answer_one()
assert 'story_50242939%2Cstory_50000101' in requests[-1] and 'hitsPerPage=24' in requests[-1]
answer_one()
t = titles()
assert t[0] == 'An essay about Lisp' and t[1] == 'Ask HN: What are you reading?' and len(t) == 23, t
assert str(lst().rows[1].id) == str(BIG)
assert 'list_top.txt' in g.store and g.store['list_top.txt'].startswith(f'{BIG}\tAn essay about Lisp\thttps://www.example.com/lisp?x=1\t512\t5\tpg\t')
texts = g.texts()
assert 'An essay about Lisp' in texts and '512 pts · 5 comm. · example.com · 3 h ago' in texts, texts

# paging: Next past the loaded rows loads the next 24
g.tap_label('Next'); g.tap_label('Next')
assert lst().top == 17
g.tap_label('Next')
assert lst().top == 17 and 'story_50000124' in requests[-1]
answer_one()
assert lst().top == 25 and len(titles()) == 47
swipe('swipe_down')
assert lst().top == 17

# kept: the last list shows at once, then the new one replaces it
g.restart()
assert titles()[0] == 'An essay about Lisp' and len(titles()) == 23 and lst().stale
answer_all()
assert not lst().stale and len(titles()) == 23

# a story without a Worker: its address and how to read it here
g.tap(100, row(1))
assert screen() == 'story' and requests[-1].endswith(f'/item/{BIG}.json')
answer_all()
t = page_text()
assert 'An essay about Lisp' in t and '512 points · by pg · 3 h ago' in t and 'example.com' in t, t
assert 'rss-opds Worker in Settings' in ' '.join(g.texts()) and 'https://www.example.com/lisp?x=1' in ''.join(g.texts()), t
assert '5 comments' in g.texts()

# comments, loaded one by one; a deleted one left out; HTML as text; the ids exact
g.tap_label('5 comments')
assert screen() == 'thread' and requests[-1].endswith('/item/201.json')
answer_all()
assert requests[-3:] == [f'https://hacker-news.firebaseio.com/v0/item/{i}.json' for i in (201, 202, 203)], requests[-3:]
t = page_text()
for s in ['An essay about Lisp', '5 comments', 'alice · 1 h ago', "It's good.", 'See https://e.example/a  [URL]  > here', '> quoted text',
          'code line 1', 'code line 2', '2 replies >', 'bob · 2 min ago']:
    assert s in t, (s, t)
lines = [str(x) for x in g.texts()]
assert all(len(x) * 10 <= 480 for x in lines), [x for x in lines if len(x) * 10 > 480]     # long words broken
assert '- end of comments -' in page_text() or len(A().level().pages) > 1

# replies: a level down and back; a dead one left out
ys = {str(d.s): int(d.y) for d in g.draw()}
g.tap(300, ys['2 replies >'] + 5)
assert len(A().levels()) == 2 and requests[-1].endswith('/item/301.json')
answer_all()
t = page_text()
assert 'Replies to alice' in t and "It's good." in t and 'carol · 16 min ago' in t and 'Agreed.' in t and 'dave' not in t, t
assert '- end of replies -' in t
g.tap_label('Back')
assert len(A().levels()) == 1 and 'alice · 1 h ago' in g.texts()
g.tap_label('Back')
assert screen() == 'story'
g.tap_label('Back')
assert screen() == 'list'

# Ask HN: the text; a long press opens the comments at once
g.tap(100, row(2)); answer_all()
t = page_text()
assert 'Books and papers.' in t and "Second 'para'." in t and 'Worker' not in t, t
g.tap_label('Back')
hold(100, row(2))
assert screen() == 'thread'
answer_all()
assert 'No comments yet.' in g.texts()
g.tap_label('Story')
assert screen() == 'story'
g.tap_label('Back')

# a long thread: loaded while reading, not all at once
g.tap(100, row(3)); answer_all()
g.tap_label('40 comments')
answer_all()
lv = A().level()
got = len(list(lv.got.values()))
assert 4 <= got < 40 and len(lv.pages) - lv.page >= 2, (got, len(lv.pages))
g.tap(300, 300)                                            # a tap on the text turns the page
assert A().level().page == 2 and len(A().levels()) == 1
answer_all()
g.tap(50, 300)
assert A().level().page == 1
assert g.commands() < 900, g.commands()
for k in range(30):
    g.tap_label('Next'); answer_all()
assert len(list(A().level().got.values())) == 40 and '- end of comments -' in g.texts()
g.tap_label('Back'); g.tap_label('Back')

# the Worker: articles as text; its errors explained
g.tap_label('Settings')
g.tap(100, 70 + 40); typed(' https://w.example/ ')
g.tap(100, 70 + 86 + 40); typed('tok')
assert 'host=https://w.example/\ntoken=tok\n' in g.store['settings.txt']
assert '***' in page_text()
# Text size: the cell opens a page with the system sizes (Small / Medium / Large), any size in
# pixels (Smaller / Larger, a .ttf font) and a sample
L.execute('''
  ttf_on, ttf_made = true, {}
  ctx.fonts.size = function(self, px)
    assert(self == ctx.fonts, 'method call expected for size')
    if not ttf_on then return ctx.fonts.medium end
    if not ttf_made[px] then
      ttf_made[px] = setmetatable({ name = 'ttf' .. px, px = px, line_height = px + 6 }, { __index = { measure = function(_, s) return #s * 10 end } })
    end
    return ttf_made[px]
  end
  for k, f in pairs({ small = ctx.fonts.small, medium = ctx.fonts.medium, large = ctx.fonts.large }) do f.name = k end
  fcanvas = setmetatable({}, { __index = function(_, k) return function(_, ...)
    if k == 'text' then local x, y, s, o = ...; fdrawn[#fdrawn + 1] = { s = s, f = (type(o) == 'table' and type(o.font) == 'table') and o.font.name or '?' } end
  end end })
  function fdraw() fdrawn = {}; on_draw(ctx, fcanvas); return fdrawn end
''')
def fonts_of(part=''): return {str(r.f) for r in L.globals().fdraw().values() if part in str(r.s)}
g.tap(100, 70 + 3 * 86 + 40)
assert screen() == 'textsize', screen()
t = g.texts()
for label in ('Text size', 'Small', 'Medium', 'Large', 'Smaller', 'Larger', 'Back'):
    assert label in t, (label, t)
assert any('sample' in x.lower() for x in t), t
g.tap_label('Large')
assert A().cfg.size == 'large' and 'size=large' in g.store['settings.txt']
g.tap_label('Medium'); g.tap_label('Larger')                 # Medium is about 22 px: 24
assert A().cfg.size == '24' and 'size=24' in g.store['settings.txt'], g.store['settings.txt']
assert '24 px' in g.texts() and 'ttf32' in fonts_of('sample'), fonts_of('sample')
g.tap_label('Smaller'); g.tap_label('Smaller')
assert A().cfg.size == '20'
for _ in range(20): g.tap_label('Larger')
assert A().cfg.size == '40'
for _ in range(20): g.tap_label('Smaller')
assert A().cfg.size == '16'
L.globals().ttf_on = False
assert any('No .ttf font' in x for x in g.texts()), g.texts()
L.globals().ttf_on = True
g.tap_label('Medium')
assert not any('No .ttf font' in x for x in g.texts()) and A().cfg.size == 'medium'
g.tap_label('Back')                                           # Settings
assert screen() == 'settings' and 'medium' in g.texts(), g.texts()
g.tap_label('Back')
g.tap(100, row(1))
answer_all()
assert any(r.startswith('https://w.example/k/tok/api/read?max=20000&images=1&links=1&url=https%3A%2F%2Fwww.example.com%2Flisp%3Fx%3D1') for r in requests), requests[-3:]
# the picture on the first page loaded and decoded; the one further on not yet
assert requests[-1] == 'https://img.example/r?u=1' and L.globals().decoded == 1, requests[-3:]
assert A().pics()['https://img.example/r?u=1'].img and 'picture...' not in g.texts()
t = page_text()
assert 'The essay' in t and 'Lisp is a family of languages.' in t and 'A quote.' in t and 'enter your' not in t, t
d = {str(x.s): x for x in g.draw()}
assert int(d['A quote.'].x) == 40
assert len(A().S().pages) > 3
assert g.commands() < 900
# a tap turns the page: the left third back, elsewhere on; the picture left behind is released
g.tap(300, 400)
assert A().S().page == 2 and L.globals().released == 1
g.tap(50, 400)
assert A().S().page == 1
answer_all()
assert L.globals().decoded == 2                            # fetched again: pages keep no bytes
for k in range(20):
    g.tap(300, 400); answer_all()
assert 'https://img.example/r?u=2' in requests and '[picture]' in g.texts() and 'The end.' in page_text()
g.tap_label('Back')
assert L.globals().released == 2 and len(list(A().pics().keys())) == 0
# a long press on a picture: on the whole screen (tools/gamekit/imgview.lua); a double tap zooms;
# Back: the whole picture, then the story
mode['weserv'] = True
g.tap(100, row(1)); answer_all()
S = A().S()
y, k = 14, int(S.pages[S.page])
while not S.lines[k].img:
    y += int(S.lines[k].h); k += 1
hold(200, y + 20)
assert requests[-1] == 'https://images.weserv.nl/?url=https%3A%2F%2Fimg.example%2Fr%3Fu%3D1&output=json', requests[-3:]
answer_all()
assert '&w=720&h=480&fit=inside&ro=90&' in requests[-1], requests[-1]
t = g.texts()
assert 'Image 1 of 2 (turned)' in t and 'The essay' not in t, t
L.eval("function() on_input(ctx, {type='pointer', phase='up', gesture='double_tap', x=240, y=400}) end")()
assert '&precrop&' in requests[-1], requests[-1]
t = g.texts()
assert 'Loading...' in t and not any('ERR' in x for x in t), t
answer_all()
assert 'Image 1 of 2 (turned)  2x' in g.texts()
g.key('back')
t = g.texts()
assert 'Image 1 of 2 (turned)' in t and 'Image 1 of 2 (turned)  2x' not in t, t
g.key('back')
assert 'The essay' in page_text()
mode['weserv'] = False
g.tap_label('Back')
# pictures off
g.tap_label('Settings'); g.tap(300, 70 + 3 * 86 + 40)
assert A().cfg.images == 'off' and 'images=off' in g.store['settings.txt']
g.tap_label('Back'); g.tap(100, row(1)); answer_all()
assert not any('images=1' in r for r in requests[-2:]) and 'picture' not in page_text()
g.tap_label('Back'); g.tap_label('Settings'); g.tap(300, 70 + 3 * 86 + 40)
assert A().cfg.images == 'tap' and 'images=tap' in g.store['settings.txt'] and 'on tap' in g.texts(), g.texts()
# Pictures: on tap - the text asks for its pictures, none loads until one is tapped
g.tap_label('Back'); n = len(requests); g.tap(100, row(1)); answer_all()
assert any('images=1' in r for r in requests[n:]) and not any('img.example' in r for r in requests[n:]), requests[n:]
assert 'Tap to load the picture' in g.texts(), g.texts()
pr = {str(d.s): (int(d.x), int(d.y)) for d in g.draw()}
g.tap(pr['Tap to load the picture'][0] + 5, pr['Tap to load the picture'][1] + 5); answer_all()
assert any('img.example' in r for r in requests[n:]) and 'Tap to load the picture' not in g.texts(), requests[n:]
g.tap_label('Back'); g.tap_label('Settings'); g.tap(300, 70 + 3 * 86 + 40)
assert A().cfg.images == 'on' and 'automatic' in g.texts(), g.texts()
g.tap_label('Back'); g.tap(100, row(1)); answer_all()
mode['worker'] = 'old'
g.tap_label('Back'); g.tap(100, row(1)); answer_all()
assert 'the Worker is older than /api/read; update it' in page_text()
mode['worker'] = 'none'
g.tap_label('Back'); g.tap(100, row(1)); answer_all()
assert 'the Worker has no full-text service' in page_text()
g.tap_label('Back')

# tabs and search
g.tap_label('Best')
assert lst().tab == 'best' and requests[-1].endswith('/v0/beststories.json')
answer_all()
g.tap_label('Find')
typed('lisp machines')
assert 'search?tags=story&query=lisp%20machines&hitsPerPage=24&page=0' in requests[-1]
answer_all()
assert len(titles()) == 24 and '"lisp machines"' in g.texts()
g.tap_label('Next'); g.tap_label('Next'); g.tap_label('Next')
assert 'page=1' in requests[-1]
answer_all()
assert len(titles()) == 48 and lst().top == 25 and not lst().more
assert g.commands() < 900, g.commands()

# For you (1.3.0): the first tab; topics in foryou.txt, one search for them all, mutes left out
tabs = [str(t) for t in g.texts()]
FYL = 'For you' if 'For you' in tabs else 'You'          # "You" where "For you" does not fit the tab
assert tabs.index(FYL) < tabs.index('Top') and len([t for t in ('For you', 'You', 'Top', 'New', 'Best', 'Ask', 'Show', 'Find') if t in tabs]) == 7, tabs[:8]
n = len(requests)
g.tap_label(FYL)
assert lst().tab == 'foryou' and len(requests) == n and 'Add a topic' in g.texts(), g.texts()   # no topics: nothing asked
g.tap_label('Add a topic')
typed('Lua')
assert g.store['foryou.txt'] == 'lua' and 'optionalWords=lua' in requests[-1] and 'advancedSyntax=true' in requests[-1]
answer_all()
assert titles() == ['Writing a Lua VM in Rust', 'Lua tables explained'], titles()
assert 'list_foryou.txt' in g.store and 'Lua tables explained' in g.store['list_foryou.txt']
assert g.store['foryou_at.txt'] == str(NOW), g.store['foryou_at.txt']   # when: for the sleep screen
g.store['foryou.txt'] = 'rust\n-site:spam.example'
g.restart()                                               # topics: the app opens on For you
assert lst().tab == 'foryou' and 'query=rust&optionalWords=rust' in requests[-1], requests[-1]
answer_all()
assert titles() == ['Writing a Lua VM in Rust', 'Why Rust won'], titles()     # the spam.example one left out
assert any(str(t).startswith('rust · 50 pts') for t in g.texts()), [t for t in g.texts() if 'pts' in str(t)]
g.tap_label('Next')
assert 'page=1' in requests[-1], requests[-1]
answer_all()
g.store['foryou.txt'] = 'rust\n-rust'
g.restart(); answer_all()
assert titles() == [] and 'Nothing for your topics in the last 2 days.' in g.texts(), g.texts()
del g.store['foryou.txt']
g.restart()
assert lst().tab == 'top' and requests[-1].endswith('/v0/topstories.json')
answer_all()

# More / Less like this on a story; the For you page in Settings: all entries, each edited or removed
g.tap(100, row(1)); answer_all()
assert screen() == 'story' and 'More like this' in g.texts() and 'Less like this' in g.texts(), g.texts()
g.tap_label('More like this')
assert 'lisp' in g.texts() and 'essay' in g.texts() and 'about' not in g.texts(), g.texts()
g.tap_label('lisp')
assert g.store['foryou.txt'] == 'lisp', g.store.get('foryou.txt')
g.tap_label('Less like this')
assert 'site:example.com' in g.texts(), g.texts()
g.tap_label('site:example.com')
assert g.store['foryou.txt'] == 'lisp\n-site:example.com', g.store['foryou.txt']
g.tap_label('Back')
g.tap_label(FYL)
assert 'query=lisp&optionalWords=lisp' in requests[-1], requests[-1]
answer_all()
L.execute("lock_calls, lock_on = {}, false; ctx.lockscreen = { is_default = function(self) return lock_on end, "
          "set_default = function(self) lock_calls[#lock_calls + 1] = 'set'; lock_on = true end, "
          "clear_default = function(self) lock_calls[#lock_calls + 1] = 'clear'; lock_on = false end }")
g.tap_label('Settings')
assert 'For you' in g.texts(), g.texts()
g.tap_label('For you')
t = g.texts()
for s in ['lisp', 'muted site: example.com', 'Add a topic', 'Mute a word', 'Sleep screen: off']:
    assert s in t, (s, t)
g.tap_label('lisp')
assert 'Edit' in g.texts() and 'Remove' in g.texts() and 'Cancel' in g.texts()
g.tap_label('Edit'); typed('Go')
assert g.store['foryou.txt'] == 'go\n-site:example.com', g.store['foryou.txt']
g.tap_label('go'); g.tap_label('Edit'); typed('  ')
assert g.store['foryou.txt'] == '-site:example.com', g.store['foryou.txt']          # emptied: removed
g.tap_label('Add a topic'); typed('rust')
g.tap_label('Add a topic'); typed('Rust')
g.tap_label('Add a topic'); typed('lua')
g.tap_label('lua'); g.tap_label('Edit'); typed('rust')
assert g.store['foryou.txt'] == 'rust\n-site:example.com', g.store['foryou.txt']   # a topic once
g.tap_label('Mute a word'); typed('crypto')
assert g.store['foryou.txt'] == 'rust\n-crypto\n-site:example.com', g.store['foryou.txt']
g.tap_label('muted site: example.com'); g.tap_label('Remove')
g.tap_label('rust'); g.tap_label('Cancel')
assert g.store['foryou.txt'] == 'rust\n-crypto' and 'muted: crypto' in g.texts(), g.store['foryou.txt']
g.tap_label('Sleep screen: off')
g.tap_label('Every hour')
assert list(L.eval('lock_calls').values()) == ['set'] and 'lockevery=60' in g.store['settings.txt'] and 'Sleep screen: every hour' in g.texts()
g.tap_label('Sleep screen: every hour')
g.tap_label('Every 3 hours')
assert 'lockevery=180' in g.store['settings.txt'] and 'Sleep screen: every 3 hours' in g.texts()
g.tap_label('Sleep screen: every 3 hours')
g.tap_label('Off')
assert list(L.eval('lock_calls').values())[-1] == 'clear' and 'Sleep screen: off' in g.texts()
g.tap_label('Back'); g.tap_label('Back')
assert screen() == 'list' and lst().tab == 'foryou' and 'query=rust' in requests[-1], requests[-1]   # changed: asked again
answer_all()
del g.store['foryou.txt']
g.restart(); answer_all()

# leaving a screen drops what it waited for
g.tap(100, row(1))
assert A().queue() >= 1
g.tap_label('Back')
answer_all()
assert screen() == 'list'
g.no_err()

# landscape (API 2.18): Settings offers Screen; turning gives 800 x 480: the buttons at the bottom,
# 4 stories a page, Settings in three columns, a story's pages and pictures no taller than a page
L.execute("""
ctx.screen = { width = 480, height = 800 }
function ctx.screen.set_orientation(self, o)
  if o == 'landscape' then self.width, self.height = 800, 480 else self.width, self.height = 480, 800 end
  return true
end
""")
g.restart(); answer_all()
def overflow(*edges):
    """texts above the buttons past the right edge, or into the next column (10 px a character here);
    edges: where the columns end (Settings: three columns)"""
    edges = edges or (277, 538, 800)
    return [(str(r.s), int(r.x)) for r in g.draw() if int(r.y) < 384 and int(r.x) + 10 * len(str(r.s)) > next(e for e in edges if int(r.x) < e) - 8]
g.tap_label('Settings')
assert 'Screen' in g.texts(), g.texts()
assert all(int(r.y) + 22 <= 704 for r in g.draw() if str(r.s) != 'Back'), [(str(r.s), int(r.y)) for r in g.draw()]   # the note ends above the button
g.tap_label('portrait')
assert A().cfg.screen == 'landscape' and 'screen=landscape' in g.store['settings.txt'] and int(ctx.screen.width) == 800
assert any(int(r.x) > 400 for r in g.draw()) and not overflow(), overflow()
assert g.recs()['Back'][1] >= 480 - 96, g.recs()['Back']
g.tap_label('Back'); answer_all()
shown = [t for t in g.texts() if t.startswith('Story number') or t == 'An essay about Lisp']
assert 1 <= len(shown) <= 4 and g.recs()['Next'][1] >= 384 and not overflow(800), (shown, overflow(800))
top = lst().top
g.tap_label('Next')
assert lst().top == top + 4, lst().top
g.tap_label('Prev')
mode['worker'], mode['tall'] = 'ok', True
g.tap(100, 64 + 20); answer_all()
assert screen() == 'story' and all(int(r.y) < 384 - 26 for r in g.draw() if str(r.s) not in ('Back', 'Prev', 'Next') and 'comments' not in str(r.s) and '/' not in str(r.s)[-6:]), [(str(r.s), int(r.y)) for r in g.draw()]
assert not overflow(800), overflow(800)
pics = [ln for ln in A().S().lines.values() if ln.img]
tall = [ln.img for ln in pics if 'u=1' in str(ln.img.src)]
assert tall and (int(tall[0].w), int(tall[0].h)) == (233, 328) and str(tall[0].src).endswith('&w=233&h=328'), [(int(i.w), int(i.h), str(i.src)) for i in tall]
g.tap_label('Back'); g.tap_label('Settings'); g.tap_label('landscape')
assert int(ctx.screen.width) == 480 and 'screen=portrait' in g.store['settings.txt']
g.store['settings.txt'] = g.store['settings.txt'].replace('screen=portrait', 'screen=landscape')
g.restart(); answer_all()
assert int(ctx.screen.width) == 800 and lst().rows
g.no_err()

# a story at 24 px: the body in that size, the title 8 px bigger; a size out of range gives Medium
g.store['settings.txt'] = re.sub(r'size=[^\n]*', 'size=24', g.store['settings.txt'])
g.restart(); answer_all()
g.tap(100, row(1)); answer_all()
assert screen() == 'story'
f = fonts_of()
assert {'ttf24', 'ttf32'} <= f, f
for bad in ('99', '8', 'huge'):
    g.store['settings.txt'] = re.sub(r'size=[^\n]*', 'size=' + bad, g.store['settings.txt'])
    g.restart(); answer_all()
    assert A().cfg.size == 'medium', (bad, A().cfg.size)
g.no_err()
# opening and laying out articles asked for more time than a callback's 1000 ms
assert int(L.globals().extends or 0) > 0, L.globals().extends
# highlights (tools/gamekit/highlights.lua) in a story's article and in a comment, notes, the box
man = json.load(open(os.path.join(HERE, 'manifest.json'), encoding='utf-8'))
assert man['api'] == '2.33' and 'folders' in man['permissions'], man
L.execute(r"""
hpublic = {}
hfolder = {
  append = function(self, n, d) hpublic[n] = (hpublic[n] or '') .. d; return true end,
  size = function(self, n) if hpublic[n] then return #hpublic[n] end return nil, 'not_found' end,
  write = function() error('MyClippings.txt must never be rewritten') end,
}
function hsetup()
  ctx.files = ctx.files or {}
  ctx.files.folder = function(self, name) if name == 'Public' then return hfolder end return nil end
  ctx.clock.now = function(self) return { year = 2026, month = 11, day = 28, hour = 14, minute = 16, second = 7, weekday = 5, epoch_sec = 1795875360, valid = true } end
  ctx.input = ctx.input or {}
  ctx.input.keyboard_h = 300
  ctx.input.edit = function(self, opts) hedit = opts; return { close = function() end } end
end
function hptr(phase, x, y, gesture) on_input(ctx, { type = 'pointer', phase = phase, x = x, y = y, gesture = gesture }) end
""")
g.store['settings.txt'] = re.sub(r'size=[^\n]*', 'size=medium', g.store['settings.txt'].replace('screen=landscape', 'screen=portrait'))
g.restart(); L.execute('hsetup()'); answer_all()
L.execute("if ctx.screen.set_orientation then ctx.screen:set_orientation('portrait') end")
g.tap(100, row(1)); answer_all()
assert screen() == 'story'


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
    L.globals().hptr('down', x, y)
    L.globals().hptr('hold', x, y)
    if x2 is not None:
        L.globals().hptr('move', x2, y)
    L.globals().hptr('up', x2 if x2 is not None else x, y, 'long')


line = next(t for t in g.texts() if t.startswith('Lisp is a family'))
x1, y1 = word_at(line, 3)                         # "family"
x2, _ = word_at(line, 5)                          # "languages."
long_press(x1, y1, x2)
assert 'family of languages.' in str(g.store['highlights.txt']), g.store['highlights.txt']
c = clips()
assert c.startswith('An essay about Lisp (example.com)\n- Your Highlight at ') and 'family of languages.\n==========\n' in c, c
assert any(int(r.h) == 2 for r in g.rects()), 'underlined'
# a note on it, from the box
long_press(x1, y1)
assert 'Add note' in g.texts() and 'Remove highlight' in g.texts(), g.texts()
g.tap_label('Add note')
L.globals().hedit.on_end(None, 'Read later.', 'enter')
assert clips().endswith('- Your Note at ' + clips().split('- Your Note at ')[-1]) and clips().endswith('\n\nRead later.\n==========\n'), clips()[-160:]

# a comment: its own document, the clipping says whose
g.tap_label('5 comments'); answer_all()
assert screen() == 'thread'
line = next(t for t in g.texts() if t.startswith("It's good."))
cx, cy = word_at(line, 1)                         # "good."
long_press(cx, cy)
c = clips()
assert c.endswith("An essay about Lisp (Hacker News comments)\n- Your Highlight on a comment by alice | Added on Friday, 28 November 2026 14:16:07\n\ngood.\n==========\n"), c[-220:]
assert '\nc201\t' in '\n' + str(g.store['highlights.txt']), g.store['highlights.txt']
# Back with the box open closes it, not the thread
long_press(cx, cy)
assert 'Remove highlight' in g.texts()
g.key('back')
assert 'Remove highlight' not in g.texts() and screen() == 'thread'
g.no_err()
print('hackernews: highlights in stories and comments OK')
print('hackernews tests passed')
