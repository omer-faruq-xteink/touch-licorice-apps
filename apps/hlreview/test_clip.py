"""Tests of apps/hlreview/src/clip.lua under Lua 5.4 (lupa): reading MyClippings.txt (the reading
apps' archive, Kindle's layout), notes paired with their highlights, the index in files, and the
review schedule.

  python -I apps/hlreview/test_clip.py
"""
import os
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
L = lua54.LuaRuntime(unpack_returned_tuples=True)
C = L.execute(open(os.path.join(HERE, 'src', 'clip.lua'), encoding='utf-8').read())


def entry(head, meta, text):
    return f'{head}\n- {meta} | Added on Friday, 28 November 2026 14:16:07\n\n{text}\n==========\n'


SAMPLE = (entry('Fox (ex.com)', 'Your Highlight at 42%', 'The quick brown fox')
          + entry('Story (Hacker News comments)', 'Your Highlight on a comment by alice', 'good point')
          + entry('Story (AI answer)', 'Your Highlight on an AI answer', 'three clear points')
          + entry('Fox (ex.com)', 'Your Note at 42%', 'my note'))


def lst(t):
    return [t[i] for i in range(1, len(t) + 1)]


# ---- parse_basic
es, used = C.parse(SAMPLE)
es = lst(es)
assert len(es) == 4 and used == len(SAMPLE.encode()), (len(es), used)
assert [e.title for e in es] == ['Fox', 'Story', 'Story', 'Fox']
assert [e.source for e in es] == ['ex.com', 'Hacker News comments', 'AI answer', 'ex.com']
assert [e.place for e in es] == ['at 42%', 'on a comment by alice', 'on an AI answer', 'at 42%']
assert [e.kind for e in es] == ['Highlight', 'Highlight', 'Highlight', 'Note']
assert es[0].text == 'The quick brown fox' and es[0].added == 'Friday, 28 November 2026 14:16:07'
assert es[0].head == 'Fox (ex.com)'

# ---- partial_tail: an entry still being written is left for later
tail = SAMPLE + 'Half (ex.com)\n- Your Highlight at 3% | Added on Friday, 28 November 2026 14:20:00\n\nnot yet'
es2, used2 = C.parse(tail)
assert len(lst(es2)) == 4 and used2 == len(SAMPLE.encode()), (len(lst(es2)), used2)

# ---- note_pairing
ix = C.new()
two = (entry('Fox (ex.com)', 'Your Highlight at 42%', 'A text') + entry('Fox (ex.com)', 'Your Highlight at 50%', 'B text')
       + entry('Fox (ex.com)', 'Your Note at 42%', 'first note'))
added = C.merge(ix, C.parse(two)[0], 100)
assert added == 2, added
ida, idb = C.id('Fox (ex.com)', 'A text'), C.id('Fox (ex.com)', 'B text')
assert ix.byid[ida].note == 'first note' and ix.byid[idb].note in (None, ''), (ix.byid[ida].note, ix.byid[idb].note)
C.merge(ix, C.parse(entry('Fox (ex.com)', 'Your Note at 42%', 'second note'))[0], 101)
assert ix.byid[ida].note == 'second note', ix.byid[ida].note
assert len(C.id('x', 'y')) == 8 and C.id('x', 'y') != C.id('x', 'z')

# ---- merge_idempotent
ix = C.new()
assert C.merge(ix, C.parse(SAMPLE)[0], 100) == 3
assert C.merge(ix, C.parse(SAMPLE)[0], 100) == 0
assert C.merge(ix, C.parse(entry('Other (ex.com)', 'Your Highlight at 1%', 'The quick brown fox'))[0], 100) == 1
it = ix.byid[C.id('Fox (ex.com)', 'The quick brown fox')]
assert it.state == 'new' and it.step == 0 and it.due == 100 and it.born == 100 and it.title == 'Fox', (it.state, it.step)

