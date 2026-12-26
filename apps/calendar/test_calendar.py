"""Offline test of Calendar (gamekit harness with a stand-in network that serves iCal files): adding
calendars in Settings, the iCal reader (UTC and TZID times, all-day spans, DURATION, folded lines,
HTML notes, alarms, cancelled and old events dropped), recurrence (weekly BYDAY with EXDATE and a
moved instance, daily COUNT, monthly last Friday and day 1, yearly), one event shared by two
calendars shown once, the four views and paging, the event box, the cache after a restart,
errors, the lock screen (the firmware's question and lockscreen.lua drawing each view), the
draw-command count, and Reading Home's file (Public/Reading Home/calendar.txt).

  python -I apps/calendar/test_calendar.py
"""
import calendar as pycal, gzip, json, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game, STUBS  # noqa: E402
from lupa import lua54  # noqa: E402

OFF = 3 * 3600                                     # the reader is at UTC+3
NOW = pycal.timegm((2026, 10, 27, 9, 0, 0))        # 2026-10-27 12:00 local, a Tuesday

PERSONAL = '\r\n'.join([
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Google Inc//Google Calendar 70.9054//EN', 'X-WR-TIMEZONE:Europe/Istanbul',
    'BEGIN:VTIMEZONE', 'TZID:Europe/Istanbul', 'BEGIN:STANDARD', 'TZOFFSETFROM:+0300', 'TZOFFSETTO:+0300',
    'DTSTART:19700101T000000', 'END:STANDARD', 'END:VTIMEZONE',
    # weekly on Monday and Wednesday, Wednesday 28 Oct skipped, Monday 26 Oct moved to 14:00
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20260105T100000', 'DTEND;TZID=Europe/Istanbul:20260105T110000',
    'RRULE:FREQ=WEEKLY;BYDAY=MO,WE', 'EXDATE;TZID=Europe/Istanbul:20261028T100000', 'UID:team@x', 'SUMMARY:Team meeting', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261026T140000', 'DTEND;TZID=Europe/Istanbul:20261026T150000',
    'RECURRENCE-ID;TZID=Europe/Istanbul:20261026T100000', 'UID:team@x', 'SUMMARY:Team meeting (moved)', 'END:VEVENT',
    # UTC times, a folded HTML description, an alarm with its own SUMMARY
    'BEGIN:VEVENT', 'DTSTART:20261027T110000Z', 'DTEND:20261027T120000Z', 'UID:dentist@x', 'SUMMARY:Dentist',
    'LOCATION:Clinic\\, 2nd floor', 'DESCRIPTION:Bring the <b>card</b>.<br>Ask about the\\nfilling &amp; the',
    '  x-ray.', 'BEGIN:VALARM', 'ACTION:DISPLAY', 'SUMMARY:Alarm notification', 'TRIGGER:-P0DT0H30M0S', 'END:VALARM',
    'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261027T143000', 'DTEND;TZID=Europe/Istanbul:20261027T153000',
    'UID:lunch@x', 'SUMMARY:Late lunch', 'DESCRIPTION;ALTREP="cid:part1.0001@example.org":with Bora', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261027T160000', 'DURATION:PT30M', 'UID:call@x', 'SUMMARY:Call', 'END:VEVENT',
    # two days all day: 29 and 30 October
    'BEGIN:VEVENT', 'DTSTART;VALUE=DATE:20261029', 'DTEND;VALUE=DATE:20261031', 'UID:hol@x', 'SUMMARY:Holiday', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;VALUE=DATE:19901102', 'DTEND;VALUE=DATE:19901103', 'RRULE:FREQ=YEARLY', 'UID:bday@x',
    'SUMMARY:Birthday Ana', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20260130T190000', 'DTEND;TZID=Europe/Istanbul:20260130T210000',
    'RRULE:FREQ=MONTHLY;BYDAY=-1FR', 'UID:book@x', 'SUMMARY:Book club', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;VALUE=DATE:20250101', 'RRULE:FREQ=MONTHLY;BYMONTHDAY=1', 'UID:rent@x', 'SUMMARY:Pay rent', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261026T090000', 'DTEND;TZID=Europe/Istanbul:20261026T091500',
    'RRULE:FREQ=DAILY;COUNT=5', 'UID:standup@x', 'SUMMARY:Standup', 'END:VEVENT',
    # dropped: long past, cancelled, a series that ended
    'BEGIN:VEVENT', 'DTSTART:20250101T100000Z', 'DTEND:20250101T110000Z', 'UID:old@x', 'SUMMARY:Old thing', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART:20261028T100000Z', 'DTEND:20261028T110000Z', 'UID:cx@x', 'STATUS:CANCELLED', 'SUMMARY:Called off', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART:20240101T100000Z', 'DTEND:20240101T110000Z', 'RRULE:FREQ=WEEKLY;UNTIL=20250101T000000Z',
    'UID:gone@x', 'SUMMARY:Ended series', 'END:VEVENT',
    'END:VCALENDAR', ''])

WORK = '\r\n'.join([
    'BEGIN:VCALENDAR', 'VERSION:2.0',
    'BEGIN:VEVENT', 'DTSTART:20261027T110000Z', 'DTEND:20261027T120000Z', 'UID:dentist@x', 'SUMMARY:Dentist', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261030T110000', 'DTEND;TZID=Europe/Istanbul:20261030T120000',
    'UID:review@x', 'SUMMARY:Quarterly review', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261027T220000', 'DTEND;TZID=Europe/Istanbul:20261027T230000',
    'UID:show@x', 'SUMMARY:Late show', 'END:VEVENT',
    'BEGIN:VEVENT', 'DTSTART;TZID=Europe/Istanbul:20261028T010000', 'DTEND;TZID=Europe/Istanbul:20261028T020000',
    'UID:night@x', 'SUMMARY:Night train', 'END:VEVENT',
    'END:VCALENDAR', ''])

