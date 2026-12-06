"""Offline test of Last Seen in the gamekit harness (a stand-in for the package's data section):
the app opens every case; plays one by taps (place, move, remove, cross, undo, rings for two in a
line), Accuse with people missing, wrong, then right; crosses out clues and turns their pages;
the Menu (next / previous case, level, start over, rules, show the answer after asking); keeps
its place, progress per case and the solved count across a restart; leaves Back on its main
screen to the host on the up event; stays under the draw-command limit; and, with fonts wider
than the harness's (as in Studio and on the reader), draws no text past the screen's edges.

  python -I apps/lastseen/test_lastseen.py
"""
import importlib.util, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

# the device runs Lua 5.5: the bundle must compile there (loop variables are const; Studio's checker
# caught `for v in s:gmatch(...) do v = tonumber(v)` on 2026-12-06, which Lua 5.4 lets through)
import subprocess, lupa.lua55 as _l55  # noqa: E402
subprocess.run([sys.executable, '-I', os.path.join(HERE, 'bundle.py')], check=True, capture_output=True)
_err = _l55.LuaRuntime().eval('function(s) local _f, e = load(s, "@index.lua"); return e end')(
    open(os.path.join(HERE, 'index.lua'), encoding='utf-8').read())
assert _err is None, _err

spec = importlib.util.spec_from_file_location('make_bank', os.path.join(HERE, 'make_bank.py'))
mb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mb)
themes = mb.load_themes()
DATA = os.path.join(HERE, 'data')
banks = []
for lv in mb.LEVELS:
    lines = open(os.path.join(DATA, lv.name + '.txt'), encoding='ascii').read().split('\n')[:-1]
    banks.append((lv.name, lv.n, lines))
TSV = ''.join(f'{name}.txt\t{len(lines)}\t{len(lines[0]) + 1}\t{name}\\n' for name, n, lines in reversed(banks))

PACKAGE = f'''
local function text_reader(s)
  local pos = 1
  return {{ read_line = function(self) if pos > #s then return nil end local e = s:find('\\n', pos, true) or #s + 1
            local l = s:sub(pos, e - 1); pos = e + 1; return l end, close = function(self) end }}
end
ctx.package = {{ open_text = function(self, name, opts)
  if name == 'banks.tsv' then return text_reader("{TSV}") end
  local f = io.open([[{DATA.replace(os.sep, '/')}/]] .. name, 'rb')
  if not f then return nil end
  return {{ read_line = function(self) return f:read('l') end, seek = function(self, p) f:seek('set', p); return true end,
            close = function(self) f:close() end }}
end }}
'''

# wider fonts than the harness's 10 px a character, and a canvas that keeps each text's width
WIDE = PACKAGE + r'''
local function M(t)
  local out = {}
  for k, f in pairs(t) do
    if type(f) == 'function' then out[k] = function(self, ...) return f(...) end else out[k] = f end
  end
  return out
end
local function font(px, lh) local f = M({ measure = function(s) return (utf8.len(s) or #s) * px end }); f.line_height = lh; return f end
ctx.fonts = { small = font(12, 21), medium = font(14, 26), large = font(17, 32) }
widths = {}
local base = gg
gg = setmetatable({}, { __index = function(_, k)
  local f = getmetatable(base).__index(base, k)
  return function(_, ...)
    f(base, ...)
    if k == 'text' then
      local x, y, s, o = ...
      local fo = (type(o) == 'table' and o.font) or ctx.fonts.medium
      widths[#widths + 1] = { s = s, x = x, y = y, h = fo.line_height, w = fo:measure(s) + ((type(o) == 'table' and o.bold) and 1 or 0) }
    end
  end
end })
'''

g = Game(HERE, stubs=PACKAGE)
A = lambda: g.api
back = lambda phase: g.L.eval(f"on_input(ctx, {{type='key', key='back', phase='{phase}'}})")

# the first run explains the rules
assert 'How to play' in g.texts(), g.texts()
g.tap_label('Close')
assert [str(b.name) for b in A().banks().values()] == ['easy', 'medium', 'hard']
g.no_err()

# every case of every bank opens, with the generator's answer and every clue in words
for bi, (name, n, lines) in enumerate(banks):
    b = A().banks()[bi + 1]
    for i, line in enumerate(lines):
        A().open_case(b, i + 1)
        pz = A().pz()
        case, clues = mb.decode(line, themes)
        assert int(pz.n) == n and len(pz.clues) == len(clues), (name, i)
        assert [int(pz.sol[p + 1]) - 1 for p in range(n)] == case.pos, (name, i)
        assert g.commands() < 1024, (name, i, g.commands())
g.no_err()
print('every case opens, under 1024 draw commands')

# easy no. 1
b_easy = A().banks()[1]
A().open_case(b_easy, 1)
name, n, lines = banks[0]
case, clues = mb.decode(lines[0], themes)
pz = A().pz()
texts = g.texts()
assert str(pz.theme.title) in texts, texts
assert any('alone with the victim' in t for t in texts), texts
assert '1.' in texts or any(t.startswith('1.') for t in texts), texts