# ---- roundtrip: 250 items in a schedule file and text shards of 100
ix = C.new()
big = ''.join(entry(f'Doc {i} (src)', f'Your Highlight at {i % 100}%', f'Text {i}\twith a tab\\and a backslash') for i in range(250))
big += entry('Doc 7 (src)', 'Your Note at 7%', 'line one\nline two')
assert C.merge(ix, C.parse(big)[0], 200) == 250
files = C.encode(ix)
names = sorted(str(k) for k in files.keys())
assert names == ['heads.txt', 'sched.txt', 't1.txt', 't2.txt', 't3.txt'], names
store = {str(k): str(files[k]) for k in files.keys()}
ix2 = C.decode(L.table_from(store))
read = lambda name: store.get(str(name))
for i in (0, 7, 149, 249):
    iid = C.id(f'Doc {i} (src)', f'Text {i}\twith a tab\\and a backslash')
    t, n, _added = C.text(ix2, iid, read)
    assert t == f'Text {i}\twith a tab\\and a backslash', t
    assert (n or '') == ('line one\nline two' if i == 7 else ''), n
    assert ix2.byid[iid].title == f'Doc {i}' and ix2.byid[iid].source == 'src'
print('clip: parsing and the index OK')

# ---- ladder: 1, 3, 7, 21, 60, 180 days; forgot / important back to a day; done retires
it = L.table_from({'state': 'new', 'step': 0, 'due': 100})
today = 100
for want_step, gap in ((1, 1), (2, 3), (3, 7), (4, 21), (5, 60), (6, 180), (6, 180)):
    C.grade(it, 'remembered', today)
    assert it.step == want_step and it.due == today + gap and it.state == 'seen', (want_step, it.step, it.due - today)
    today = it.due
C.grade(it, 'forgot', today)
assert it.step == 1 and it.due == today + 1
C.grade(it, 'ok', today)
assert it.step == 2 and it.due == today + 3
C.grade(it, 'important', today)
assert it.step == 1 and it.due == today + 1
C.grade(it, 'done', today)
assert it.state == 'done'


# ---- daily_order: due ones most overdue first, then new ones newest first (later in the file first)
def item(iid, **kw):
    d = {'id': iid, 'title': 'T', 'source': 's', 'place': 'at 1%', 'added': '', 'state': 'new', 'step': 0, 'due': 0, 'born': 0}
    d.update(kw)
    return d


def index(*items):
    ix = C.new()
    for k, d in enumerate(items, 1):
        t = L.table_from(d)
        t.seq = k
        ix['items'][k] = t
        ix.byid[d['id']] = t
    return ix


ix = index(item('n10', born=10, due=10), item('d98', state='seen', step=2, due=98), item('n11', born=11, due=11),
           item('n12a', born=12, due=12), item('d95', state='seen', step=1, due=95), item('n12b', born=12, due=12),
           item('d100', state='seen', step=3, due=100), item('later', state='seen', step=3, due=104),
           item('gone', state='done', due=50))
assert lst(C.daily(ix, 100, 5)) == ['d95', 'd98', 'd100', 'n12b', 'n12a'], lst(C.daily(ix, 100, 5))
assert lst(C.daily(ix, 100, 3)) == ['d95', 'd98', 'd100']

# ---- day_change: local day numbers
b = 86400 * 20000
assert C.day(b - 60, 0) == 19999 and C.day(b + 60, 0) == 20000
assert C.day(b - 10800 - 60, 10800) == 19999 and C.day(b - 10800 + 60, 10800) == 20000

# ---- utf8_cloze: two or three words hidden, never a broken character, given back in order
tr = 'Yabancılara tanınan ekonomik ayrıcalıklar kaldırıldı ve üretim araçları millîleştirildi.'
masked, hidden = C.cloze(tr)
hidden = lst(hidden)
assert isinstance(masked, str) and masked.count('______') == len(hidden) and len(hidden) in (2, 3), (masked, hidden)
back = masked
for w in hidden:
    back = back.replace('______', w, 1)
