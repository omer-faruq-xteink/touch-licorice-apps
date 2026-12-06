"""Coming back where it was left (lupa): after the lock screen, the Home key or power-off the host
opens the app as a new session; on_leave keeps resume.txt and on_load puts back the screen, the
list with its position and cursors, and the article (or the part of a long document) with its
page, without the network. Away more than an hour: the menu, as before.

  python -I apps/readwise/test_readwise_resume.py
"""
import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness of the main test (fake ctx, Reader's API with an Inbox of 20 documents, Later, tags)
_src = open(os.path.join(HERE, 'test_readwise.py'), encoding='utf-8').read()
exec(compile(_src.split('# no token: Settings; the token typed in is saved')[0], 'test_readwise.py', 'exec'))


def lua_to_py(v):
    if L.eval('function(t) return type(t) end')(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [lua_to_py(v[i]) for i in range(1, len(keys) + 1)]
    return {str(k): lua_to_py(v[k]) for k in keys}


L.globals().py_json_encode = lambda t: json.dumps(lua_to_py(t), ensure_ascii=False)
L.execute(r'''
ctx.json.encode = function(self, t) assert(self == ctx.json); return py_json_encode(t) end
local w = ctx.storage.write
ctx.storage.write = function(self, n, d) assert(#d <= 262144, 'file over 256 KB: ' .. n); return w(self, n, d) end
fake_now, clock_valid = 1793400000, true
ctx.clock.now = function() return { epoch_sec = fake_now, valid = clock_valid } end
''')


def restart():
    global g
    L.execute(f"dofile([[{SRC}]])")
    g = L.globals()
    g.pending = L.table()
    g.on_load(g.ctx)
    g.flush()
    return g


def leave_and_back(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    return restart()


def no_err():
    t = texts()
    assert not any('ERR' in x for x in t), t
    return t


def is_menu(t):
    return 'Readwise Reader' in t and 'Inbox' in t and 'Shortlist' in t


para = lambda k: f'<p>Para {k}: some words of a long book, said again and again to fill it.</p>\n'
book = doc(70, title='A long book', category='epub', location='later', _html=''.join(para(k) for k in range(2500)))
later.append(book)
docs[book['id']] = book

g.store['config.txt'] = 'token=rwTOKEN123456\nsize=default\nimages=0\nscreen=portrait\nhlsync=manual'
restart()
assert is_menu(texts()), texts()

# an article: back on its page, nothing asked; Back goes to its list, then the menu
tap(*MENU(0)); g.flush()
tap(100, row_y(4)); g.flush()
assert '01doc0004&withHtmlContent=true' in calls[-2][1], calls[-2:]
key('right'); key('right')
assert page_ind()[0] == 3, page_ind()
n = len(calls)
leave_and_back()
t = no_err()
assert page_ind()[0] == 3 and 'Back' in t, t
assert len(calls) == n, calls[n:]
assert str(g.store['pos.txt']).splitlines()[-1].startswith('01doc0004 0.'), g.store['pos.txt']
key('back'); g.flush()
t = texts()
assert 'Story 0' in t and 'Story 11' in t and any('1-12 / 12+' in x for x in t), t
assert len(calls) == n, calls[n:]
key('back')
assert is_menu(texts()), texts()
print('readwise resume: article page and its list OK')

# the list: its rows and the cursor of the next page come back
tap(*MENU(0)); g.flush()
n = len(calls)
leave_and_back()
assert 'Story 0' in no_err() and len(calls) == n, calls[n:]
tap(*BAR(2)); g.flush()
assert calls[-1][1].endswith('&location=new&pageCursor=cur2'), calls[-1]
t = texts()
assert 'Story 12' in t and 'Story 19' in t and 'Story 0' not in t, t
# its position (the second screen of rows), without asking again
n = len(calls)
leave_and_back()
t = no_err()
assert 'Story 12' in t and 'Story 19' in t and 'Story 0' not in t, t
assert len(calls) == n, calls[n:]
key('left')
assert 'Story 0' in texts(), texts()
key('right')
print('readwise resume: list cursor and position OK')

# an article opened from the preview: Back goes to that preview, then the list
long_press(100, row_y(2))
assert 'Summary of story 14.' in texts(), texts()
tap_label('Open'); g.flush()
n = len(calls)
leave_and_back()
no_err()
assert page_ind()[0] == 1 and len(calls) == n, calls[n:]
key('back'); g.flush()
assert 'Summary of story 14.' in texts(), texts()
key('back')
t = texts()
assert 'Story 14' in t and 'Story 0' not in t, t
print('readwise resume: article from the preview OK')

# away more than an hour: the menu as before
leave_and_back(61)
assert is_menu(no_err()), texts()
print('readwise resume: after an hour, the menu OK')

# the clock not known: it comes back anyway
tap(*MENU(0)); g.flush()
L.execute('clock_valid = false')
leave_and_back(600)
assert 'Story 0' in no_err(), texts()
L.execute('clock_valid = true')
key('back')

# a part of a long document: back in that part at its page; on to the next part from the kept file
tap(*MENU(1)); g.flush()
tap_label('A long book'); g.flush()
assert any('part 1' in x for x in texts()), texts()
now, total = page_ind()
for _ in range(total - now + 1): key('right')
g.flush()
assert any('part 2' in x for x in texts()), texts()
key('right')
assert page_ind()[0] == 2, page_ind()
before = texts()
n = len(calls)
leave_and_back()
t = no_err()
assert t == before and len(calls) == n, (calls[n:], t)
now, total = page_ind()
for _ in range(total - now): key('right')
assert 'Next part (3)  >' in texts(), texts()
key('right'); g.flush()
assert any('part 3' in x for x in texts()) and len([c for c in calls[n:] if 'withHtmlContent' in c[1]]) == 0, calls[n:]
key('back'); g.flush()
assert 'A long book' in texts() and 'Later one' in texts(), texts()
key('back')
print('readwise resume: a part of a long document OK')

# the tags, without asking again
tap(*MENU(5)); g.flush()
assert 'Big Ideas' in texts(), texts()
n = len(calls)
leave_and_back()
assert 'Big Ideas' in no_err() and len(calls) == n, calls[n:]
key('back')
assert is_menu(texts()), texts()
print('readwise resume: tags OK')

# Settings comes back as the menu
tap(*MENU(7))
assert 'Access token (readwise.io/access_token)' in texts()
leave_and_back()
assert is_menu(no_err()), texts()
print('readwise resume: Settings comes back as the menu OK')

# a damaged snapshot: the menu
tap(*MENU(0)); g.flush()
L.execute('on_leave()')
g.store['resume.txt'] = '{not json'
restart()
assert is_menu(no_err()), texts()
g.store['resume.txt'] = '{"v":1,"screen":"article","list":{"kind":"new","top":1,"items":[5,"x"]},"art":{"data":5}}'
restart()
assert is_menu(no_err()), texts()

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
g.busy_left = 1
n = len(calls)
tap(*MENU(0)); g.flush()
t = texts()
assert len(calls) == n and not any('busy' in x for x in t) and 'Story 0' not in t, t
assert g.run_timers() == 1
g.flush()
t = no_err()
assert len(calls) > n and 'Story 0' in t and not any('busy' in x or '(offline)' in x for x in t), t
print('readwise resume: busy host, asked again OK')
key('back')
g.busy_left = 100
tap(*MENU(0)); g.flush()
for _ in range(100):
    if not g.run_timers():
        break
    g.flush()
t = texts()
# each request tried 16 times (the first and 15 more), then the list's kept copy, and why
assert 'offline: busy' in t and (100 - g.busy_left) % 16 == 0 and g.busy_left < 100, (g.busy_left, t)
assert not any(x.startswith('connecting') or x.startswith('loading') for x in t), t
L.execute('busy_left = 0; ctx.net.request = busy_real; ctx.after = nil')
key('back')
print('readwise resume: busy for good, an error OK')
print('readwise resume tests passed')
