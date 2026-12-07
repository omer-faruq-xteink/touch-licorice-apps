"""Offline test of Highlight Review (gamekit harness, a stand-in Public folder with MyClippings.txt
and a settable clock): the empty state, importing (only the new bytes on a later start), the
daily review in both modes, notes as prompts, All highlights, a new day, Back.

  python -I apps/hlreview/test_hlreview.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

DAY = 20420                                   # a local day number (2025-11-29)
STUBS = r'''
pub, pub_reads, pub_ok = {}, {}, true
clock_local = %d * 86400 + 9 * 3600         -- 09:00 local
ctx.clock.now = function(self) return { valid = true, local_sec = clock_local, epoch_sec = clock_local - 10800,
  offset_minutes = 180, hour = (clock_local %% 86400) // 3600, minute = 0, second = 0 } end
ctx.files = { folder = function(self, name)
  if not pub_ok or name ~= 'Public' then return nil, 'invalid_argument' end
  return { path = '/Public',
    size = function(self, n) if pub[n] then return #pub[n] end return nil, 'not_found' end,
    read = function(self, n, off, len) pub_reads[#pub_reads + 1] = off; local s = pub[n]; if not s then return nil, 'not_found' end
      return s:sub(off + 1, off + len) end,
    write = function(self, n, d) if n:match('^Reading Home/') then pub[n] = d; return true end error('MyClippings.txt must never be written') end,
    mkdir = function() return true end,
    append = function() error('MyClippings.txt must never be written') end }
end }
ctx.budget = { extend = function() return true end }
''' % DAY


def entry(title, src, meta, text):
    return f'{title} ({src})\n- {meta} | Added on Saturday, 29 November 2025 10:00:00\n\n{text}\n==========\n'


def hl(i, src='ex.com'):
    return entry(f'Article {i}', src, f'Your Highlight at {i}%',
                 f'Passage number {i} explains remarkable ideas about memory and careful reading habits.')


g = Game(HERE, stubs=STUBS)
L = g.L
A = lambda: g.api

# ---- empty_state: no Public folder -> where highlights come from, no error
L.execute('pub_ok = false')
g.restart()
t = g.texts()
assert any('Public/MyClippings.txt' in s for s in t) and any('Instapaper' in s for s in t), t
g.no_err()

# ---- import_and_home: 7 highlights -> today 5; a later start reads only what was appended
L.execute('pub_ok = true')
L.globals().pub['MyClippings.txt'] = ''.join(hl(i) for i in range(7))
g.restart()
t = g.texts()
assert 'Highlight Review' in t and 'Today: 5 highlights' in t and 'Start' in t, t
today_file = str(L.globals().pub['Reading Home/hlreview.txt'] or '')
assert 'app	Highlight Review' in today_file and 'due	2025-11-29	5' in today_file, today_file
assert str(g.store['read.txt']) == str(len(L.globals().pub['MyClippings.txt'].encode() if isinstance(L.globals().pub['MyClippings.txt'], str) else L.globals().pub['MyClippings.txt'])), g.store['read.txt']
first_size = int(str(g.store['read.txt']))
L.globals().pub['MyClippings.txt'] = L.globals().pub['MyClippings.txt'] + hl(7) + hl(8)
L.execute('pub_reads = {}')
g.restart()
reads = [int(v) for v in L.globals().pub_reads.values()]
assert reads and reads[0] == first_size, reads
assert len(A().ix()['items']) == 9

# ---- recall_flow: blanks, reveal, Remembered; after the day's set: Done for today
g.tap_label('Start')
t = g.texts()
assert any('______' in s for s in t) and 'Tap to reveal' in t and '1 / 5' in t, t
g.tap_label('Tap to reveal')
t = g.texts()
assert 'Remembered' in t and 'Forgot' in t and not any('______' in s for s in t), t
g.tap_label('Remembered')
assert '2 / 5' in g.texts()
for _ in range(4):
    g.tap_label('Tap to reveal'); g.tap_label('Remembered')
t = g.texts()
assert 'All done for today' in t and 'Done for today' in t, t
sched = str(g.store['sched.txt'])
assert sum(1 for ln in sched.split('\n') if ln.split('\t')[1:4] == ['1', str(DAY + 1), 'seen']) == 5, sched

# ---- note_prompt: a highlight with a note shows its blanks like the others, with the note under it
L.globals().pub['MyClippings.txt'] = (L.globals().pub['MyClippings.txt'] + entry('Noted', 'ex.com', 'Your Highlight at 3%', 'The hidden passage about spaced repetition')
                                      + entry('Noted', 'ex.com', 'Your Note at 3%', 'Why does spacing help?'))
L.execute(f'clock_local = clock_local + 86400')
g.store['cfg.txt'] = 'mode=recall\ndaily=20'      # all of them today
g.restart()
g.tap_label('Start')
seen_note = False
for _ in range(10):
    t = g.texts()
    if any(s.startswith('Note: Why does spacing help?') for s in t):
        body = ' '.join(t)
        assert '______' in body and 'Tap to reveal' in t and 'The hidden passage about spaced repetition' not in body, t
        g.tap_label('Tap to reveal')
        body = ' '.join(g.texts())
        assert 'The hidden passage about spaced repetition' in body and 'Note: Why does spacing help?' in body, g.texts()
        seen_note = True
        g.tap_label('Remembered')
        break
    if 'Tap to reveal' not in t:
        break
    g.tap_label('Tap to reveal'); g.tap_label('Remembered')
assert seen_note, 'the noted highlight came with its note as the prompt'

# ---- reread_mode: whole text, Important / OK / Done; Done retires it
g.key('back')
g.tap_label('Settings')
g.tap_label('Mode: Recall first')
assert 'Mode: Just reread' in g.texts(), g.texts()
g.key('back')
L.execute('clock_local = clock_local + 86400 * 2')
g.restart()
g.tap_label('Start')
t = g.texts()
assert 'Important' in t and 'OK' in t and 'Done' in t and not any('______' in s for s in t), t
gone = A().current()
g.tap_label('Done')
assert A().ix().byid[gone].state == 'done'

# ---- all_list: grouped by title; Hide and Bring back
g.key('back')
g.tap_label('All highlights')
t = g.texts()
assert t.index('Noted') < t.index('Article 8') and '1 / 2' in t, t          # newest group first, paged
g.tap_label('Next')
t = g.texts()
assert 'Article 0' in t and 'Article 1' in t and '2 / 2' in t, t
g.tap_label('Article 1')
t = g.texts()
assert 'Hide' in t or 'Bring back' in t, t
iid = A().current()
if 'Hide' in t:
    g.tap_label('Hide')
    assert A().ix().byid[iid].state == 'done'
    g.tap_label('Bring back')
    assert A().ix().byid[iid].state != 'done'
g.key('back'); g.key('back')

# ---- day_change: a new day makes a new set
day_before = str(g.store['today.txt']).split('\t')[0]
L.execute('clock_local = clock_local + 86400')
g.key('down')                                  # any input notices the day
g.draw()
assert str(g.store['today.txt']).split('\t')[0] == str(int(day_before) + 1), (day_before, g.store['today.txt'])

# ---- back_key: Back on home is left to the host; on a card it goes home
back = L.eval("function(ph) return on_input(ctx, {type='key', key='back', phase=ph}) end")
assert str(A().screen()) == 'home'
assert back('down') is True and back('up') is False
if 'Start' in g.texts():
    g.tap_label('Start')
    assert back('down') is True and back('up') is True and str(A().screen()) == 'home'
g.no_err()
print('hlreview: the app OK')

# ---- lock_file: today's due count and up to 24 quotes, none of today's set while others exist
lock = str(g.store['lock.txt'])
head, *quotes = lock.split('\n')
assert head.split('\t')[0].isdigit() and 1 <= len(quotes) <= 24, lock[:200]
today_ids = str(g.store['today.txt']).split('\t')[1].split(',')
today_titles = {A().ix().byid[i].title for i in today_ids if i}
others = [it for it in A().ix()['items'].values() if it.state != 'done' and it.id not in today_ids]
if others:
    assert all(q.split('\t')[0] not in today_titles or q.split('\t')[0] in {o.title for o in others} for q in quotes), quotes
assert all(len(q.split('\t')) == 3 and len(q.split('\t')[2].encode()) <= 604 for q in quotes), quotes


# ---- lock_draw / lock_empty: lockscreen.lua alone, as a lock-screen session runs it
def run_lock(lock_txt, hour, day=None):
    from lupa import lua54
    LL = lua54.LuaRuntime(unpack_returned_tuples=True)
    LL.execute(r'''
    drawn, store = {}, {}
    local gmt = { __index = function(_, k) return function(_, ...) if k == 'text' then local x, y, s = ...; drawn[#drawn + 1] = s end end end }
    gg = setmetatable({}, gmt)
    local function font() return setmetatable({ line_height = 24 }, { __index = { measure = function(self, s) return (utf8.len(s) or #s) * 10 end } }) end
    ctx = { storage = { read = function(self, n) return store[n] end, write = function() end },
            fonts = { small = font(), medium = font(), large = font() },
            clock = { now = function(self) return { valid = true, hour = lock_hour, minute = 0, local_sec = lock_local } end, millis = function() return 0 end },
            lock = { reason = 'timer' }, invalidate = function() end }
    ''')
    LL.globals().lock_hour = hour
    if day is not None:
        LL.globals().lock_local = day * 86400 + hour * 3600
    if lock_txt is not None:
        LL.globals().store['lock.txt'] = lock_txt
    LL.execute(f"dofile([[{os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')}]])")
    LL.globals().on_load(LL.globals().ctx)
    LL.globals().on_draw(LL.globals().ctx, LL.globals().gg)
    return [str(v) for v in LL.globals().drawn.values()]


sample = '3\t20420\n' + '\n'.join(f'Title {i}\tsrc\tQuote number {i} about remembering.' for i in range(8))
t = run_lock(sample, 5)
assert 'Title 5' in ' '.join(t) and any('Quote number 5' in s for s in t) and '3 to review today' in t, t
t = run_lock(sample, 13)                                        # 13 % 8 = 5
assert 'Title 5' in ' '.join(t), t
t = run_lock(None, 5)
assert any('Open Highlight Review' in s for s in t), t
t = run_lock(sample, 5, day=20420)                              # the day lock.txt was written
assert '3 to review today' in t, t
t = run_lock(sample, 5, day=20421)                              # a day later: the count is stale
assert '3 to review today' not in t and "Open the app for today's review" in t and 'Title 5' in ' '.join(t), t

# ---- cover / lock_setting: the cover card on a 480x800 layer, released; Lock screen asks the host
L.execute(r'''
cover_set, cover_cleared, lock_default, layers_made, layers_released = 0, 0, false, {}, 0
ctx.layers = { create = function(self, w, h)
  local l = { width = w, height = h }
  l.draw = function(self, fn) fn(gg) end
  l.release = function(self) layers_released = layers_released + 1 end
  layers_made[#layers_made + 1] = l
  return l end }
ctx.lockscreen = {
  set_wallpaper = function(self, l) cover_set = cover_set + 1; cover_layer = l; return true end,
  clear_wallpaper = function(self) cover_cleared = cover_cleared + 1 end,
  is_wallpaper = function(self) return cover_set > cover_cleared end,
  set_default = function(self) lock_default = true end, clear_default = function(self) lock_default = false end,
  is_default = function(self) return lock_default end }
''')
g.tap_label('Settings')
g.tap_label('Cover: off')
gl = L.globals()
# the card fits its quote (a short one covers less of the page) and ends near the bottom; its
# footer names the article and the source
card = [r for r in gl.rects.values() if r.fill and int(r.w) == 480 - 32]
assert card and int(card[0].h) < 250 and 760 <= int(card[0].y) + int(card[0].h) <= 792, [(int(r.y), int(r.h)) for r in card]
foot = [str(d.s) for d in gl.drawn.values() if '·' in str(d.s)]
assert foot and foot[-1].startswith('Article') and 'ex.com' in foot[-1], foot
assert gl.cover_set == 1 and int(gl.cover_layer.width) == 480 and int(gl.cover_layer.height) == 800 and gl.layers_released >= 1, (gl.cover_set,)
assert 'Cover: on' in g.texts(), g.texts()
g.tap_label('Cover: on')
assert gl.cover_cleared == 1 and 'Cover: off' in g.texts()
g.tap_label('Lock screen: off')
assert gl.lock_default is True and 'Lock screen: on' in g.texts(), g.texts()
g.tap_label('Lock screen: on')
assert gl.lock_default is False
g.key('back')
g.no_err()
print('hlreview: lock screen and cover OK')

# ---- widget_publish / snapshot_size / no_widget / launch_review
import json


def to_py(v):
    if hasattr(v, 'keys'):
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys):
            return [to_py(v[k]) for k in sorted(keys)]
        return {str(k): to_py(v[k]) for k in keys}
    return v


L.execute("published = {}; ctx.widget = { publish = function(self, id, snap, opts) published[#published + 1] = { id = id, snap = snap }; return true end }")
g.restart()
pubs = L.globals().published
assert len(pubs) >= 1 and pubs[len(pubs)].id == 'quote', len(pubs)
snap = to_py(pubs[len(pubs)].snap)
tl = snap['text']['timeline']
now = L.eval('ctx.clock:now()')
mid = int(now.epoch_sec) - int(now.local_sec) % 86400 + 86400          # the coming local midnight
assert len(tl) == 7 and [e['at'] for e in tl] == [mid + 86400 * k for k in range(7)], [e['at'] for e in tl]
assert snap['expires_at'] == tl[-1]['at'] + 86400 and snap['open'] == {'page': 'review'}, (snap['expires_at'], snap['open'])
assert snap['title']['text'] and len(snap['title']['timeline']) == 7
# seven long Turkish passages still fit: 4096 bytes even when the host writes \\u escapes
long_tr = 'Yabancılara tanınan ekonomik ayrıcalıklar kaldırıldı ve üretim araçları millîleştirildi. ' * 40
L.globals().pub['MyClippings.txt'] = L.globals().pub['MyClippings.txt'] + ''.join(
    entry(f'Uzun {i}', 'tr.example', f'Your Highlight at {i}%', long_tr) for i in range(7))
g.restart()
snap = to_py(L.globals().published[len(L.globals().published)].snap)
assert len(json.dumps(snap, ensure_ascii=True).encode()) <= 4096, len(json.dumps(snap, ensure_ascii=True))
assert all(isinstance(e['text'], str) for e in snap['text']['timeline'])     # valid UTF-8 after cutting
L.execute('ctx.widget = nil')
g.restart()
g.no_err()
L.execute("ctx.launch = { source = 'widget', widget = 'quote', open = { page = 'review' } }")
L.execute('clock_local = clock_local + 86400 * 3')
g.restart()
assert str(A().screen()) == 'review', A().screen()
L.execute('ctx.launch = nil')
print('hlreview: widget OK')

# ---- review fixes
# a grade costs a couple of writes, not a refresh of the lock screen and widget (that comes at the
# end of the day's set); 300 highlights
L.execute("ctx.widget = nil; ctx.lockscreen = nil")
L.globals().pub['MyClippings.txt'] = ''.join(hl(i, src=f's{i % 40}.example') for i in range(300))
for k in ('sched.txt', 'heads.txt', 'today.txt', 'read.txt', 'lock.txt'):
    g.store[k] = None
for k in [k for k in g.store.keys() if str(k).startswith('t') and str(k)[1:-4].isdigit()]:
    g.store[k] = None
g.store['cfg.txt'] = 'mode=recall\ndaily=5'
g.restart()
assert len(A().ix()['items']) == 300
g.tap_label('Start'); g.tap_label('Tap to reveal')
L.execute("""sw, sr = 0, 0
local w, r = ctx.storage.write, ctx.storage.read
ctx.storage.write = function(self, n, d) sw = sw + 1; return w(self, n, d) end
ctx.storage.read = function(self, n) sr = sr + 1; return r(self, n) end""")
g.tap_label('Remembered')
assert L.globals().sw <= 2 and L.globals().sr <= 2, (L.globals().sw, L.globals().sr)
lock_before = str(g.store['lock.txt'])
for _ in range(4):
    g.tap_label('Tap to reveal'); g.tap_label('Remembered')
assert 'All done for today' in g.texts() and str(g.store['lock.txt']).split('\t')[0] == '0', str(g.store['lock.txt'])[:20]

# a failed write (card full, a file over 256 KB): read.txt does not move past what was not saved
L.globals().pub['MyClippings.txt'] = L.globals().pub['MyClippings.txt'] + hl(900) + hl(901)
off_before = str(g.store['read.txt'])
L.execute("""fail_sched = true
local w2 = ctx.storage.write
ctx.storage.write = function(self, n, d) if fail_sched and n == 'sched.txt' then return nil, 'limit_exceeded' end return w2(self, n, d) end""")
g.restart()
assert str(g.store['read.txt']) == off_before, (off_before, g.store['read.txt'])
assert any('could not be saved' in s for s in g.texts()), g.texts()
L.execute('fail_sched = false')
g.restart()
assert int(str(g.store['read.txt'])) > int(off_before) and len(A().ix()['items']) == 302

# the ellipsis of a passage too long for the card replaces its last line, never drawn over it
L.globals().pub['MyClippings.txt'] = L.globals().pub['MyClippings.txt'] + entry('Long one', 'ex.com', 'Your Highlight at 1%', 'word ' * 600)
g.store['cfg.txt'] = 'mode=reread\ndaily=20'
L.execute('clock_local = clock_local + 86400 * 400')
g.restart()
g.tap_label('Start')
for _ in range(30):
    if any(s.startswith('word word') for s in g.texts()):
        break
    g.tap_label('OK')
body = [(int(d.y), str(d.s)) for d in g.draw() if int(d.x) == 20 and 120 < int(d.y) < 800 - 150]
ys = [y for y, _ in body]
assert len(ys) == len(set(ys)) and body[-1][1].endswith('…'), body[-3:]

# the cover follows the host: cleared in the system settings, it is not set again
L.execute("""cover_set2 = 0
ctx.lockscreen = { set_wallpaper = function(self) cover_set2 = cover_set2 + 1; return true end, clear_wallpaper = function() end,
  is_wallpaper = function() return false end, is_default = function() return false end }