# Apple's holiday calendars: all-day events repeating yearly, a LANGUAGE on SUMMARY
APPLE = '\r\n'.join([
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:icalendar-ruby', 'X-WR-CALNAME:Tatiller (Türkiye)',
    'BEGIN:VEVENT', 'DTSTAMP;VALUE=DATE:19760401', 'UID:republic@apple', 'DTSTART;VALUE=DATE:20251029',
    'CLASS:PUBLIC', 'SUMMARY;LANGUAGE=tr:Cumhuriyet Bayramı', 'TRANSP:TRANSPARENT', 'RRULE:FREQ=YEARLY;COUNT=6',
    'END:VEVENT', 'END:VCALENDAR', ''])

URL1 = 'https://calendar.google.com/calendar/ical/me%40gmail.com/private-abc/basic.ics'
URL2 = 'webcal://example.org/work.ics'
requests = []
sent = []                                          # (url, headers) of every request
net = {'gzip': False, 'cut': False, 'big': False}


def answer(url, headers=None):
    gz = (headers or {}).get('Accept-Encoding') == 'gzip'
    if url == URL1 and net['cut']:
        body = PERSONAL[:len(PERSONAL) * 6 // 10]              # the reader took in only part of it
        return {'status': 200, 'body': gzip.compress(body.encode())[:400] if gz and net['gzip'] else body}
    if url == URL1 and gz and net['gzip']:
        return {'status': 200, 'body': gzip.compress(PERSONAL.encode())}
    if url == URL1:
        return {'status': 200, 'body': BIG if net['big'] else PERSONAL}
    if url == 'https://example.org/work.ics':
        return {'status': 200, 'body': WORK}
    if url.endswith('/login'):
        return {'status': 200, 'body': '<html>Sign in</html>'}
    # an iCloud published calendar: moved to another server (as webcal://), then to a path there
    if url == 'https://p01-caldav.icloud.com/published/2/apple':
        return {'status': 301, 'headers': {'location': 'webcal://p57-caldav.icloud.com/published/2/apple'}, 'body': ''}
    if url == 'https://p57-caldav.icloud.com/published/2/apple':
        return {'status': 302, 'headers': {'location': '/published/2/apple.ics'}, 'body': ''}
    if url == 'https://p57-caldav.icloud.com/published/2/apple.ics':
        return {'status': 200, 'body': APPLE}
    if url.startswith('https://loop.example/'):                  # moves round in a circle
        return {'status': 302, 'headers': {'location': 'b' if url.endswith('/a') else 'a'}, 'body': ''}
    return {'status': 404, 'body': 'Not Found'}


def setup(L):
    def request(self, opts, fn):
        requests.append(opts['url'])
        hd = dict(opts['headers'].items()) if opts['headers'] else {}
        sent.append((opts['url'], hd))
        L.globals().pending_resp = L.table_from(answer(opts['url'], hd), recursive=True)
        L.globals().pending_fn = fn
        return L.table_from({'cancel': lambda self: None})

    L.globals().ctx.net = L.table_from({'request': request, 'keep_wifi': lambda self, ms: None})
    L.execute(f"now_sec = {NOW}; ctx.clock.now = function(self) local w = now_sec + {OFF}; "
              "return { epoch_sec = now_sec, hour = w % 86400 // 3600, minute = w % 3600 // 60, second = w % 60 } end")
    L.execute("lock_calls = {}; ctx.lockscreen = { is_default = function(self) return lock_is end, "
              "set_default = function(self) lock_calls[#lock_calls + 1] = 'set'; lock_is = true end, "
              "clear_default = function(self) lock_calls[#lock_calls + 1] = 'clear'; lock_is = false end }")
    return L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r) end; return f ~= nil end')


g = Game(HERE)
answer_now = setup(g.L)
g.restart()                              # on_load again, now with the clock and network
ctx = g.L.globals().ctx
A = lambda: g.api
def typed(s): g.L.eval('inputs[#inputs]')(ctx, s)
def ticks():
    for _ in range(200):                           # the reading goes on a piece per tick
        g.L.eval('on_tick')(ctx)
def answer_all():
    while True:
        ticks()
        if not answer_now():
            break
    ticks()
def texts(): return g.texts()
def has(s): return any(s in t for t in texts())

