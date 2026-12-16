"""Offline test of Tasks' Todoist and Google Tasks lists (lib/remote.lua) against fake servers:
the token files taken in from AppFiles/tasks and deleted, lists fetched (Todoist's cursor pages,
Google's token refresh and a 401 retried with a new token), sub-items and due dates, ticking,
unticking and adding sent to each service (several ticks go out together, an untick before the
send cancels the tick), changes kept while there is no Wi-Fi and sent later, a refused token, the
lock screen on a service's list, TickTick (a sign-in code traded on the reader, UTC dates as
local days, its repeat, complete, add and untick), several accounts (a second Google account that fails alone, then
syncs once fixed; one removed), and an app with local lists only never loading lib/remote.lua.

  python -I apps/tasks/test_remote.py
"""
import base64, json, os, re, sys, urllib.parse
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

g = Game(HERE)
L = g.L
G = L.globals()
TOP, ROW_H = 96, 64

# ---------------------------------------------------------------- fake services
calls = []
online = [True]
TOKEN = 'tdTOKEN123'


def todoist_state():
    tasks = [{'id': 't1', 'content': 'Buy milk', 'project_id': 'p1', 'child_order': 1, 'checked': False,
              'due': {'date': '2026-11-09', 'is_recurring': False, 'string': 'today'}, 'parent_id': None},
             {'id': 't2', 'content': 'Water plants', 'project_id': 'p2', 'child_order': 0, 'checked': False,
              'due': {'date': '2026-11-10', 'is_recurring': True, 'string': 'every 4 days'}, 'parent_id': None},
             {'id': 't3', 'content': 'kitchen', 'project_id': 'p2', 'child_order': 0, 'checked': False, 'due': None, 'parent_id': 't2'}]
    tasks += [{'id': 'n%d' % k, 'content': 'note %d' % k, 'project_id': 'p2', 'child_order': k + 1, 'checked': False,
               'due': None, 'parent_id': None} for k in range(60)]
    return {'projects': [{'id': 'p2', 'name': 'Home', 'child_order': 1, 'inbox_project': False, 'is_archived': False},
                         {'id': 'p1', 'name': 'Inbox', 'child_order': 0, 'inbox_project': True, 'is_archived': False},
                         {'id': 'p9', 'name': 'Old', 'child_order': 2, 'is_archived': True}],
            'tasks': tasks, 'next': 100, 'filters': [], 'lang': 'en', 'sync': 200}


def todoist_filter(query, lang):
    """the tasks of one filter query, or None when Todoist refuses it (commas are not supported there)"""
    if re.search(r'(?<!\\),', query) or query == 'nonsense':
        return None
    due = lambda t: (t['due'] or {}).get('date', '')[:10]  # noqa: E731
    if query in ('today | overdue', 'bugün') and (query != 'bugün' or lang == 'tr'):
        return [t for t in T['tasks'] if due(t) and due(t) <= '2026-11-09']
    if query == 'p1':
        return [t for t in T['tasks'] if t.get('priority') == 4]
    if query == 'search: a\\, b':
        return [t for t in T['tasks'] if 'a, b' in t['content']]
    if query == 'all':
        return list(T['tasks'])
    return None


T = todoist_state()
GS = {'access': None, 'refreshes': 0, 'fail401': False,
      'tasks': [{'id': 'g1', 'title': 'Call the plumber', 'status': 'needsAction', 'position': '00000000000000000001'},
                {'id': 'g2', 'title': 'Pay rent', 'status': 'completed', 'position': '00000000000000000000',
                 'due': '2026-11-01T00:00:00.000Z'},
                {'id': 'g3', 'title': 'ask about the boiler', 'status': 'needsAction', 'position': '00000000000000000000',
                 'parent': 'g1'}]}


def page(items, cursor, n=50):
    start = int(cursor or 0)
    chunk = items[start:start + n]
    return {'results': chunk, 'next_cursor': str(start + n) if start + n < len(items) else None}


def todoist(method, path, q, body, h):
    if h.get('authorization') != 'Bearer ' + TOKEN:
        return 401, '{"error":"unauthorized"}'
    if method == 'GET' and path == '/projects':
        return 200, json.dumps(page(T['projects'], q.get('cursor'), int(q['limit'])))
    if method == 'GET' and path == '/tasks':
        assert int(q['limit']) <= 50
        return 200, json.dumps(page(T['tasks'], q.get('cursor'), int(q['limit'])))
    if method == 'GET' and path == '/tasks/filter':
        assert int(q['limit']) <= 50 and len(q['query']) <= 1024
        hit = todoist_filter(q['query'], q.get('lang'))
        if hit is None:
            return 400, '{"error":"Invalid argument value","http_code":400}'
        return 200, json.dumps(page(hit, q.get('cursor'), int(q['limit'])))
    if method == 'POST' and path == '/sync':
        assert h['content-type'] == 'application/x-www-form-urlencoded'
        f = {k: v[0] for k, v in urllib.parse.parse_qs(body).items()}
        assert f['sync_token'] == '*' and json.loads(f['resource_types']) == ['filters', 'user'], f
        return T['sync'], json.dumps({'filters': T['filters'], 'user': {'lang': T['lang'], 'email': 'me@example.com'}, 'sync_token': 'x'})
    m = re.match(r'^/tasks/([^/]+)/(close|reopen)$', path)
    if method == 'POST' and m:
        t = next((x for x in T['tasks'] if x['id'] == m.group(1)), None)
        if not t:
            return 404, '{}'
        if m.group(2) == 'close':
            if t['due'] and t['due']['is_recurring']:
                t['due']['date'] = '2026-11-14'                 # the next date; stays active
            else:
                T['tasks'].remove(t)
        return 204, ''
    if method == 'POST' and path == '/tasks':
        d = json.loads(body)
        assert h.get('content-type') == 'application/json'
        t = {'id': 'new%d' % T['next'], 'content': d['content'], 'project_id': d['project_id'], 'child_order': 999,
             'checked': False, 'due': None, 'parent_id': None}
        T['next'] += 1
        T['tasks'].append(t)
        return 200, json.dumps(t)
    return 404, '{}'


