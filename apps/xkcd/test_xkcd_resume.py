"""Coming back where it was left (lupa): after the lock screen, the Home key or power-off the host
opens the app as a new session. on_leave keeps resume.txt and on_load puts back the comic shown
(from its saved picture, without the network), the Alt page or the favourites with their page, and
the zoomed part. Away more than an hour: the latest comic, as before.

  python -I apps/xkcd/test_xkcd_resume.py
"""
import json, os

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness of test_xkcd.py (fake ctx, a network answering like xkcd.com and the resizer, a decoder)
_src = open(os.path.join(HERE, 'test_xkcd.py'), encoding='utf-8').read()
exec(compile(_src.split('# the latest comic: its JSON')[0], 'test_xkcd.py', 'exec'))


def lua_to_py(v):
    if L.eval('function(t) return type(t) end')(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [lua_to_py(v[i]) for i in range(1, len(keys) + 1)]
    return {str(k): lua_to_py(v[k]) for k in keys}


def encode(self, t):
    s = json.dumps(lua_to_py(t), ensure_ascii=False)
    return (None, 'limit_exceeded') if len(s) > 262144 else s


L.globals().ctx.json = L.table_from({'decode': lambda self, s: L.globals().JSON_DECODE(s), 'encode': encode})
L.execute("""
fake_now = 1793070000
ctx.clock.now = function(self) return { epoch_sec = fake_now, valid = true } end
""")
drag = L.eval("function(x0, y0, x1, y1) on_input(ctx, {type='pointer', phase='down', x=x0, y=y0}); "
              "on_input(ctx, {type='pointer', phase='up', x=x1, y=y1}) end")


def leave_and_back(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    g.restart()
    answer_all()


answer_all()
assert '30: Comic 30' in texts(), texts()

# a comic shown: back from its saved picture, nothing asked; Next and the latest still known
g.tap_label('Prev'); answer_all()
assert '29: Comic 29' in texts() and width() == 480
n = len(requests)
leave_and_back()
t = texts()
assert '29: Comic 29' in t and api().cur().img is not None and width() == 480, t
assert len(requests) == n, requests[n:]
g.tap_label('Next'); answer_all()
assert '30: Comic 30' in texts() and width() == 800 and len(requests) == n, requests[n:]
g.tap_label('Next')
assert 'This is the latest.' in texts() and len(requests) == n, requests[n:]
g.no_err()
print('xkcd resume: the comic, offline, the latest known OK')

# the Alt page comes back; Back goes to the comic
g.tap_label('Prev'); answer_all()
g.tap_label('Alt')
leave_and_back()
assert api().screen() == 'alt' and 'Close' in texts(), texts()
assert back() is True and api().screen() == 'comic' and '29: Comic 29' in texts()
print('xkcd resume: Alt OK')

# the favourites on their second page; Back goes to the comic
g.store['favourites.txt'] = '\n'.join(f'{k}\tComic {k}' for k in range(1, 21))
g.tap_label('More'); g.tap_label('Favourites'); g.tap_label('Next')
assert any(s.startswith('2 / ') for s in texts()), texts()
leave_and_back()
t = texts()
assert api().screen() == 'favs' and any(s.startswith('2 / ') for s in t), t
assert back() is True and '29: Comic 29' in texts()
print('xkcd resume: favourites page OK')

# Settings and the More box come back as the comic beneath
g.tap_label('More'); g.tap_label('Settings')
leave_and_back()
assert api().screen() == 'comic' and '29: Comic 29' in texts() and 'Settings' not in texts()
g.tap_label('More')
leave_and_back()
assert '29: Comic 29' in texts() and 'Go to #' not in texts(), texts()
print('xkcd resume: Settings and More as the comic OK')

# zoomed and moved: the same part comes back, from the saved full-size picture
g.tap(240, 300); answer_all()
drag(240, 400, 240, 300)
z = api().zoom()
assert z is not None
sx, sy = int(z.sx), int(z.sy)
n = len(requests)
leave_and_back()
z = api().zoom()
assert z is not None and (int(z.sx), int(z.sy)) == (sx, sy), (z and (int(z.sx), int(z.sy)), sx, sy)
assert len(requests) == n, requests[n:]
g.draw()
o = L.globals().images[len(L.globals().images)].o
assert o is not None and o.src is not None and int(o.src.y) == sy
g.tap(240, 300)
assert api().zoom() is None
print('xkcd resume: zoom OK')

# the saved picture gone: it is fetched again, the comic still comes back
g.store['c_29.png'] = None
leave_and_back()
assert '29: Comic 29' in texts() and api().cur().img is not None, texts()
print('xkcd resume: picture fetched again OK')

# away more than an hour: the latest comic, as before
n = len(requests)
leave_and_back(61)
assert requests[n] == ('https://xkcd.com/info.0.json', None), requests[n:]
assert '30: Comic 30' in texts(), texts()
print('xkcd resume: after an hour, the latest OK')

# no valid clock: the time away is unknown, it comes back
g.tap_label('Prev'); answer_all()
L.execute('saved_now = ctx.clock.now; ctx.clock.now = function(self) return { epoch_sec = 0, valid = false } end')
leave_and_back()
assert '29: Comic 29' in texts(), texts()
L.execute('ctx.clock.now = saved_now')

# As on the reader: the screen turns only after the callback that asks (contract section 3), and
# a cancelled request holds the host's one slot for a while, so the next request is "busy"
# (section 14). The fakes above did both at once, which hid two bugs seen on the device.
L.execute("""
orient_pending, timers, held = nil, {}, 0
function ctx.screen.set_orientation(self, o) orient_pending = o; return true end
function orient_commit()
  if orient_pending == 'landscape' then ctx.screen.width, ctx.screen.height = 800, 480
  elseif orient_pending then ctx.screen.width, ctx.screen.height = 480, 800 end
  orient_pending = nil
end
function ctx.after(self, ms, fn)
  local t = { fn = fn }
  t.cancel = function(self) t.dead = true end
  timers[#timers + 1] = t
  return t
end
function run_timers()
  for _ = 1, 50 do
    local due = timers; timers = {}
    if #due == 0 then return end
    for _k, t in ipairs(due) do if not t.dead then orient_commit(); t.fn(ctx) end end
  end
end
""")
g._tap = L.eval("function(x, y) orient_commit(); on_input(ctx, {type='pointer', phase='down', x=x, y=y}); "
                "orient_commit(); on_input(ctx, {type='pointer', phase='up', gesture='tap', x=x, y=y}) end")
g._draw = L.eval("function() orient_commit(); drawn, rects, circles, commands = {}, {}, {}, 0; on_draw(ctx, gg); return drawn end")
_request = L.globals().ctx.net.request


def held_request(self, opts, fn):
    if int(L.globals().held) > 0:
        L.execute('held = held - 1')
        return None, 'busy'
    h = _request(self, opts, fn)
    return L.table_from({'cancel': lambda self: L.execute('held = 2')})


L.globals().ctx.net.request = held_request


def answer_now():
    while pending:
        L.execute('orient_commit()')
        answer_all(1)


def new_session(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}; orient_pending = nil; ctx.screen.width, ctx.screen.height = 480, 800')
    g.restart()                     # a new session opens in portrait
    answer_now()


# a wide comic zoomed when left: laid out again for landscape, not in portrait's middle
g.tap_label('Next'); answer_now()
assert '30: Comic 30' in texts() and width() == 800, texts()
g.tap(400, 240); answer_now()
assert api().zoom() is not None
new_session()
t = texts()
cw, zw = int(api().cur().img.width), int(api().zoom().vw)
assert width() == 800 and cw > 700 and zw > 700, (width(), cw, zw)
print('xkcd resume: a wide comic in landscape OK')

# zoom while the sleep screen's copy is still on its way: the cancelled request holds the slot,
# zoom waits for it instead of saying there is no Wi-Fi
g.tap(400, 240)
assert api().zoom() is None
g.store['lock.txt'] = None
g.tap_label('Prev'); answer_now()
pending.clear()
g.tap_label('Next')                                  # the latest again: its sleep-screen copy is asked
assert pending and requests[-1][1] == 'lock.png', requests[-3:]
g.tap(400, 240)                                      # zoom: the lock request is cancelled, the host is busy
assert 'Zoom needs Wi-Fi.' not in texts(), texts()
L.execute('run_timers()'); answer_now()
assert api().zoom() is not None and 'Zoom needs Wi-Fi.' not in texts(), (texts(), requests[-3:])
g.no_err()
print('xkcd resume: zoom waits for a busy network OK')

# a damaged snapshot, or one of another version: the latest, as before, no error
for bad in ('{not json', json.dumps({'v': 7, 'num': 29}), json.dumps({'v': 1, 'num': 'x', 'screen': 5})):
    L.execute('on_leave()')
    g.store['resume.txt'] = bad
    n = len(requests)
    g.restart(); answer_all()
    assert requests[n] == ('https://xkcd.com/info.0.json', None) and '30: Comic 30' in texts(), (bad, requests[n:], texts())
    g.no_err()
print('xkcd resume tests passed')
