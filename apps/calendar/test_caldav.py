"""Offline test of Calendar's CalDAV calendars (gamekit harness with a stand-in CalDAV server):
finding the calendars (.well-known, the principal, the calendar home, only calendars with
events), the login (HTTP Basic, only to the server's own site, a password with | kept in
calendars.txt), syncing with a REPORT for the window the app keeps (a smaller window when the
answer is too big for the reader), an iCal file behind a login, a wrong password, changing the
password, and the lock screen syncing a CalDAV calendar.

  python -I apps/calendar/test_caldav.py
"""
import base64, calendar as pycal, gzip, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game, STUBS  # noqa: E402
from lupa import lua54  # noqa: E402

OFF = 3 * 3600
NOW = pycal.timegm((2026, 10, 27, 9, 0, 0))        # 2026-10-27 12:00 local, a Tuesday
S = 'https://cloud.example.net'
USER, PASS = 'ana', 's3cret|x%'
AUTH = 'Basic ' + base64.b64encode(f'{USER}:{PASS}'.encode()).decode()
server = {'pass': PASS, 'cut': True, 'gz': False}
sent = []                                          # (method, url, headers, body)


def ms(*responses):
    return ('<?xml version="1.0"?>\n<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav" '
            'xmlns:oc="http://owncloud.org/ns">' + ''.join(responses) + '</d:multistatus>')


def resp(href, props):
    return f'<d:response><d:href>{href}</d:href><d:propstat><d:prop>{props}</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'


CAL = '<d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>'
EVENT_ICS = ('BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Nextcloud//EN\r\nBEGIN:VEVENT\r\nUID:dentist@n\r\n'
             'DTSTART:20261027T110000Z\r\nDTEND:20261027T120000Z\r\nSUMMARY:Dentist 3 > 2\r\nLOCATION:A & B\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n')
WEEKLY_ICS = ('BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTIMEZONE\r\nTZID:Europe/Istanbul\r\nEND:VTIMEZONE\r\n'
              'BEGIN:VEVENT\r\nUID:yoga@n\r\nDTSTART;TZID=Europe/Istanbul:20260105T180000\r\n'
              'DTEND;TZID=Europe/Istanbul:20260105T190000\r\nRRULE:FREQ=WEEKLY;BYDAY=TU\r\nSUMMARY:Yoga\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n')
FAMILY_ICS = ('BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VEVENT\nUID:picnic@n\nDTSTART;VALUE=DATE:20261031\n'
              'DTEND;VALUE=DATE:20261101\nSUMMARY:Picnic\nEND:VEVENT\nEND:VCALENDAR\n')
PRIVATE_ICS = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:p@x\r\nDTSTART:20261028T070000Z\r\nDTEND:20261028T080000Z\r\nSUMMARY:Private thing\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n'


def xml_esc(s):
    return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;').replace('\r', '&#13;')


