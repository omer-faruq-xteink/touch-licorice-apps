"""Coming back where it was left (lupa): after the lock screen, the Home key or power-off the host
opens the app as a new session; on_leave keeps resume.txt and on_load puts back the screen, the
list with its position and the article with its page, without the network. Away more than an
hour: the menu, as before.

  python -I apps/wallabag/test_wallabag_resume.py
"""
import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness of the main test (fake ctx, a wallabag server with 30 entries and two tags)
_src = open(os.path.join(HERE, 'test_wallabag.py'), encoding='utf-8').read()
exec(compile(_src.split('# ---- no settings: the app opens on Settings')[0], 'test_wallabag.py', 'exec'))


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
fake_now, clock_valid = now_sec, true
ctx.clock.now = function() return { epoch_sec = fake_now, valid = clock_valid, hour = 11, minute = 0, second = 0 } end
''')


def restart():
    global g
    g = load()
    return g


def leave_and_back(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    return restart()


def no_err():
    t = texts()
    assert not any('ERR' in x for x in t), t
    return t


def page_ind():
    for x in texts():
        m = re.fullmatch(r'(\d+)/(\d+)', x)
        if m:
            return int(m.group(1)), int(m.group(2))
    raise AssertionError(texts())


def is_menu(t):
    return 'wallabag' in t and 'Tags' in t and 'tester at wb.example.org' in t


store['config.txt'] = 'host=wb.example.org\nclient_id=cid\nclient_secret=sec\nusername=tester\npassword=pw\nsize=default\nimages=0\nscreen=portrait'
store['token.txt'] = f'access=A1\nrefresh=R1\nexpires={NOW + 10 ** 6}'
restart()
assert is_menu(texts()), texts()

# an article: back on its page, nothing asked; Back goes to its list, then the menu
tap(*MENU(0)); g.flush()
tap(100, row_y(2)); g.flush()
assert calls[-1][1].startswith(BASE + '/api/entries/1003.json'), calls[-1]
key('right'); key('right')
assert page_ind()[0] == 3, page_ind()
n = len(calls)
leave_and_back()
t = no_err()
assert page_ind()[0] == 3 and 'Back' in t, t
assert len(calls) == n, calls[n:]
key('back'); g.flush()
t = texts()
assert 'Story 1' in t and 'Story 12' in t and any('1-12 / 12+' in x for x in t), t
assert any(x.startswith('site0.com') and x.endswith('%') for x in t), t      # its position, kept at on_leave
key('back')
assert is_menu(texts()) and len(calls) == n, calls[n:]
print('wallabag resume: article page and its list OK')

# the list's position (its second screen of rows), without asking again
tap(*MENU(0)); g.flush()
tap(*BAR(2)); g.flush()
t = texts()
assert 'Story 13' in t and 'Story 1' not in t, t
n = len(calls)
leave_and_back()
t = no_err()
assert 'Story 13' in t and 'Story 24' in t and 'Story 1' not in t, t
assert len(calls) == n, calls[n:]
key('left')
assert 'Story 1' in texts(), texts()
key('right')
tap(*BAR(2)); g.flush()                                   # Next asks for page 3 with the same page size
assert 'page=3' in calls[-1][1] and 'perPage=12' in calls[-1][1], calls[-1]
assert 'Story 25' in texts(), texts()
key('left')
print('wallabag resume: list position OK')

# an article opened from the preview: Back goes to that preview, then the list
long_press(100, row_y(1))
assert 'Open' in texts() and 'Back' not in texts(), texts()
tap_label('Open')
assert calls[-1][1].startswith(BASE + '/api/entries/1014.json'), calls[-1]
n = len(calls)
leave_and_back()
no_err()
assert page_ind()[0] == 1 and len(calls) == n, calls[n:]
key('back'); g.flush()
t = texts()
assert 'Open' in t and 'Story 14' in t and 'Back' not in t, t
key('back')
t = texts()
assert 'Story 14' in t and 'Story 1' not in t and 'Back' in t, t
print('wallabag resume: article from the preview OK')

# away more than an hour: the menu as before
tap(100, row_y(1)); g.flush()
leave_and_back(61)
assert is_menu(no_err()), texts()
print('wallabag resume: after an hour, the menu OK')

# the clock not known: it comes back anyway
tap(*MENU(0)); g.flush()
L.execute('clock_valid = false')
leave_and_back(600)
assert 'Story 1' in no_err(), texts()
L.execute('clock_valid = true')

# the tags, without asking again
key('back')
tap(*MENU(3)); g.flush()
assert 'Tech' in texts(), texts()
n = len(calls)
leave_and_back()
assert 'Tech' in no_err() and len(calls) == n, calls[n:]
key('back')
assert is_menu(texts()), texts()
print('wallabag resume: tags OK')

# Settings comes back as the menu
tap(*MENU(5))
assert 'Client ID' in texts()
leave_and_back()
assert is_menu(no_err()), texts()
print('wallabag resume: Settings comes back as the menu OK')

# an article of the offline articles: back on it, Back to the offline list (from the card)
tap(*MENU(0)); g.flush()
long_press(100, row_y(3))
tap_label('Offline')
key('back'); key('back')
tap(*MENU(4)); g.flush()
assert 'Story 4' in texts(), texts()
tap(100, row_y(0)); g.flush()
key('right')
n = len(calls)
leave_and_back()
assert page_ind()[0] == 2 and len(calls) == n, calls[n:]
key('back'); g.flush()
t = no_err()
assert 'Story 4' in t and any(x.startswith('Offline articles') for x in t), t
key('back')
print('wallabag resume: offline article OK')

# a damaged snapshot: the menu
tap(*MENU(0)); g.flush()
L.execute('on_leave()')
store['resume.txt'] = '{not json'
restart()
assert is_menu(no_err()), texts()
store['resume.txt'] = '{"v":1,"screen":"article","list":{"kind":"unread","top":1,"items":[5,"x"]},"art":{"data":5}}'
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
assert len(calls) == n and not any('busy' in x for x in t) and 'Story 1' not in t, t
assert g.run_timers() == 1
g.flush()
t = no_err()
assert len(calls) > n and 'Story 1' in t and not any('busy' in x or '(offline)' in x for x in t), t
print('wallabag resume: busy host, asked again OK')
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
print('wallabag resume: busy for good, an error OK')
print('wallabag resume tests passed')
