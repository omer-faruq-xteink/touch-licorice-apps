"""Offline test of the Anki app (gamekit harness, with a stand-in for the package's data section,
a clock that can be moved on and storage list / remove): the deck list, a study session with the
built-in deck, ratings and their intervals, learning cards coming back, Undo, the daily new-card
limit, reviews after days, deleting and adding cards, converted decks and a plain .tsv list, long
cards that scroll; and apkg2cards.py on a word list, with --update keeping places.

  python -I apps/anki/test_anki.py
"""
import os, re, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

DATA = os.path.join(HERE, 'data').replace(os.sep, '/') + '/'
EXTRA = r'''
ctx.storage.list = function(self) local t = {} for k in pairs(store) do t[#t + 1] = k end return t end
ctx.storage.remove = function(self, n) if not storage_name(n) then return nil, 'invalid_argument' end store[n] = nil; return true end
fake_epoch = 1761480000 + 9 * 3600         -- a morning, UTC
fake_off = 0                               -- the local time's offset from UTC
ctx.clock.now = function(self)
  local d = (fake_epoch + fake_off) % 86400
  return { epoch_sec = fake_epoch, hour = d // 3600, minute = (d % 3600) // 60, second = d % 60 }
end
ctx.package = { open_text = function(self, name, opts)
  local f = io.open(DATA .. name, 'rb')
  if not f then return nil end
  return { read_line = function(self) return f:read('l') end, close = function(self) f:close() end }
end }
-- the Public folder (permission folders), for Reading Home's file
pub, pub_dirs, pub_writes = {}, {}, 0
ctx.files = { folder = function(self, name)
  if name ~= 'Public' then return nil, 'invalid_argument' end
  return { path = '/Public',
    write = function(self, n, d) pub[n] = d; pub_writes = pub_writes + 1; return true end,
    mkdir = function(self, n) pub_dirs[n] = true; return true end }
end }
'''
g = Game(HERE)
g.L.execute(f'DATA = [[{DATA}]]')
g.L.execute(EXTRA)
g.restart()
A = lambda: g.api
BW = (480 - 24 - 24) // 4