# ---- the date arithmetic against Python's
C = A().C
for y, m, d in ((1970, 1, 1), (2000, 2, 29), (2026, 10, 27), (2037, 12, 31), (1969, 12, 31), (1900, 3, 1)):
    days = C.days(y, m, d)
    assert days == (pycal.timegm((y, m, d, 0, 0, 0)) // 86400), (y, m, d, days)
    assert tuple(C.civil(days)) == (y, m, d), C.civil(days)
    assert C.wday(days) == (pycal.weekday(y, m, d) + 1) % 7
f = g.L.eval('ctx.fonts.small')
cut = C.fit(f, 'Çalışma günü ğüşıöç toplantısı', 100)
assert cut.endswith('…') and len(cut.encode()) > 0 and '�' not in cut, cut
assert C.month_len(2028, 2) == 29 and C.month_len(2026, 2) == 28 and C.month_len(2026, 12) == 31
e, off = C.clock()
assert e == NOW and off == OFF, (e, off)

# ---- nothing yet: the views show all the same (no iCal address needed), with a hint at the bottom
assert has('No calendar added yet: More > Add') and any(d in ' '.join(texts()) for d in ('Oct', 'Nov', '2026')), texts()
g.tap_label('Month')
assert A().mode() == 'month' and has('No calendar added yet: More > Add'), texts()
g.tap_label('Week')
back = g.L.eval("function(ph) return on_input(ctx, { type = 'key', key = 'back', phase = ph }) end")
assert back('up') is False, 'Back on the main view: the host offers to exit'
g.tap_label('Sync')
assert A().status() == 'Nothing to sync: More > Add a calendar.'

# ---- add two calendars in Settings (webcal:// becomes https://)
g.tap_label('More')
assert A().screen() == 'settings' and has('None yet: tap Add.')
g.tap_label('Add'); g.tap_label('iCal address'); typed(URL1); typed('Personal')
answer_all()
g.tap_label('Add'); g.tap_label('iCal address'); typed(URL2); typed('')
answer_all()
cals = list(A().cals().values())
assert [str(c.name) for c in cals] == ['Personal', 'example.org'], [str(c.name) for c in cals]
assert str(cals[1].url) == 'https://example.org/work.ics'
assert requests == [URL1, 'https://example.org/work.ics'], requests
sums = sorted(str(ev.sum) for ev in cals[0].events.values())
assert sums == ['Birthday Ana', 'Book club', 'Call', 'Dentist', 'Holiday', 'Late lunch', 'Pay rent', 'Standup',
                'Team meeting', 'Team meeting (moved)'], sums
dentist = [ev for ev in cals[0].events.values() if ev.sum == 'Dentist'][0]
assert dentist.loc == 'Clinic, 2nd floor', dentist.loc
assert dentist.desc == 'Bring the card.\nAsk about the\nfilling & the x-ray.', repr(dentist.desc)
assert C.hm(dentist.s) == '14:00' and C.hm(dentist.e) == '15:00'
lunch = [ev for ev in cals[0].events.values() if ev.sum == 'Late lunch'][0]
assert lunch.desc == 'with Bora', lunch.desc
call = [ev for ev in cals[0].events.values() if ev.sum == 'Call'][0]
assert call.e - call.s == 1800
store = g.store
assert 'calendars.txt' in store and 'Personal|' + URL1 + '|on' in store['calendars.txt']
assert any(str(k).startswith('c') and str(k).endswith('.txt') and k != 'calendars.txt' for k in store.keys())
t = texts()
assert any('Personal' in s for s in t) and any('10 events' in s for s in t), t
assert 'Clock: Tue 27 Oct 12:00, UTC+3' in t, t
g.tap_label('Back')

# ---- the week (Monday first): the moved meeting, the skipped Wednesday, standups, all-day days
assert A().mode() == 'week'
t = texts()
assert '26 - 1 Nov 2026' not in t
assert any(s.startswith('26 Oct - 1 Nov') for s in t), t
assert '14:00 Team meeting (moved)' in t and '10:00 Team meeting' not in t, t
assert sum(s == '09:00 Standup' for s in t) == 5, t      # COUNT=5 from Monday
assert t.count('Holiday') == 2 and '19:00 Book club' not in t   # Friday is full: Holiday, Standup, review, book club
assert '01:00 Night train' in t
assert any(s.startswith('+') and 'more' in s for s in t), t
assert 'Pay rent' in t, t                                 # Sunday 1 Nov
assert g.commands() < 900, g.commands()

# ---- Day: today's timeline, the shared Dentist once, Late lunch beside it
g.tap_label('Day')
assert A().mode() == 'day' and has('Tuesday 27 October 2026')
# the bottom row: narrow arrows, room for "Today" (it did not fit a fifth of the width on the reader)
bw = sorted((int(r.x), int(r.w)) for r in g.rects() if int(r.y) == 716)
assert [w for _x, w in bw] == [64, 98, 64, 98, 98] and bw[-1][0] + bw[-1][1] <= 468, bw
t = texts()
assert t.count('14:00 Dentist') == 1, t                  # one hour is one line at this height
assert '14:30 Late lunch' in t and '16:00 Call' in t and '22:00 Late show' in t and '07' in t and '22' in t, t
hits = [h for h in A().hits().values() if h.it]
boxes = {str(h.it.sum): h for h in hits}
assert boxes['Dentist'].x != boxes['Late lunch'].x and boxes['Dentist'].w < 300, (boxes['Dentist'].x, boxes['Late lunch'].x)
assert g.commands() < 900
# the event box: place, notes; the alarm's SUMMARY is not the title
h = boxes['Dentist']
g.tap(h.x + 5, h.y + 5)
t = texts()
assert 'Dentist' in t and any('At Clinic, 2nd floor' in s for s in t) and any('Bring the card.' in s for s in t), t
assert any('Tue 27 Oct, 14:00 - 15:00' in s for s in t) and any('Calendar: Personal' in s for s in t), t
assert not any('Alarm' in s for s in t)
assert '16:00 Call' not in t and '07' not in t and 'Sync' not in t, t   # the box has no fill: nothing under it
g.key('back')
assert not has('Close')
# a reader that decodes the white JPEG: the view stays, the image blanks the box's area
g.L.execute("images = {}; ctx.capabilities = {image_decode = true}; ctx.image = {decode = function(self, b) assert(#b == 333 and b:sub(1, 2) == '\\255\\216'); return {width = 1, height = 1} end};"
            "rawset(gg, 'image', function(self, img, x, y, o) images[#images + 1] = {x = x, y = y, w = o.w, h = o.h} end)")
g.restart()
g.tap_label('Day')
h = {str(x.it.sum): x for x in A().hits().values() if x.it}['Dentist']
g.tap(h.x + 5, h.y + 5)
t = texts()
im = list(g.g.images.values())
box = [r for r in g.rects() if r.w > 300 and r.h > 100][0]
assert '16:00 Call' in t and 'Close' in t and len(im) == 1, (t, len(im))
assert (im[0].x, im[0].y, im[0].w, im[0].h) == (box.x, box.y, box.w, box.h), (im[0].x, im[0].y, box.x, box.y)
g.key('back')
g.L.execute("ctx.image = nil; ctx.capabilities = nil; rawset(gg, 'image', nil)")
g.restart()
g.tap_label('Day')
g.tap_label('>')
assert has('Wednesday 28 October 2026') and not has('Team meeting') and has('Standup')
g.key('left')
assert has('Tuesday 27 October 2026')

# ---- Month: November from a swipe, the birthday, the last Friday, a tap opens the day
g.tap_label('Month')
assert has('October 2026')
assert g.commands() < 900, g.commands()
g.L.eval("function() on_input(ctx, {type='pointer', phase='up', gesture='swipe_left', x=300, y=400}) end")()
assert has('November 2026') and has('Birthday ~') or has('Birthday…') or has('Birth…'), texts()
cell = [h for h in A().hits().values() if h.day == C.days(2026, 11, 27)][0]
g.tap(cell.x + 10, cell.y + 40)
assert A().mode() == 'day' and has('Friday 27 November 2026') and has('Book club'), texts()
g.key('back')
assert A().mode() == 'month' and has('November 2026')
g.tap_label('Today')
assert has('October 2026')

# ---- Agenda: days with events, paging forward and back
g.tap_label('Agenda')
t = texts()
assert any(s.startswith('Today, Tuesday 27 October') for s in t) and any(s.startswith('Tomorrow, Wednesday 28') for s in t), t
assert 'Dentist' in t and 'Clinic, 2nd floor' in t
page1 = t
g.tap_label('>')
assert texts() != page1 and A().ag.page == 2
g.tap_label('<')
assert texts() == page1
assert g.commands() < 900

# ---- restart: the views come from the cache, no new requests while fresh
n = len(requests)
g.restart()
assert A().mode() == 'agenda' and has('Dentist')
assert len(requests) == n, requests[n:]
# later than the sync interval: asked again on opening
g.L.execute(f'now_sec = {NOW + 7 * 3600}')
g.restart()
answer_all()
assert len(requests) == n + 2, requests[n:]
g.L.execute(f'now_sec = {NOW}')

# ---- errors: a wrong address, a page that is not iCal
g.tap_label('More')
g.tap_label('Add'); g.tap_label('iCal address'); typed('https://calendar.google.com/x/login'); typed('Bad')
answer_all()
assert has('error: not an iCal address'), texts()
g.tap_label('Add'); g.tap_label('iCal address'); typed('https://nowhere.example/cal.ics'); typed('Gone')
answer_all()
assert has('error: HTTP 404'), texts()
# redirects are followed (the host does not): an iCloud published calendar moved twice
n = len(requests)
g.tap_label('Add'); g.tap_label('iCal address'); typed('webcal://p01-caldav.icloud.com/published/2/apple'); typed('Apple')
answer_all()
assert requests[n:] == ['https://p01-caldav.icloud.com/published/2/apple', 'https://p57-caldav.icloud.com/published/2/apple',
                        'https://p57-caldav.icloud.com/published/2/apple.ics'], requests[n:]
apple = [c for c in A().cals().values() if str(c.name) == 'Apple'][0]
assert apple.err is None and len(apple.events) == 1 and str(apple.events[1].sum) == 'Cumhuriyet Bayramı', apple.err
assert str(apple.url) == 'https://p01-caldav.icloud.com/published/2/apple'      # the address given stays
# ...but not for ever: three moves at most
n = len(requests)
g.tap_label('Add'); g.tap_label('iCal address'); typed('https://loop.example/a'); typed('Loop')
answer_all()
loop = [c for c in A().cals().values() if str(c.name) == 'Loop'][0]
assert len(requests) - n == 4 and str(loop.err) == 'HTTP 302: moved too many times', (requests[n:], loop.err)
# delete them through their boxes
for name in ('Gone', 'Bad', 'Apple', 'Loop'):
    y = [s for s in g.draw() if str(s.s) == name][0].y
    g.tap(40, int(y) + 5)
    g.tap_label('Delete'); g.tap_label('Delete')
assert [str(c.name) for c in A().cals().values()] == ['Personal', 'example.org']
# hiding one calendar hides its events
y = [s for s in g.draw() if str(s.s) == 'example.org'][0].y
g.tap(40, int(y) + 5); g.tap_label('Hide')
assert has('example.org  (hidden)')
def friday():
    g.tap_label('Week'); g.draw()
    row = [h for h in A().hits().values() if h.day == C.days(2026, 10, 30)][0]
    g.tap(row.x + 100, row.y + 10)
    assert has('Friday 30 October 2026'), texts()
g.tap_label('Back'); friday()
assert not has('11:00 Quarterly review') and has('19:00 - 21:00') and has('Book club'), texts()
g.tap_label('More')
y = [s for s in g.draw() if str(s.s).startswith('example.org')][0].y
g.tap(40, int(y) + 5); g.tap_label('Show'); g.tap_label('Back'); friday()
assert has('11:00 Quarterly review'), texts()

# ---- the lock screen: Off -> Agenda asks the firmware once, -> Off clears it
g.tap_label('More')
g.tap_label('Lock screen: off')
assert list(g.L.eval('lock_calls').values()) == ['set'] and A().cfg.lock == 'agenda'
assert 'lock=agenda' in store['settings.txt']
g.tap_label('Week starts on: Monday')
assert A().cfg.ws == 0
g.tap_label('Week starts on: Sunday')


def lock_texts(lock, extra='', answer_first=False):
    """a lock session: on_load, then (answer_first: the timer wake, which holds its frame until the
    answers came) on_draw"""
    L = lua54.LuaRuntime(unpack_returned_tuples=True)
    L.execute(STUBS)
    for k, v in store.items():
        L.globals().store[k] = v
    L.globals().store['settings.txt'] = store['settings.txt'].replace('lock=agenda', 'lock=' + lock)
    setup(L)
    # a lock session of API 2.26 (lockscreen "net": true): ctx.lock.net, done() and set_interval
    L.execute("done_calls, wake = 0, nil; ctx.lock = { reason = 'timer', net = true, interval_sec = 3600, "
              "done = function(self) done_calls = done_calls + 1 end, set_interval = function(self, s) wake = s; return s end }")
    # 2.26: ctx:after works in a lock session and holds it (Lock Probe 1.9)
    L.execute("timers = {}; ctx.after = function(self, ms, fn) timers[#timers + 1] = { ms = ms, fn = fn }; return {} end")
    L.execute(extra)
    L.execute(f"dofile([[{os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')}]])")
    L.execute('on_load(ctx)')
    if answer_first:
        while L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r) end; return f ~= nil end')():
            pass
    L.execute('drawn, commands = {}, 0; on_draw(ctx, gg)')
    return [str(d.s) for d in L.globals().drawn.values()], int(L.globals().commands), L


