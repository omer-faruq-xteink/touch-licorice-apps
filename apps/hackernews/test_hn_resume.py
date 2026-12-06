"""Coming back where it was left (lupa): after the lock screen, the Home key or power-off the host
opens the app as a new session; on_leave keeps resume.txt and on_load puts back the list with its
position, the story with its article and page, and the comments level by level, without the
network. Back still goes story -> list -> out. Away more than an hour: the list opens as before.

  python -I apps/hackernews/test_hn_resume.py
"""
import json, os

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness of test_hackernews.py (fake ctx, HN's Firebase and Algolia, the Worker's /api/read)
_src = open(os.path.join(HERE, 'test_hackernews.py'), encoding='utf-8').read()
exec(compile(_src.split("# the list: HN's order from Firebase")[0], 'test_hackernews.py', 'exec'))

ITEMS[50000109] = {'by': 'someone', 'descendants': 0, 'id': 50000109, 'score': 9, 'time': NOW - 7200, 'type': 'story',
                   'title': 'Story number 50000109 with a title long enough to need two lines here', 'url': 'https://site5.example/post'}

# ctx.json:encode as the reader has it: nil, "limit_exceeded" past 262144 bytes
lua_type = L.eval('function(t) return type(t) end')
too_big = {'rows': False}            # True: a snapshot holding the list's rows is "too big"


def lua_to_py(v):
    if lua_type(v) != 'table':
        return v
    keys = list(v.keys())
    if not keys:
        return []
    if all(isinstance(k, int) for k in keys):
        assert sorted(keys) == list(range(1, len(keys) + 1)), keys      # mixed or sparse: the reader refuses
        return [lua_to_py(v[i]) for i in range(1, len(keys) + 1)]
    assert all(isinstance(k, str) for k in keys), keys
    return {k: lua_to_py(v[k]) for k in keys}


def encode(self, t):
    py = lua_to_py(t)
    s = json.dumps(py, ensure_ascii=False)
    if len(s.encode('utf-8')) > 262144 or (too_big['rows'] and isinstance(py, dict) and 'rows' in (py.get('list') or {})):
        return None, 'limit_exceeded'
    return s


ctx.json.encode = encode
L.execute(f"fake_now, clock_valid = {NOW}, true; ctx.clock.now = function(self) return {{ epoch_sec = fake_now, valid = clock_valid, hour = 12, minute = 0, second = 0 }} end")
on_back = L.eval("function() return on_input(ctx, {type='key', key='back'}) end")


