"""Coming back where it was left (lupa): after the lock screen, the Home key or power-off the host
opens the app as a new session; on_leave keeps resume.txt and on_load puts back the screen, the
list with its position and the article with its page, without the network. Away more than an
hour: the menu, as before.

  python -I apps/rss/test_rss_resume.py
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness of the offline tests (fake ctx, a Worker with two accounts, the News collection)
_src = open(os.path.join(HERE, 'test_rss_offline.py'), encoding='utf-8').read()
exec(compile(_src.split('# ---- keep from the preview')[0], 'test_rss_offline.py', 'exec'))

CF[('1', '/api/list?kind=starred')] = {'title': 'Starred', 'page': 1, 'has_more': False,
                                       'items': [cf_item(i, f'Star {i}') for i in range(301, 331)]}


def leave_and_back(minutes=1):
    global g
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    g = restart()
    return g


def to_menu():
    for _ in range(5):
        key('back')
    assert 'My feeds' in texts(), texts()


# an article of a CommaFeed list: back on the article, nothing asked; Back goes to its list, then the account
tap_label('Work'); g.flush()
tap_label('Unread'); g.flush()
tap_label('Work two'); g.flush()
assert 'Work two text.' in texts(), texts()
n = len(requests)
leave_and_back()
t = texts()
assert 'Work two text.' in t and not any('ERR' in x for x in t), t
assert len(requests) == n, requests[n:]
key('back')
t = texts()
assert 'Work one' in t and 'Work two' in t, t
key('back')
assert 'Unread' in texts() and 'Starred' in texts(), texts()
print('rss resume: CommaFeed article and its list OK')

# the page of a long article
key('back')
tap_label('Home'); g.flush()
tap_label('Unread'); g.flush()
tap_label('Home one'); g.flush()
key('right'); key('right')
pg = [x for x in texts() if x.startswith('3/')]
assert pg, texts()
leave_and_back()
assert pg[0] in texts(), (pg, texts())
print('rss resume: article page OK')

# away more than an hour: the menu as before
leave_and_back(61)
t = texts()
assert t[2:8] == ['Work', 'Home', 'My feeds', 'News', 'Offline (0)', 'Settings'], t
print('rss resume: after an hour, the menu OK')

# the list's position (its second screen of rows), without asking again
tap_label('Work'); g.flush()
tap_label('Starred'); g.flush()
key('right')
t = texts()
assert 'Star 313' in t and 'Star 301' not in t, t
n = len(requests)
leave_and_back()
t = texts()
assert 'Star 313' in t and 'Star 301' not in t, t
assert len(requests) == n, requests[n:]
key('left')
assert 'Star 301' in texts(), texts()
print('rss resume: list position OK')

# a feed on the reader, in a folder: the article, then its list, the folder, the collection
to_menu()
tap_label('News')
tap_prefix('Tech/')
tap_prefix('B feed'); g.flush()
tap_label('B story 5'); g.flush()
assert 'B full text 5.' in texts(), texts()
leave_and_back()
assert 'B full text 5.' in texts(), texts()
key('back')
assert 'B story 1' in texts() and 'B story 8' in texts(), texts()
key('back')
t = texts()
assert any(x.startswith('A feed') for x in t) and any(x.startswith('B feed') for x in t), t
key('back')
assert any(x.startswith('Tech/') for x in texts()), texts()
print('rss resume: feed on the reader OK')

# Settings comes back as the menu it was opened from; the menu of a collection stays that collection
to_menu()
tap_label('Settings')
leave_and_back()
assert 'My feeds' in texts(), texts()
tap_label('News')
leave_and_back()
assert any(x.startswith('Tech/') for x in texts()), texts()

# a damaged snapshot: the menu
L.execute('on_leave()')
g.store['resume.txt'] = '{not json'
g = restart()
assert 'My feeds' in texts() and not any('ERR' in x for x in texts()), texts()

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
tap_label('Work'); g.flush()
g.busy_left = 1
n = len(requests)
tap_label('Starred'); g.flush()
t = texts()
assert len(requests) == n and not any('busy' in x or 'ERR' in x for x in t) and 'Star 301' not in t, t
assert g.run_timers() == 1
g.flush()
t = texts()
assert len(requests) == n + 1 and 'Star 301' in t and not any('busy' in x for x in t), t
print('rss resume: busy host, asked again OK')
key('back')
g.busy_left = 100
tap_label('Unread'); g.flush()
for _ in range(50):
    if not g.run_timers():
        break
    g.flush()
t = texts()
# 16 tries (the first and 15 more), twice: a list that failed is asked once more by itself
assert g.busy_left == 100 - 32 and 'offline: busy' in t, (g.busy_left, t)   # its kept copy, and why
assert not any(x.startswith('loading') for x in t), t
L.execute('busy_left = 0; ctx.net.request = busy_real; ctx.after = nil')
print('rss resume: busy for good, an error OK')
print('rss resume tests passed')