for lock in ('agenda', 'day', 'week', 'month'):
    t, n, _L = lock_texts(lock)
    assert 'Tuesday' in t and '27 October 2026' in t, (lock, t)
    assert not any('lock error' in s for s in t), (lock, t)
    assert n < 900, (lock, n)
    if lock == 'agenda':
        assert 'Dentist' in t and any(s.startswith('Today, Tuesday') for s in t), t
        assert any(s.startswith('synced') for s in t), t
    if lock == 'day':
        # from 12:00 on, past midnight: tomorrow's 01:00 train shows under a date line
        assert '14:00 Dentist' in t and '14:30 Late lunch' in t and '22:00 Late show' in t, t
        assert '12' in t and '11' not in t and 'Wed 28 Oct' in t and '01:00 Night train' in t, t
        assert not any('later today' in s for s in t), t
        assert 'Earlier: 09:00 Standup' in t, t          # over already, but still there
    if lock == 'week':
        assert '14:00 Team meeting (moved)' in t, t
# at 08:00 the hours end before the evening: the rest of the day is one line at the bottom
t, n, _L = lock_texts('day', f'now_sec = {NOW - 4 * 3600}')
assert '08' in t and '07' not in t and '14:00 Dentist' in t, t
assert any(s.startswith('+1 later today: 22:00 Late show') for s in t), t
assert '22:00 Late show' not in t and not any('Night train' in s for s in t), t
assert not any(s.startswith('Earlier') for s in t), t
# an old cache, the first session (drawn at once): the lock screen fetches again (once, from on_load),
# draws the old data saying when it was synced, then the new data, and only then ends the session
man = json.load(open(os.path.join(HERE, 'manifest.json'), encoding='utf-8'))
assert tuple(map(int, man['api'].split('.'))) >= (2, 26) and man['lockscreen'].get('net') is True and 'net' in man['permissions'], man
t, n, L = lock_texts('agenda', f'now_sec = {NOW + 15 * 3600}')   # the caches are from NOW + 7 h (19:00)
fetch = L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r) end; return f ~= nil end')
assert 'synced yesterday 19:00' in t and int(L.globals().done_calls) == 0, t
assert fetch() and fetch() and not fetch()
L.execute('drawn = {}; on_draw(ctx, gg)')
t2 = [str(d.s) for d in L.globals().drawn.values()]
assert 'synced 03:00' in t2 and int(L.globals().done_calls) == 1, t2
assert not fetch()                       # asked once a session
# a timer wake: the frame waits for the answers, so its one frame is already new
t, n, L = lock_texts('agenda', f'now_sec = {NOW + 15 * 3600}', answer_first=True)
assert 'synced 03:00' in t and int(L.globals().done_calls) == 1, t
assert int(L.globals().wake) == 3600     # synced now: the next in 6 h, but at most an hour away