def serve(method, url, headers, body):
    host = re.match(r'https?://[^/]+', url).group(0)
    if host in (S, 'https://p42.example.net') and headers.get('Authorization') != 'Basic ' + base64.b64encode(f'{USER}:{server["pass"]}'.encode()).decode():
        return {'status': 401, 'body': 'Unauthorized'}
    if url == S + '/' or url == S:
        return {'status': 200, 'body': '<html>Nextcloud</html>'}
    if url == S + '/.well-known/caldav':
        return {'status': 301, 'headers': {'location': '/remote.php/dav/'}, 'body': ''}
    if method == 'PROPFIND' and url == S + '/remote.php/dav/':
        assert headers.get('Depth') == '0', headers
        return {'status': 207, 'body': ms(resp('/remote.php/dav/', '<d:current-user-principal><d:href>/remote.php/dav/principals/users/ana/</d:href></d:current-user-principal><d:resourcetype><d:collection/></d:resourcetype>'))}
    if method == 'PROPFIND' and url == S + '/remote.php/dav/principals/users/ana/':
        # the calendar home on another server of the same site (as iCloud does)
        return {'status': 207, 'body': ms(resp('/remote.php/dav/principals/users/ana/', '<cal:calendar-home-set><d:href>https://p42.example.net/cal/ana/</d:href></cal:calendar-home-set>'))}
    if method == 'PROPFIND' and url == 'https://p42.example.net/cal/ana/':
        assert headers.get('Depth') == '1', headers
        return {'status': 207, 'body': ms(
            resp('/cal/ana/', '<d:resourcetype><d:collection/></d:resourcetype>'),
            resp('/cal/ana/personal/', CAL + '<d:displayname>Personal</d:displayname><cal:supported-calendar-component-set><cal:comp name="VEVENT"/><cal:comp name="VTODO"/></cal:supported-calendar-component-set>'),
            resp('/cal/ana/tasks/', CAL + '<d:displayname>Tasks</d:displayname><cal:supported-calendar-component-set><cal:comp name="VTODO"/></cal:supported-calendar-component-set>'),
            resp('/cal/ana/inbox/', '<d:resourcetype><d:collection/><cal:schedule-inbox/></d:resourcetype>'),
            resp('/cal/ana/family%20time/', CAL + '<d:displayname>Family &amp; friends</d:displayname>'),
            resp('/cal/ana/work/', CAL + '<d:displayname/>'))}
    if method == 'REPORT' and url.startswith('https://p42.example.net/cal/ana/'):
        assert headers.get('Depth') == '1' and 'calendar-query' in body and 'VEVENT' in body, (headers, body)
        start, end = re.search(r'start="(\w+)" end="(\w+)"', body).groups()
        assert start == '20260826T000000Z', start                     # 62 days back
        if url.endswith('/personal/'):
            assert end == '20271201T000000Z', end                     # 400 days ahead
            if server['gz'] and headers.get('Accept-Encoding') == 'gzip':
                return {'status': 207, 'body': gzip.compress(ms(resp('/cal/ana/personal/d.ics', '<cal:calendar-data>' + xml_esc(EVENT_ICS) + '</cal:calendar-data>')).encode())}
            return {'status': 207, 'body': ms(
                resp('/cal/ana/personal/d.ics', '<d:getetag>"1"</d:getetag><cal:calendar-data>' + xml_esc(EVENT_ICS) + '</cal:calendar-data>'),
                resp('/cal/ana/personal/y.ics', '<cal:calendar-data><![CDATA[' + WEEKLY_ICS + ']]></cal:calendar-data>'))}
        if url.endswith('/family%20time/'):
            full = ms(resp('/cal/ana/family%20time/p.ics', '<cal:calendar-data>' + xml_esc(FAMILY_ICS) + '</cal:calendar-data>'))
            if end == '20271201T000000Z' and server['cut']:             # too big: the reader keeps 128 KB
                return {'status': 207, 'body': full[:60], 'bytes': 300000, 'err': 'limit_exceeded'}
            return {'status': 207, 'body': full}
        if url.endswith('/work/'):
            return {'status': 207, 'body': ms()}                      # nothing in the window
    if url == 'https://files.example.org/private.ics':
        if headers.get('Authorization') != 'Basic ' + base64.b64encode(b'bob:pw').decode():
            return {'status': 401, 'body': ''}
        if method == 'REPORT':
            return {'status': 405, 'body': 'Method not allowed'}
        return {'status': 200, 'body': PRIVATE_ICS}
    return {'status': 404, 'body': 'Not Found'}


def setup(L):
    def request(self, opts, fn):
        hd = dict(opts['headers'].items()) if opts['headers'] else {}
        method, body = str(opts['method'] or 'GET'), str(opts['body'] or '')
        sent.append((method, str(opts['url']), hd, body))
        r = serve(method, str(opts['url']), hd, body)
        r.setdefault('bytes', len(r['body'] if isinstance(r['body'], bytes) else r['body'].encode()))
        L.globals().pending_resp = L.table_from({**r, 'ok': True}, recursive=True)
        L.globals().pending_fn = fn
        return L.table_from({'cancel': lambda self: None})

    L.globals().ctx.net = L.table_from({'request': request, 'keep_wifi': lambda self, ms_: None})
    L.globals().py_unzip = lambda hx: gzip.decompress(bytes.fromhex(hx)).decode()     # lupa can't hand binary to Python
    L.globals().ctx.zlib = L.table_from({'decompress': L.eval(
        "function(self, b) return py_unzip((b:gsub('.', function(ch) return string.format('%02x', ch:byte()) end))) end")})
    L.globals().ctx.base64 = L.table_from({'encode': lambda self, s: base64.b64encode(s.encode('utf-8') if isinstance(s, str) else s).decode()})
    L.execute(f"now_sec = {NOW}; ctx.clock.now = function(self) local w = now_sec + {OFF}; "
              "return { epoch_sec = now_sec, hour = w % 86400 // 3600, minute = w % 3600 // 60, second = w % 60 } end")
    return L.eval('function() local f, r = pending_fn, pending_resp; pending_fn = nil; if f then f(ctx, r) end; return f ~= nil end')


g = Game(HERE)
answer_now = setup(g.L)
g.restart()
ctx = g.L.globals().ctx
store = g.store
A = lambda: g.api
C = A().C
inputs = []
def typed(s, secret=None):
    if secret is not None:
        assert bool(g.L.eval('last_input_secret')) == secret
    g.L.eval('inputs[#inputs]')(ctx, s)
