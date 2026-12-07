"""Store screenshots of Reading Home, drawn from the offline harness with made-up reading data
(public-domain books, covers drawn here): the home screen, the reading stats, Options > Sections and
the sleep screen. Writes dist/store/inkhome/inkhome-screenshot-0N-480x800.png.

  python -I apps/inkhome/store_shots.py
"""
import os, sys
from PIL import Image, ImageDraw, ImageFont
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'gamekit'))
from harness import Game  # noqa: E402
import render  # noqa: E402

OUT = os.path.join(ROOT, 'dist', 'store', 'inkhome')
os.makedirs(OUT, exist_ok=True)

BOOKS = [('b1', 'Moby-Dick', 'Herman Melville', 63), ('b2', 'Middlemarch', 'George Eliot', 20),
         ('b3', 'Pride and Prejudice', 'Jane Austen', 90), ('b4', 'Emma', 'Jane Austen', 35),
         ('b5', 'Walden', 'Henry David Thoreau', 1)]


def cover(title, author, seed):
    """a plain cover: a pattern, a white panel with the title and author"""
    w, h = 400, 600
    im = Image.new('L', (w, h), 255)
    d = ImageDraw.Draw(im)
    shade = [60, 110, 160, 90, 130][seed % 5]
    d.rectangle((0, 0, w, h), fill=shade)
    for i in range(-h, w, 28):
        d.line((i, 0, i + h, h), fill=min(255, shade + 40), width=6 + seed % 3 * 3)
    d.rectangle((36, 150, w - 36, 420), fill=255)
    d.rectangle((48, 162, w - 48, 408), outline=0, width=3)
    words, lines, cur = title.split(), [], ''
    tf = ImageFont.truetype('C:/Windows/Fonts/georgiab.ttf', 50)
    for wd in words:
        t = (cur + ' ' + wd).strip()
        if tf.getlength(t) > w - 120 and cur:
            lines.append(cur); cur = wd
        else:
            cur = t
    lines.append(cur)
    y = 285 - len(lines) * 30
    for ln in lines:
        d.text((w // 2, y), ln, font=tf, fill=0, anchor='ma'); y += 60
    d.text((w // 2, 360), author, font=ImageFont.truetype('C:/Windows/Fonts/georgia.ttf', 28), fill=0, anchor='ma')
    return im


for i, (bid, t, a, _) in enumerate(BOOKS):
    render.image_for('cover-' + bid, cover(t, a, i))

QUOTES = [('Middlemarch (George Eliot)', 'What do we live for, if it is not to make life less difficult to each other?'),
          ('Pride and Prejudice (Jane Austen)', 'I declare after all there is no enjoyment like reading!'),
          ('Walden (Henry David Thoreau)', 'I went to the woods because I wished to live deliberately.')]
CLIPS = ''.join(f'{b}\n- Your Highlight at 10% | Added on Sunday, 1 November 2026 10:00:00\n\n{q}\n==========\n' for b, q in QUOTES[:1])

books_lua = ',\n'.join(
    f"  {{ id = '{b}', title = '{t}', author = '{a}', format = 'epub', percent = {p}"
    + (", page = 391, total_pages = 621, finished = false, read_sec = 7 * 3600" if b == 'b1' else '') + ' }'
    for b, t, a, p in BOOKS)

DAY = 20793                       # 2026-12-06, a Sunday
STUBS = r'''
ctx.launch = nil
ctx.package = { read = function(self, n) if n == 'icons.txt' then return ICONS_TXT end return nil, 'not_found' end }
ctx.base64 = { decode = function(self, b) return 'PNG:' .. b end }
ctx.image = { decode = function(self, b) return { width = 48, height = 48, key = 'b64:' .. b:sub(5), release = function() end } end }
timers = {}
ctx.after = function(self, ms, fn) timers[#timers + 1] = fn; return { cancel = function() end } end
function run_timers() local n = 0; while #timers > 0 and n < 50 do n = n + 1; table.remove(timers, 1)(ctx) end end
local function img(w, h, key) return { width = w, height = h, key = key, release = function() end } end
BOOKS = {
''' + books_lua + r'''
}
ctx.reader = {
  current = function(self) return BOOKS[1] end,
  books = function(self) return BOOKS end,
  summary = function(self) return { today_sec = 24 * 60, streak_days = 12, best_streak_days = 41, books_finished = 9, books_read = 31, days_read = 340, total_sec = 212 * 3600, first_date = '2024-03-03' } end,
  cover = function(self, id, o) return img(400, 600, 'cover-' .. id) end,
}
WEEKMIN = { ['2026-11-30'] = 18, ['2026-12-01'] = 0, ['2026-12-02'] = 42, ['2026-12-03'] = 25, ['2026-12-04'] = 61, ['2026-12-05'] = 33, ['2026-12-06'] = 24 }
local function each_day(from, to, fn)
  local y, m, d = from:match('(%d+)-(%d+)-(%d+)')
  local t = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
  while true do local ds = os.date('%Y-%m-%d', t); if ds > to then break end; fn(ds); t = t + 86400 end
end
local function mins_on(ds)
  if WEEKMIN[ds] then return WEEKMIN[ds] end
  local d = tonumber(ds:sub(9, 10))
  if ds < '2026-11-30' and ds >= '2026-01-01' then return (d * 7) % 5 == 0 and 0 or 10 + (d * 13) % 40 end
  return 0
end
ctx.reader.days = function(self, from, to)
  local out = {}
  each_day(from, to, function(ds) out[#out + 1] = { date = ds, sec = mins_on(ds) * 60 } end)
  return out
end
ctx.reader.book_days = function(self, from, to)
  local out = {}
  each_day(from, to, function(ds)
    local m = mins_on(ds)
    if m > 0 then out[#out + 1] = { date = ds, id = 'b1', title = 'Moby-Dick', sec = m * 60 } end
    if ds == '2026-12-02' or ds == '2026-12-05' then out[#out + 1] = { date = ds, id = 'b3', title = 'Pride and Prejudice', sec = 900 } end
  end)
  return out
end
ctx.reader.all_books = function(self)
  local t = { { id = 'b1', title = 'Moby-Dick', finished = false, last_date = '2026-12-06' } }
  for i, d in ipairs({ '2026-01-20', '2026-02-28', '2026-04-11', '2026-05-30', '2026-07-02', '2026-08-15', '2026-09-21', '2026-10-30', '2026-11-25' }) do
    t[#t + 1] = { id = 'x' .. i, title = 'Book ' .. i, finished = true, last_date = d }
  end
  return t
end
APPS = { { id = 'inkhome', name = 'Reading Home', home = true }, { id = 'rss', name = 'RSS' }, { id = 'anki', name = 'Anki' },
         { id = 'aichat', name = 'AI Chat' }, { id = 'tasks', name = 'Tasks' }, { id = 'notebook', name = 'Notebook' } }
ctx.apps = {
  list = function(self) return APPS end,
  recent = function(self, n) return { 'rss', 'anki', 'aichat', 'tasks' } end,
  icon = function(self, id) return nil end,
}
home = true
ctx.system = {
  open = function(self) return true end, can_open = function(self) return true end,
  is_home = function(self) return home end, set_home = function(self, fn) home = true; fn(ctx, true); return true end,
  clear_home = function(self) home = false; return true end,
}
ctx.lockscreen = { is_default = function(self) return true end, set_default = function() end, clear_default = function() end }
ctx.device = { battery = function(self) return { percent = 82, charging = false } end }
clock_local = ''' + str(DAY) + r''' * 86400 + 21 * 3600 + 40 * 60
ctx.clock.now = function(self) local s = clock_local % 86400
  return { valid = true, local_sec = clock_local, year = 2026, month = 12, day = 6, weekday = 0, hour = s // 3600, minute = s % 3600 // 60 } end
PUB = {}
ctx.files = { folder = function(self, name)
  if name ~= 'Public' then return nil end
  return { size = function(self, n) if PUB[n] then return #PUB[n] end return nil, 'not_found' end,
           read = function(self, n, off, len) return PUB[n] and PUB[n]:sub(off + 1, off + len) or nil end,
           write = function() return true end, mkdir = function() return true end }
end }
'''

ICONS = open(os.path.join(HERE, 'data', 'icons.txt'), encoding='utf-8').read()


def before(g):
    g.L.execute('ICONS_TXT = [==[' + ICONS + ']==]')
    g.L.execute(STUBS)
    P = g.L.globals().PUB
    P['MyClippings.txt'] = CLIPS
    P['Reading Home/anki.txt'] = 'app\tAnki\nid\tanki\nupdated\t2026-12-06\ndue\t2026-12-06\t12\ndue\t2026-12-08\t4\nnew\t15\n'
    P['Reading Home/tasks.txt'] = ('app\tTasks\nid\ttasks\nupdated\t2026-12-06\ntask\t2026-12-05\tReturn library books\n'
                                   'task\t2026-12-06\tCall the bank\ntask\t2026-12-06\tBook club notes\n')
    P['Reading Home/calendar.txt'] = 'app\tCalendar\nid\tcalendar\nupdated\t2026-12-06\nevent\t2026-12-07 19:00\tBook club\n'
    P['Reading Home/hlreview.txt'] = 'app\tHighlight Review\nid\thlreview\nupdated\t2026-12-06\ndue\t2026-12-06\t3\n'
    g.L.globals().store['settings.txt'] = 'goal=30\nyear=10\npins=rss:RSS,anki:Anki,aichat:AI Chat,notebook:Notebook\nhide='
    g.L.globals().store['last.txt'] = None
    render.before(g)


g = Game(HERE, before_load=before)
L = g.L
L.execute('run_timers()')
name = lambda n: os.path.join(OUT, f'inkhome-screenshot-0{n}-480x800.png')
print(render.shot(g, name(1)))
# the same screen with the highlight of the day and the pinned apps (Sections: two turned off)
g.store['settings.txt'] = 'goal=30\nyear=10\npins=rss:RSS,anki:Anki,aichat:AI Chat,notebook:Notebook\nhide=fromapps,recent'
g.restart()
L.execute('run_timers()')
print(render.shot(g, name(2)))
g.tap_label(next(x for x in g.texts() if x.startswith('This week')))
print(render.shot(g, name(3)))
L.eval("function() return on_input(ctx, { type = 'key', key = 'back', phase = 'up' }) end")()
g.tap_label('Options')
g.tap_label('Sections')
print(render.shot(g, name(4)))
g.store['sleeptext.txt'] = 'If found, please call +1 555 0100. Thank you!'
lock = os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')
L.execute(f'dofile([[{lock}]]); on_load(ctx)')
L.execute('run_timers()')
print(render.shot(g, name(5)))
