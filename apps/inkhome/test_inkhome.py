"""Offline test of Reading Home (gamekit harness; ctx.reader, ctx.apps, ctx.system, the battery, the
clock and the Public folder stood in): every section drawn, taps opening the book, the shelf and the
apps, Set / Clear home screen, the options (daily goal, sections, pinned apps), the highlight of the
day (from MyClippings.txt, the same all day, read once a day), no book / no clippings / a failing
section, the image limit (8) and the draw commands.

  python -I apps/inkhome/test_inkhome.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

sys.stdout.reconfigure(encoding='utf-8')
fails = []


def check(ok, what):
    print(('ok    ' if ok else 'FAIL  ') + what)
    if not ok:
        fails.append(what)


def clip(title, text):
    return f'{title}\n- Your Highlight at 10% | Added on Sunday, 7 December 2025 10:00:00\n\n{text}\n==========\n'


CLIPS = ''.join(clip(f'Book {i} (site)', f'Passage {i} is worth remembering.') for i in range(40))

STUBS = r'''
opened, imgs_live, pub_reads, home = {}, 0, 0, false
-- a plain restart in these tests is a return to the home page (no reason at all counts as a wake)
ctx.launch = { source = 'home', reason = 'return' }
n_cover, n_icon, n_list, n_all, n_decode = 0, 0, 0, 0, 0
ctx.package = { read = function(self, n) if n == 'icons.txt' then return ICONS_TXT end return nil, 'not_found' end }
ctx.base64 = { decode = function(self, b) return 'PNG:' .. b end }
ctx.image = { decode = function(self, b) n_decode = n_decode + 1; assert(b:sub(1, 4) == 'PNG:'); return mkimg(48, 48) end }
timers = {}
ctx.after = function(self, ms, fn) timers[#timers + 1] = fn; return { cancel = function() end } end
function run_timers() local n = 0; while #timers > 0 and n < 50 do n = n + 1; table.remove(timers, 1)(ctx) end end
local function img(w, h) imgs_live = imgs_live + 1; assert(imgs_live <= 8, 'more than 8 runtime images'); return { width = w, height = h, release = function() imgs_live = imgs_live - 1 end } end
mkimg = img
BOOKS = {
  { id = 'b1', title = 'Dune', author = 'Frank Herbert', format = 'epub', percent = 63, page = 412, total_pages = 650, finished = false, read_sec = 6 * 3600 },
  { id = 'b2', title = 'Middlemarch', author = 'George Eliot', format = 'epub', percent = 20 },
  { id = 'b3', title = 'Emma', author = 'Jane Austen', format = 'epub', percent = 90 },
  { id = 'b4', title = 'Persuasion', author = 'Jane Austen', format = 'txt', percent = 5 },
  { id = 'b5', title = 'Ulysses', author = 'James Joyce', format = 'epub', percent = 1 },
}
fail_summary = false
ctx.reader = {
  current = function(self) return BOOKS[1] end,
  books = function(self) return BOOKS end,
  summary = function(self) if fail_summary then error('boom') end return { today_sec = TODAY_SEC or 24 * 60, streak_days = 12, best_streak_days = 41, books_finished = 7, books_read = 31, days_read = 340, total_sec = 212 * 3600, first_date = '2024-03-03' } end,
  cover = function(self, id, o) n_cover = n_cover + 1; if id == 'b4' then return nil, 'not_found' end return img(200, 300) end,
}
APPS = { { id = 'inkhome', name = 'Reading Home', home = true }, { id = 'rss', name = 'RSS' }, { id = 'anki', name = 'Anki' },
         { id = 'aichat', name = 'AI Chat' }, { id = 'tasks', name = 'Tasks' }, { id = 'notebook', name = 'Notebook' },
         { id = 'u-5e1f00aa', name = 'Highlight Review' }, { id = 'old', name = 'Old one', outdated = true } }
WEEK = { 10, 0, 35, 20, 60, 5, 24 }          -- minutes, Mon 1 .. Sun 7 Dec 2025
days_asked = nil
local function each_day(from, to, fn)
  local y, m, d = from:match('(%d+)-(%d+)-(%d+)')
  local t = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
  while true do
    local ds = os.date('%Y-%m-%d', t)
    if ds > to then break end
    fn(ds)
    t = t + 86400
  end
end
local function mins_on(ds)
  local y, m, d = ds:match('(%d+)-(%d+)-(%d+)'); y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if y == 2025 and m == 12 and d <= 7 then return WEEK[d] end
  if y == 2025 and m < 12 and d == 15 then return 30 end
  return 0
end
ctx.reader.days = function(self, from, to)
  days_asked = from .. '..' .. to
  local out = {}
  each_day(from, to, function(ds) out[#out + 1] = { date = ds, sec = mins_on(ds) * 60 } end)
  return out
end
ctx.reader.book_days = function(self, from, to)
  local out = {}
  each_day(from, to, function(ds)
    local m = mins_on(ds)
    if m > 0 then out[#out + 1] = { date = ds, id = 'b1', title = 'Dune', sec = m * 60 } end
    if ds == '2025-12-03' then out[#out + 1] = { date = ds, id = 'b3', title = 'Emma', sec = 600 } end
  end)
  return out
end
ctx.reader.all_books = function(self)
  n_all = n_all + 1
  return { { id = 'b1', title = 'Dune', finished = false, last_date = '2025-12-07' },
           { id = 'x1', title = 'Emma', finished = true, last_date = '2025-11-02' },
           { id = 'x2', title = 'Kim', finished = true, last_date = '2025-03-15' },
           { id = 'x3', title = 'Old', finished = true, last_date = '2024-08-01' } }
end
ctx.apps = {
  list = function(self) n_list = n_list + 1; return APPS end,
  recent = function(self, n) return { 'rss', 'anki', 'aichat', 'tasks' } end,
  icon = function(self, id) n_icon = n_icon + 1; if id == 'tasks' then return nil end return img(48, 48) end,
}
ctx.system = {
  open = function(self, what, o) opened[#opened + 1] = what .. (o and (':' .. tostring(o.id)) or '') .. ((o and type(o.open) == 'table') and ('#' .. tostring(o.open.page) .. '=' .. tostring(o.open.id)) or ''); return true end,
  can_open = function(self) return true end,
  is_home = function(self) return home end,
  set_home = function(self, fn) home = true; fn(ctx, true); return true end,
  clear_home = function(self) local was = home; home = false; return was end,
}
ctx.device = { battery = function(self) return { percent = 82, charging = false } end }
clock_local = 20429 * 86400 + 21 * 3600 + 40 * 60
ctx.clock.now = function(self) local s = clock_local % 86400
  return { valid = true, local_sec = clock_local, year = 2025, month = 12, day = 7, weekday = 0, hour = s // 3600, minute = s % 3600 // 60 } end
PUB = {}
ctx.files = { folder = function(self, name)
  if name ~= 'Public' then return nil end
  return { size = function(self, n) if PUB[n] then return #PUB[n] end return nil, 'not_found' end,
           read = function(self, n, off, len) if n == 'MyClippings.txt' then pub_reads = pub_reads + 1 end; return PUB[n] and PUB[n]:sub(off + 1, off + len) or nil end }
end }
'''


ICONS = open(os.path.join(HERE, 'data', 'icons.txt'), encoding='utf-8').read()
g = Game(HERE, before_load=lambda gm: (gm.L.execute('ICONS_TXT = [==[' + ICONS + ']==]'), gm.L.execute(STUBS), gm.L.globals().PUB.__setitem__('MyClippings.txt', CLIPS)))
L = g.L
A = lambda: g.api
_restart = g.restart
load_calls = []


def restart():
    L.execute('imgs_live = 0; n_cover, n_icon, n_list, n_all = 0, 0, 0, 0')     # a session's end releases its images
    _restart()
    load_calls.append((int(L.globals().n_cover), int(L.globals().n_icon), int(L.globals().n_list)))
    L.execute('run_timers()')                    # the first frame is drawn, then the pictures come


g.restart = restart
L.execute('run_timers()')
back = L.eval("function() return on_input(ctx, { type = 'key', key = 'back', phase = 'up' }) end")
opened = lambda: [str(v) for v in L.globals().opened.values()]


def texts():
    return g.texts()


g.store['settings.txt'] = 'goal=30\nyear=24\npins=rss:RSS,anki:Anki\nhide='
g.restart()
check(load_calls[-1] == (0, 0, 0), f'on_load reads no covers, icons or app list: {load_calls[-1]}')
check(int(L.globals().n_cover) > 0 and int(L.globals().n_decode) >= 2, 'they come right after the first frame')
check(int(L.globals().n_icon) == 0, f'our apps\' icons come from this package, not the host ({int(L.globals().n_icon)} asked)')
check('RSS' in texts() and 'Anki' in texts(), 'pinned apps named from the settings, without the app list')
g.store['settings.txt'] = 'goal=30\npins=rss,anki'
g.restart()
check('RSS' in texts() and 'pins=rss:RSS,anki:Anki' in str(g.store['settings.txt']), 'pins kept as ids only (1.0) get their names once')
alls = int(L.globals().n_all)
g.restart()
check(int(L.globals().n_all) == 0, f'the year\'s count is worked out once a day ({alls} then {int(L.globals().n_all)})')
g.store['settings.txt'] = None
g.restart()
t = texts()
j = ' | '.join(t)
check('21:40' in j and '82%' in j, f'the time and the battery: {t[:3]}')
check('Continue reading' in t and 'Dune' in t and 'Frank Herbert' in t and any('63%' in x for x in t) and any('412 / 650' in x for x in t),
      'Continue reading: title, author, percent, page')
check(any('about 3 h 31 min left' in x for x in t), f'time left from the pace so far: {[x for x in t if "left" in x]}')
L.execute('BOOKS[1].percent, BOOKS[1].read_sec = 1, 600')
t1 = texts()
check(any(x.startswith('about 16 h 30 min left (rough)') for x in t1), f'at 1% too, marked rough: {[x for x in t1 if "left" in x]}')
L.execute('BOOKS[1].percent, BOOKS[1].read_sec = 63, 6 * 3600')
# the finish forecast: the time left at this week's pace (154 min in 7 days: 22 a day; 211 min left)
tf = texts()
check(any('about 3 h 31 min left' in x for x in tf) and 'done in about 10 days' in tf, f'finish forecast: {[x for x in tf if "left" in x or "done" in x]}')
# since last time: after reading, the home screen says what changed
g.restart()
L.execute('BOOKS[1].page, BOOKS[1].percent, TODAY_SEC = 443, 66, 48 * 60')
g.restart()
tr = texts()
check(any(x == 'Since last time: +24 min, 31 pages' for x in tr), f'since last time: {[x for x in tr if "Since" in x]}')
g.restart()
check(any(x == 'Since last time: +24 min, 31 pages' for x in texts()), 'kept on the next returns that day')
L.execute('BOOKS[1].page, BOOKS[1].percent, TODAY_SEC = 412, 63, nil')
g.store['recap.txt'] = None
g.store['last.txt'] = None
g.restart()
check(any('24 / 30 min' in x for x in t) and any('12-day streak' in x for x in t) and any('7 books finished' in x for x in t), 'Today: minutes against the goal, streak, finished')
check('Middlemarch' in t and 'Emma' in t and 'Persuasion' in t and 'Ulysses' not in t, 'three recent books after the current one')
check(any('worth remembering' in x for x in t), 'a highlight of the day')
check(str(L.globals().days_asked) == '2025-12-01..2025-12-07', f'the week asked: {L.globals().days_asked}')
check(any(x.startswith('This week') and '2 h 34 min' in x for x in t) and t.count('M') >= 1 and t.count('S') >= 2,
      f'This week: the total and the day letters ({[x for x in t if x.startswith("This week")]})')
check(any('2025: 2 / 24 books' in x for x in t), f'the yearly goal in Today: {[x for x in t if "books" in x]}')
check(all(x in t for x in ('Shelf', 'Files', 'Apps', 'Settings')), 'the system buttons')
check('Set as home screen' in t, 'not the home screen yet: Set as home screen shown')
check(int(L.globals().imgs_live) <= 8, f'runtime images: {int(L.globals().imgs_live)}')
check(g.commands() < 300, f'draw commands: {g.commands()}')

# the highlight: the same all day, the file read once a day
hl = next(x for x in t if 'worth remembering' in x)
reads = int(L.globals().pub_reads)
g.restart()
check(next(x for x in texts() if 'worth remembering' in x) == hl and int(L.globals().pub_reads) == reads, 'the same highlight all day, not read again')
L.execute('clock_local = clock_local + 86400')
g.restart()
check(int(L.globals().pub_reads) > reads, 'a new day reads a new one')
hl1 = next(x for x in texts() if 'worth remembering' in x)
L.execute("ctx.launch = { source = 'home', reason = 'wake' }")
g.restart()
g.restart()                                          # two wakes: the slot shows a card in between
hl2 = next(x for x in texts() if 'worth remembering' in x)
check(hl2 != hl1, f'waking the reader brings a new highlight: {hl1} -> {hl2}')
L.execute("ctx.launch = { source = 'home', reason = 'return' }")
g.restart()
check(next(x for x in texts() if 'worth remembering' in x) == hl2, 'back from an app: the same one')
# the reader opens the home page with no reason after a wake (seen in launch.txt on 26120701):
# that counts as a wake too; the Home key does not
L.execute("ctx.launch = { source = 'home', reason = 'key' }")
g.restart()
check(next((x for x in texts() if 'worth remembering' in x), None) == hl2, 'the Home key: the same one')
L.execute("ctx.launch = nil")
g.restart()
g.restart()
hl_nil = next((x for x in texts() if 'worth remembering' in x), None)
check(hl_nil is not None and hl_nil != hl2, f'opened with no reason (after a wake): the next one ({hl2} -> {hl_nil})')
L.execute("ctx.launch = { source = 'home', reason = 'return' }")
# without a wake from the host: after an hour the next opening brings the next one too
L.execute("clock_local = clock_local + 3700")
g.restart()
L.execute("clock_local = clock_local + 3700")
g.restart()
hl3 = next((x for x in texts() if 'worth remembering' in x), None)
check(hl3 is not None and hl3 != hl2, f'an hour later: the next highlight without a wake ({hl2} -> {hl3})')
check('home return' in str(g.store['launch.txt'] or ''), f'the last openings are kept in launch.txt: {g.store["launch.txt"]!r}')
L.execute("clock_local = clock_local - 7400")
# a new pick skips the article shown last (one article's many passages looked like no change)
same = ''.join(clip('Same article (site)', f'Same passage {i} goes on here.') for i in range(30))
other = ''.join(clip(f'Other {i} (site)', f'Other passage {i} goes on here.') for i in range(10))
saved_clips = L.globals().PUB['MyClippings.txt']
L.globals().PUB['MyClippings.txt'] = same + other
for _ in range(6):
    g.store['hl.txt'] = str(g.store['hl.txt']).split('\t')[0] + '\tSame article (site)\tSame passage 0 goes on here.'
    L.execute("ctx.launch = { source = 'home', reason = 'wake' }")
    g.restart()
    t = texts()
    shown_hl = A().hl()
    if shown_hl is not None:
        check(str(shown_hl.title) != 'Same article (site)', f'after Same article: another article ({shown_hl.title})')
        break
L.execute("ctx.launch = { source = 'home', reason = 'return' }")
L.globals().PUB['MyClippings.txt'] = saved_clips
g.store['hl_n.txt'] = None                           # back to a highlight in the slot for the tests after
g.store['hl.txt'] = None
g.restart()
L.execute("ctx.launch = { source = 'home', reason = 'return' }")

# taps
g.tap_label('Dune')
check(opened()[-1] == 'book:b1', 'a tap on the book opens it')
g.tap_label('Emma')
check(opened()[-1] == 'book:b3', 'a recent book opens')
g.tap_label(next(x for x in texts() if 'worth remembering' in x))
check(opened()[-1].startswith('app:u-5e1f00aa'), f'a tap on the highlight opens Highlight Review (a store copy found by its name): {opened()[-1]}')
def clip_id(head, text):
    a, b = 1, 0
    for c in (head + '\n' + text).encode('utf-8'):
        a = (a * 31 + c) % 65521
        b = (b * 37 + c + a) % 65519
    return '%04x%04x' % (a, b)
shown_hl = A().hl()
want = clip_id(str(shown_hl.title), str(shown_hl.text))
check(opened()[-1] == 'app:u-5e1f00aa#highlight=' + want, f'with that highlight, by Highlight Review\'s own id: {opened()[-1]} ({want})')
g.tap_label('Shelf')
check(opened()[-1] == 'shelf', 'Shelf opens the bookshelf')
g.tap_label('Settings')
check(opened()[-1] == 'settings', 'Settings opens the system settings')

# set as home
g.tap_label('Set as home screen')
check(L.globals().home is True and 'Set as home screen' not in texts(), 'Set as home screen; then the hint goes')
check(back() is False, 'Back on the home screen is the host\'s (it opens the function list)')

# options: goal, sections, pinned apps
g.tap_label('Options')
t = texts()
check(t.count('Clear home screen') == 1 and any(x.startswith('Daily goal: 30') for x in t), f'Options: Clear first, the goal: {t[:6]}')
g.tap_label('Yearly goal: 24 books')
check(any(x.startswith('Yearly goal: 36') for x in texts()), 'the yearly goal steps on')
g.tap_label('Sections')
check(A().screen() == 'sections' and 'Continue reading: on' in texts(), 'Options > Sections: the sections, on / off')
g.tap_label('This week: on')
check('This week: off' in texts(), 'the week chart can be turned off')
g.tap_label('This week: off')
back()
g.tap_label('Daily goal: 30 min')
check(any(x.startswith('Daily goal: 45') for x in texts()), 'the goal steps on')
g.tap_label('Pinned apps (0)')
t = texts()
check('RSS' in t and 'Anki' in t and 'Reading Home' not in t and 'Old one' not in t, 'the app list, without itself or outdated ones')
L.execute('''heavy = 0
local cv, ls, ic = ctx.reader.cover, ctx.apps.list, ctx.apps.icon
ctx.reader.cover = function(...) heavy = heavy + 1; return cv(...) end
ctx.apps.list = function(...) heavy = heavy + 1; return ls(...) end
ctx.apps.icon = function(...) heavy = heavy + 1; return ic(...) end''')
for name in ('RSS', 'Anki', 'Tasks', 'AI Chat', 'Notebook'):
    g.tap_label(name)
check(int(L.globals().heavy) == 0, f'picking apps is quick: no covers, icons or app list read per tap ({int(L.globals().heavy)})')
check(sum(1 for x in texts() if x.startswith('[x]')) == 4, 'at most four pinned')
back()
g.tap_label('Sections')
g.tap_label('Recent books: on')
back()
back()
L.execute('run_timers()')
t = texts()
check('Middlemarch' not in t and any('24 / 45 min' in x for x in t), 'Recent books off; the new goal shown')
check('RSS' in t and 'Anki' in t and 'Tasks' in t, 'the pinned apps')
check(not any(x in ('R', 'A') for x in t), 'the pinned apps drawn with their packaged icons, no letters (Tasks has none from the host here)')
g.tap_label('Anki')
check(opened()[-1] == 'app:anki', 'a pinned app opens')
g.restart()
check('Middlemarch' not in texts() and 'RSS' in texts(), 'the options are kept')
g.tap_label('Options')
g.tap_label('Clear home screen')
check(L.globals().home is False, 'Clear home screen')
back()

# nothing read yet, no clippings, a failing section
L.execute("ctx.reader.current = function() return nil end; BOOKS = {}; PUB = {}; fail_summary = true; clock_local = clock_local + 86400")
g.restart()
t = texts()
check(any('Open a book from the shelf' in x for x in t) and not any('worth remembering' in x for x in t) and 'Shelf' in t,
      'no book: a hint; no clippings: no highlight; a failing section left out, the rest drawn')
# the reading stats: a tap on This week
L.execute("BOOKS = { { id = 'b1', title = 'Dune', author = 'Frank Herbert', percent = 63, read_sec = 21600 } }; fail_summary = false; clock_local = 20429 * 86400 + 21 * 3600")
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide='
g.restart()
g.tap_label(next(x for x in texts() if x.startswith('This week')))
t = texts()
check(A().screen() == 'stats' and 'Reading stats' in t, 'a tap on This week opens the stats')
check('Mon 1' in t and 'Sun 7' in t and '35 min' in t and any('Dune, Emma' in x for x in t), f'the week day by day, with the books: {t[:24]}')
check(any('Total 2 h 34 min' in x and '6 of 7 days' in x for x in t), 'the week\'s total and days read')
check(any(x.startswith('Best: Fri 5') for x in t) and any(x.startswith('Most read: Dune') for x in t), 'best day and most read')
check(any(x.startswith('All time 212 h') for x in t) and any('best 41' in x for x in t) and any('since 3 Mar 2024' in x for x in t), 'all-time totals')
g.tap_label('Month')
t = texts()
check('December 2025' in t and any('Total 2 h 34 min' in x for x in t), f'Month: December ({[x for x in t if "Total" in x]})')
g.tap_label('<')
t = texts()
check('November 2025' in t and any('Total 30 min' in x and '1 of 30 days' in x for x in t), f'< : November ({[x for x in t if "Total" in x]})')
g.tap_label('Year')
t = texts()
check('2025' in t and any('Total 8 h 4 min' in x for x in t) and 'J' in t and 'D' in t, f'Year: 2025 by month ({[x for x in t if "Total" in x]})')
check(any('2 finished' in x for x in t), 'books finished in the year')
check(back() is True and A().screen() == 'home', 'Back returns to the home screen')

# from your apps: Public/Reading Home/<app>.txt, written by our apps, worked out for today
L.execute("clock_local = 20429 * 86400 + 21 * 3600 + 40 * 60; ctx.reader.current = function() return BOOKS[1] end")
PUBF = L.globals().PUB
PUBF['MyClippings.txt'] = CLIPS
PUBF['Reading Home/anki.txt'] = 'app\tAnki\nid\tanki\nupdated\t2025-12-06\ndue\t2025-12-06\t5\ndue\t2025-12-07\t7\ndue\t2025-12-09\t4\nnew\t15\n'
PUBF['Reading Home/tasks.txt'] = ('app\tTasks\nid\tu-7a7a7a7a\nupdated\t2025-12-06\ntask\t2025-12-06\tPay rent\ntask\t2025-12-07\tCall the bank\n'
                                  'task\t2025-12-07\tBuy milk\ntask\t2025-12-10\tDentist\ntask\t-\tSomeday\n')
PUBF['Reading Home/calendar.txt'] = ('app\tCalendar\nid\tcalendar\nupdated\t2025-12-07\nevent\t2025-12-07 09:00\tStandup\n'
                                     'event\t2025-12-07 22:30\tMovie night\nevent\t2025-12-08 all-day\tHoliday\n')
PUBF['Reading Home/hlreview.txt'] = 'app\tHighlight Review\nid\thlreview\nupdated\t2025-12-05\ndue\t2025-12-05\t2\ndue\t2025-12-07\t3\ndue\t2025-12-12\t9\n'
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide=week,recent'
g.restart()
t = texts()
check('Anki: 12 cards due' in t, f'Anki: the cards due by today (past days too): {[x for x in t if ":" in x][:8]}')
check('Tasks: 2 for today, 1 late' in t, 'Tasks: today and late, a later and an undated one not counted')
check('Calendar: 22:30 Movie night' in t, 'Calendar: the next event today')
check('Highlight Review: 5 to review' in t, 'Highlight Review: due by today')
g.tap_label('Tasks: 2 for today, 1 late')
check(opened()[-1] == 'app:u-7a7a7a7a', f'a line opens its app (a store copy by its id): {opened()[-1]}')
L.execute("clock_local = 20429 * 86400 + 23 * 3600")
g.restart()
check('Calendar: tomorrow, Holiday' in texts(), f'after the last one today: tomorrow\'s first: {[x for x in texts() if "Calendar" in x]}')
cached = str(g.store['apps_today.txt'] or '')
check('Anki: 12 cards due' in cached, 'the lines are kept for the next first frame')
for k in list(PUBF.keys()):
    if str(k).startswith('Reading Home/'):
        PUBF[k] = None
L.execute("clock_local = 20429 * 86400 + 21 * 3600 + 40 * 60")
g.store['apps_today.txt'] = None
g.restart()
check(not any(x.startswith(('Anki:', 'Tasks:')) for x in texts()), 'no files: no section')

# the rotating card: the highlight on one wake, a card on the next (record, a year ago, nearly
# done, pick up again, not started yet), the cards worked out once a day
L.execute('''BOOKS = {
  { id = 'b1', title = 'Dune', author = 'Frank Herbert', percent = 63, page = 412, total_pages = 650, read_sec = 21600 },
  { id = 'b2', title = 'Middlemarch', author = 'George Eliot', percent = 20 },
  { id = 'b3', title = 'Emma', author = 'Jane Austen', percent = 90 },
  { id = 'b4', title = 'Persuasion', author = 'Jane Austen', percent = 5 } }
fail_summary = false; clock_local = 20429 * 86400 + 21 * 3600 + 40 * 60
local all0 = ctx.reader.all_books
ctx.reader.all_books = function(self) local t = all0(self); t[#t + 1] = { id = 'b2', title = 'Middlemarch', finished = false, last_date = '2025-10-01', sec = 7200 }; t[#t + 1] = { id = 't1', title = 'calendars', finished = false, last_date = '2025-10-20', sec = 40 }; return t end
local bd0 = ctx.reader.book_days
ctx.reader.book_days = function(self, a, b)
  if a == '2024-12-07' then return { { date = a, id = 'b9', title = 'Old Friend', sec = 600 } } end
  return bd0(self, a, b)
end
n_library = 0
ctx.reader.library = function(self, o) n_library = n_library + 1
  if o and o.status == 'unread' then return { { id = 'u1', title = 'Unread Book', status = 'unread' } } end return {} end''')
PUBF['MyClippings.txt'] = CLIPS
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide=week,recent'
g.store['cards.txt'] = None
g.restart()
LABELS = ('Nearly done', 'Pick up again', 'A year ago today', 'Not started yet', 'Your reading')
seen = {}
L.execute("ctx.launch = { source = 'home', reason = 'wake' }")
for _ in range(12):
    g.restart()
    t = texts()
    for lab in LABELS:
        if lab in t:
            seen[lab] = t[t.index(lab) + 1]
    seen.setdefault('highlight', any('worth remembering' in x for x in t) or None)
check(set(LABELS) <= set(seen), f'every kind of card comes round on the wakes: {seen}')
check(seen.get('Nearly done') == 'Emma, 90%' and seen.get('Pick up again') == 'Middlemarch, last read 9 weeks ago'
      and seen.get('A year ago today') == 'You were reading Old Friend' and seen.get('Not started yet') == 'Unread Book'
      and seen.get('Your reading') == '29 days to beat your best streak of 41', f'the cards say: {seen}')
check(int(L.globals().n_library) == 1, f'worked out once a day (library read {int(L.globals().n_library)} times)')
check('calendars' not in str(g.store['cards.txt']), 'a file opened for a moment (a text file, 40 s) is not a book to pick up again')
for _ in range(12):
    if 'Nearly done' in texts():
        break
    g.restart()
g.tap_label('Emma, 90%')
check(opened()[-1] == 'book:b3', f'a tap on a book card opens it: {opened()[-1]}')
L.execute("ctx.launch = { source = 'home', reason = 'return' }")

# Recent apps: a section of its own (off at first), the pinned ones left out of it
g.store['settings.txt'] = 'goal=30\nyear=24\npins=rss:RSS\nhide=week,recent,hl'
g.restart()
check('Anki' not in texts(), 'Recent apps is off at first')
g.tap_label('Options'); g.tap_label('Sections')
g.tap_label('Recent apps: off')
check('Recent apps: on' in texts() and 'Pinned apps: on' in texts(), 'turned on in Sections, next to Pinned apps')
back(); back()
L.execute('run_timers()')
t = texts()
check(t.count('RSS') == 1 and all(x in t for x in ('Anki', 'AI Chat', 'Tasks')), f'the recently used apps, named, the pinned one not twice: {[x for x in t if len(x) < 12]}')
check(int(L.globals().imgs_live) <= 8, f'pictures within the limit: {int(L.globals().imgs_live)}')
lists_before = int(L.globals().n_list)
g.restart()
check(int(L.globals().n_list) == 0 and 'Tasks' in texts(), 'their names kept: no app list again')
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide='

# the sleep screen: on / off and its own text in Options; lockscreen.lua alone, as a lock session runs it
L.execute('''lock_default = false
ctx.lockscreen = { is_default = function(self) return lock_default end,
  set_default = function(self) lock_default = true end, clear_default = function(self) lock_default = false end }''')
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide='
g.restart()
g.tap_label('Options')
check('Sleep screen: off' not in texts() and 'Sleep screen' in texts(), 'Options: one Sleep screen row')
g.tap_label('Sleep screen')
t = texts()
check(A().screen() == 'sleep' and 'Sleep screen: off' in t and 'Your text: none' in t and 'Date: on' in t and 'Book cover: large' in t
      and 'Title and progress: on' in t and "Today's reading: on" in t and 'Highlight: on' in t and 'From your apps: off' in t,
      f'the Sleep screen page: {t}')
g.tap_label('Sleep screen: off')
check(L.globals().lock_default is True and 'Sleep screen: on' in texts(), 'Sleep screen: on asks the host to make it the lock screen')
g.tap_label('Your text: none')
L.eval('inputs[#inputs]')(L.eval('ctx'), 'If found, please call 0555 123 45 67. Thank you!')
check(str(g.store['sleeptext.txt']) == 'If found, please call 0555 123 45 67. Thank you!', 'the text is kept')
check(any(x.startswith('Your text: If found') for x in texts()), 'and shown on the row')
back()
check(A().screen() == 'options', 'Back: to Options')
back()
lock_src = os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')
L.execute("ctx.reader.current = function() return BOOKS[1] end")
L.execute(f"dofile([[{lock_src}]]); on_load(ctx)")
L.execute("drawn, rects, commands = {}, {}, 0; on_draw(ctx, gg)")
lt = [str(v.s) for v in L.globals().drawn.values()]
check('Dune' in lt and 'Frank Herbert' in lt and any('63%' in x for x in lt) and any('left' in x for x in lt), f'the sleep screen: the book, its progress, the time left: {lt[:8]}')
check(any('24 / 30 min' in x for x in lt), 'today against the goal')
check(any('If found, please call' in x for x in lt) and any('Thank you!' in x for x in lt), 'your own text, wrapped')
check(not any(x in ('Options', 'Shelf') for x in lt), 'no buttons on the sleep screen')
check(int(L.globals().commands) < 200, f'draw commands: {int(L.globals().commands)}')
L.execute("ctx.reader.current = function() return nil end")
L.execute(f"dofile([[{lock_src}]]); on_load(ctx); drawn, rects, commands = {{}}, {{}}, 0; on_draw(ctx, gg)")
lt = [str(v.s) for v in L.globals().drawn.values()]
check(any('If found' in x for x in lt) and 'Dune' not in lt, f'no book: the rest still drawn: {lt[:5]}')
L.execute("ctx.reader.current = function() return BOOKS[1] end")
# what the sleep screen shows is the user's choice
g.restart()
g.tap_label('Options'); g.tap_label('Sleep screen')
g.tap_label('Book cover: large')
check('Book cover: full' in texts(), 'the cover: large, full, small, off')
g.tap_label('Book cover: full')
check('Book cover: small' in texts(), 'then small')
g.tap_label('Book cover: small')
g.tap_label('Highlight: on')
g.tap_label('Date: on')
g.tap_label('From your apps: off')
check('Book cover: off' in texts() and 'Highlight: off' in texts() and 'Date: off' in texts() and 'From your apps: on' in texts(), 'the choices change')
PUBF['Reading Home/anki.txt'] = 'app\tAnki\nid\tanki\nupdated\t2025-12-06\ndue\t2025-12-06\t5\ndue\t2025-12-07\t7\n'
L.execute("imgs_live = 0; image_calls = 0; rawset(gg, 'image', function(self, ...) image_calls = image_calls + 1; commands = commands + 1 end)")
L.execute(f"dofile([[{lock_src}]]); on_load(ctx); drawn, rects, commands = {{}}, {{}}, 0; on_draw(ctx, gg)")
lt = [str(v.s) for v in L.globals().drawn.values()]
check(int(L.globals().image_calls) == 0 and 'Dune' in lt, f'cover off: the title, no picture ({int(L.globals().image_calls)} images)')
check('Anki: 12 cards due' in lt, f'From your apps on the sleep screen, worked out there: {lt}')
check(not any('Sunday' in x for x in lt) and not any('worth remembering' in x for x in lt), 'no date, no highlight')
check(any('If found' in x for x in lt), 'your text stays')
# Book cover: full: the book's own cover fills the screen, what is on goes in white cards over it
L.execute('''cover_opts = {}; epub_fail = false; no_cover = false
ctx.reader.cover = function(self, id, o)
  cover_opts[#cover_opts + 1] = o or false
  if no_cover then return nil, 'not_found' end
  if o and o.source == 'epub' then
    if epub_fail then return nil, 'not_found' end
    return { width = 533, height = 800, release = function() end }
  end
  return { width = 200, height = 300, release = function() end }
end
images = {}
rawset(gg, 'image', function(self, m, x, y, o) images[#images + 1] = { x = x, y = y, w = o and o.w or m.width, h = o and o.h or m.height, after = #rects }; commands = commands + 1 end)''')
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide=\nsleep=date:1,cover:full,book:1,today:1,hl:1,apps:0'
g.store['hl.txt'] = '1\tDune\tFear is the mind-killer.'


def full_lock():
    L.execute(f"images = {{}}; cover_opts = {{}}; dofile([[{lock_src}]]); on_load(ctx); drawn, rects, commands = {{}}, {{}}, 0; on_draw(ctx, gg)")
    G = L.globals()
    return [str(v.s) for v in G.drawn.values()], list(G.images.values()), list(G.rects.values()), list(G.drawn.values())


lt, ims, rs, dr = full_lock()
im = ims[0] if ims else None
check(len(ims) == 1 and im.x <= 0 and im.y <= 0 and im.x + im.w >= 480 and im.y + im.h >= 800,
      f'full: one cover filling the screen: {[(i.x, i.y, i.w, i.h) for i in ims]}')
check(any(o and o.source == 'epub' for o in L.globals().cover_opts.values()), "full: the book's own cover, sharp at full size")
check('Dune' in lt and any('63%' in x for x in lt) and any('24 / 30 min' in x for x in lt) and any('Sunday' in x for x in lt)
      and any('mind-killer' in x for x in lt) and any('If found' in x for x in lt), f'full: everything that is on is drawn: {lt}')
cards = [r for i, r in enumerate(rs) if r.fill and im and i >= im.after]
check(len(cards) >= 3, f'full: date, info and your text in white cards over the cover ({len(cards)})')
mine = [d.y for d in dr if 'If found' in str(d.s) or 'Thank you' in str(d.s)]
rest = [d.y for d in dr if not any(k in str(d.s) for k in ('Sunday', 'If found', 'Thank you'))]
check(mine and min(mine) > 680, f'full: your text at the bottom as before ({mine})')
check(rest and min(rest) >= 360 and max(rest) < min(mine), f'full: the info card low, above your text, the cover left free ({min(rest) if rest else None})')
# 26120701 drew the first session after reading in black and white and 1.1.0 asked for a redraw in
# 30 s; the next firmware draws it in gray (user, 2026-12-10): no early redraw, only the hour put back
# where an earlier build left 30 s
L.execute("ctx.screen = ctx.screen or {}; saved_gray = ctx.screen.gray_still; ctx.screen.gray_still = 4")
L.execute("intervals = {}; ctx.lock = { reason = 'first', elapsed_sec = 0, interval_sec = 3600, set_interval = function(self, s) intervals[#intervals + 1] = s end }")
full_lock()
check(list(L.globals().intervals.values()) == [], f"full, first session: no early redraw ({list(L.globals().intervals.values())})")
L.execute("intervals = {}; ctx.lock.reason = 'timer'; ctx.lock.interval_sec = 30")
full_lock()
check(list(L.globals().intervals.values()) == [3600], f"full, a session with 30 s left by an earlier build: back to once an hour ({list(L.globals().intervals.values())})")
L.execute("intervals = {}; ctx.lock.interval_sec = 3600")
full_lock()
check(list(L.globals().intervals.values()) == [], 'full, an hourly session: the interval left alone')
L.execute("intervals = {}; ctx.screen.gray_still = 2; ctx.lock.reason = 'first'")
full_lock()
check(list(L.globals().intervals.values()) == [], 'full on a black-and-white screen: no early redraw')
L.execute('ctx.screen.gray_still = 4')
L.execute(f"intervals = {{}}; ctx.lock.reason = 'first'; g_sl = true")
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide=\nsleep=date:1,cover:large,book:1,today:1,hl:1,apps:0'
L.execute(f"dofile([[{lock_src}]]); on_load(ctx); on_draw(ctx, gg)")
check(list(L.globals().intervals.values()) == [], 'large cover: no early redraw')
L.execute('ctx.lock = nil; ctx.screen.gray_still = saved_gray')
g.store['settings.txt'] = 'goal=30\nyear=24\npins=\nhide=\nsleep=date:1,cover:full,book:1,today:1,hl:1,apps:0'
g.store['hl.txt'] = '1\tDune\t' + 'I must not fear. Fear is the mind-killer. Fear is the little-death that brings total obliteration. ' * 4
lt, ims, rs, dr = full_lock()
rest = [d.y for d in dr if not any(k in str(d.s) for k in ('Sunday', 'If found', 'Thank you'))]
check(rest and min(rest) >= 360 and 'Dune' in lt, f'full: a long highlight is cut, the card stays low ({min(rest) if rest else None})')
L.execute('epub_fail = true')
lt, ims, rs, dr = full_lock()
check(len(ims) == 1 and ims[0].x + ims[0].w >= 480 and ims[0].y + ims[0].h >= 800, 'full: no cover in the book: the shelf cover, still full')
L.execute('no_cover = true')
lt, ims, rs, dr = full_lock()
check(len(ims) == 0 and 'Dune' in lt and any('If found' in x for x in lt), f'full: no cover at all: the usual page, without a picture: {lt[:4]}')
L.execute('epub_fail = false; no_cover = false')
g.store['hl.txt'] = None
PUBF['Reading Home/anki.txt'] = None
g.store['sleeptext.txt'] = None
g.restart()                                          # the app again (the lock entry replaced its callbacks)

# the order of the sections: Options > Sections, Up / Down, Reset to default
L.execute("ctx.reader.current = function() return BOOKS[1] end")
g.store['settings.txt'] = 'goal=30\nyear=24\npins=rss:RSS\nhide=recent\norder=apps,book,today,week,recent,hl'
g.restart()
r = g.recs()
check(r['RSS'][1] < r['Continue reading'][1], f'Pinned apps put above Continue reading: {r["RSS"]}, {r["Continue reading"]}')
g.tap_label('Options')
g.tap_label('Sections')
t = texts()
check(t.index('Pinned apps: on') < t.index('Continue reading: on'), 'the Sections page lists them in that order')
check(not any(x in ('Up', 'Down') for x in t), 'a plain list: arrows, not Up / Down buttons')
g.tap(435, 64 + 31)                                  # the down arrow on the first row
check('order=recentapps,apps,book' in str(g.store['settings.txt']), f'Down moves it one place: {g.store["settings.txt"]}')
g.tap(365, 64 + 62 + 31)                             # the up arrow on the second row
check('order=apps,recentapps,book' in str(g.store['settings.txt']), 'Up moves it back')
g.tap_label('Reset to default')
check('order=book,today,fromapps,week,recent,apps,recentapps,hl' in str(g.store['settings.txt']), 'Reset to default')
back()
back()
r = g.recs()
check(r['Continue reading'][1] < r['RSS'][1], 'and the home screen follows')
g.store['settings.txt'] = 'goal=30\nyear=24\npins=rss:RSS\nhide=\norder=hl,bogus,book'
g.restart()
check('order=hl,book,today,fromapps,week,recent,apps,recentapps' in str(A().order_text()), f'an unknown name dropped, missing ones added: {A().order_text()}')
# a full screen: the highlight keeps its place in the order like the others; the lowest drops
g.store['settings.txt'] = 'goal=30\nyear=24\npins=rss:RSS\nhide=\norder=book,today,hl,week,recent,apps'
g.restart()
t = texts()
check(any('worth remembering' in x for x in t) or any(x in ('Nearly done', 'Pick up again', 'A year ago today', 'Not started yet', 'Your reading') for x in t),
      f'Highlight and cards moved up: shown on a full screen: {t[-12:]}')
check('RSS' not in t, 'and the lowest (Apps) is the one left out')

# a slow frame: the time is extended at its start, and each part's time is written to perf.txt
L.execute("extends = 0; ctx.budget = { extend = function() extends = extends + 1; return true end }")
L.execute("ctx.clock.millis = function() fake_ms = fake_ms + 150; return fake_ms end")
g.store['perf.txt'] = None
g.draw()
perf = str(g.store['perf.txt'] or '')
check(int(L.globals().extends) >= 1, 'on_draw asks for more time')
check('total' in perf and 'header' in perf and 'book' in perf, f'a slow frame leaves its section times in perf.txt: {perf[:120]!r}')
g.tap_label('Options')
g.draw()
perf = str(g.store['perf.txt'] or '')
check('options' in perf, f'the Options page is timed too: {perf[:120]!r}')
back()
L.execute("ctx.clock.millis = function() return fake_ms end")
g.store['perf.txt'] = None
g.draw()
check(g.store['perf.txt'] is None, 'a quick frame writes nothing')
g.no_err()
print('\n' + ('all passed' if not fails else f'{len(fails)} FAILED'))
sys.exit(1 if fails else 0)
