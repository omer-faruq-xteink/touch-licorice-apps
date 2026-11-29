"""Test of tools/gamekit/highlights.lua under Lua 5.4 (lupa): highlights in the reading apps, kept
per document and appended to Public/MyClippings.txt (Kindle's layout, never shortened).

  python -I tools/gamekit/test_highlights.py
"""
import os
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
L = lua54.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
store, public, notes = {}, {}, {}
public_ok, next_page_exists = true, false
ai_asked = nil
folder = {
  append = function(self, name, data) public[name] = (public[name] or '') .. data; return true end,
  write = function(self, name, data) error('the clippings file must never be rewritten') end,
  remove = function(self, name) error('the clippings file must never be removed') end,
}
clock = { year = 2026, month = 11, day = 28, hour = 14, minute = 16, second = 7, weekday = 5, epoch_sec = 1795875360, valid = true }
E = {
  read = function(n) return store[n] end,
  write = function(n, s) store[n] = s end,
  public = function() if public_ok then return folder end return nil end,
  now = function() return clock end,
  measure = function(f, s) return #s * 10 end,
  note = function(s) notes[#notes + 1] = s end,
  refresh = function() end,
  fit = function(s, f, w) return s end,
  dims = function() return 480, 800 end,
  has_next = function() return next_page_exists end,
  ai_on = function() return true end,
  ask_ai = function(p, mode) ai_asked = p; ai_mode = mode end,
}
''')
HLmod = L.execute(open(os.path.join(HERE, 'highlights.lua'), encoding='utf-8').read())
g = L.globals()
new = lambda: HLmod.new(g.E)

TEXT = 'The quick brown fox jumps over the lazy dog.'


def row(s, wo, y, dk='i1', x=12):
    return {'ln': {'s': s, 'f': 'medium', 'h': 24, 'wo': L.table_from(wo), 'dk': dk}, 'x': x, 'y': y}


def rows(*rs):
    return L.table_from([L.table_from({k: (L.table_from(v) if isinstance(v, dict) else v) for k, v in r.items()}) for r in rs])


PAGE = rows(row('The quick brown fox', [1, 5, 11, 17], 100), row('jumps over the lazy dog.', [21, 27, 32, 36, 41], 124))
def wx(r, word):            # the middle of a word of row r on PAGE (10 px a byte)
    s = r['ln']['s']
    i = s.index(word)
    return r['x'] + i * 10 + len(word) * 5


R1, R2 = PAGE[1], PAGE[2]
pct = L.eval('function(o) return 42 end')
doc = lambda title='Fox', site='ex.com', **kw: L.table_from(dict({'text': TEXT, 'title': title, 'site': site, 'pct': pct, 'kind': 'article'}, **kw))

# ---- clip_format: one highlight, Kindle's layout, appended
H = new()
H.doc('i1', doc())
assert H.hold(wx(R1, 'quick'), 105, PAGE) == 'select'
H.move(wx(R1, 'brown'), 105, PAGE)
assert H.up(wx(R1, 'brown'), 105, PAGE) == 'saved'
ENTRY1 = 'Fox (ex.com)\n- Your Highlight at 42% | Added on Friday, 28 November 2026 14:16:07\n\nquick brown\n==========\n'
assert g.public['MyClippings.txt'] == ENTRY1, repr(g.public['MyClippings.txt'])
assert 'i1\t5\t15\t' in g.store['highlights.txt'] and ('\tquick brown\t' in g.store['highlights.txt']), g.store['highlights.txt']
marks = H.marks(R1)
assert len(marks) == 1 and not marks[1].sel and marks[1].x1 == 12 + 4 * 10 and marks[1].x2 == 12 + 15 * 10, [(m.x1, m.x2) for m in marks.values()]
assert len(H.marks(R2)) == 0

# a second one across the two rows is appended after the first
assert H.hold(wx(R1, 'fox'), 105, PAGE) == 'select'
H.move(wx(R2, 'jumps'), 128, PAGE)
assert H.up(wx(R2, 'jumps'), 128, PAGE) == 'saved'
assert g.public['MyClippings.txt'] == ENTRY1 + ENTRY1.replace('quick brown', 'fox jumps'), g.public['MyClippings.txt']
print('clip_format OK')

# ---- the long-press box on a highlight: Remove (two taps), Ask AI, Close; the file stays
before = g.public['MyClippings.txt']
assert H.hold(wx(R1, 'quick'), 105, PAGE) == 'box' and H.box()
labels = L.eval('function(H) return H.box_labels() end')(H)
assert list(labels.values()) == ['Remove highlight', 'Add note', 'Ask AI: passage only', 'Ask AI: with the article', 'Close'], list(labels.values())
H.box_tap_label('Remove highlight')
assert list(L.eval('function(H) return H.box_labels() end')(H).values())[0] == 'Tap again: remove', 'two taps'
H.box_tap_label('Tap again: remove')
assert not H.box() and len(H.marks(R1)) == 1        # "fox" stays underlined, "quick brown" not
assert g.store['highlights.txt'].count('\n') == 0 and 'fox jumps' in g.store['highlights.txt']
assert g.public['MyClippings.txt'] == before
assert H.hold(wx(R2, 'jumps'), 128, PAGE) == 'box'
H.box_tap_label('Ask AI: passage only')
assert g.ai_asked == 'fox jumps' and g.ai_mode == 'passage' and not H.box(), (g.ai_asked, g.ai_mode)
assert H.hold(wx(R2, 'jumps'), 128, PAGE) == 'box'
H.box_tap_label('Ask AI: with the article')
assert g.ai_mode == 'article', g.ai_mode
print('box OK')

# ---- comment_clip
g.public['MyClippings.txt'] = None
H = new()
CT = 'Nice point about fonts.'
H.doc('c9', L.table_from({'text': CT, 'title': 'Story', 'pct': pct, 'kind': 'comment', 'by': 'pg'}))
CR = rows(row('Nice point about fonts.', [1, 6, 12, 18], 300, dk='c9'))
H.hold(wx(CR[1], 'point'), 305, CR); H.up(wx(CR[1], 'point'), 305, CR)
assert g.public['MyClippings.txt'] == 'Story (Hacker News comments)\n- Your Highlight on a comment by pg | Added on Friday, 28 November 2026 14:16:07\n\npoint\n==========\n', g.public['MyClippings.txt']
print('comment_clip OK')

# ---- relocate: the article's text changed
g.store['highlights.txt'] = 'i2\t5\t15\t0\tquick brown'
H = new()
H.doc('i2', L.table_from({'text': 'XYZThe quick brown fox', 'title': 'T', 'site': 's', 'pct': pct, 'kind': 'article'}))
RR = rows(row('XYZThe quick brown fox', [1, 8, 14, 20], 100, dk='i2'))
m = H.marks(RR[1])
assert len(m) == 1 and m[1].x1 == 12 + 7 * 10 and m[1].x2 == 12 + 18 * 10, [(x.x1, x.x2) for x in m.values()]
H = new()
H.doc('i2', L.table_from({'text': 'Something else entirely', 'title': 'T', 'site': 's', 'pct': pct, 'kind': 'article'}))
RR = rows(row('Something else entirely', [1, 11, 16], 100, dk='i2'))
assert len(H.marks(RR[1])) == 0
print('relocate OK')

# ---- split_word: a word wrap_para cut over two lines
g.store['highlights.txt'] = None
H = new()
H.doc('i3', L.table_from({'text': 'abcdefghijkl rest', 'title': 'T', 'site': 's', 'pct': pct, 'kind': 'article'}))
SP = rows(row('abcdefgh', [1], 100, dk='i3'), row('ijkl rest', [9, 14], 124, dk='i3'))
H.hold(20, 105, SP); H.move(20, 128, SP)
assert H.up(20, 128, SP) == 'saved'
assert ('\tabcdefghijkl\t' in g.store['highlights.txt']), g.store['highlights.txt']
assert len(H.marks(SP[1])) == 1 and len(H.marks(SP[2])) == 1
print('split_word OK')

# ---- across pages: lift on the page's last word, go on, tap the end; or Back
g.store['highlights.txt'] = None
g.public['MyClippings.txt'] = None
LONG = 'one two three four five six'
H = new()
H.doc('i4', L.table_from({'text': LONG, 'title': 'T', 'site': 's', 'pct': pct, 'kind': 'article'}))
P1 = rows(row('one two three', [1, 5, 9], 100, dk='i4'))
P2 = rows(row('four five six', [15, 20, 25], 100, dk='i4'))
g.next_page_exists = True
H.hold(wx(P1[1], 'two'), 105, P1)
assert H.up(wx(P1[1], 'three'), 105, P1) == 'continue' and H.going()
assert 'goes on' in H.banner()
H.next_page(P2)
m = H.marks(P2[1])
assert len(m) == 1 and m[1].sel and m[1].x2 == 12 + 4 * 10, 'the first word of the new page is marked'
assert H.up(wx(P2[1], 'five'), 105, P2) == 'saved' and not H.going()
assert ('\ttwo three four five\t' in g.store['highlights.txt']), g.store['highlights.txt']
# below the last line counts as the last word too; Back (finish) ends on the previous page
H.hold(wx(P1[1], 'one'), 105, P1)
assert H.up(200, 300, P1) == 'continue'
H.next_page(P2)
assert H.finish() == 'saved' and not H.going()
assert '\tone two three\t' in g.store['highlights.txt'], g.store['highlights.txt']
g.next_page_exists = False
print('across pages OK')

# ---- not on text: a picture row or empty space; a drag into the bar clamps
H = new()
H.doc('i1', doc())
assert H.hold(100, 600, PAGE) is False
assert H.hold(wx(R1, 'The'), 105, PAGE) == 'select'
H.move(300, 10, PAGE)                     # into the bar above the text
assert H.up(300, 10, PAGE) == 'saved'
print('clamp OK')

# ---- no_public: no folder -> kept, and said
g.public_ok = False
g.store['highlights.txt'] = None
H = new()
H.doc('i1', doc())
H.hold(wx(R1, 'lazy'), 128, PAGE) if False else H.hold(wx(R2, 'lazy'), 128, PAGE)
H.up(wx(R2, 'lazy'), 128, PAGE)
assert 'lazy' in g.store['highlights.txt']
assert any('could not be written' in str(n) for n in g.notes.values()), list(g.notes.values())
g.public_ok = True
print('no_public OK')
# ---- sending to the service: manual (box button), automatic, offline queue, remote delete
L.execute(r"""
sent, deleted, sync_auto, sync_answer = {}, {}, false, 'ok'
E.sync = {
  name = 'Instapaper',
  auto = function() return sync_auto end,
  send = function(it, done) sent[#sent + 1] = { dk = it.dk, text = it.send_text, pos = it.pos }
    if sync_answer == 'ok' then done(500 + #sent) elseif sync_answer == 'net' then done(nil, 'network_error')
    else done(nil, 'HTTP 403 Non-subscribers are limited to 5 highlights per month') end end,
  delete = function(rid, done) deleted[#deleted + 1] = rid
    if sync_answer == 'net' then done('network_error') else done(nil) end end,
  explain = function(err) return 'Instapaper: ' .. tostring(err) end,
}
""")
g.store['highlights.txt'] = None
H = new()
H.doc('i1', doc(text='the cat and the cat sat'))
CAT = rows(row('the cat and the cat sat', [1, 5, 9, 13, 17, 21], 100))
labels = lambda: list(L.eval('function(H) return H.box_labels() end')(H).values())
# manual: nothing is sent on save; the box offers it, then says it was sent
H.hold(wx(CAT[1], 'and') + 0, 105, CAT); H.up(wx(CAT[1], 'and'), 105, CAT)
assert len(g.sent) == 0
assert H.hold(wx(CAT[1], 'and'), 105, CAT) == 'box'
assert labels() == ['Remove highlight', 'Add note', 'Send to Instapaper', 'Ask AI: passage only', 'Ask AI: with the article', 'Close'], labels()
H.box_tap_label('Send to Instapaper')
assert len(g.sent) == 1 and g.sent[1].text == 'and' and g.sent[1].pos == 0, (len(g.sent),)
assert '\t501' in g.store['highlights.txt'], g.store['highlights.txt']
H.hold(wx(CAT[1], 'and'), 105, CAT)
assert labels()[2] == 'Sent to Instapaper', labels()
H.box_tap_label('Close')
# automatic: sent when saved; "position" counts earlier copies of the same text
g.sync_auto = True
x2 = 12 + 16 * 10 + 15                                   # the second "cat"
H.hold(x2, 105, CAT); H.up(x2, 105, CAT)
assert len(g.sent) == 2 and g.sent[2].text == 'cat' and g.sent[2].pos == 1, (g.sent[2].text, g.sent[2].pos)
# offline: waits, then goes with send_pending
g.sync_answer = 'net'
xs = 12 + 20 * 10 + 15                                   # "sat"
H.hold(xs, 105, CAT); H.up(xs, 105, CAT)
assert g.store['highlights.txt'].split('\n')[-1].split('\t')[5:7] == ['p', '0'], g.store['highlights.txt']
g.sync_answer = 'ok'
H2 = new(); H2.send_pending()
assert g.sent[len(g.sent)].text == 'sat' and '\tp\t' not in g.store['highlights.txt'], g.store['highlights.txt']
# the monthly limit: said, the highlight stays, its box offers sending again
g.sync_answer = 'limit'
H = new(); H.doc('i1', doc(text='the cat and the cat sat'))
xt = 12 + 0 * 10 + 15                                    # "the"
H.hold(xt, 105, CAT); H.up(xt, 105, CAT)
assert any('limited to 5 highlights' in str(n) for n in g.notes.values()), list(g.notes.values())[-3:]
H.hold(xt, 105, CAT)
assert 'Send to Instapaper' in labels(), labels()
H.box_tap_label('Close')
# removing a sent one deletes it at the service; offline that waits too
g.sync_answer = 'net'
H.hold(wx(CAT[1], 'and'), 105, CAT); H.box_tap_label('Remove highlight'); H.box_tap_label('Tap again: remove')
assert list(g.deleted.values()) == ['501'], list(g.deleted.values())
assert '501' in (g.store['hl_delete.txt'] or ''), g.store['hl_delete.txt']
g.sync_answer = 'ok'
new().send_pending()
assert not (g.store['hl_delete.txt'] or '').strip() and list(g.deleted.values()) == ['501', '501']
assert HLmod.json_str('say "hi"\n\\') == '"say \\"hi\\"\\n\\\\"', HLmod.json_str('say "hi"\n\\')
L.execute('E.sync = nil')
print('sync OK')
# ---- notes: the box shows them, the note screen edits them, MyClippings.txt gets note entries
L.execute(r"""
folder.size = function(self, name) if public[name] then return #public[name] end return nil, 'not_found' end
ctx = { input = { edit = function(self, opts) last_edit = opts; return { close = function() end } end, keyboard_h = 300 } }
""")
g.store['highlights.txt'] = None
g.public['MyClippings.txt'] = None
H = new()
H.doc('i1', doc())
H.hold(wx(R1, 'quick'), 105, PAGE); H.move(wx(R1, 'brown'), 105, PAGE); H.up(wx(R1, 'brown'), 105, PAGE)
H.hold(wx(R1, 'quick'), 105, PAGE)
assert labels() == ['Remove highlight', 'Add note', 'Ask AI: passage only', 'Ask AI: with the article', 'Close'], labels()
H.box_tap_label('Add note')
assert H.editing() and not H.box(), 'the note screen is open'
opts = g.last_edit
assert opts.multiline and opts.max_chars == 512 and opts.enter == 'save' and (opts.text or '') == '', opts
r = opts.rect
assert r.x is not None and r.y is not None and r.w > 0 and r.h > 0 and r.y + r.h <= 800 - 300, 'rect as { x, y, w, h } named, above the keyboard'
opts.on_end(None, 'Worth remembering.', 'enter')
assert not H.editing()
NOTE1 = 'Fox (ex.com)\n- Your Note at 42% | Added on Friday, 28 November 2026 14:16:07\n\nWorth remembering.\n==========\n'
assert g.public['MyClippings.txt'] == ENTRY1.replace('14:16:00', '14:16:07') + NOTE1, repr(g.public['MyClippings.txt'])
assert '\tWorth remembering.\t' in g.store['highlights.txt'], g.store['highlights.txt']
# the box shows it; the article marks the highlight's last word
H.hold(wx(R1, 'quick'), 105, PAGE)
assert labels()[1] == 'Edit note', labels()
assert list(H.box_note_lines().values())[0].startswith('Note: Worth'), list(H.box_note_lines().values())
H.box_tap_label('Close')
m = H.marks(R1)
assert len(m) == 1 and m[1].note, 'the noted highlight is marked'
# another highlight comes in between: the changed note is appended alone (Kindle's way: tools pair it
# with its highlight by title and place; the highlight written twice would be imported twice)
H.hold(wx(R2, 'lazy'), 128, PAGE); H.up(wx(R2, 'lazy'), 128, PAGE)
before = g.public['MyClippings.txt']
H.hold(wx(R1, 'quick'), 105, PAGE); H.box_tap_label('Edit note')
assert g.last_edit.text == 'Worth remembering.'
g.last_edit.on_end(None, 'Even better.', 'enter')
added = g.public['MyClippings.txt'][len(before):]
assert added == NOTE1.replace('Worth remembering.', 'Even better.'), repr(added)
# Back on the note screen keeps the note; an empty note removes it and writes nothing
before = g.public['MyClippings.txt']
H.hold(wx(R1, 'quick'), 105, PAGE); H.box_tap_label('Edit note')
g.last_edit.on_end(None, 'discarded', 'back')
assert '\tEven better.\t' in g.store['highlights.txt'] and g.public['MyClippings.txt'] == before
H.hold(wx(R1, 'quick'), 105, PAGE); H.box_tap_label('Edit note')
g.last_edit.on_end(None, '   ', 'enter')
assert '\tEven better.\t' not in g.store['highlights.txt'] and g.public['MyClippings.txt'] == before
assert not H.marks(R1)[1].note
print('notes OK')

# ---- notes and the service: the note goes along; a changed note re-sends (delete, create)
L.execute(r"""
sent, deleted, sync_auto, sync_answer = {}, {}, false, 'ok'
E.sync = {
  name = 'Instapaper', auto = function() return sync_auto end,
  send = function(it, done) sent[#sent + 1] = { text = it.send_text, note = it.note }; done(700 + #sent) end,
  delete = function(rid, done) deleted[#deleted + 1] = rid; done(nil) end,
}
""")
g.store['highlights.txt'] = None
H = new()
H.doc('i1', doc())
H.hold(wx(R2, 'over'), 128, PAGE); H.up(wx(R2, 'over'), 128, PAGE)
H.hold(wx(R2, 'over'), 128, PAGE); H.box_tap_label('Add note'); g.last_edit.on_end(None, 'first', 'enter')
H.hold(wx(R2, 'over'), 128, PAGE); H.box_tap_label('Send to Instapaper')
assert g.sent[1].note == 'first' and g.sent[1].text == 'over', (g.sent[1].note,)
H.hold(wx(R2, 'over'), 128, PAGE)
assert labels()[2] == 'Sent to Instapaper', labels()
H.box_tap_label('Edit note'); g.last_edit.on_end(None, 'second', 'enter')
H.hold(wx(R2, 'over'), 128, PAGE)
assert labels()[2] == 'Send to Instapaper', labels()
H.box_tap_label('Send to Instapaper')
assert list(g.deleted.values()) == ['701'] and g.sent[2].note == 'second', (list(g.deleted.values()),)
# automatic: a changed note goes at once
g.sync_auto = True
H.hold(wx(R2, 'over'), 128, PAGE); H.box_tap_label('Edit note'); g.last_edit.on_end(None, 'third', 'enter')
assert list(g.deleted.values()) == ['701', '702'] and g.sent[3].note == 'third'
L.execute('E.sync = nil')
print('notes and sync OK')

# ---- drawing costs nothing without a mark on the row: no measuring (a dense page measured every
# word of every line on each draw and passed the host's on_draw time limit)
L.execute("measured = 0; real_measure = real_measure or E.measure; E.measure = function(f, s) measured = measured + 1; return real_measure(f, s) end")
g.store['highlights.txt'] = None
H = new()
H.doc('i1', doc())
P2 = rows(row('The quick brown fox', [1, 5, 11, 17], 100), row('jumps over the lazy dog.', [21, 27, 32, 36, 41], 124))
for r in (P2[1], P2[2]):
    assert len(list(H.marks(r).values())) == 0
assert g.measured == 0, ('no highlight: nothing measured', g.measured)
H.hold(wx(P2[2], 'over'), 128, P2); H.up(wx(P2[2], 'over'), 128, P2)    # a highlight on the second row
P2 = rows(row('The quick brown fox', [1, 5, 11, 17], 100), row('jumps over the lazy dog.', [21, 27, 32, 36, 41], 124))
g.measured = 0
assert len(list(H.marks(P2[1]).values())) == 0 and g.measured == 0, ('a row without one: nothing measured', g.measured)
assert len(list(H.marks(P2[2]).values())) == 1 and g.measured > 0
L.execute('E.measure = real_measure')
print('cheap drawing OK')

# a link mark: the app gives the highlights its text with " [URL]" blanked (6 spaces, same offsets),
# and neither MyClippings.txt nor a send gets the gap
g.public['MyClippings.txt'] = ''
HM = new()
MT = 'A new report       is out.'
HM.doc('m1', L.table_from({'text': MT, 'title': 'Links', 'site': 'ex.com', 'pct': pct, 'kind': 'article'}))
MP = rows(row('A new report [URL] is out.', [1, 3, 7, 14, 20, 23], 100, dk='m1'))
mx = lambda word: 12 + 'A new report [URL] is out.'.index(word) * 10 + len(word) * 5
assert HM.hold(mx('new'), 105, MP) == 'select'
assert HM.up(mx('out.'), 105, MP) == 'saved'
assert 'new report is out.' in g.public['MyClippings.txt'] and '[URL]' not in g.public['MyClippings.txt'] and 'report  ' not in g.public['MyClippings.txt'], repr(g.public['MyClippings.txt'])
before_m = g.public['MyClippings.txt']
HM2 = new()
HM2.doc('m2', L.table_from({'text': MT, 'title': 'Links', 'site': 'ex.com', 'pct': pct, 'kind': 'article'}))
MP2 = rows(row('A new report [URL] is out.', [1, 3, 7, 14, 20, 23], 100, dk='m2'))
assert HM2.hold(mx('[URL]'), 105, MP2) == 'select'
r = HM2.up(mx('[URL]'), 105, MP2)
assert r != 'saved' and g.public['MyClippings.txt'] == before_m, ('a mark alone is no highlight', r)
# a highlight made before links (single spaces) still places in the text with a blanked mark, and
# one made with a mark still places in a copy without it
store_before = g.store
HP = new()
HP.doc('p1', L.table_from({'text': 'A new report is out today.', 'title': 'P', 'site': 'ex.com', 'pct': pct, 'kind': 'article'}))
PP = rows(row('A new report is out today.', [1, 3, 7, 14, 17, 21], 100, dk='p1'))
px = lambda word: 12 + 'A new report is out today.'.index(word) * 10 + len(word) * 5
assert HP.hold(px('report'), 105, PP) == 'select' and HP.up(px('out'), 105, PP) == 'saved'
HP.doc('p1', L.table_from({'text': 'A new report       is out today.', 'title': 'P', 'site': 'ex.com', 'pct': pct, 'kind': 'article'}))
PQ = rows(row('A new report [URL] is out today.', [1, 3, 7, 14, 20, 23, 27], 100, dk='p1'))
qx = lambda word: 12 + 'A new report [URL] is out today.'.index(word) * 10 + len(word) * 5
assert HP.hold(qx('is'), 105, PQ) == 'box', 'the old highlight is found across the blanked mark'
HP.box_back() if HP.box() else None
print('link marks OK')
print('highlights tests passed')