# fresh caches: no request; the next wake always an hour away: the reader aligns wakes to the interval
# (on the hour), so the Day view's next hour and midnight come by themselves; a wake up to two minutes
# early still syncs (seen: up to a minute)
n0 = len(requests)
t, n, L = lock_texts('agenda', f'now_sec = {NOW + 7 * 3600 + 20 * 60}')     # 19:20, synced 19:00
assert len(requests) == n0 and 'synced 19:00' in t and int(L.globals().done_calls) == 1, t
assert int(L.globals().wake) == 3600, L.globals().wake
t, n, L = lock_texts('day', f'now_sec = {NOW + 7 * 3600 + 35 * 60}')
assert len(requests) == n0 and int(L.globals().wake) == 3600, L.globals().wake
every1 = store['settings.txt'].replace('every=6', 'every=1')
assert every1 != store['settings.txt']
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 7 * 3600 + 20 * 60}; store['settings.txt'] = [[{every1}]]")
assert len(requests) == n0 and int(L.globals().wake) == 3600, L.globals().wake
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 8 * 3600 - 90}; store['settings.txt'] = [[{every1}]]")  # 19:58:30
assert len(requests) == n0 + 1                                                  # every hour, 90 s early: synced
# an early wake ending before the hour gets a second wake on the hour (seen: 14:59:37 then 15:00:01):
# the session holds (ctx:after) until 2 s past the hour and only then ends
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 8 * 3600 - 90}; store['settings.txt'] = [[{every1}]]", answer_first=True)
assert int(L.eval('#timers')) == 1 and int(L.eval('timers[1].ms')) == 92000, L.eval('#timers')
assert int(L.globals().done_calls) == 0                                         # still held
L.execute('now_sec = now_sec + 92; timers[1].fn(ctx); drawn = {}; on_draw(ctx, gg)')
assert int(L.globals().done_calls) == 1 and int(L.globals().wake) == 3600
# on time (19:20) or more than two minutes early: no hold
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 7 * 3600 + 20 * 60}")
assert int(L.eval('#timers')) == 0 and int(L.globals().done_calls) == 1
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 8 * 3600 - 180}")
assert int(L.eval('#timers')) == 0 and int(L.globals().done_calls) == 1
n0 = len(requests) - 1
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 14 * 3600 + 30 * 60}")      # 02:30, synced 19:00 (7.5 h)
assert len(requests) == n0 + 2                                                  # due: fetched
t, n, L = lock_texts('week', f"now_sec = {NOW + 11 * 3600 + 40 * 60}")        # 23:40
assert len(requests) == n0 + 2 and int(L.globals().wake) == 3600, L.globals().wake
n0 += 1

# no calendar to fetch (all off, or only My calendar): no connection at all, the frame, done
cal_off = '\n'.join(l if '|' not in l else l.rsplit('|', 1)[0] + '|off' for l in store['calendars.txt'].split('\n'))
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 15 * 3600}; store['calendars.txt'] = [[{cal_off}]]")
assert len(requests) == n0 + 1 and int(L.globals().done_calls) == 1, (cal_off, t)
# due but no network on the lock screen: the next try a whole interval later, not at once
t, n, L = lock_texts('agenda', f"now_sec = {NOW + 15 * 3600}; store['settings.txt'] = [[{every1}]]; ctx.net = nil; ctx.lock.net = false")
assert len(requests) == n0 + 1 and int(L.globals().wake) == 3600 and int(L.globals().done_calls) == 1, L.globals().wake