GW = {'valid': False, 'access': None, 'n': 0}          # a second Google account: work


def google_work(method, path, q, body, h):
    if method == 'GET' and path == '/users/@me/lists':
        return 200, json.dumps({'items': [{'id': 'W1', 'title': 'Work'}]})
    if method == 'GET' and path == '/lists/W1/tasks':
        return 200, json.dumps({'items': [{'id': 'w1', 'title': 'Send the report', 'status': 'needsAction', 'position': '1'}]})
    return 404, '{}'


def google(method, path, q, body, h):
    if GW['access'] and h.get('authorization') == 'Bearer ' + GW['access']:
        return google_work(method, path, q, body, h)
    if h.get('authorization') != 'Bearer ' + str(GS['access']):
        return 401, '{"error":{"code":401}}'
    if GS['fail401']:
        GS['fail401'] = False
        GS['access'] = 'expired'
        return 401, '{"error":{"code":401}}'
    if method == 'GET' and path == '/users/@me/lists':
        assert 'items(id,title)' in q['fields']
        return 200, json.dumps({'items': [{'id': 'L1', 'title': 'My Tasks'}]})
    if method == 'GET' and path == '/lists/L1/tasks':
        assert q['showCompleted'] == 'true'
        if 'pageToken' not in q:
            return 200, json.dumps({'items': GS['tasks'][:2], 'nextPageToken': 'pg2'})
        return 200, json.dumps({'items': GS['tasks'][2:]})
    m = re.match(r'^/lists/L1/tasks/([^/]+)$', path)
    if method == 'PATCH' and m:
        d = json.loads(body)
        t = next(x for x in GS['tasks'] if x['id'] == m.group(1))
        t['status'] = d['status']
        if 'completed' in d:
            assert d['completed'] is None
        return 200, json.dumps(t)
    if method == 'POST' and path == '/lists/L1/tasks':
        d = json.loads(body)
        t = {'id': 'gn', 'title': d['title'], 'status': 'needsAction', 'position': '00000000000000000099'}
        GS['tasks'].append(t)
        return 200, json.dumps(t)
    return 404, '{}'


TT = {'token': None, 'codes': {'good-code'}, 'tasks': {
    'inbox': [{'id': 'ti1', 'projectId': 'inbox123', 'title': 'Inbox thing', 'status': 0, 'sortOrder': 0,
               'dueDate': '2026-11-11T21:00:00.000+0000', 'isAllDay': True}],
    'tp1': [{'id': 'tt1', 'projectId': 'tp1', 'title': 'Apples', 'status': 0, 'sortOrder': 1,
             'repeatFlag': 'RRULE:FREQ=WEEKLY;INTERVAL=2'},
            {'id': 'tt2', 'projectId': 'tp1', 'title': 'Pears', 'status': 0, 'sortOrder': 2}]}}


def ticktick(method, path, q, body, h):
    if h.get('authorization') != 'Bearer ' + str(TT['token']):
        return 401, '{"errorCode":"unauthorized"}'
    if method == 'GET' and path == '/project':
        return 200, json.dumps([{'id': 'tp1', 'name': 'Groceries', 'sortOrder': 0}, {'id': 'tp9', 'name': 'Old', 'closed': True}])
    m = re.match(r'^/project/([^/]+)/data$', path)
    if method == 'GET' and m:
        return 200, json.dumps({'project': {'id': m.group(1)}, 'tasks': [t for t in TT['tasks'].get(m.group(1), []) if t['status'] == 0]})
    m = re.match(r'^/project/([^/]+)/task/([^/]+)/complete$', path)
    if method == 'POST' and m:
        next(t for t in TT['tasks'][m.group(1)] if t['id'] == m.group(2))['status'] = 2
        return 200, ''
    m = re.match(r'^/task/([^/]+)$', path)
    if method == 'POST' and m:
        d = json.loads(body)
        assert d['id'] == m.group(1) and d['status'] == 0
        next(t for t in TT['tasks'][d['projectId']] if t['id'] == d['id'])['status'] = 0
        return 200, '{}'
    if method == 'POST' and path == '/task':
        d = json.loads(body)
        TT['tasks'][d['projectId']].append({'id': 'tn', 'projectId': d['projectId'], 'title': d['title'], 'status': 0, 'sortOrder': 9})
        return 200, '{}'
    return 404, '{}'