def pos(p):
    v = A().pos()[p]
    return None if v is None else int(v)


def crossed(cell):
    return bool(A().cross()[cell])


def tap_cell(cell):
    x, y = A().cell_xy(cell)
    g.tap(int(x), int(y))


def choose(k):                      # 1..n a person, n + 1 the cross
    x, y = A().pick_xy(k)
    g.tap(int(x), int(y))
    assert int(A().chosen()) == k, (k, A().chosen())


free = [i + 1 for i in range(n * n) if not mb.FURN_BLOCK[case.furn[i]]]
blocking = [i + 1 for i in range(n * n) if mb.FURN_BLOCK[case.furn[i]]]

# place A, move A, remove A
choose(1)
c1, c2 = free[0], free[-1]
tap_cell(c1)
assert pos(1) == c1
tap_cell(c2)
assert pos(1) == c2, 'moved'
tap_cell(c2)
assert pos(1) is None, 'removed'
g.tap_label('Undo')
assert pos(1) == c2
g.tap_label('Undo')
assert pos(1) == c1
g.tap_label('Undo'); g.tap_label('Undo')
assert pos(1) is None
g.tap_label('Undo')
assert 'Nothing to undo' in str(A().msg())

# crosses: on, off, and a person placed on a cross takes its place
choose(n + 1)
tap_cell(c1)
assert crossed(c1)
tap_cell(c1)
assert not crossed(c1)
tap_cell(c1)
choose(1)
tap_cell(c1)
assert pos(1) == c1 and not crossed(c1)
g.tap_label('Undo')
assert pos(1) is None and crossed(c1)
choose(n + 1); tap_cell(c1)
assert not crossed(c1)