def leave_and_back(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    g.restart()


def no_err():
    t = g.texts()
    assert not any('ERR' in x for x in t), t


# a Worker, pictures off (a picture on the page would be fetched again: the network)
g.store['settings.txt'] = 'host=https://w.example/\ntoken=tok\nimages=off'
g.restart(); answer_all()
assert len(titles()) == 23

# the article of a story on the list's second screen, at its third page: back with nothing asked
g.tap_label('Next')
assert lst().top == 9
g.tap(100, row(1)); answer_all()
assert screen() == 'story' and 'Story number 50000109' in str(A().S().row.title)
g.tap(300, 400); g.tap(300, 400)
assert A().S().page == 3 and len(A().S().pages) > 3
before = page_text()
n = len(requests)
leave_and_back()
assert screen() == 'story' and A().S().page == 3, (screen(), A().S() and A().S().page)
assert page_text() == before, (page_text(), before)
assert len(requests) == n, requests[n:]
no_err()
g.tap(50, 400)
assert A().S().page == 2
g.key('back')                                             # Back: the list it came from, at its place
assert screen() == 'list' and lst().top == 9 and 'Story number 50000109 with a title long enough to need' in page_text(), page_text()
assert len(requests) == n, requests[n:]
assert on_back() is False                                 # then out: the host asks whether to leave
print('hn resume: story, page and Back to its list OK')

# the list's position, without asking again
leave_and_back()
assert screen() == 'list' and lst().top == 9 and len(titles()) == 23, (screen(), lst().top)
assert len(requests) == n, requests[n:]
g.tap_label('Prev')
assert lst().top == 1 and 'An essay about Lisp' in g.texts()
print('hn resume: list position OK')

# comments two levels deep: back as they were; Back goes up a level, to the story, to the list
g.tap(100, row(1)); answer_all()
g.tap_label('5 comments'); answer_all()
ys = {str(d.s): int(d.y) for d in g.draw()}
g.tap(300, ys['2 replies >'] + 5); answer_all()
assert len(A().levels()) == 2 and 'Agreed.' in g.texts()
n = len(requests)
leave_and_back()
assert screen() == 'thread' and len(A().levels()) == 2, (screen(), len(A().levels()))
t = page_text()
assert 'Replies to alice' in t and 'Agreed.' in t and 'carol · ' in t, t
assert len(requests) == n, requests[n:]
g.key('back')
t = page_text()
assert len(A().levels()) == 1 and 'alice · 1 h ago' in t and 'bob · ' in t, t
g.key('back')
assert screen() == 'story' and 'The essay' in page_text() and 'An essay about Lisp' in page_text(), page_text()
assert len(requests) == n, requests[n:]
g.key('back')
assert screen() == 'list' and lst().top == 1
print('hn resume: comments, levels and Back OK')

# a long thread at its second page (opened with a long press: Back goes to the list)
hold(100, row(3)); answer_all()
assert screen() == 'thread'
g.tap(300, 300); answer_all()
assert A().level().page == 2
before = page_text()
leave_and_back()
ages = lambda s: re.sub(r'\d+ min ago', 'N min ago', s)
assert screen() == 'thread' and A().level().page == 2 and ages(page_text()) == ages(before), (A().level().page, page_text(), before)
g.tap_label('Back')
assert screen() == 'list'
no_err()
print('hn resume: comment page OK')

# a page opened from a link in the comments: back as that page; Back then goes to the list
g.tap(100, row(1)); answer_all()
g.tap_label('5 comments'); answer_all()
ms = [(int(r.x), int(r.y)) for r in g.draw() if str(r.s) == '[URL]']
g.tap(ms[0][0] + 10, ms[0][1] + 6); g.tap_label('Open'); answer_all()
assert screen() == 'story' and A().S().row.page and 'url=https%3A%2F%2Fe.example%2Fa' in requests[-1], requests[-1]
n = len(requests)
leave_and_back()
assert screen() == 'story' and A().S().row.page and 'The essay' in page_text() and len(requests) == n, (screen(), requests[n:])
g.key('back')
assert screen() == 'list'
no_err()
print('hn resume: a page from a link OK')

# away more than an hour: the list as on a new start, asked again
g.tap(100, row(1)); answer_all()
leave_and_back(61)
assert screen() == 'list' and lst().top == 1 and requests[-1].endswith('/v0/topstories.json'), (screen(), requests[-1])
answer_all()
print('hn resume: after an hour, a new start OK')

# no valid clock now: the time away is unknown, so it comes back
g.tap(100, row(1)); answer_all()
n = len(requests)
L.execute('on_leave(); clock_valid = false')
L.execute('fake_now = fake_now + 7200')
g.restart()
assert screen() == 'story' and len(requests) == n, (screen(), requests[n:])
L.execute('clock_valid = true')
g.key('back')

# Settings (and pages under it) come back as the list they were opened from
g.tap_label('Settings')
g.tap(100, 70 + 3 * 86 + 40)                              # Text size
assert screen() == 'textsize'
leave_and_back()
assert screen() == 'list' and lst().top == 1 and len(titles()) == 23
no_err()
print('hn resume: Settings as the list OK')

# the list's rows too big for one file: the story comes back, its list is asked again on Back
too_big['rows'] = True
g.tap(100, row(1)); answer_all()
n = len(requests)
leave_and_back()
assert screen() == 'story' and 'The essay' in page_text() and len(requests) == n, (screen(), requests[n:])
g.key('back')
assert screen() == 'list' and requests[-1].endswith('/v0/topstories.json'), requests[n:]
answer_all()
assert len(titles()) == 23
too_big['rows'] = False
print('hn resume: too big, the list asked again OK')

# a damaged snapshot, or another version: a new start without an error
for bad in ('{not json', '{"v":2,"screen":"story"}', '{"v":1,"screen":"story","story":{"row":5}}'):
    L.execute('on_leave()')
    g.store['resume.txt'] = bad
    g.restart()
    assert screen() == 'list' and requests[-1].endswith('/v0/topstories.json'), (bad, screen())
    answer_all()
    no_err()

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
G = L.globals()
G.busy_left = 1
n = len(requests)
g.tap(100, row(1))
assert not answer_one() and len(requests) == n and screen() == 'story', (screen(), requests[n:])
assert 'busy' not in page_text() and 'could not' not in page_text(), page_text()
assert G.run_timers() == 1
answer_all()
assert len(requests) > n and 'The essay' in page_text() and 'busy' not in page_text(), page_text()
no_err()
print('hn resume: busy host, asked again OK')
g.key('back')
assert screen() == 'list', screen()
G.busy_left = 100
g.tap(100, row(2))
for _ in range(50):
    if not G.run_timers():
        break
answer_all()
assert G.busy_left == 100 - 16 and 'Story failed: could not ask: busy' in page_text(), (G.busy_left, page_text())
assert G.run_timers() == 0 and not answer_one()
L.execute('busy_left = 0; ctx.net.request = busy_real; ctx.after = nil')
print('hn resume: busy for good, an error OK')
print('hn resume tests passed')