def fake_request(method, url, body, headers):
    h = {str(k).lower(): str(v) for k, v in headers.items()} if headers else {}
    method = method or 'GET'
    calls.append((method, url, body, h))
    if not online[0]:
        return None, None
    u = urllib.parse.urlparse(url)
    q = {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}
    if u.netloc == 'api.todoist.com':
        return todoist(method, u.path.replace('/api/v1', ''), q, body, h)
    if u.netloc == 'oauth2.googleapis.com':
        f = {k: v[0] for k, v in urllib.parse.parse_qs(body).items()}
        assert h['content-type'] == 'application/x-www-form-urlencoded'
        if f.get('refresh_token') == '1//work' and GW['valid']:
            GW['n'] += 1
            GW['access'] = 'work%d' % GW['n']
            return 200, json.dumps({'access_token': GW['access'], 'expires_in': 3599})
        if f.get('refresh_token') != '1//refresh' or f.get('client_secret') != 'GOCSPX-sec':
            return 400, '{"error":"invalid_grant","error_description":"Bad Request"}'
        GS['refreshes'] += 1
        GS['access'] = 'acc%d' % GS['refreshes']
        return 200, json.dumps({'access_token': GS['access'], 'expires_in': 3599, 'token_type': 'Bearer'})
    if u.netloc == 'ticktick.com' and u.path == '/oauth/token':
        f = {k: v[0] for k, v in urllib.parse.parse_qs(body).items()}
        assert h['authorization'] == 'Basic ' + base64.b64encode(b'ttid:ttsecret').decode(), h
        assert f['grant_type'] == 'authorization_code' and f['redirect_uri'] == 'http://localhost' and f['scope'] == 'tasks:read tasks:write'
        if f['code'] not in TT['codes']:
            return 400, '{"error":"invalid_grant","error_description":"Invalid authorization code"}'
        TT['codes'].discard(f['code'])
        TT['token'] = 'ttTOKEN'
        return 200, json.dumps({'access_token': 'ttTOKEN', 'token_type': 'bearer', 'expires_in': 15551999, 'scope': 'tasks:read tasks:write'})
    if u.netloc == 'api.ticktick.com':
        return ticktick(method, u.path.replace('/open/v1', ''), q, body, h)
    if u.netloc == 'tasks.googleapis.com':
        return google(method, u.path.replace('/tasks/v1', ''), q, body, h)
    return 404, '{}'