def answer_all():
    for _ in range(50):
        for _ in range(200):
            g.L.eval('on_tick')(ctx)
        if not answer_now():
            break
def texts(): return g.texts()
def has(s): return any(s in t for t in texts())
g.L.execute("local t = ctx.input.text; ctx.input.text = function(self, o, fn) last_input_secret = o.secret == true; return t(self, o, fn) end")

# ---- XML pieces: any prefix, CDATA, entities; the site a login may go to
x = '<D:multistatus xmlns:D="DAV:"><D:response><D:href>/a/</D:href></D:response><D:response><D:href>/b%20c/</D:href></D:response><D:responsedescription>x</D:responsedescription></D:multistatus>'
assert list(C.xml_all(x, 'href').values()) == ['/a/', '/b%20c/'] and len(C.xml_all(x, 'response')) == 2
assert C.xml_all('<href xmlns="DAV:">/z/</href>', 'href', True) == '/z/' and C.xml_all('<a><c:calendar/></a>', 'calendar', True) == ''
assert C.xml_all('<c:calendar-data>x</c:calendar-data>', 'calendar', True) is None
assert C.xml_text('a &lt;b&gt; &amp; &#13;&#10;&#xD;') == 'a <b> & \r\n\r' and C.xml_text('<![CDATA[a & <b>]]>') == 'a & <b>'
assert C.same_site('https://caldav.icloud.com/', 'https://p42-caldav.icloud.com/x') and C.same_site('https://a.b.c/', 'https://a.b.c:443/q')
assert not C.same_site('https://cloud.example.net/', 'https://evil.example.org/') and not C.same_site('https://a.co.uk/', 'https://b.co.uk/')

# ---- calendars.txt keeps the login, a | or % in the password too, and reads old lines as before
lst = C.parse_list('Work|https://h.example/cal/|on|bob|p%7Cw%25d\nOld|https://h.example/x.ics|off\n')
assert (lst[1].user, lst[1].password, lst[2].user) == ('bob', 'p|w%d', None), (lst[1].user, lst[1].password)
assert C.parse_list(C.list_text(lst))[1].password == 'p|w%d' and 'p%7Cw%25d' in C.list_text(lst)

# ---- Add > CalDAV: server, user, password (hidden while typed), then the calendars it has
g.tap_label('More')
g.tap_label('Add')
assert has('iCal address') and has('CalDAV login'), texts()
g.tap_label('CalDAV login')
typed('cloud.example.net', False)                  # https:// is added
typed(' ' + USER + ' ', False)
typed(PASS, True)
answer_all()
t = texts()
assert has('Personal') and has('Family & friends') and has('work') and not has('Tasks') and not has('inbox'), t
calls = [(m, u) for m, u, _h, _b in sent]
assert calls[:5] == [('PROPFIND', S + '/'), ('PROPFIND', S + '/.well-known/caldav'), ('PROPFIND', S + '/remote.php/dav/'),
                     ('PROPFIND', S + '/remote.php/dav/principals/users/ana/'), ('PROPFIND', 'https://p42.example.net/cal/ana/')], calls
assert all(h.get('Authorization') == AUTH for _m, _u, h, _b in sent), 'the login goes with every request to the site'
# all are ticked; untick work, add
g.tap_label('[x] work')
assert has('[ ] work')
g.tap_label('Add 2 calendars')
answer_all()
cals = [c for c in A().cals().values()]
assert [str(c.name) for c in cals] == ['Personal', 'Family & friends'], [str(c.name) for c in cals]
assert str(cals[0].url) == 'https://p42.example.net/cal/ana/personal/' and str(cals[1].url) == 'https://p42.example.net/cal/ana/family%20time/'
assert USER in store['calendars.txt'] and 's3cret%7Cx%25' in store['calendars.txt'], store['calendars.txt']
reports = [(u, b) for m, u, _h, b in sent if m == 'REPORT']
assert [u for u, _b in reports] == ['https://p42.example.net/cal/ana/personal/', 'https://p42.example.net/cal/ana/family%20time/',
                                    'https://p42.example.net/cal/ana/family%20time/'], reports   # family: once more, a smaller window
assert 'end="20270306T000000Z"' in reports[2][1], reports[2][1]                                 # 130 days ahead
sums = sorted(str(e.sum) for e in cals[0].events.values())
assert sums == ['Dentist 3 > 2', 'Yoga'] and str([e for e in cals[0].events.values() if str(e.sum) == 'Dentist 3 > 2'][0].loc) == 'A & B', sums
assert [str(e.sum) for e in cals[1].events.values()] == ['Picnic'] and cals[0].err is None and cals[1].err is None
# the views show them, as any calendar
g.tap_label('Back')
g.tap_label('Day')
assert has('14:00 Dentist 3 > 2') and has('18:00 Yoga'), texts()

