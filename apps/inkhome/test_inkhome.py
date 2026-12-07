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
  summary = function(self) if fail_summary then error('boom') end return { today_sec = 24 * 60, streak_days = 12, best_streak_days = 41, books_finished = 7, books_read = 31, days_read = 340, total_sec = 212 * 3600, first_date = '2024-03-03' } end,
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
  open = function(self, what, o) opened[#opened + 1] = what .. (o and (':' .. tostring(o.id)) or ''); return true end,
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
           read = function(self, n, off, len) pub_reads = pub_reads + 1; return PUB[n] and PUB[n]:sub(off + 1, off + len) or nil end }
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
check(any(x == 'about 16 h 30 min left (rough)' for x in t1), f'at 1% too, marked rough: {[x for x in t1 if "left" in x]}')
L.execute('BOOKS[1].percent, BOOKS[1].read_sec = 63, 6 * 3600')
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

# taps
g.tap_label('Dune')
check(opened()[-1] == 'book:b1', 'a tap on the book opens it')
g.tap_label('Emma')
check(opened()[-1] == 'book:b3', 'a recent book opens')
g.tap_label(next(x for x in texts() if 'worth remembering' in x))
check(opened()[-1] == 'app:u-5e1f00aa', f'a tap on the highlight opens Highlight Review (a store copy found by its name): {opened()[-1]}')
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
g.tap_label('This week: on')
check('This week: off' in texts(), 'the week chart can be turned off')
g.tap_label('This week: off')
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
g.tap_label('Recent books: on')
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