# a big calendar (Google's with years of history: 207 KB on the reader): the lock screen keeps only the
# events it needs (repeating and moved ones, and those ending within the parser's window) before
# reading, so it fits a lock session; the result is the same as reading the whole file
OLD = ''.join('BEGIN:VEVENT\r\nDTSTART:2025%02d%02dT100000Z\r\nDTEND:2025%02d%02dT110000Z\r\nUID:old%d@x\r\n'
              'SUMMARY:An old meeting number %d with a long enough title\r\nDESCRIPTION:%s\r\nEND:VEVENT\r\n'
              % (1 + k % 12, 1 + k % 28, 1 + k % 12, 1 + k % 28, k, k, 'notes ' * 20) for k in range(900))
BIG = PERSONAL.replace('BEGIN:VEVENT', OLD + 'BEGIN:VEVENT', 1)
assert len(BIG) > 200000
Lt = lua54.LuaRuntime(unpack_returned_tuples=True)
Lt.execute(STUBS)
Lt.execute(f"package.path = [[{os.path.join(HERE, 'src').replace(os.sep, '/')}/?.lua;]] .. package.path; C = require('cal')")
today = (NOW + OFF) // 86400
small, n_in, n_keep = Lt.eval('function(b, d) return C.trim_ics(b, d) end')(BIG, today - 63)
assert len(small) < 65536 and int(n_in) == 900 + PERSONAL.count('BEGIN:VEVENT') and int(n_keep) < 20, (len(small), n_in, n_keep)
evs = Lt.eval("function(b) local t = {} for _, e in ipairs(C.parse_ics(b, %d, %d)) do t[#t + 1] = (e.uid or '') .. '@' .. e.s .. '/' .. tostring(e.rr) end table.sort(t) return table.concat(t, ' ') end" % (OFF, today))
assert evs(small) == evs(BIG) == evs(PERSONAL), (evs(small), evs(BIG))
assert 'Book club' in small and 'Old thing' not in small and 'old5@x' not in small
net['big'] = True
t, n, L = lock_texts('agenda', f'now_sec = {NOW + 15 * 3600}', answer_first=True)
net['big'] = False
cache = L.globals().store[A().C.cache_name(URL1)]
assert cache != store[A().C.cache_name(URL1)] and 'Dentist' in cache and 'old5@x' not in cache, cache[:300]
assert 'synced 03:00' in t and int(L.globals().done_calls) == 1, t
log = L.globals().store['wakes.txt']
assert re.search(r'\d\d:\d\d:\d\d timer elapsed \S+ interval \S+ lock\.net true: fetch 2', log) and re.search(r'Personal: \d+ KB -> \d+ KB, \d+ events, \d+ ms', log), log

g.tap_label('Lock screen: Agenda')
g.tap_label('Lock screen: Day'); g.tap_label('Lock screen: Week'); g.tap_label('Lock screen: Month')
assert list(g.L.eval('lock_calls').values()) == ['set', 'clear'] and A().cfg.lock == 'off'

# ---- calendars.txt copied over USB: bare addresses and "off"
g.store['calendars.txt'] = '# mine\n' + URL1 + '\nWork|https://example.org/work.ics|off\n'
g.restart(); setup(g.L)
cs = list(A().cals().values())
assert [(str(c.name), bool(c.on)) for c in cs] == [('calendar.google.com', True), ('Work', False)]
g.no_err()

# ---- packed answers: gzip asked for and unpacked with the firmware's zlib
g.L.globals().py_unzip = lambda hx: gzip.decompress(bytes.fromhex(hx)).decode()   # lupa can't hand binary to Python
unzip = g.L.eval("function(self, b, ...) if select('#', ...) > 0 then error('one argument') end "
                 "return py_unzip((b:gsub('.', function(ch) return string.format('%02x', ch:byte()) end))) end")
store['calendars.txt'] = 'Personal|' + URL1 + '|on\n'
g.restart()
net['gzip'] = True
ctx.zlib = g.L.table_from({'decompress': unzip})
del sent[:]
g.tap_label('Sync'); answer_all()
assert sent[0][1].get('Accept-Encoding') == 'gzip', sent
c = list(A().cals().values())[0]
assert c.err is None and len(list(c.events.values())) == 10 and c.packed > 0, (c.err, c.packed)
assert store['sync_step.txt'] == 'done' and 'gz=ok' in store['settings.txt']
# the reader closed the app while unpacking: the next start says so, syncs nothing, drops gzip
store['sync_step.txt'] = 'unpack 1, 47 KB packed'
n = len(requests)
g.L.execute(f'now_sec = {NOW + 9 * 3600}')            # stale: would sync at once otherwise
g.restart()
assert len(requests) == n and A().cfg.plain and store['sync_step.txt'] == 'done', requests[n:]
assert A().status() == 'The last sync stopped at: unpack 1, 47 KB packed. Now without gzip.', A().status()
assert has('The last sync stopped at: unpack 1, 47 KB packed. Now withou~') or any('last sync stopped' in t for t in texts())
store['settings.txt'] = store['settings.txt'].replace('plain=1', 'plain=0')
g.L.execute(f'now_sec = {NOW}')
g.restart()
ctx.zlib = g.L.table_from({'decompress': unzip})
g.tap_label('More')
assert any('KB gzip)' in t for t in texts()), texts()
g.tap_label('Back')
# a reader whose zlib can't unpack it: asked once more as it is, and from then on
ctx.zlib = g.L.table_from({'decompress': lambda self, b, *m: None})
del sent[:]
g.tap_label('Sync'); answer_all()
assert [h.get('Accept-Encoding') for u, h in sent] == ['gzip', None], sent
assert A().cfg.plain and 'plain=1' in store['settings.txt'] and c.err is None
del sent[:]
g.tap_label('Sync'); answer_all()
assert [h.get('Accept-Encoding') for u, h in sent] == [None], sent