# ---- the same calendars again are not added twice
g.tap_label('More'); g.tap_label('Add'); g.tap_label('CalDAV login')
typed(S + '/remote.php/dav/'); typed(USER); typed(PASS)
answer_all()
assert not has('Personal') and not has('Family') and has('[x] work'), texts()      # the ones added already are left out
g.tap_label('Add 1 calendar')
answer_all()
assert [str(c.name) for c in A().cals().values()] == ['Personal', 'Family & friends', 'work']

# ---- a wrong password: said so, and the old copy stays
server['pass'] = 'changed'
g.tap_label('Sync now')
answer_all()
c0 = list(A().cals().values())[0]
assert 'wrong user name or password' in str(c0.err) and len(c0.events) == 2, c0.err
assert has('wrong user name or password'), texts()
# a new password for the server: every calendar with that login takes it
g.tap(40, 106)                                     # the first calendar
g.tap_label('Password')
typed('changed', True)
assert all(str(c.password) == 'changed' for c in A().cals().values())
g.tap_label('Sync now')
answer_all()
assert all(c.err is None for c in A().cals().values()), [str(c.err) for c in A().cals().values()]

# ---- a REPORT answered with gzip is unpacked
server['gz'] = True
g.tap(40, 106); g.tap_label('Close')
g.L.execute("for _k, c in ipairs(__TEST.api.cals()) do c.updated = 0 end")
g.tap_label('Sync now')
answer_all()
c0 = list(A().cals().values())[0]
assert [str(e.sum) for e in c0.events.values()] == ['Dentist 3 > 2'] and c0.err is None, (c0.err,)
server['gz'] = False

# ---- a login for a server that only has an iCal file: REPORT is refused, the file is read
g.tap_label('Add'); g.tap_label('CalDAV login')
typed('https://files.example.org/private.ics'); typed('bob'); typed('pw')
answer_all()
assert has('[x] private.ics') or has('[x] files.example.org'), texts()
g.tap_label('Add 1 calendar')
answer_all()
p = [c for c in A().cals().values() if 'files.example.org' in str(c.url)][0]
assert [str(e.sum) for e in p.events.values()] == ['Private thing'] and p.err is None, (p.err,)
methods = [m for m, u, _h, _b in sent if u == 'https://files.example.org/private.ics']
assert methods[-2:] == ['REPORT', 'GET'], methods

# ---- nothing found / a wrong password while looking
g.tap_label('Add'); g.tap_label('CalDAV login')
typed('https://nothing.example.com'); typed('x'); typed('y')
answer_all()
assert has('No CalDAV calendars found'), texts()
g.tap_label('Add'); g.tap_label('CalDAV login')
typed(S); typed(USER); typed('nope')
answer_all()
assert has('wrong user name or password'), texts()
# a cancelled password asks nothing
n = len(sent)
g.tap_label('Add'); g.tap_label('CalDAV login')
typed(S); typed(USER); typed(None)
answer_all()
assert len(sent) == n
g.no_err()

# ---- a restart keeps the logins and the caches
g.restart()
assert [str(c.name) for c in A().cals().values()][:3] == ['Personal', 'Family & friends', 'work']
assert str(list(A().cals().values())[0].password) == 'changed' and len(list(A().cals().values())[0].events) == 1

# ---- the lock screen syncs a CalDAV calendar with the login
L = lua54.LuaRuntime(unpack_returned_tuples=True)
L.execute(STUBS)
for k, v in store.items():
    L.globals().store[k] = v
L.globals().store['settings.txt'] = (store['settings.txt'] or '') + '\nlock=agenda\nevery=1\n'
fetch = setup(L)
L.execute(f"now_sec = {NOW + 5 * 3600}")
L.execute("done_calls = 0; ctx.lock = { reason = 'timer', net = true, interval_sec = 3600, "
          "done = function(self) done_calls = done_calls + 1 end, set_interval = function(self, s) return s end }")
L.execute("ctx.after = function(self, ms, fn) return {} end")
L.execute(f"dofile([[{os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')}]])")
n = len(sent)
L.execute('on_load(ctx)')
while fetch():
    pass
lock_calls = sent[n:]
assert lock_calls and lock_calls[0][0] == 'REPORT' and lock_calls[0][2].get('Authorization') == 'Basic ' + base64.b64encode(b'ana:changed').decode(), lock_calls[:1]
L.execute('drawn = {}; on_draw(ctx, gg)')
t = [str(d.s) for d in L.globals().drawn.values()]
assert not any('lock error' in s for s in t) and any('Dentist' in s for s in t), t
print('caldav tests passed')