# two in one row are ringed, and so is someone on blocking furniture
same_row = [c for c in free if (c - 1) // n == (c1 - 1) // n and c != c1]
if same_row:
    choose(1); tap_cell(c1)
    choose(2)
    before = len(g.circles())
    tap_cell(same_row[0])
    assert 'row' in str(A().msg()), A().msg()
    assert len(g.circles()) >= before + 3, 'B drawn and both ringed'
    g.tap_label('Undo'); g.tap_label('Undo')
if blocking:
    choose(1); tap_cell(blocking[0])
    assert 'stand' in str(A().msg()), A().msg()
    g.tap_label('Undo')
assert all(pos(p) is None for p in range(1, n + 1))

# Accuse: people missing, then wrong, then right
g.tap_label('Accuse')
assert 'Place everyone' in str(A().msg()), A().msg()
sol = [p + 1 for p in case.pos]
wrong = list(sol)
wrong[0], wrong[1] = sol[1], sol[0]             # A and B swapped
for p in range(n):
    choose(p + 1)
    tap_cell(wrong[p])
g.tap_label('Accuse')
assert str(A().msg()) == 'Not yet: 2 people are in the wrong place.', A().msg()
assert not A().solved()
choose(1); tap_cell(sol[0])
choose(2); tap_cell(sol[1])
assert [pos(p) for p in range(1, n + 1)] == sol
g.tap_label('Accuse')
assert A().solved() and str(A().msg()).startswith('Case closed: '), A().msg()
assert 'alone with the victim in the ' in str(A().msg())
assert 'Case closed' in g.texts()                     # the box
assert A().done()['easy'][1]
g.tap_label('Close')
g.no_err()
# a closed case keeps its board
choose(1); tap_cell(free[0])
assert pos(1) == sol[0] and 'closed' in str(A().msg()).lower()
print('easy no. 1 closed by taps')

# clues: cross one out and back
pages = A().clue_pages()
first = pages[1].lines[1]
assert int(first.clue) == 1
g.tap(100, int(first.y) + 5)
assert A().struck()[1]
assert len([t for t in g.texts()]) > 0
g.tap(100, int(first.y) + 5)
assert not A().struck()[1]

# the Accuse button reads Next on a closed case
g.tap_label('Next')
assert int(A().idx()) == 2 and not A().solved()

# Menu: previous, next, start over, rules, show the answer, level
g.tap_label('Menu')
assert 'Previous' in g.texts() and 'Show answer' in g.texts()
g.tap_label('Previous')
assert int(A().idx()) == 1 and A().solved(), 'the closed case comes back closed'
g.tap_label('Menu'); g.tap_label('Next case')
assert int(A().idx()) == 2
choose(1); tap_cell(free[0])
g.tap_label('Menu'); g.tap_label('Start over')
assert pos(1) is None
g.tap_label('Menu'); g.tap_label('Rules')
assert 'How to play' in g.texts()
assert g.commands() < 1024
g.tap_label('Close')
g.tap_label('Menu'); g.tap_label('Show answer')
assert 'Show the answer?' in g.texts(), g.texts()
g.tap_label('Cancel')
assert not A().revealed()
g.tap_label('Menu'); g.tap_label('Show answer'); g.tap_label('Show')
case2, _ = mb.decode(lines[1], themes)
assert A().revealed() and [pos(p) for p in range(1, n + 1)] == [p + 1 for p in case2.pos]
assert not A().done()['easy'][2], 'a shown answer does not count'
assert str(A().msg()).startswith('The answer: ')
g.no_err()

# progress per case, the place and the solved count across a restart
g.tap_label('Menu'); g.tap_label('Next case')
assert int(A().idx()) == 3
case3, _ = mb.decode(lines[2], themes)
free3 = [i + 1 for i in range(n * n) if not mb.FURN_BLOCK[case3.furn[i]]]
choose(2); tap_cell(free3[3])
choose(n + 1); tap_cell(free3[5])
g.tap(100, int(A().clue_pages()[1].lines[1].y) + 5)
assert A().struck()[1]
g.restart()
assert int(A().idx()) == 3 and pos(2) == free3[3] and crossed(free3[5]) and A().struck()[1]
assert A().done()['easy'][1]
assert any('Solved 1' in t for t in g.texts()), g.texts()
g.tap_label('Menu'); g.tap_label('Previous')
assert A().revealed(), 'case 2 kept its shown answer'
g.tap_label('Menu'); g.tap_label('Next case')
assert pos(2) == free3[3], 'case 3 kept its progress'
print('progress kept across a restart and between cases')

# Back: closes a box and the furniture key; on the board it is left to the host, on the up event
g.tap_label('Menu')
back('down')
assert back('up') is True and 'Previous' not in g.texts()
g.tap_label('Menu'); g.tap_label('Furniture')
assert A().legend() and 'wine rack' in g.texts() and 'nobody stands here' in g.texts()
assert g.commands() < 1024
back('down')
assert back('up') is True and not A().legend()
g.tap_label('Menu'); g.tap_label('Furniture')
g.tap(240, 400)
assert not A().legend()
assert back('down') is not False
assert back('up') is False, 'Back on the board leaves it to the host'

# Medium and Hard: the levels, clue pages and the draw-command limit with a full board
g.tap_label('Menu'); g.tap_label('Hard')
assert str(A().bank().name) == 'hard'
name, n, lines = banks[2]
paged = None
for i in range(1, len(lines) + 1):
    A().open_case(A().banks()[3], i)
    if len(A().clue_pages()) > 1:
        paged = i
        break
assert paged, 'some hard case has more clues than fit'
pages = A().clue_pages()
assert all(p.more for p in pages.values())
p1 = [int(l.clue) for l in pages[1].lines.values()]
g.tap(100, int(A().more_y()) + 5)
assert int(A().page()) == 2
p2 = [int(l.clue) for l in A().clue_pages()[2].lines.values()]
assert p2 and min(p2) > max(p1), (p1, p2)
seen = [t for t in g.texts() if t.startswith(str(min(p2)) + '.')]
assert seen, g.texts()
for _ in range(len(pages)):
    g.tap(100, int(A().more_y()) + 5)
assert int(A().page()) in range(1, len(pages) + 1)
print('hard no.', paged, 'has', len(pages), 'pages of clues')

case, _ = mb.decode(lines[paged - 1], themes)
for p in range(n):                              # everyone placed in one row (all ringed) and crosses
    choose(p + 1); tap_cell(p + 1)
choose(n + 1)
for cell in range(n + 1, n * n + 1):
    tap_cell(cell)
assert g.commands() < 1024, g.commands()
g.tap_label('Menu')
assert g.commands() < 1024, g.commands()
back('down'); back('up')
g.no_err()

# side buttons turn the clue pages
pg = int(A().page())
g.key('down')
assert int(A().page()) == pg % len(pages) + 1
print('the draw-command limit kept with a full hard board')

# wider fonts: no text past the screen, on every level's board, its clue pages and the boxes
w = Game(HERE, stubs=WIDE)
W = lambda: w.api


def check_widths(where):
    w.draw()
    for t in w.g.widths.values():
        assert int(t.x) >= 0 and int(t.x) + int(t.w) <= 480, (where, str(t.s), int(t.x), int(t.w))
        assert int(t.y) >= 0 and int(t.y) + int(t.h) <= 800, (where, str(t.s), int(t.y))
    w.L.execute('widths = {}')


check_widths('rules')
w.tap_label('Close')
for bi in range(3):
    b = W().banks()[bi + 1]
    for i in range(1, int(b.count) + 1, 9):
        W().open_case(b, i)
        for k in range(len(W().clue_pages())):
            check_widths((str(b.name), i, 'page', k + 1))
            if len(W().clue_pages()) > 1:
                w.tap(100, int(W().more_y()) + 5)
w.tap_label('Menu')
check_widths('menu')
w.tap_label('Show answer')
check_widths('show the answer?')
w.tap_label('Show')
check_widths('answer shown')
w.tap_label('Menu'); w.tap_label('Furniture')
check_widths('furniture')
w.no_err()
print('no text past the screen with wider fonts')
print('all good')