def to_py(t):
    if not hasattr(t, 'items'):
        return t
    keys = list(t.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [to_py(t[k]) for k in sorted(keys)]
    return {str(k): to_py(v) for k, v in t.items()} if keys else []


files = {}
G.py_request = fake_request
G.py_json_decode = lambda s: L.table_from(json.loads(s), recursive=True)
G.py_json_encode = lambda t: json.dumps(to_py(t))
G.py_files = files
G.py_b64 = lambda s: base64.b64encode(s.encode()).decode()
G.py_list = lambda: L.table_from([L.table_from({'name': k}) for k, v in files.items() if v])
L.execute(f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path")
L.execute(r'''
local function M(t)
  local out = {}
  for k, f in pairs(t) do out[k] = function(self, ...) return f(...) end end
  return out
end
net_pending, timers = {}, {}
ctx.net = M({ keep_wifi = function() end, request = function(opts, fn)
  local st, body = py_request(opts.method, opts.url, opts.body, opts.headers)
  net_pending[#net_pending + 1] = function()
    if st == nil then fn(ctx, { ok = false, err = 'no_network' })
    else fn(ctx, { ok = true, status = st, body = body, headers = {} }) end
  end
  return M({ cancel = function() end })
end })
ctx.json = M({ decode = function(s) return py_json_decode(s) end, encode = function(t) return py_json_encode(t) end })
ctx.files = M({ exists = function(n) return py_files[n] ~= nil end, read = function(n) return py_files[n] end,
                list = function() return py_list() end,
                remove = function(n) py_files[n] = nil; return true end })
ctx.after = function(self, ms, fn) timers[#timers + 1] = fn end
ctx.base64 = M({ encode = function(s) return py_b64(s) end })
ctx.clock.now = function(self) return { epoch_sec = 1794200000, hour = 10, minute = 42, second = 0, valid = true } end
ctx.storage.remove = function(self, n) store[n] = nil end
ctx.lockscreen = { is_default = function() return true end, set_default = function() end, clear_default = function() end }
function flush()
  for _ = 1, 400 do
    local p = net_pending; net_pending = {}
    if #p == 0 then
      local t = timers; timers = {}
      if #t == 0 then return end
      for _, f in ipairs(t) do f() end
    else
      for _, f in ipairs(p) do f() end
    end
  end
end
''')
flush = G.flush


def typed(s):
    L.eval('inputs[#inputs]')(G.ctx, s)


def row(k): return TOP + (k - 1) * ROW_H + 30
def names(): return [str(l.name) for l in g.api.lists().values()]
def cur_items(): return [(str(it.text), bool(it.done)) for it in g.api.lists()[g.api.cur()]['items'].values()]
def tick_text(text):
    g.tap(30, row([i[0] for i in cur_items()].index(text) + 1))


def done_of(text):
    return dict(cur_items())[text]


def open_list(name):
    i = names().index(name) + 1
    while i > 9:
        g.L.execute("on_input(ctx, {type='pointer', phase='up', gesture='swipe_up', x=200, y=400})")
        i -= 9
    g.tap(200, row(i))


# ---------------------------------------------------------------- local only: lib/remote.lua not loaded
g.store['lists.txt'] = '# To do\n[ ] bread\n'
g.restart()
assert L.eval("package.loaded['lib.remote'] == nil") and g.api.remote() is None
assert 'Sync' in g.texts() and 'Sources' in g.texts()

# ---------------------------------------------------------------- set up through AppFiles
files['todoist.txt'] = TOKEN + '\n'
files['google.txt'] = 'client_id = 123.apps.googleusercontent.com\nclient_secret = GOCSPX-sec\nrefresh_token = 1//refresh\n'
files['Google-Work.txt'] = 'client_id = 9.apps.googleusercontent.com\nclient_secret = GOCSPX-w\nrefresh_token = 1//work\n'
g.restart()
assert not any(files.values()), files                    # taken in and deleted
acc = json.loads(g.store['remote_accounts.json'])
assert sorted(a['id'] for a in acc) == ['google', 'google-work', 'todoist'], acc
assert any(a.get('token') == TOKEN for a in acc) and any(a.get('g_refresh') == '1//work' and a.get('label') == 'work' for a in acc)
flush()
# the work account's refresh token is refused: it fails alone, the others sync
assert set(names()) == {'To do', 'Inbox', 'Home', 'My Tasks'} and names()[0] == 'To do', names()
assert names().index('Inbox') + 1 == names().index('Home')                # the inbox first, archived left out
t = g.texts()
assert 'Todoist, 1 to do, 0 done' in t and 'Google, 2 to do, 1 done' in t, t
assert 'Synced 10:42, 1 account failed (Sources)' in t, t
g.tap_label('Sources')
assert 'Google (work): sign-in refused (Bad Request)' in ' '.join(g.texts()), g.texts()
g.tap_label('Close')
# fixed: a new file for it, Read files
GW['valid'] = True
files['google-work.txt'] = 'client_id = 9.apps.googleusercontent.com\nclient_secret = GOCSPX-w\nrefresh_token = 1//work\n'
g.tap_label('Sources'); g.tap_label('Read files')
flush()
assert 'Work' in names() and 'Google (work), 1 to do, 0 done' in g.texts(), (names(), g.texts())
assert len(json.loads(g.store['remote_accounts.json'])) == 3
assert 'Synced 10:42' in g.texts()
assert 'p9' not in json.dumps(to_py(L.eval('__TEST.api.remote().lists()')))
# Todoist: cursor pages of 50, a sub-item under its parent, a repeating date
pages = [c for c in calls if '/api/v1/tasks?' in c[1]]
assert len(pages) % 2 == 0 and 'cursor=50' in pages[1][1] and 'cursor' not in pages[0][1], pages
open_list('Home')
items = cur_items()
assert len(items) == 62 and items[0] == ('Water plants', False) and items[1] == ('kitchen', False), items[:3]
home = g.api.lists()[g.api.cur()]
assert int(home['items'][2].depth) == 1
assert any('every 4 days, due' in s for s in g.texts()), g.texts()
# Google: the token fetched first, two pages, completed shown ticked, the sub-item under its parent
assert GS['refreshes'] == 1
g.key('back')
open_list('My Tasks')
assert cur_items() == [('Call the plumber', False), ('ask about the boiler', False), ('Pay rent', True)], cur_items()
assert int(g.api.lists()[g.api.cur()]['items'][2].depth) == 1
assert any('late 8 days' in s for s in g.texts()), g.texts()   # Pay rent, due 1 Nov

# ---------------------------------------------------------------- tick, untick, add
calls.clear()
tick_text('Call the plumber')
assert done_of('Call the plumber') is True
assert len(to_py(L.eval('__TEST.api.remote().test.pending()'))) == 1
flush()
patch = [c for c in calls if c[0] == 'PATCH']
assert len(patch) == 1 and patch[0][1].endswith('/lists/L1/tasks/g1') and json.loads(patch[0][2]) == {'status': 'completed'}
assert GS['tasks'][0]['status'] == 'completed' and done_of('Call the plumber') is True
assert [i[0] for i in cur_items()] == ['Pay rent', 'Call the plumber', 'ask about the boiler']   # done ones last
calls.clear()
tick_text('Call the plumber')
flush()
patch = [c for c in calls if c[0] == 'PATCH']
assert json.loads(patch[0][2]) == {'status': 'needsAction', 'completed': None} and GS['tasks'][0]['status'] == 'needsAction'
# tick, then untick before it is sent: nothing goes out
calls.clear()
tick_text('Call the plumber'); tick_text('Call the plumber')
flush()
assert not [c for c in calls if c[0] == 'PATCH'], calls
g.tap_label('Add'); typed('Buy stamps')
assert cur_items()[-1] == ('Buy stamps', False)
flush()
post = [c for c in calls if c[0] == 'POST' and c[1].endswith('/lists/L1/tasks')]
assert len(post) == 1 and json.loads(post[0][2]) == {'title': 'Buy stamps'}
# the item menu and Clear done say where to do the rest
g.tap(200, row(1))
assert 'From Google: tick it here' in ' '.join(g.texts()), g.texts()
g.tap_label('Close')
g.tap_label('Clear done')
assert 'Done items leave Google' in ' '.join(g.texts()), g.texts()
g.key('back')

# Todoist: close two at once (one repeats), add
open_list('Inbox')
calls.clear()
g.tap(30, row(1))                                         # Buy milk
g.key('back')
open_list('Home')
g.tap(30, row(1))                                         # Water plants (repeats)
g.tap_label('Add'); typed('Fix the shelf')
flush()
sent = [(c[0], urllib.parse.urlparse(c[1]).path) for c in calls if c[0] == 'POST']
assert ('POST', '/api/v1/tasks/t1/close') in sent and ('POST', '/api/v1/tasks/t2/close') in sent and ('POST', '/api/v1/tasks') in sent, sent
add = next(c for c in calls if c[0] == 'POST' and c[1].endswith('/api/v1/tasks'))
assert json.loads(add[2]) == {'content': 'Fix the shelf', 'project_id': 'p2'}
items = cur_items()
assert items[0] == ('Water plants', False) and ('Fix the shelf', False) in items     # back with its next date
assert any('every 4 days, due' in s and '14 Nov' in s for s in g.texts()), g.texts()
g.key('back')
assert 'Todoist, 0 to do, 0 done' in g.texts()            # Buy milk closed and gone

# ---------------------------------------------------------------- no Wi-Fi: kept, sent later
open_list('My Tasks')
online[0] = False
tick_text('Call the plumber')
flush()
assert len(to_py(L.eval('__TEST.api.remote().test.pending()'))) == 1 and done_of('Call the plumber') is True
assert 'remote_pending.json' in g.store and 'g1' in g.store['remote_pending.json']
g.key('back')
assert any('No Wi-Fi, 1 change waiting' in s for s in g.texts()), g.texts()
online[0] = True
g.restart()                                               # kept between visits; the open sends it
flush()
assert GS['tasks'][0]['status'] == 'completed' and len(to_py(L.eval('__TEST.api.remote().test.pending()'))) == 0

# Google: a 401 gets a new token and the request again
GS['fail401'] = True
before = GS['refreshes']
g.tap_label('Sync')
flush()
assert GS['refreshes'] == before + 1 and 'My Tasks' in names()

# ---------------------------------------------------------------- a service's list on the lock screen
open_list('Home')
g.tap_label('List')
g.tap_label('Lock screen')
# a service's list: how often the lock screen syncs it while locked
t = g.texts()
for s in ['Every 15 min', 'Every 30 min', 'Every hour', 'Every 3 hours', 'Every 6 hours', 'Never']:
    assert s in t, (s, t)
g.tap_label('Every hour')
lock = g.store['lock.txt']
assert lock.startswith('Home\n') and 'kitchen' in lock, lock
assert 'todoist:p2' in g.store['settings.txt'] and 'every=60' in g.store['settings.txt'], g.store['settings.txt']
assert re.fullmatch(r'\d+', g.store['remote_synced.txt']), g.store.get('remote_synced.txt')   # every sync notes its time
g.key('back')

# the lock screen syncs that list while locked (API 2.26: lockscreen "net": true gives the lock session
# ctx.net; ctx.lock:done() ends it); only its account, only when due; a local list never connects
man = json.load(open(os.path.join(HERE, 'manifest.json'), encoding='utf-8'))
assert tuple(map(int, man['api'].split('.'))) >= (2, 26) and man['lockscreen'].get('net') is True and 'net' in man['permissions'], man
# 900: the shortest interval offered; the lock screen gets the network only as often as interval_sec
assert man['lockscreen']['interval_sec'] == 900, man
LOCKSCREEN = os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')
L.execute("app_clock = ctx.clock.now; now_sec = 1794200000; ctx.clock.now = function(self) local d = os.date('!*t', now_sec); "
          "return { epoch_sec = now_sec, valid = true, year = d.year, month = d.month, day = d.day, hour = d.hour, minute = d.min, second = d.sec } end")
G.store['remote_synced.txt'] = '1794200000'                 # 04:53 UTC (the clock above is UTC)


def lock_session(answer_first=True, reason='timer'):
    """on_load, then (a timer wake holds its frame until the answers) the answers, then on_draw"""
    L.execute(f"done_calls, wake = 0, nil; ctx.lock = {{ reason = '{reason}', net = true, "
              "done = function(self) done_calls = done_calls + 1 end, set_interval = function(self, s) wake = s; return s end }")
    L.execute(f"dofile([[{LOCKSCREEN}]])")
    L.execute('on_load(ctx)')
    if answer_first:
        flush()
    return g.texts()


def lock_done(): return int(G.done_calls)
def lock_wake(): return int(G.wake)


n0 = len(calls)
L.execute('now_sec = 1794200000 + 10 * 60')                 # synced 10 min ago: not due
t = lock_session()
assert len(calls) == n0 and 'Home' in t and 'kitchen' in t and 'synced 04:53' in t and lock_done() == 1, t
assert lock_wake() == 3600, lock_wake()                       # every hour: wakes hourly (aligned by the reader)
T['tasks'].append({'id': 't9', 'content': 'Fix the door', 'project_id': 'p2', 'child_order': 0, 'checked': False,
                   'due': None, 'parent_id': None})
L.execute('now_sec = 1794200000 + 3600 - 90')                 # due (a wake 90 s early still counts)
t = lock_session()
sent_now = calls[n0:]
assert sent_now and all('todoist.com' in c[1] for c in sent_now), sent_now      # only the lock list's account
assert 'Fix the door' in g.store['lock.txt'] and 'Fix the door' in t and lock_done() == 1, t
assert 'synced 05:51' in t and lock_wake() == 3600, (t, lock_wake())
# the first session draws at once, then again after the answers, and only then ends
n1 = len(calls)
L.execute('now_sec = now_sec + 2 * 3600')
t = lock_session(answer_first=False, reason='first')
assert 'synced 05:51' in t and lock_done() == 0, t
flush()
assert len(calls) > n1 and 'synced 07:51' in g.texts() and lock_done() == 1
# offline: the old list stays, the frame, then done
online[0] = False
L.execute('now_sec = now_sec + 2 * 3600')
t = lock_session()
online[0] = True
assert 'Fix the door' in t and 'synced 07:51' in t and lock_done() == 1, t
# Never: no request
G.store['settings.txt'] = G.store['settings.txt'].replace('every=60', 'every=0')
n2 = len(calls)
L.execute('now_sec = now_sec + 5 * 3600')
t = lock_session()
assert len(calls) == n2 and 'Fix the door' in t and lock_done() == 1 and lock_wake() == 3600, (t, lock_wake())
G.store['settings.txt'] = G.store['settings.txt'].replace('every=0', 'every=60')
# due but no network on the lock screen: the next try a whole interval later, not at once
L.execute('saved_net = ctx.net; ctx.net = nil; now_sec = now_sec + 3 * 3600')
t = lock_session()
L.execute('ctx.net = saved_net')
assert len(calls) == n2 and lock_wake() == 3600 and lock_done() == 1, lock_wake()
# every 15 minutes: the wake is the interval itself
G.store['settings.txt'] = G.store['settings.txt'].replace('every=60', 'every=15')
t = lock_session()
assert lock_wake() == 900, lock_wake()
assert len(calls) > n2                                        # it was due: synced
n2 = len(calls)
# a timer wake that comes early and would end before the quarter it was woken for gets a second wake on
# it (Calendar: 14:59:37 then 15:00:01): it holds with ctx:after (it runs in a 2.26 lock session: Lock
# Probe 1.9) until 2 s past the quarter, and only then ends
L.execute("saved_after = ctx.after; held = {}; ctx.after = function(self, ms, fn) held[#held + 1] = { ms = ms, fn = fn }; return {} end; "
          "now_sec = (now_sec // 900 + 2) * 900 - 40")
L.execute("done_calls = 0; ctx.lock.interval_sec = 900; dofile([[%s]]); on_load(ctx)" % LOCKSCREEN)
flush(); g.texts()
assert int(L.eval('#held')) == 1 and int(L.eval('held[1].ms')) == 42000 and lock_done() == 0, (L.eval('#held'), lock_done())
L.execute('now_sec = now_sec + 42; held[1].fn(ctx)')
g.texts()
assert lock_done() == 1
L.execute('ctx.after = saved_after')
n2 = len(calls)
G.store['settings.txt'] = G.store['settings.txt'].replace('every=15', 'every=60')
# a local list on the lock screen: never connects
saved_settings, saved_lock = G.store['settings.txt'], G.store['lock.txt']
G.store['settings.txt'] = saved_settings.replace('lock=todoist:p2', 'lock=To do')
G.store['lock.txt'] = 'To do\nbread'
t = lock_session()
assert len(calls) == n2 and 'bread' in t and lock_done() == 1, t
G.store['settings.txt'], G.store['lock.txt'] = saved_settings, saved_lock
L.execute('ctx.clock.now = app_clock; ctx.lock = nil')
g.restart()                                                   # the app again

# ---------------------------------------------------------------- a token that is not accepted; Remove
TOKEN = 'changed'
g.tap_label('Sync')
flush()
assert 'Synced 10:42, 1 account failed (Sources)' in g.texts(), g.texts()
g.tap_label('Sources')
assert 'Todoist: the token was not accepted' in ' '.join(g.texts()), g.texts()
g.tap_label('Todoist token'); typed(' changed ')
flush()
assert 'Inbox' in names()
g.tap_label('Sources')
g.tap_label('Remove')
assert 'Remove which account?' in g.texts() and 'Google (work)' in g.texts()
g.tap_label('Todoist')
assert 'Inbox' not in names() and 'Home' not in names() and 'My Tasks' in names() and 'Work' in names()
assert len(json.loads(g.store['remote_accounts.json'])) == 2

# ---------------------------------------------------------------- TickTick: a code traded for a token on the reader
files['ticktick.txt'] = 'client_id = ttid\nclient_secret = ttsecret\ncode = bad-code\n'
g.tap_label('Sources'); g.tap_label('Read files')
flush()
g.tap_label('Sources')
t = ' '.join(g.texts())
assert 'TickTick: sign-in refused (Invalid authorization code)' in t, t
g.tap_label('Close')
g.tap_label('Sync'); flush()
g.tap_label('Sources')
assert 'TickTick: sign-in needed' in ' '.join(g.texts()), g.texts()       # the code is used up
g.tap_label('Close')
files['ticktick.txt'] = 'client_id = ttid\nclient_secret = ttsecret\ncode = good-code\n'
g.tap_label('Sources'); g.tap_label('Read files')
flush()
acc = json.loads(g.store['remote_accounts.json'])
tt = next(a for a in acc if a['src'] == 'ticktick')
assert tt['token'] == 'ttTOKEN' and 'tt_code' not in tt, tt
assert names()[-2:] == ['Inbox', 'Groceries'], names()                   # the Inbox first, closed projects left out
t = g.texts()
assert 'TickTick, 1 to do, 0 done' in t and 'TickTick, 2 to do, 0 done' in t, t
open_list('Inbox')
assert cur_items() == [('Inbox thing', False)]
assert any('due Thu 12 Nov' in x for x in g.texts()), g.texts()          # 21:00 UTC is the next day here
g.key('back')
open_list('Groceries')
assert any('every 2 weeks' in x for x in g.texts()), g.texts()
calls.clear()
tick_text('Apples')
flush()
done = [c for c in calls if c[0] == 'POST' and 'api.ticktick.com' in c[1]]
assert any(c[1].endswith('/project/tp1/task/tt1/complete') for c in done), done
assert 'Apples' not in [i[0] for i in cur_items()]                       # a completed task leaves, as in Todoist
g.tap_label('Add'); typed('Plums')
flush()
add = next(c for c in calls if c[1].endswith('/open/v1/task'))
assert json.loads(add[2]) == {'title': 'Plums', 'projectId': 'tp1'}
assert ('Plums', False) in cur_items()
# untick before it is sent: nothing goes out; an untick that is sent sets the status back (no reopen call)
calls.clear()
tick_text('Pears'); tick_text('Pears')
flush()
assert not [c for c in calls if 'complete' in c[1]], calls
op = L.eval("{ acc = 'ticktick', src = 'ticktick', op = 'reopen', list = 'tp1', item = 'tt2' }")
L.eval("function(op) local P = __TEST.api.remote().test.pending(); P[#P + 1] = op end")(op)
TT['tasks']['tp1'][1]['status'] = 2
g.tap_label('Sync') if 'Sync' in g.texts() else None
g.key('back'); g.tap_label('Sync')
flush()
re_ = [c for c in calls if c[1].endswith('/open/v1/task/tt2')]
assert re_ and json.loads(re_[0][2]) == {'id': 'tt2', 'projectId': 'tp1', 'status': 0}, calls
assert TT['tasks']['tp1'][1]['status'] == 0

# ---------------------------------------------------------------- Todoist's saved filters
def td_calls(part): return [c for c in calls if c[1].startswith('https://api.todoist.com') and part in c[1]]
def lists_py(): return to_py(L.eval('__TEST.api.remote().lists()'))
def list_named(name): return next(x for x in lists_py() if x['name'] == name and x['acc'] == 'todoist')
def query_of(c): return urllib.parse.parse_qs(urllib.parse.urlparse(c[1]).query)['query'][0]


def fl(fid, name, query, order, **kw):
    return dict({'id': fid, 'name': name, 'query': query, 'item_order': order, 'is_deleted': False, 'is_favorite': False, 'is_frozen': False}, **kw)


def task(tid, text, pid, due=None, prio=1, order=1):
    return {'id': tid, 'content': text, 'project_id': pid, 'child_order': order, 'checked': False, 'parent_id': None, 'priority': prio,
            'due': due and {'date': due, 'is_recurring': False, 'string': due}}


TOKEN = 'tdTOKEN123'
T = todoist_state()
T['tasks'] = [task('a1', 'Milk', 'p1', '2026-11-09'), task('a2', 'Taxes', 'p2', '2026-11-03', 4),
              task('a3', 'Call Ann', 'p2', '2026-11-09T09:00:00', 4, 5), task('a4', 'Someday', 'p2', None, 4), task('a5', 'x a, b', 'p1')]
T['filters'] = [fl('1', 'Important', 'p1', 1), fl('2', 'Gone', 'all', 2, is_deleted=True), fl('3', 'Broken', 'nonsense', 3),
                fl('4', 'My day', 'today | overdue', 4, is_favorite=True), fl('5', 'Two parts', 'p1, today | overdue', 5),
                fl('6', 'Frozen', 'all', 6, is_frozen=True), fl('7', 'Comma', 'search: a\\, b', 7)]
files['todoist.txt'] = TOKEN + '\n'
calls.clear()
g.tap_label('Sources'); g.tap_label('Read files')
flush()
n = [x['name'] for x in lists_py() if x['acc'] == 'todoist']
assert n == ['Inbox', 'Home', 'My day', 'Important', 'Broken', 'Two parts', 'Comma'], n      # projects, then filters, starred first
assert len(td_calls('/api/v1/sync')) == 1 and len(td_calls('/tasks/filter')) == 6, td_calls('/tasks/filter')
assert 'p1, today | overdue' not in [query_of(c) for c in td_calls('/tasks/filter')]
assert all('lang=' not in c[1] for c in td_calls('/tasks/filter'))
# late first, then by date, then by priority, undated last; the project of each
assert [(i['text'], i['proj']) for i in list_named('My day')['items']] == [('Taxes', 'Home'), ('Call Ann', 'Home'), ('Milk', 'Inbox')], list_named('My day')
assert [i['text'] for i in list_named('Important')['items']] == ['Taxes', 'Call Ann', 'Someday']
# a filter of several queries: each asked for, a task in both shown once
assert [i['text'] for i in list_named('Two parts')['items']] == ['Taxes', 'Call Ann', 'Milk', 'Someday']
assert [i['text'] for i in list_named('Comma')['items']] == ['x a, b']                       # \, is part of a query
# one Todoist refuses says so; the account is fine
assert list_named('Broken')['err'] and list_named('Broken')['items'] == []
t = []
for _ in range(3):
    t += g.texts()
    L.execute("on_input(ctx, {type='pointer', phase='up', gesture='swipe_up', x=200, y=400})")
for _ in range(3):
    L.execute("on_input(ctx, {type='pointer', phase='up', gesture='swipe_down', x=200, y=400})")
assert 'Todoist filter, 3 to do' in ' '.join(t) and any('Todoist filter' in x and 'refused' in x for x in t), t
assert not any('failed' in x for x in t), t
open_list('My day')
t = g.texts()
assert any(x.startswith('Home, late 6 days') for x in t) and any(x.startswith('Inbox, due today') for x in t), t
# nothing is added to a filter
k = int(L.eval('#inputs'))
g.tap_label('Add')
assert int(L.eval('#inputs')) == k and any('project list' in x for x in g.texts()), g.texts()
# a tick there is the task's: also in its project, sent once
calls.clear()
tick_text('Taxes')
assert next(i for i in list_named('Home')['items'] if i['text'] == 'Taxes')['done'] is True
assert next(i for i in list_named('Important')['items'] if i['text'] == 'Taxes')['done'] is True
tick_text('Taxes')
assert next(i for i in list_named('Home')['items'] if i['text'] == 'Taxes')['done'] is False
tick_text('Taxes')
online[0] = False
flush()
online[0] = True
g.restart()                                               # kept between visits: filter, project names, the tick
assert list_named('My day')['filter'] is True and list_named('My day')['items'][0]['proj'] == 'Home'
assert next(i for i in list_named('Home')['items'] if i['text'] == 'Taxes')['done'] is True
flush()
assert len(td_calls('/tasks/a2/close')) == 1 and 'Taxes' not in json.dumps(lists_py())       # sent once
# Reading Home's file names a task once, not once more for each filter
L.execute("today_text = nil; ctx.files.folder = function(self, name) return { mkdir = function() return true end, "
          "write = function(_, n, s) today_text = s; return true end } end")
g.tap_label('Sync'); flush()
assert str(G.today_text).count('\tCall Ann\n') == 1 and str(G.today_text).count('\tMilk\n') == 1, str(G.today_text)

# the lock screen on a filter: one request for that filter only, the other lists kept
open_list('My day')
g.tap_label('List')
t = ' '.join(g.texts())
assert 'A filter in Todoist' in t, t
g.tap_label('Lock screen'); g.tap_label('Every hour')
assert 'lock=todoist:f:4' in g.store['settings.txt'] and g.store['lock.txt'].startswith('My day\nCall Ann\nMilk'), g.store['lock.txt']
L.execute("app_clock = ctx.clock.now; now_sec = 1794200000 + 2 * 3600; ctx.clock.now = function(self) local d = os.date('!*t', now_sec); "
          "return { epoch_sec = now_sec, valid = true, year = d.year, month = d.month, day = d.day, hour = d.hour, minute = d.min, second = d.sec } end")
G.store['remote_synced.txt'] = '1794200000'
T['tasks'].append(task('a6', 'Pay the bill', 'p1', '2026-11-08'))
calls.clear()
t = lock_session()
assert len(calls) == 1 and query_of(calls[0]) == 'today | overdue', calls
assert g.store['lock.txt'] == 'My day\nPay the bill\nCall Ann\nMilk' and 'Pay the bill' in t and lock_done() == 1, t
kept = json.loads(g.store['remote.json'])
assert [x['name'] for x in kept if x['acc'] == 'todoist'] == ['Inbox', 'Home', 'My day', 'Important', 'Broken', 'Two parts', 'Comma'], kept
assert next(i for x in kept if x['name'] == 'My day' for i in x['items'] if i['text'] == 'Pay the bill')['proj'] == 'Inbox'
# on a project: no filters asked for, they are kept
G.store['settings.txt'] = G.store['settings.txt'].replace('lock=todoist:f:4', 'lock=todoist:p1')
L.execute('now_sec = now_sec + 2 * 3600')
calls.clear()
t = lock_session()
assert calls and not td_calls('/filter') and not td_calls('/sync') and 'Pay the bill' in t, calls
assert 'My day' in [x['name'] for x in json.loads(g.store['remote.json'])]
G.store['settings.txt'] = G.store['settings.txt'].replace('lock=todoist:p1', 'lock=')
L.execute('ctx.clock.now = app_clock; ctx.lock = nil')
g.restart()
flush()

# filters written in the account's language; one in English still works there
T['lang'] = 'tr'
T['filters'] = [fl('8', 'Bugün', 'bugün', 1), fl('9', 'Important', 'p1', 2)]
calls.clear()
g.tap_label('Sync'); flush()
assert [c[1].split('lang=')[1] for c in td_calls('/tasks/filter')] == ['tr', 'tr']
assert [i['text'] for i in list_named('Bugün')['items']] == ['Pay the bill', 'Call Ann', 'Milk'] and not list_named('Bugün').get('err')
# the filters do not come (a server error): the old ones stay, the projects are fresh
T['sync'] = 500
T['tasks'].append(task('a7', 'New one', 'p1'))
g.tap_label('Sync'); flush()
assert 'Bugün' in names() and any(i['text'] == 'New one' for i in list_named('Inbox')['items'])
T['sync'] = 200
# at most 10 filters, at most 100 tasks of one
T['lang'] = 'en'
T['tasks'] += [task('m%d' % k, 'many %d' % k, 'p2') for k in range(300)]
T['filters'] = [fl('f%d' % k, 'F%d' % k, 'p1', k) for k in range(14)]
T['filters'][3]['query'] = 'all'
calls.clear()
g.tap_label('Sync'); flush()
n = [x for x in lists_py() if x.get('filter')]
assert len(n) == 10 and len(next(x for x in n if x['name'] == 'F3')['items']) == 100, [(x['name'], len(x['items'])) for x in n]
# the saved copy stays under the reader's 262144 bytes a file: without the filters' tasks when it must
assert len(g.store['remote.json']) <= 262144
T['tasks'] += [task('w%d' % k, 'wide %d ' % k + 'x' * 180, 'p2', '2026-11-01') for k in range(800)]
T['filters'] = [fl('g%d' % k, 'G%d' % k, 'all', k) for k in range(10)]
g.tap_label('Sync'); flush()
assert len(list_named('G1')['items']) == 100
kept = json.loads(g.store['remote.json'])
assert len(g.store['remote.json']) <= 262144, len(g.store['remote.json'])
assert next(x for x in kept if x['name'] == 'G1')['items'] == [] and len(next(x for x in kept if x['name'] == 'Home')['items']) > 1000
g.no_err()
print('tasks remote tests passed')