# ---- cut off: never used; the last whole copy stays, the reason is shown
before = store[A().C.cache_name(URL1)]
net['cut'] = True
g.L.execute(f'now_sec = {NOW + 60}')
g.tap_label('Sync'); answer_all()
c = list(A().cals().values())[0]
assert str(c.err).startswith('cut off after ') and c.err.endswith('KB: too big for the reader'), c.err
assert store[A().C.cache_name(URL1)] == before and len(list(c.events.values())) == 10
assert any(t.startswith('Personal: cut off after') for t in texts()), texts()
# the lock screen doesn't take a cut-off copy either
t, n, L = lock_texts('agenda', f'now_sec = {NOW + 15 * 3600}')
fetch = L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r) end; return f ~= nil end')
assert fetch() and store[A().C.cache_name(URL1)] == before
assert L.globals().store[A().C.cache_name(URL1)] == before

# a packed answer cut off: reported as cut, gzip stays on
g.store['settings.txt'] = store['settings.txt'].replace('plain=1', 'plain=0')
g.restart()
ctx.zlib = g.L.table_from({'decompress': unzip})
net['gzip'] = True
del sent[:]
g.tap_label('Sync'); answer_all()
c = list(A().cals().values())[0]
assert str(c.err).startswith('cut off after 0 KB packed') and not A().cfg.plain and len(sent) == 1, (c.err, sent)
assert store[A().C.cache_name(URL1)] == before
net['cut'] = False

# ---- a big calendar is read a piece per tick (the host stops a long callback), or per draw
filler = ''.join('\r\n'.join(['BEGIN:VEVENT', 'DTSTART:20200101T100000Z', 'DTEND:20200101T110000Z', 'UID:f%d' % k,
                              'SUMMARY:Old %d' % k, 'DESCRIPTION:' + 'x' * 300, 'END:VEVENT', '']) for k in range(500))
big = PERSONAL.replace('END:VCALENDAR', filler + 'END:VCALENDAR')
assert len(big) > 200000
net['cut'] = False
saved_personal = PERSONAL
PERSONAL = big
store['settings.txt'] = store['settings.txt'].replace('plain=0', 'plain=1')
g.restart()
g.L.execute(f'now_sec = {NOW + 9 * 3600}')
g.tap_label('Sync')
assert answer_now()
steps = 0
seen = []
while any(t.startswith('Reading Personal') for t in texts()):
    seen += [t for t in texts() if t.startswith('Reading Personal')]
    g.L.eval('on_tick')(ctx)
    steps += 1
    assert steps < 100
assert steps >= 12 and seen[0].endswith(' 0%') or seen[0].endswith('%'), (steps, seen[:3])
c = list(A().cals().values())[0]
assert c.err is None and len(list(c.events.values())) == 10 and c.bytes > 200000, (c.err, c.bytes)
# no ticks at all: each draw reads a piece
g.L.execute(f'now_sec = {NOW + 18 * 3600}')
g.tap_label('Sync')
assert answer_now()
for _ in range(100):
    if not any(t.startswith('Reading') for t in texts()):
        break
c = list(A().cals().values())[0]
assert c.err is None and c.updated == NOW + 18 * 3600 and store['sync_step.txt'] == 'done', (c.err, c.updated)
PERSONAL = saved_personal
g.L.execute(f'now_sec = {NOW}')

# ---- Settings: no Worker; the calendar is fetched straight from its address
g.tap_label('More')
assert not any('Worker' in t for t in texts()), texts()
assert all(u.startswith('https://calendar.google.com/') for u, h in sent), sent
g.no_err()

# ---- My calendar: events made on the reader, kept in AppFiles/calendar/My calendar.ics
FILES_STUB = '''
files = files or {}
ctx.files = {
  read = function(self, n, off, len) local s = files[n]; if not s then return nil, 'not_found' end
    off = off or 0; return s:sub(off + 1, off + (len or 65536)) end,
  write = function(self, n, d) files[n] = d; return true end,
  list = function(self) local t = {} for k, v in pairs(files) do t[#t + 1] = { name = k, size = #v } end return t end,
  -- the Public folder (permission folders): Reading Home's file
  folder = function(self, name)
    if name ~= 'Public' then return nil, 'invalid_argument' end
    return { write = function(self, n, d) pub[n] = d; return true end,
             mkdir = function(self, n) pub_dirs[#pub_dirs + 1] = n; return true end }
  end,
}
pub, pub_dirs = pub or {}, pub_dirs or {}
'''
g.L.execute(FILES_STUB)
files = g.L.globals().files
man = json.load(open(os.path.join(HERE, 'manifest.json'), encoding='utf-8'))
assert man['api'] == '2.39' and 'folders' in man['permissions'] and 'net' in man['permissions'], man


def reading_home():
    """the event rows of Public/Reading Home/calendar.txt as (when, text)"""
    rh = g.L.globals().pub['Reading Home/calendar.txt']
    assert rh and rh.startswith('app\tCalendar\n'), rh
    return [tuple(l.split('\t')[1:]) for l in rh.split('\n') if l.startswith('event\t')]


# ---- Reading Home: on_load writes the events of today and the next 13 days from the cache
g.restart()
assert 'Reading Home' in list(g.L.globals().pub_dirs.values())
rows = reading_home()
assert ('2026-10-27 14:00', 'Dentist') in rows and ('2026-10-29 all-day', 'Holiday') in rows, rows
assert ('2026-10-27 09:00', 'Standup') in rows and ('2026-11-02 all-day', 'Birthday Ana') in rows, rows
assert sum(t == 'Dentist' for _w, t in rows) == 1, rows
assert all('2026-10-27' <= w[:10] <= '2026-11-09' for w, _t in rows), rows      # nothing past 14 days
assert ('2026-11-01 all-day', 'Pay rent') in rows and not any(w[:10] == '2026-10-26' for w, _t in rows), rows
key = lambda w: w.replace('all-day', '00:00')
assert [key(w) for w, _t in rows] == sorted(key(w) for w, _t in rows), rows
assert len(rows) <= 60
# a sync writes it again
g.L.execute("pub['Reading Home/calendar.txt'] = nil")
g.tap_label('Sync'); answer_all()
assert ('2026-10-27 14:00', 'Dentist') in reading_home()
g.tap_label('More')
P = A().parse_date
assert P('2026-10-27') == C.days(2026, 10, 27) and P('27.10.2026') == C.days(2026, 10, 27) and P('3/1/2027') == C.days(2027, 1, 3)
assert P('2026-02-30') is None and P('tomorrow') is None
T = A().parse_time
assert T('9') == 540 and T('9:30') == 570 and T('0930') == 570 and T('14.05') == 845 and T('') is False
assert T('25:00') is None and T('9:75') is None
g.tap_label('Back')
g.tap_label('Day')
FY, FH = 92, 84


