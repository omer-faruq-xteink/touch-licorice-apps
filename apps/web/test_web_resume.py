"""Coming back where it was left (gamekit harness as test_web_page.py): after the lock screen, the
Home key or power-off the host opens the app as a new session; on_leave keeps resume.txt and
on_load puts back the page with its page number, the pages Back walks through, the results at
their position and the list they came from, without the network. Away more than an hour: Home.

  python -I apps/web/test_web_resume.py
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'test_web_page.py'), encoding='utf-8').read()
exec(_src.split("search('tea'); answer_one()")[0])

L.execute("fake_now = 1796288400; ctx.clock.now = function(self) return { year = 2026, month = 12, day = 3, hour = 9, minute = 0, second = 0, epoch_sec = fake_now } end")


def leave_and_back(minutes=1):
    L.execute('on_leave()')
    L.execute(f'fake_now = fake_now + {minutes * 60}')
    g.restart()


def page_no():
    return [x for x in texts() if ' / ' in x and x.split(' / ')[0].isdigit()]


def no_err():
    return not any('ERR' in x for x in texts())


def to_home():
    for _ in range(8):
        if screen() == 'home':
            return
        g.key('back')


# results on their second screen, a page of a long result on its third page
search('tea'); answer_one()
g.tap_label('Next'); answer_one()
check('setup: the results\' second screen', 'Brave 13' in texts() and 'Brave 1' not in texts(), texts())
g.tap(200, A().row_y(1) + 20); answer_all()
g.tap_label('Next'); g.tap_label('Next')
pg = page_no()
check('setup: page 3 of the page', pg and pg[0].startswith('3 / '), pg)
n = len(requests)
leave_and_back()
t = texts()
check('the page comes back with its page number', screen() == 'page' and page_no() == pg, (screen(), page_no(), t[:6]))
check('the page text, no request', any('More about tea' in x for x in t) and len(requests) == n and no_err(), (len(requests) - n, t[:8]))
g.key('back')
t = texts()
check('Back: the results at the same position', screen() == 'results' and 'Brave 13' in t and 'Brave 1' not in t, (screen(), t))
check('still no request', len(requests) == n, requests[n:])
g.key('back')
check('Back: Home', screen() == 'home', screen())

# a linked page: Back goes to the page it was opened from, then the results
g.tap_label('tea')                                        # the kept list, no request
g.tap(200, A().row_y(1) + 20); answer_all()
ms = marks()
g.tap(ms[0][0] + 10, ms[0][1] + 6)
p = where('Open'); g.tap(p[0] + 5, p[1] + 5)
answer_all()
check('setup: the linked page', any('History page with no links.' in x for x in texts()), texts()[:8])
n = len(requests)
leave_and_back()
check('the linked page comes back', screen() == 'page' and any('History page with no links.' in x for x in texts()) and len(requests) == n and no_err(), (screen(), texts()[:8]))
g.key('back')
check('Back: the page it was opened from, laid out again without a request', screen() == 'page' and any(x.startswith('Tea is a drink') for x in texts()) and len(requests) == n,
      (screen(), texts()[:8], requests[n:]))
g.key('back')
check('Back: the results', screen() == 'results' and 'Brave 1' in texts(), (screen(), texts()))
g.key('back')
check('Back: Home', screen() == 'home', screen())

# the results screen itself, then away more than an hour: Home
g.tap_label('tea')
g.tap_label('Next')
leave_and_back()
check('the results come back at their position', screen() == 'results' and 'Brave 13' in texts() and 'Brave 1' not in texts(), (screen(), texts()))
g.tap(200, A().row_y(1) + 20); answer_all()
leave_and_back(61)
check('after more than an hour: Home', screen() == 'home' and 'Search or type an address' in texts() and no_err(), (screen(), texts()))

# the clock set back (now before the time left): Home
g.tap_label('tea')
leave_and_back(-5)
check('the clock earlier than the time left: Home', screen() == 'home', screen())

# no valid clock: it comes back
g.tap_label('tea')
L.execute("ctx.clock.now = function(self) return { valid = false, epoch_sec = 0 } end")
leave_and_back()
check('no valid clock: it comes back', screen() == 'results', screen())
L.execute("ctx.clock.now = function(self) return { year = 2026, month = 12, day = 3, hour = 9, minute = 0, second = 0, epoch_sec = fake_now } end")
g.key('back')

# a page opened from History: Back goes to History, then Home
g.tap_label('History')
g.tap_label('Brave 13'); answer_all()
check('setup: a page from History', screen() == 'page', screen())
leave_and_back()
check('the page from History comes back', screen() == 'page' and any(x.startswith('Tea is a drink') for x in texts()), (screen(), texts()[:6]))
g.key('back')
check('Back: History', screen() == 'list' and 'History' in texts(), (screen(), texts()[:6]))
leave_and_back()
check('the History list comes back', screen() == 'list' and 'History' in texts(), (screen(), texts()[:6]))
g.key('back')
check('Back: Home', screen() == 'home', screen())

# Settings (and the pages over it) come back as Home, the screen beneath them
g.tap_label('Settings')
leave_and_back()
check('Settings: back as Home', screen() == 'home' and no_err(), screen())
g.tap_label('Settings'); g.tap_label('Text size')
leave_and_back()
check('Text size: back as Home', screen() == 'home', screen())

# the preview box over the results: the results
g.tap_label('tea')
hold(200, A().row_y(1) + 20)
check('setup: the preview', A().preview() is not None)
leave_and_back()
check('the preview: back as the results', screen() == 'results' and A().preview() is None and 'Brave 1' in texts(), (screen(), texts()))

# many pages behind a big one: what fits is kept, the oldest pages Back walks through go first
L.execute(r"""
enc0 = ctx.json.encode
ctx.json.encode = function(self, v) local s = enc0(self, v); if #s > 60000 then return nil, 'limit_exceeded' end return s end
""")
_answer3 = answer


def answer(opts):                                          # noqa: F811
    u = urllib.parse.urlsplit(opts['url'])
    q = dict(urllib.parse.parse_qsl(u.query))
    m = q.get('url', '').startswith('https://deep.example/') and int(q['url'].rsplit('/', 1)[1])
    if u.netloc == 'w.example' and m:
        text = f'# Deep {m}\n\nOn to the next[[url:1]] one.\n\n' + 'Deep words here. ' * 1200
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'text': text, 'links': [{'t': 'next', 'u': f'https://deep.example/{m + 1}'}]})}
    return _answer3(opts)


to_home()
search('deep.example/1'); answer_all()
for _ in range(4):
    ms = marks()
    g.tap(ms[0][0] + 10, ms[0][1] + 6)
    p = where('Open'); g.tap(p[0] + 5, p[1] + 5)
    answer_all()
check('setup: five pages deep', 'Deep 5' in texts() and len(A().stack()) == 4, (texts()[:4], len(A().stack())))
n = len(requests)
leave_and_back()
check('a too-big snapshot still brings the page back', screen() == 'page' and 'Deep 5' in texts() and len(requests) == n and no_err(), (screen(), texts()[:6]))
kept = len(A().stack())
check('some pages behind it kept, the oldest dropped', 0 < kept < 4, kept)
g.key('back')
check('Back: the page before it, no request', 'Deep 4' in texts() and len(requests) == n, (texts()[:4], requests[n:]))
for _ in range(kept - 1):
    g.key('back')
check('the oldest kept page', ('Deep %d' % (5 - kept)) in texts() and len(requests) == n, texts()[:4])
g.key('back')
check('Back past them: Home', screen() == 'home', screen())
L.execute('ctx.json.encode = enc0')

# a damaged snapshot: Home, without an error
g.tap_label('tea')
L.execute('on_leave()')
g.store['resume.txt'] = '{not json'
g.restart()
check('a damaged snapshot: Home without an error', screen() == 'home' and no_err(), (screen(), texts()))
g.store['resume.txt'] = '{"v":1,"screen":"page","pg":{"row":7}}'
g.restart()
check('a snapshot with wrong fields: Home without an error', screen() == 'home' and no_err(), (screen(), texts()))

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
to_home()
G.busy_left = 1
n = len(requests)
search('coffee')
t = texts()
check('busy host: nothing asked yet, no error', not answer_one() and len(requests) == n and not any('busy' in x for x in t), (screen(), requests[n:], t))
check('busy host: asked again 600 ms later', G.run_timers() == 1 and len(requests) == n + 1, requests[n:])
answer_one()
t = texts()
check('busy host: the results came', screen() == 'results' and 'Brave 1' in t and no_err(), (screen(), t))
to_home()
G.busy_left = 100
search('coffee')
for _ in range(50):
    if not G.run_timers():
        break
answer_one()
t = texts()
check('busy for good: 16 tries, then an error shown', G.busy_left == 100 - 16 and screen() == 'results' and 'Brave: no answer' in t, (G.busy_left, screen(), t))
check('busy for good: nothing left waiting', G.run_timers() == 0 and not answer_one() and not any(x.startswith('Searching') for x in t), t)
L.execute('busy_left = 0; ctx.net.request = busy_real; ctx.after = nil')

g.no_err()
print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