ctx.layers = { create = function(self, w, h) return { width = w, height = h, draw = function(self, fn) fn(gg) end, release = function() end } end }""")
g.store['cfg.txt'] = 'mode=recall\ndaily=5\ncover=1'
g.restart()
assert L.globals().cover_set2 == 0, L.globals().cover_set2
L.execute('ctx.lockscreen = nil; ctx.layers = nil')
g.no_err()
print('hlreview: review fixes OK')

# ---- reader actions (API 2.39): Export highlight -> MyClippings.txt -> the review
import datetime  # noqa: E402
L.execute("""
appends = 0
local plain = ctx.files.folder
ctx.files.folder = function(self, name)
  local f = plain(self, name)
  if f then f.append = function(self, n, d) appends = appends + 1; pub[n] = (pub[n] or '') .. d; return #pub[n] end end
  return f
end
inbox_recs, acked, in_lock = {}, 0, false
ctx.inbox = {
  list = function(self, n) local out = {} for i = 1, math.min(n or 20, #inbox_recs) do out[i] = inbox_recs[i] end return out end,
  ack = function(self, seq)
    if in_lock then return nil, 'inactive' end
    local keep = {} for _, r in ipairs(inbox_recs) do if r.seq > seq then keep[#keep + 1] = r end end
    inbox_recs = keep; acked = seq; return true end,
  count = function(self) return #inbox_recs end,
}
nseq = 0
function rec(book, text, at, kind)
  nseq = nseq + 1
  inbox_recs[#inbox_recs + 1] = { seq = nseq, action = 'export', kind = kind or 'text', text = text, truncated = false, headword = '',
    definition = '', context = '', book_id = 'id-' .. book, book_title = book, lang = 'en', at = at or 0 }
end
""")
AT = 1765100000
local = datetime.datetime.fromtimestamp(AT, datetime.timezone.utc) + datetime.timedelta(minutes=180)
stamp = local.strftime('%A, ') + str(local.day) + local.strftime(' %B %Y %H:%M:%S')
rec = L.eval('rec')
FEAR = 'Fear is the mind-killer, the little death that brings total obliteration.'
rec('Dune', FEAR, AT)
rec('Dune', FEAR, AT)
rec('Dune', 'arrakis', AT, 'word')
items_before = len(A().ix()['items'])
g.restart()
clips = str(L.globals().pub['MyClippings.txt'])
assert clips.endswith('Dune\n- Your Highlight in the book | Added on ' + stamp + '\n\n' + FEAR + '\n==========\n'), clips[-300:]
assert int(L.globals().appends) == 1, 'the same passage twice is exported once'
assert int(L.globals().acked) == 3 and int(L.eval('#inbox_recs')) == 0, 'all records acknowledged, the word one skipped'
assert len(A().ix()['items']) == items_before + 1, 'and the review has it'
assert any('1 highlight exported' in s for s in g.texts()), g.texts()

# the lock screen exports too (it cannot acknowledge); the app then acknowledges without writing again
MID = 'It is a narrow mind which cannot look at a subject from various points of view.'
rec('Middlemarch', MID, AT)
lock_src = os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')
L.execute(f'in_lock = true; dofile([[{lock_src}]]); on_load(ctx); in_lock = false')
assert MID in str(L.globals().pub['MyClippings.txt']) and int(L.globals().appends) == 2, 'the lock screen exported it'
assert int(L.eval('#inbox_recs')) == 1, 'the lock screen leaves the record in the inbox'
g.restart()
assert int(L.globals().appends) == 2 and int(L.eval('#inbox_recs')) == 0, 'the app acknowledges it without exporting it again'
assert len(A().ix()['items']) == items_before + 2
g.no_err()
# opened from Reading Home with one highlight: its page at once
some = next(iter(A().ix()['byid'].keys()))
L.execute(f"ctx.launch = {{ source = 'app', open = {{ page = 'highlight', id = '{some}' }} }}")
g.restart()
assert A().screen() == 'item' and str(A().current()) == str(some), (A().screen(), A().current(), some)
L.execute("ctx.launch = { source = 'app', open = { page = 'highlight', id = 'ffffffff' } }")
g.restart()
assert A().screen() == 'home', 'an unknown highlight: the app opens as usual'
L.execute("ctx.launch = nil")
print('hlreview: reader actions OK')
print('hlreview tests passed')
