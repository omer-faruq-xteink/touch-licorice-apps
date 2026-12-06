"""Coming back where it was left (lupa): after the lock screen, the Home key or power-off the host
opens the app as a new session; on_leave keeps resume.txt and on_load puts back the article with
its page and part, the search results or the list read before it was opened from (with their
position, so Back goes where it went), without the network. Away more than an hour: the start as
before.

  python -I apps/wikipedia/test_wikipedia_resume.py
"""
import json, os, urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness of test_wikipedia.py (fake ctx, a network answering like the MediaWiki API)
_src = open(os.path.join(HERE, 'test_wikipedia.py'), encoding='utf-8').read()
exec(compile(_src.split('\nt = g.texts()\n')[0], 'test_wikipedia.py', 'exec'))


def lua_to_py(v):
    if L.eval('function(t) return type(t) end')(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [lua_to_py(v[i]) for i in range(1, len(keys) + 1)]
    return {str(k): lua_to_py(v[k]) for k in keys}


def encode(self, t):
    s = json.dumps(lua_to_py(t), ensure_ascii=False)
    if len(s.encode('utf-8')) > 262144:
        return None, 'limit_exceeded'                 # as the reader's encoder does
    return s


L.globals().ctx.json = L.table_from({'decode': decode, 'encode': encode})
L.execute("""
fake_now = 1795942000
ctx.clock.now = function(self) return { epoch_sec = fake_now, valid = true } end
""")

# a search with many results (two screens of rows)
_answer = answer


def answer(url):
    q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
    if q.get('list') == 'search' and q.get('srsearch') == 'many' and not mode['fail']:
        body = {'query': {'search': [{'title': f'Topic {k:02d}', 'snippet': f'about {k}'} for k in range(1, 21)]}}
        return {'status': 200, 'body': json.dumps(body)}
    return _answer(url)


screen = lambda: str(A().screen())


def leave_and_back(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    g.restart()


def search(q):
    g.tap_label('Search'); type_text(q); answer_now()


# an article opened from the results, on its third page: back on that page, nothing asked;
# Back goes to the results, then home
search('istanbul')
g.tap(100, 64 + 8 + 10); answer_now()
bar(3); bar(3)
pages = int(A().art().pages)
assert int(A().art().page) == 3 and pages >= 3
mode['fail'] = True
n = len(requests)
leave_and_back()
assert screen() == 'article' and int(A().art().page) == 3 and int(A().art().pages) == pages, (screen(), A().art().page)
t = g.texts()
assert f'3/{pages}' in t and str(A().art().title) == 'Istanbul', t
assert len(requests) == n, requests[n:]
g.no_err()
bar(1)
t = g.texts()
assert screen() == 'results' and 'Istanbul' in t and 'Istanbul Airport' in t, t
bar(1)
assert screen() == 'home'
print('wikipedia resume: article page, its results, Back OK')

# the results' position (the second screen of rows); an article from there goes back to it
mode['fail'] = False
search('many')
bar(3)
t = g.texts()
assert 'Topic 09' in t and 'Topic 01' not in t, t
mode['fail'] = True
leave_and_back()
t = g.texts()
assert screen() == 'results' and 'Topic 09' in t and 'Topic 01' not in t, t
mode['fail'] = False
g.tap(100, 64 + 8 + 76 + 10); answer_now()                  # Topic 10
assert screen() == 'article' and 'Topic 10' in g.texts()
mode['fail'] = True
leave_and_back()
assert screen() == 'article' and 'Topic 10' in g.texts()
bar(1)
t = g.texts()
assert screen() == 'results' and 'Topic 10' in t and 'Topic 01' not in t, t
bar(2)
assert 'Topic 01' in g.texts()
bar(1)
print('wikipedia resume: results position OK')

# an article from the list read before: Back goes to that list
g.tap_label('Read before (2)')
g.tap(100, 64 + 8 + 76 + 10)                                # Istanbul (Topic 10 is the newest)
assert screen() == 'article' and 'Istanbul' in g.texts()
leave_and_back()
assert screen() == 'article' and 'Istanbul' in g.texts()
bar(1)
assert screen() == 'history' and 'Topic 10' in g.texts()
bar(1)
print('wikipedia resume: from the list read before OK')

# away more than an hour: home, as before
g.tap_label('Read before (2)')
g.tap(100, 64 + 8 + 10)
assert screen() == 'article'
leave_and_back(61)
assert screen() == 'home' and 'Search' in g.texts(), screen()
print('wikipedia resume: after an hour, home OK')

# no valid clock: the time away is unknown, it comes back
g.tap_label('Read before (2)')
g.tap(100, 64 + 8 + 10)
L.execute('saved_now = ctx.clock.now; ctx.clock.now = function(self) return { epoch_sec = 0, valid = false } end')
leave_and_back()
assert screen() == 'article', screen()
L.execute('ctx.clock.now = saved_now')
bar(1); bar(1)

# a long article in parts: the part and its page come back; paging back past its first page still
# fetches the part before (where the parts start is kept)
mode['fail'] = False
mode['huge'] = True
search('ataturk')
g.tap(100, 64 + 8 + 10); answer_now()
for _ in range(int(A().art().pages)):
    bar(3)
answer_now()
assert int(A().art().part) == 2
bar(3)
mode['fail'] = True
leave_and_back()
assert screen() == 'article' and int(A().art().part) == 2 and int(A().art().page) == 2, (screen(), A().art().part, A().art().page)
assert any('Part 2. Next: part 3.' in str(ln.s) for ln in A().art().lines.values())
mode['fail'] = False
bar(2); bar(2); answer_now()
assert int(A().art().part) == 1 and int(A().art().page) == int(A().art().pages), (A().art().part, A().art().page)
mode['huge'] = False
bar(1); bar(1)
print('wikipedia resume: article parts OK')

# screens over others come back as the one beneath: the keyboard over the results, the language
# box over home, a note being written over the article
search('istanbul')
g.tap_label('Search')                                       # the keyboard is up
leave_and_back()
assert screen() == 'results' and 'Istanbul Airport' in g.texts()
bar(1)
g.tap_label('Language: English')
assert 'Language' in g.texts()
leave_and_back()
assert screen() == 'home' and 'Language: English' in g.texts() and not any(x.startswith('Now:') for x in g.texts())
print('wikipedia resume: screens over others OK')

# an article too big for the encoder: it comes back on the results it was opened from
search('istanbul')
g.tap(100, 64 + 8 + 10); answer_now()
limit = {'n': 262144}


def encode(self, t):
    s = json.dumps(lua_to_py(t), ensure_ascii=False)
    return (None, 'limit_exceeded') if len(s.encode('utf-8')) > limit['n'] else s


L.globals().ctx.json = L.table_from({'decode': decode, 'encode': encode})
limit['n'] = 3000
leave_and_back()
assert screen() == 'results' and 'Istanbul Airport' in g.texts(), screen()
limit['n'] = 262144
print('wikipedia resume: too big, the results OK')

# a damaged snapshot, or one of another version: the start as before, no error
L.execute('on_leave()')
g.store['resume.txt'] = '{not json'
g.restart()
assert screen() == 'home'
g.no_err()
g.store['resume.txt'] = json.dumps({'v': 99, 'screen': 'results'})
g.restart()
assert screen() == 'home'
g.store['resume.txt'] = json.dumps({'v': 1, 'screen': 'article', 'art': {'title': 'X', 'text': 5, 'page': 'a'}})
g.restart()
assert screen() == 'home', screen()
g.no_err()

# the host still busy with a cancelled request (contract section 14): asked again, not left hanging
L.execute(r'''
timers = {}
ctx.after = function(self, ms, fn)
  assert(self == ctx, 'method call expected for after')
  local t = { ms = ms, fn = fn }
  t.cancel = function() t.off = true end
  timers[#timers + 1] = t
  return t
end
function run_timers() local ts = timers; timers = {}; for _, t in ipairs(ts) do if not t.off then t.fn() end end; return #ts end
busy_left, busy_real = 0, ctx.net.request
ctx.net.request = function(self, ...) if busy_left > 0 then busy_left = busy_left - 1; return nil, 'busy' end; return busy_real(self, ...) end
''')
L.globals().busy_left = 1
n = len(requests)
search('istanbul')
t = g.texts()
assert len(requests) == n and screen() == 'home' and not any('busy' in x or 'failed' in x for x in t), (screen(), t)
assert L.globals().run_timers() == 1
answer_now()
t = g.texts()
assert len(requests) == n + 1 and screen() == 'results' and 'Istanbul Airport' in t, (screen(), t)
g.no_err()
print('wikipedia resume: busy host, asked again OK')
bar(1)
assert screen() == 'home', screen()
L.globals().busy_left = 100
search('istanbul')
for _ in range(50):
    if not L.globals().run_timers():
        break
answer_now()
t = g.texts()
assert L.globals().busy_left == 100 - 16 and 'Search failed: busy' in t, (L.globals().busy_left, t)
L.execute('busy_left = 0; ctx.net.request = busy_real; ctx.after = nil')
print('wikipedia resume: busy for good, an error OK')
print('wikipedia resume tests passed')