assert back == tr, back
long = ' '.join(['Everything about the important question of memory and recall appears here again'] * 3)
assert len(lst(C.cloze(long)[1])) == 3

# ---- cloze_short: a passage of fewer than 5 words is shown whole
m2, h2 = C.cloze('Hello there world')
assert m2 == 'Hello there world' and len(lst(h2)) == 0

# ---- outside_rule: seen ones not today, then new ones not today, then today's; never empty
ix = index(item('s1', state='seen', step=1, due=103), item('s2', state='seen', step=2, due=105), item('n1'), item('n2'),
           item('t1', state='seen', due=100), item('x', state='done'))
today_ids = L.table_from(['t1'])
got = lst(C.outside(ix, today_ids, 3, 100))
assert sorted(got[:2]) == ['s1', 's2'] and got[2] in ('n1', 'n2'), got
ix = index(item('n1'), item('n2'), item('t1'))
got = lst(C.outside(ix, today_ids, 5, 100))
assert sorted(got[:2]) == ['n1', 'n2'] and got[2] == 't1' and len(got) == 3, got
ix = index(item('t1'), item('x', state='done'))
assert lst(C.outside(ix, today_ids, 5, 100)) == ['t1']
assert lst(C.outside(ix, today_ids, 5, 100)) == lst(C.outside(ix, today_ids, 5, 100))      # the same all day
print('clip: scheduling OK')

# ---- review fixes: sched.txt stays small at 2000 highlights (titles and dates live elsewhere);
# encode keeps the texts until the files are known to be written (C.committed)
ix = C.new()
heads = [f'An article with a rather long title about reading number {i % 300} (www.some-site-{i % 300}.example.com)' for i in range(2000)]
big = ''.join(f'{heads[i]}\n- Your Highlight at {i % 100}% | Added on Saturday, 29 November 2025 10:00:00\n\nText {i} ' + 'w' * 200 + '\n==========\n'
              for i in range(2000))
assert C.merge(ix, C.parse(big)[0], 300) == 2000
files = C.encode(ix)
assert len(str(files['sched.txt']).encode()) < 160000, len(str(files['sched.txt']).encode())
assert all(len(str(files[k]).encode()) <= 262144 for k in files.keys()), [(str(k), len(str(files[k]))) for k in files.keys()]
first = ix['items'][1]
assert first.text is not None and first.dirty, 'encode alone keeps the text: the write may still fail'
C.committed(ix)
assert first.text is None and not first.dirty
store = {str(k): str(files[k]) for k in files.keys()}
ix2 = C.decode(L.table_from(store))
it2 = ix2['items'][2000]
assert it2.title.startswith('An article with a rather long title') and it2.source.endswith('.example.com'), (it2.title, it2.source)
t, n, added = C.text(ix2, it2.id, lambda name: store.get(str(name)))
assert t.startswith('Text 1999 ') and added.startswith('Saturday') and it2.added == added, (t[:20], added)
print('clip: review fixes OK')

# ---- the device's Lua has 32-bit integers (and single-precision floats): no integer literal past
# 2147483647 in the app's code (it would become a float, and a bitwise operation on it fails)
import re
for name in ('src/clip.lua', 'src/main.lua', 'src/lock/lock.lua'):
    code = re.sub(r'--[^\n]*', '', open(os.path.join(HERE, name), encoding='utf-8').read())
    code = re.sub(r"'(?:\\.|[^'\\])*'", "''", code)
    for lit in re.findall(r'\b(0[xX][0-9a-fA-F]+|\d+)\b', code):
        v = int(lit, 16) if lit.lower().startswith('0x') else int(lit)
        assert v <= 2147483647, (name, lit)
assert C.id('Fox (ex.com)', 'The quick brown fox') == C.id('Fox (ex.com)', 'The quick brown fox')
assert len({C.id(f'Doc {i} (src)', f'Text {i}') for i in range(3000)}) == 3000          # no collisions here
print('clip: 32-bit safe OK')