def rate(k):
    g.tap(12 + (k - 1) * (BW + 8) + BW // 2, 704 + 30)


def front():
    c = A().card()
    return str(c.f) if c else None


def queue_len():
    return len(list(A().queue().values()))


def advance_days(n):
    g.L.execute(f'fake_epoch = fake_epoch + {int(n * 86400)}')


def deck_row(name):
    r = g.recs()
    assert name in r, (name, list(r))
    return r[name]


# the deck list: the built-in English deck and My cards
t = g.texts()
assert 'Anki' in t and 'English words B2-C1' in t and 'My cards' in t, t
assert '1438 cards    due 0    new 15' in t, t
assert 'New/day 15' in t and 'Help' in t

# Reading Home's "From your apps": Public/Reading Home/anki.txt, the review cards due on each day
# ahead (overdue ones on today) over all decks and the new cards still allowed today
import datetime


def ymd(day):
    return (datetime.date(1970, 1, 1) + datetime.timedelta(days=day)).isoformat()


def home():
    text = str(g.g.pub['Reading Home/anki.txt'] or '')
    rows = [l.split('\t') for l in text.split('\n') if l]
    return text, {r[1]: int(r[2]) for r in rows if r[0] == 'due'}, {r[0]: r[1] for r in rows if len(r) == 2}


text, due, info = home()
assert text.startswith('app\tAnki\n') and g.g.pub_dirs['Reading Home'], text
assert due == {} and info['new'] == '15', text                 # nothing studied yet: the built-in deck's 15

NOW = int(g.L.eval('fake_epoch'))
DAY = NOW // 86400                                             # 21:00 UTC
recs = [(0, NOW - 3 * 86400), (1, NOW - 3600), (2, NOW + 1800),  # overdue, overdue, later today
        (3, NOW + 2 * 86400), (4, NOW + 2 * 86400 + 60),       # in two days
        (5, NOW + 10 * 86400), (6, NOW + 40 * 86400)]          # in ten days; past the 30 days
g.store['rh_info.txt'] = 'name=Home test\ncards=10\nshards=1\nper=100\n'
g.store['rh_c000.txt'] = ''.join(f'{k}\tfront {k}\tback {k}\n' for k in range(10))
g.store['rh_p000.txt'] = ''.join(f'{k} {u} 5 5 2 0 {u - 5 * 86400} r\n' for k, u in recs)
g.store['rh_st.txt'] = f'next=7\nday={DAY}\nnew=0\nmins=0:{NOW - 3 * 86400}'
g.restart()
text, due, info = home()
assert due == {ymd(DAY): 3, ymd(DAY + 2): 2, ymd(DAY + 10): 1}, text
assert info['new'] == '18', text                               # 15 of the built-in deck, the 3 left here
# study the two overdue cards (Easy) and one new card, then back to the deck list: rewritten
g.tap(*deck_row('Home test'))
for _ in range(3):
    g.tap(240, 300); rate(4)
writes = int(g.g.pub_writes)
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")
assert str(A().screen()) == 'decks' and int(g.g.pub_writes) == writes + 1
text, due, info = home()
assert due[ymd(DAY)] == 1 and due[ymd(DAY + 2)] == 2 and info['new'] == '17', text
assert due[ymd(DAY + 10)] == 1 and due[ymd(DAY + 8)] == 1, text  # the new card: Easy, 8 days
g.L.execute('on_leave()')
assert int(g.g.pub_writes) == writes + 1, 'never written in on_leave'
# local days: four hours east of UTC it is already 01:00 tomorrow there
g.L.execute(f'fake_off = 4 * 3600')
g.restart()
text, due, info = home()
assert due[ymd(DAY + 1)] == 1 and due[ymd(DAY + 3)] == 2 and ymd(DAY) not in due, text
g.L.execute('fake_off = 0')
for k in [k for k in g.store if str(k).startswith('rh_')]:
    g.store[k] = None
g.restart()
text, due, info = home()
assert due == {} and info['new'] == '15', text

# study the built-in deck: 15 new cards, the first word of the deck
g.tap(*deck_row('English words B2-C1'))
assert str(A().screen()) == 'study' and queue_len() == 15
assert 'English words B2-C1' in g.texts()
first = front()
assert first.startswith('contribution\n(noun)'), first
t = g.texts()
assert 'contribution' in t and '(noun)' in t and 'Show answer' in t and 'New 15    Review 0    Done 0' in t, t
g.tap(240, 300)                                   # tap the card: the answer
assert A().shown()
t = g.texts()
assert any('common endeavor' in s for s in t) and 'Again' in t and 'Easy' in t, t
assert '1m' in t and '6m' in t and '10m' in t and '8d' in t, t     # a new card's intervals (FSRS)

# Good: a learning step of 10 minutes, so the card comes back in this session (4th place)
rate(3)
assert front() != first and str(A().state().next) == '1' and int(A().state().new) == 1
assert 'en_p000.txt' in g.store and re.match(r'^0 \d+ 2\.31 2\.12 1 0 \d+ l\n$', g.store['en_p000.txt']), g.store['en_p000.txt']
assert 'next=1' in g.store['en_st.txt'] and 'new=1' in g.store['en_st.txt']
# Undo puts it back
g.tap(400, 30); g.tap_label('Undo')
assert front() == first and int(A().state().new) == 0 and 'en_p000.txt' not in g.store

# Easy on every card: out of the session; the daily limit then holds
seen = set()
for _ in range(40):
    if str(A().screen()) != 'study':
        break
    seen.add(front())
    g.tap(240, 300); rate(4)
assert str(A().screen()) == 'done' and len(seen) == 15 and 'Done for now!' in g.texts()
assert any(s.startswith('New cards come back') for s in g.texts()) and 'are due.' in ' '.join(g.texts())   # wrapped, not cut
g.tap(240, 730)                                   # Decks
assert '1438 cards    due 0    new 0' in g.texts(), g.texts()
g.tap(*deck_row('English words B2-C1'))
assert str(A().screen()) == 'done'

# fifteen days on: the 15 cards are due (Easy on a new card: 8 days) and 15 new ones come
g.tap(240, 730)
advance_days(15)
g.restart()
assert '1438 cards    due 15    new 15' in g.texts(), g.texts()
g.tap(*deck_row('English words B2-C1'))
assert queue_len() == 30 and 'New 15    Review 15    Done 0' in g.texts()
c0 = front()
assert c0 in seen                                 # reviews first
g.tap(240, 300)
t = g.texts()
assert '10m' in t and any(re.fullmatch(r'\d+(d|mo)', s) for s in t), t   # Again: 10 minutes; others later
rate(3)                                           # Good: more days
assert front() != c0                              # due in days: not again today

# delete a card: it leaves the queue and the deck
before = queue_len()
d = front()
g.tap(400, 30); g.tap_label('Delete card'); g.tap_label('Delete')
assert queue_len() == before - 1 and front() != d and 'en_del.txt' in g.store

# add a card: front and back through the keyboard; it joins this session
g.tap(400, 30); g.tap_label('Add card')
g.L.eval('inputs[#inputs]')(g.L.globals().ctx, 'serendipity')
g.L.eval('inputs[#inputs]')(g.L.globals().ctx, 'finding good things by chance')
assert 'en_own.txt' in g.store and 'serendipity\tfinding good things by chance' in g.store['en_own.txt']
assert queue_len() == before

# a long card scrolls
g.L.execute(r'''store['en_own.txt'] = 'olong\tlong card\t' .. string.rep('line of text\\n', 60) .. '\n' ''')
g.tap(400, 30); g.tap_label('Decks')
g.tap(*deck_row('English words B2-C1'))
while front() != 'long card':
    g.tap(240, 300); rate(4)
g.tap(240, 300)
assert 'more: swipe up' in g.texts()
g.L.eval("function() on_input(ctx, {type='pointer', phase='up', gesture='swipe_up', x=240, y=400}) end")()
assert 'swipe down: top' in g.texts()

# My cards: empty, long press offers Add card
g.tap(400, 30); g.tap_label('Decks')
assert any('long-press: add a card' in s for s in g.texts())

# converted decks and a plain .tsv list in storage
tmp = tempfile.mkdtemp()
try:
    words = os.path.join(tmp, 'words.tsv')
    open(words, 'w', encoding='utf-8').write('# my list\nalpha\tfirst letter\nbeta\tsecond letter\ngamma\tthird letter\n')
    conv = os.path.join(HERE, 'apkg2cards.py')
    out = os.path.join(tmp, 'out')
    subprocess.run([sys.executable, '-I', conv, words, out, '--name', 'Greek letters', '--prefix', 'greek'], check=True, capture_output=True)
    lines = open(os.path.join(out, 'greek_c000.txt'), encoding='utf-8').read().split('\n')
    assert lines[0].startswith('L2\talpha\t') and lines[2].startswith('L4\tgamma\t'), lines
    # --update: a changed text keeps its place, a removed card leaves a blank place, a new one goes last
    open(words, 'w', encoding='utf-8').write('# my list\nalpha\tthe first letter\nGAMMA\tthird\ngamma\tthird letter\ndelta\tfourth\n')
    r = subprocess.run([sys.executable, '-I', conv, words, out, '--name', 'Greek letters', '--prefix', 'greek', '--update'],
                       check=True, capture_output=True, text=True)
    lines = open(os.path.join(out, 'greek_c000.txt'), encoding='utf-8').read().split('\n')
    assert lines[0] == 'L2\talpha\tthe first letter', lines
    assert lines[1] == 'L3\tGAMMA\tthird' and lines[2] == 'L4\tgamma\tthird letter' and lines[3] == 'L5\tdelta\tfourth', lines
    for fn in os.listdir(out):
        g.store[fn] = open(os.path.join(out, fn), encoding='utf-8').read()
    g.store['vocab.tsv'] = 'cat\tkedi\ndog\tköpek\n'
finally:
    shutil.rmtree(tmp)
g.restart()
t = g.texts()
assert 'Greek letters' in t and 'vocab' in t, t
assert '4 cards    due 0    new 4' in t and '2 cards    due 0    new 2' in t, t
g.tap(*deck_row('Greek letters'))
assert front() == 'alpha' and queue_len() == 4
assert 'Greek letters' in g.texts()                                            # a short name stays whole
g.tap(240, 300)
assert 'the first letter' in g.texts()
g.tap(400, 30); g.tap_label('Decks')
g.tap(*deck_row('vocab'))
assert front() == 'cat'
g.tap(240, 300); rate(4)
assert front() == 'dog' and 'tvocab_p000.txt' in g.store

# the same decks in the user folder (ctx.files, API 2.9, read 64 KB at a time) instead of the private files
user = g.L.eval('{}')
for k in [k for k in g.store if str(k).startswith('greek_') and not str(k).startswith('greek_p') and str(k) != 'greek_st.txt' or str(k) == 'vocab.tsv']:
    user[k] = g.store[k]; g.store[k] = None
g.g.user = user
g.L.execute('''ctx.files = {
  path = '/AppFiles/u-1234abcd',
  exists = function(self, n) return user[n] ~= nil end,
  read = function(self, n, off, len) local t = user[n]; if not t then return nil end return t:sub(off + 1, off + math.min(len, 65536)) end,
  list = function(self) local t = {} for k, v in pairs(user) do t[#t + 1] = { name = k, size = #v } end return t end,
}''')
g.restart()
t = g.texts()
assert 'Greek letters' in t and 'vocab' in t, t
g.tap(*deck_row('vocab'))
assert front() == 'dog', front()                                               # progress kept in the private files
g.tap(400, 30); g.tap_label('Decks')
g.tap(400, 30); g.tap_label('Help')
assert any('/AppFiles/u-1234abcd' in x for x in g.texts()), g.texts()
g.tap_label('Close')
for k, v in list(user.items()):
    g.store[k] = v
g.L.execute('ctx.files = nil')
g.restart()

# the scheduler: FSRS-6 with its default parameters, against a separate Python version
import math
FW = [0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796, 1.4835,
      0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542]
clamp = lambda x: max(1, min(10, x))
d0 = lambda g: FW[4] - math.exp(FW[5] * (g - 1)) + 1
nd = lambda d, g: clamp(FW[7] * d0(4) + (1 - FW[7]) * (d - FW[6] * (g - 3) * (10 - d) / 9))
ivl = lambda s: max(1, min(1000, math.floor(s + 0.5)))
R = lambda t, s: (1 + (0.9 ** (-1 / FW[20]) - 1) * t / s) ** -FW[20]


def py_review(s, d, t, g):
    """(stability, difficulty) after rating g, t days after the last review"""
    if t < 1:                                       # the same day
        k = math.exp(FW[17] * (g - 3 + FW[18])) * s ** -FW[19]
        return max(0.01, s * (max(1, k) if g > 1 else k)), nd(d, g)
    r = R(t, s)
    if g == 1:
        return max(0.01, min(FW[11] * d ** -FW[12] * ((s + 1) ** FW[13] - 1) * math.exp(FW[14] * (1 - r)),
                             s / math.exp(FW[17] * FW[18]))), nd(d, 1)
    k = (FW[15] if g == 2 else 1) * (FW[16] if g == 4 else 1)
    return s * (1 + math.exp(FW[8]) * (11 - d) * s ** -FW[9] * (math.exp(FW[10] * (1 - r)) - 1) * k), nd(d, g)


s = A().schedule
r = s(g.L.table_from({}), 3, 0)
assert r.due == 600 and r.state == 'l' and abs(r.s - FW[2]) < 1e-9 and abs(r.d - d0(3)) < 1e-9
r2 = s(r, 3, 600)                                   # Good in the steps: graduates, S days
assert r2.state == 'r' and r2.due == 600 + ivl(r2.s) * 86400 == 600 + 2 * 86400
assert s(r, 4, 600).due == 600 + 4 * 86400          # Easy in the steps: more than Good
ps, pd, now = r2.s, r2.d, r2.due
for g_ in (3, 2, 3, 4, 1, 3):                       # reviews on their due day (Again: a lapse)
    want_s, want_d = py_review(ps, pd, (now - r2.last) / 86400, g_)
    r2 = s(r2, g_, now)
    assert abs(r2.s - want_s) < 1e-6 and abs(r2.d - want_d) < 1e-9, (g_, r2.s, want_s)
    if g_ == 1:
        assert r2.state == 'l' and r2.due == now + 600 and r2.lapses == 1
        want_s, want_d = py_review(r2.s, r2.d, 600 / 86400, 3)
        r2 = s(r2, 3, now + 600)                    # relearned
        assert r2.state == 'r' and abs(r2.s - want_s) < 1e-6 and abs(r2.d - want_d) < 1e-9
    else:
        assert r2.due == now + ivl(want_s) * 86400, (g_, r2.due - now)
    ps, pd, now = r2.s, r2.d, r2.due
# a learning card left until another day is judged as a review of that day
late = s(r, 3, 5 * 86400)
assert abs(late.s - py_review(r.s, r.d, 5, 3)[0]) < 1e-6 and late.s > FW[2]
assert s(g.L.table_from({}), 4, 0).due == 8 * 86400 and s(g.L.table_from({}), 1, 0).due == 60
# Again over and over: the stability stays a number the progress file can hold (two decimals)
low = s(g.L.table_from({}), 1, 0)
for k in range(1, 30):
    low = s(low, 1, 60 * k)
assert low.s >= 0.01 and s(low, 3, 1860).due == 1860 + 86400
big = s(g.L.table_from({'s': 5000, 'd': 1, 'state': 'r', 'last': 0, 'reps': 9, 'lapses': 0}), 4, 0)
assert big.due == 1000 * 86400                      # at most 1000 days (32-bit numbers)

# progress saved by the SM-2 scheduler (v0.10 and before) is read as FSRS
g.store['en_p001.txt'] = '3 1761800000 6 2.5 3 0\n5 1761000000 0 1.3 1 1\n'
p1 = A().prog('en', 1)
assert p1[3].state == 'r' and p1[3].s == 6 and abs(p1[3].d - 5.2) < 1e-9 and p1[3].last == 1761800000 - 6 * 86400
assert p1[5].state == 'l' and p1[5].s == 1 and p1[5].d == 10
assert str(A().span(90)) == '1m' and str(A().span(3 * 86400)) == '3d' and str(A().span(90 * 86400)) == '3mo'

# the lock screen: long-press a deck, Lock screen -> lock_cards.txt and the firmware's own question
g.L.execute("lock_calls = {}; ctx.lockscreen = { is_default = function(self) return lock_is end, "
            "set_default = function(self) lock_calls[#lock_calls + 1] = 'set'; lock_is = true end, "
            "clear_default = function(self) lock_calls[#lock_calls + 1] = 'clear'; lock_is = false end }")
hold = g.L.eval("function(x, y) on_input(ctx, {type='pointer', phase='down', x=x, y=y}); "
                "on_input(ctx, {type='pointer', phase='hold', gesture='long', x=x, y=y}); "
                "on_input(ctx, {type='pointer', phase='up', x=x, y=y}) end")
if str(A().screen()) != 'decks':
    g.tap(400, 30); g.tap_label('Decks')
hold(*deck_row('English words B2-C1'))
g.tap_label('Lock screen')
lc = g.store['lock_cards.txt'].split('\n')
assert lc[0] == 'English words B2-C1' and len([l for l in lc[1:] if l]) == 30, lc[:3]
assert all('\t' in l for l in lc[1:] if l) and list(g.L.eval('lock_calls').values()) == ['set']
assert 'lock_deck=en' in g.store['settings.txt'] and 'Lock screen: cards from English words B2-C1.' in g.texts()
hold(*deck_row('English words B2-C1'))
assert 'Lock screen off' in g.texts()
g.tap_label('Close')

# lockscreen.lua draws one of those cards, a different one each half hour
from lupa import lua54
from harness import STUBS
L2 = lua54.LuaRuntime(unpack_returned_tuples=True)
L2.execute(STUBS)
L2.globals().store['lock_cards.txt'] = g.store['lock_cards.txt']
L2.execute("fake_epoch = 1800 * 1000; ctx.clock.now = function(self) return { epoch_sec = fake_epoch } end")
L2.execute(open(os.path.join(HERE, 'lockscreen.lua'), encoding='utf-8').read())
draw = L2.eval("function() drawn = {}; on_draw(ctx, gg); local t = {} for _, d in ipairs(drawn) do t[#t + 1] = d.s end return t end")
t1 = list(draw().values())
assert 'card 11 of 30, a new one every 30 minutes' in t1 and any('English words' in x for x in t1), t1
L2.execute('fake_epoch = fake_epoch + 1800')
t2 = list(draw().values())
assert 'card 12 of 30, a new one every 30 minutes' in t2 and t2 != t1
assert not any('error' in x for x in t1 + t2)

# off again: clears the firmware's choice and the card list
hold(*deck_row('English words B2-C1'))
g.tap_label('Lock screen off')
assert 'lock_cards.txt' not in g.store and list(g.L.eval('lock_calls').values()) == ['set', 'clear']
g.no_err()

# decks with capital letters in their file names (the converter's own names until 1.2.1): the
# firmware takes lower-case names only for the private files, so their progress goes into those
def labels():
    t = g.texts()
    return [t[k + 1] for k, x in enumerate(t) if x in ('Again', 'Hard', 'Good', 'Easy')]


def good_twice(name):
    """Good on the first card of the deck with that key, the reader restarted, the card again: its intervals"""
    A().open(name); c = front(); g.tap(240, 300)
    assert labels() == ['1m', '6m', '10m', '8d'], labels()
    rate(3)
    advance_days(700 / 86400); g.restart()
    A().open(name)
    assert front() == c, (name, front(), c)        # due, so first
    g.tap(240, 300)
    return labels()


LONG = 'A-very-long-word-list-name-that-goes-on-and-on-' + 'x' * 60
user = g.L.eval('{}')
user['Spanish.tsv'] = user[LONG + 'A.tsv'] = user[LONG + 'B.tsv'] = 'uno\tone\ndos\ttwo\ntres\tthree\n'
user['French_info.txt'] = 'name=French words\ncards=2\nshards=1\nper=100\n'
user['French_c000.txt'] = '1\tun\tone\n2\tdeux\ttwo\n'
g.g.user = user
g.L.execute("""for k in pairs(store) do store[k] = nil end
bad_names = {}
ctx.files = { path = '/AppFiles/anki',
  exists = function(self, n) return user[n] ~= nil end,
  read = function(self, n, off, len) local t = user[n]; if not t then return nil end return t:sub(off + 1, off + math.min(len, 65536)) end,
  list = function(self) local t = {} for k, v in pairs(user) do t[#t + 1] = { name = k, size = #v } end return t end }""")
g.restart()
KEY = 't' + LONG.replace('-', '')
for name in ('tSpanish', 'French', KEY + 'A'):
    assert good_twice(name) == ['1m', '6m', '2d', '4d'], (name, labels())
    g.tap(400, 30); g.tap_label('Decks')
assert 'tspanish_p000.txt' in g.store and 'french_p000.txt' in g.store and 'french_st.txt' in g.store, list(g.store)
A().open(KEY + 'B')                        # its twin of the same beginning: progress of its own
assert queue_len() == 3 and front() == 'uno' and all(len(k) <= 64 for k in g.store)
g.tap(400, 30); g.tap_label('Decks')
assert not [n for n in g.L.eval('bad_names').values() if not str(n).startswith(('tSpanish', 'French', 'tAvery'))]

# progress a host did keep under the old names is taken over, and deleting it does not bring it back
g.L.execute("for k in pairs(store) do store[k] = nil end; loose_names = true")
now = int(g.L.eval('fake_epoch'))
g.store['French_p000.txt'] = f'0 {now - 60} 9 5 3 0 {now - 9 * 86400} r\n'
g.store['French_st.txt'] = f'next=1\nday=0\nnew=0\nmins=0:{now - 60}'
g.restart()
g.tap(*deck_row('French words'))
assert 'New 1    Review 1    Done 0' in g.texts(), g.texts()
g.tap(400, 30); g.tap_label('Delete card'); g.tap_label('Delete')
g.restart()
g.tap(*deck_row('French words'))
assert front() == 'deux' and queue_len() == 1
g.L.execute('loose_names = false')
g.tap(400, 30); g.tap_label('Decks')

# a write the reader refuses (a full card) is said, not swallowed
g.L.execute("_write = ctx.storage.write; ctx.storage.write = function(self, n, d) return nil, 'io_error' end")
g.tap(*deck_row('Spanish')); g.tap(240, 300); rate(3)
assert any('Progress not saved' in x and 'io_error' in x for x in g.texts()), g.texts()
g.L.execute('ctx.storage.write = _write')
g.tap(240, 300); rate(3)
assert not any('not saved' in x for x in g.texts()), g.texts()
g.tap(400, 30); g.tap_label('Decks')
g.L.execute('ctx.files = nil')
g.no_err()

# right-to-left text as pictures (drawn by the tools site's converter, site/tools/anki/pictures.js):
# a side's line "\x01k,h,w,a" is that side's k-th picture; the card's 4th and 5th fields hold them
# (base64 PNGs, comma separated), each drawn whole: the reader refuses src on a decoded picture
import base64, io
from PIL import Image


def png(w, h):
    buf = io.BytesIO()
    Image.new('1', (w, h), 1).save(buf, 'PNG')
    return base64.b64encode(buf.getvalue()).decode()


F1, B1, B2 = png(120, 98), png(90, 56), png(60, 56)
g.store['arab_info.txt'] = 'name=Quran words\ncards=2\nshards=1\nper=100\n'
g.store['arab_c000.txt'] = (f'1\t\x011,98,120,r\tfrom\\n\x011,56,90,r\\nand\\n\x012,56,60,l\t{F1}\t{B1},{B2}\n'
                            '2\tplain\tcard\n')
g.L.execute('''decoded, images, live = {}, {}, 0
ctx.base64 = { decode = function(self, s) return s end }
ctx.image = { decode = function(self, b, o)
  if live >= 8 then return nil, 'limit_exceeded' end
  live = live + 1
  local im = { released = false, b = b, o = o }
  im.release = function(me) if not me.released then live = live - 1 end; me.released = true; return true end
  decoded[#decoded + 1] = im; return im end }
rawset(gg, 'image', function(self, im, x, y, o) images[#images + 1] = { b = im.b, x = x, y = y, o = o } end)''')
pics = lambda: [(int(i.x), int(i.y), str(i.b), i.o) for i in g.L.eval('images').values()]
g.restart()
g.tap(*deck_row('Quran words'))
g.L.execute('images = {}'); g.draw()
p = pics()
assert len(p) == 1 and p[0][0] == 180 and p[0][2] == F1 and p[0][3] is None, p          # centred, whole
assert int(g.L.eval('#decoded')) == 1 and int(g.L.eval('decoded[1].o.max_h')) == 1024
g.tap(240, 300)
g.L.execute('images = {}'); g.draw()
p = pics()
assert [x[2] for x in p] == [F1, B1, B2], p
assert p[1][0] == 480 - 20 - 90 and p[2][0] == 20, p                                    # right / left aligned
assert p[1][1] >= p[0][1] + 98 and p[2][1] > p[1][1] + 56 and 'from' in g.texts() and 'and' in g.texts(), (p, g.texts())
assert int(g.L.eval('#decoded')) == 3                      # each picture decoded once
rate(3)
g.draw()
assert front() == 'plain' and int(g.L.eval('live')) == 0   # the next card: the pictures let go
g.tap(400, 30); g.tap_label('Decks')

# more lines than the host's 8 decoded pictures: the ones scrolled away are let go
many = ','.join(png(50 + k, 56) for k in range(12))
back = '\\n'.join(f'\x01{k + 1},56,{50 + k},r' for k in range(12))
g.store['arab_c000.txt'] = f'3\tlong\t{back}\t\t{many}\n'
g.store['arab_info.txt'] = 'name=Quran words 2\ncards=1\nshards=1\nper=100\n'
advance_days(1)                                   # a new day: new cards again
g.restart()
g.tap(*deck_row('Quran words 2'))
g.tap(240, 300)
g.L.execute('images = {}'); g.draw()
first = pics()
assert 8 <= len(first) <= 10 and int(g.L.eval('live')) <= 8, (len(first), g.L.eval('live'))
for _ in range(6):                                # swipe to the end
    g.L.execute("on_input(ctx, {type='pointer', phase='up', gesture='swipe_up', x=240, y=400})")
    g.L.execute('images = {}'); g.draw()
later = pics()
assert later and later[-1][2] == many.split(',')[-1] and int(g.L.eval('live')) <= 8, (len(later), g.L.eval('live'))
g.no_err()

# a reader without picture decoding says so instead
g.L.execute('ctx.image = nil')
g.tap(400, 30); g.tap_label('Decks')
g.store['arab_c000.txt'] = f'4\t\x011,98,120,r\tback\t{F1}\t\n'
g.store['arab_info.txt'] = 'name=Quran words 3\ncards=1\nshards=1\nper=100\n'
g.restart()
g.tap(*deck_row('Quran words 3'))
assert '(a picture this reader cannot show)' in g.texts(), g.texts()
g.L.execute('ctx.image = { decode = function(self, b, o) return { release = function() return true end } end }')
# the lock screen keeps the pictures and draws them
g.tap(400, 30); g.tap_label('Decks')
hold(*deck_row('Quran words 3'))
g.tap_label('Lock screen')
lc = g.store['lock_cards.txt'].split('\n')
assert lc[1] == f'\x011,98,120,r\tback\t{F1}\t', lc
L2.globals().store['lock_cards.txt'] = g.store['lock_cards.txt']
L2.execute('''lock_images = {}
ctx.base64 = { decode = function(self, s) return s end }
ctx.image = { decode = function(self, b, o) return { b = b } end }
rawset(gg, 'image', function(self, im, x, y, o) lock_images[#lock_images + 1] = { b = im.b, x = x, y = y, o = o } end)''')
t3 = list(draw().values())
li = list(L2.eval('lock_images').values())
assert len(li) == 1 and int(li[0].x) == 180 and int(li[0].y) == 140 and str(li[0].b) == F1 and li[0].o is None, li
assert 'back' in t3 and not any('error' in x for x in t3), t3
g.no_err()

# Back: closes a box, leaves a study session for the deck list; on the deck list it is the host's
back = lambda phase: g.L.eval(f"on_input(ctx, {{type='key', key='back', phase='{phase}'}})")
g.tap(*deck_row('Quran words 3'))
assert str(A().screen()) != 'decks'
g.tap(400, 30)                                    # Menu
back('down')
assert back('up') is True and str(A().screen()) != 'decks'
assert back('up') is True and str(A().screen()) == 'decks'
assert back('up') is False, 'Back on the deck list leaves it to the host'
g.no_err()

# ---- reader actions (API 2.39): Add to Anki from the reader's word panel
g.L.execute("""
inbox_recs, acked = {}, 0
ctx.inbox = {
  list = function(self, n) local out = {} for i = 1, math.min(n or 20, #inbox_recs) do out[i] = inbox_recs[i] end return out end,
  ack = function(self, seq) local keep = {} for _, r in ipairs(inbox_recs) do if r.seq > seq then keep[#keep + 1] = r end end inbox_recs = keep; acked = seq; return true end,
  count = function(self) return #inbox_recs end,
}
nseq = 0
function rec(kind, text, headword, definition, context, book)
  nseq = nseq + 1
  inbox_recs[#inbox_recs + 1] = { seq = nseq, action = 'add', kind = kind, text = text, truncated = false, headword = headword,
    definition = definition, context = context, book_id = 'b', book_title = book, lang = 'en', at = 0 }
end
""")
rec = g.L.eval('rec')
rec('word', 'Ephemeral', 'ephemeral', 'adj. lasting a very short time', 'Fame is ephemeral, he said.', 'Dune')
rec('word', 'sietch', '', '', 'They walked back to the sietch at dusk.', 'Dune')
rec('word', 'ephemeral', 'ephemeral', 'adj. lasting a very short time', 'Another ephemeral thing.', 'Dune')
rec('text', 'A whole passage.', '', '', '', 'Dune')
g.restart()
own_lines = [l for l in str(g.store['my_own.txt'] or '').split('\n') if l]
cards = {l.split('\t')[1]: l.split('\t')[2] for l in own_lines}
assert 'ephemeral' in cards and 'sietch' in cards, cards
assert cards['ephemeral'] == r'adj. lasting a very short time\n\nFame is ephemeral, he said.\n(Dune)', cards['ephemeral']
assert cards['sietch'] == r'They walked back to the sietch at dusk.\n(Dune)', cards['sietch']
assert sum(1 for l in own_lines if l.split('\t')[1] == 'ephemeral') == 1, 'a word already in My cards is not added again'
assert int(g.L.globals().acked) == 4 and int(g.L.eval('#inbox_recs')) == 0, 'all acknowledged, the passage skipped'
assert any('2 cards added' in t for t in g.texts()), g.texts()
assert any(str(d.name) == 'My cards' and int(d.cards) >= 2 for d in A().decks().values())
g.no_err()
print('anki: reader actions OK')
print('anki tests passed')