def row_tap(k, where='value'):
    y = FY + (k - 1) * FH + 40
    g.tap({'value': 20, '<': 480 - 120, '>': 480 - 48}[where], y)


g.tap_label('+')
assert A().screen() == 'edit' and has('New event') and has('Tuesday 27 October 2026'), texts()
g.tap_label('Save')
assert A().status() == 'Type a title first.' and A().screen() == 'edit'
row_tap(1); typed('Piano lesson')
row_tap(3, '>')
assert has('09:30'), texts()
row_tap(3); typed('16:15')
row_tap(4, '>')
assert has('1 h 30 min'), texts()
row_tap(5, '>')
assert has('Every day'), texts()
row_tap(5, '>')
assert has('Every week') and not has('Type a title first.'), texts()
row_tap(6); typed('Music school, room 3')
row_tap(7); typed('Bring the book; scales\nand the new piece')
g.tap_label('Save')
assert A().screen() == 'main' and A().status() == 'Saved in My calendar.', A().status()
ics = files['My calendar.ics']
assert ics.startswith('BEGIN:VCALENDAR\r\n') and ics.endswith('END:VCALENDAR\r\n'), ics
for want in ('DTSTART:20261027T161500', 'DTEND:20261027T174500', 'RRULE:FREQ=WEEKLY', 'SUMMARY:Piano lesson',
             'LOCATION:Music school\\, room 3', 'DESCRIPTION:Bring the book\\; scales\\nand the new piece'):
    assert want in ics, (want, ics)
assert 'My calendar|local://My calendar.ics|on' in store['calendars.txt'], store['calendars.txt']
assert has('16:15 - 17:45') and has('Piano lesson'), texts()
# adding an event rewrites Reading Home's file
assert ('2026-10-27 16:15', 'Piano lesson') in reading_home() and ('2026-11-03 16:15', 'Piano lesson') in reading_home()
n_req = len(requests)
g.tap_label('Sync')
answer_all()
assert not any(r.startswith('local:') for r in requests[n_req:]), requests[n_req:]
g.tap_label('More')
assert has('My calendar') and has('1 event, on this reader: AppFiles/calendar'), texts()
g.tap_label('Back')

# the file is read again at every start: an edit made elsewhere shows, and reaches the lock screen
files['My calendar.ics'] = ics.replace('SUMMARY:Piano lesson', 'SUMMARY:Piano class')
g.restart()
g.L.execute(f'now_sec = {NOW}')
g.tap_label('Day')
assert has('Piano class'), texts()
lt, _n, _L = lock_texts('agenda')
assert any('Piano class' in s for s in lt), lt


def event_hit(name):
    for h in A().hits().values():
        if h.it and str(h.it.sum) == name:
            return int(h.x) + 3, int(h.y) + 3
    raise AssertionError((name, texts()))


# edit: move it to Wednesday
g.tap(*event_hit('Piano class'))
assert has('Edit') and has('Delete'), texts()
g.tap_label('Edit')
assert has('Edit event') and has('16:15') and has('Every week') and has('Music school, room 3'), texts()
row_tap(2, '>')
g.tap_label('Save')
assert 'DTSTART:20261028T161500' in files['My calendar.ics'] and has('Wednesday 28 October 2026'), texts()
rows = reading_home()
assert ('2026-10-28 16:15', 'Piano class') in rows and not any(w == '2026-10-27 16:15' for w, _t in rows), rows
# delete one week of it, then the whole series
g.tap(*event_hit('Piano class'))
g.tap_label('Delete')
assert has('It repeats: delete this one or all of') and has('This one'), texts()
g.tap_label('This one')
assert 'EXDATE:20261028T161500' in files['My calendar.ics'] and not has('Piano class'), files['My calendar.ics']
rows = reading_home()
assert ('2026-10-28 16:15', 'Piano class') not in rows and ('2026-11-04 16:15', 'Piano class') in rows, rows
for _ in range(7):
    g.tap_label('>')
assert has('Wednesday 4 November 2026') and has('Piano class'), texts()
g.tap(*event_hit('Piano class'))
g.tap_label('Delete')
g.tap_label('All')
assert 'BEGIN:VEVENT' not in files['My calendar.ics'] and not has('Piano class'), files['My calendar.ics']
assert not any(t == 'Piano class' for _w, t in reading_home())

# an all-day event over two days, with a long title in Turkish: folded lines, read back the same
g.tap_label('+')
title = 'Çalışma günü ' * 12
row_tap(1); typed(title)
row_tap(3); typed('')
assert has('All day'), texts()
row_tap(4, '>')
assert has('2 days'), texts()
g.tap_label('Save')
ics = files['My calendar.ics']
assert 'DTSTART;VALUE=DATE:20261104' in ics and 'DTEND;VALUE=DATE:20261106' in ics, ics
assert all(len(l.encode()) <= 75 for l in ics.split('\r\n')), [l for l in ics.split('\r\n') if len(l.encode()) > 75]
evs = C.parse_ics(ics, 0, C.days(2026, 11, 4), True)
assert str(evs[1].sum).startswith('Çalışma günü Çalışma'), evs[1].sum
assert evs[1].ad and evs[1].e - evs[1].s == 2 * 86400
# Back leaves the form without saving
g.tap_label('+')
row_tap(1); typed('Not kept')
g.key('back')
assert A().screen() == 'main' and 'Not kept' not in files['My calendar.ics']
g.no_err()
print('calendar: all tests passed')
