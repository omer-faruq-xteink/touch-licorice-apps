"""Offline test of the Calculator's display setting and its paper layout (modes/paper.lua) in the
gamekit harness: off by default and never loaded then (Basic and Sci load no modes/* file at
all); "Display: one line" / "Display: on paper" in Modes, kept in calc.txt; after = a fraction
is stacked, powers are raised, roots get a bar, abs bars, sum / integ / d/dx are drawn with
lines; too wide or too tall falls back to one line; while typing nothing changes; History rows
use it too; every screen stays under the reader's 1024 draw commands.

  python -I apps/calculator/test_paper.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

# a gg that also records lines
LINES = r'''
local base = gg
lines = {}
gg = setmetatable({}, { __index = function(_, k) return function(_, ...)
  if k == 'line' then local x1, y1, x2, y2, o = ...; lines[#lines + 1] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2, w = type(o) == 'table' and o.line_width or 1 } end
  return base[k](base, ...)
end end })
'''
g = Game(HERE, stubs=LINES)
g.L.execute(f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path")
A = lambda: g.api
MODS = g.L.eval("function() local n = {} for k in pairs(package.loaded) do if tostring(k):find('^modes%.') then n[#n + 1] = k end end table.sort(n) return table.concat(n, ' ') end")


def keys(*labels):
    for l in labels:
        g.tap_label(l)


def menu():
    g.tap(480 - 60, 30)


def calc_mode(name):
    menu()
    g.tap_label(name)


def area(top=78, bottom=150):
    """texts and lines drawn in the expression's area above the result"""
    g.L.execute('lines = {}')
    texts = [(str(d.s), int(d.x), int(d.y)) for d in g.draw() if top <= int(d.y) < bottom]
    lines = [(int(l.x1), int(l.y1), int(l.x2), int(l.y2)) for l in g.g.lines.values()
             if top <= min(int(l.y1), int(l.y2)) and max(int(l.y1), int(l.y2)) < bottom]
    return texts, lines


def at(texts, s):
    found = [t for t in texts if t[0] == s]
    assert found, (s, texts)
    return found[0]


def under_limit():
    n = g.commands()
    assert n < 1024, n
    return n


# off by default: Basic and Sci with = load no modes/* file at all
keys('C', '1', '÷', '3', '=')
assert str(A().result()) == '0.3333333333333333'
calc_mode('Sci')
keys('C', '2', 'x^y', '3', '=', 'C', 'sqrt', '2', '=')
assert MODS() == '', MODS()
texts, _ = area()
assert any(t[0] == 'sqrt(2' for t in texts), texts           # one line, as before

# the setting in Modes, kept in calc.txt
menu()
assert 'Display: one line' in g.texts()
g.tap_label('Display: one line')
assert A().paper() and 'display=paper' in g.store['calc.txt']
assert MODS() == ''                                         # loaded only for an expression after =
g.restart()
assert A().paper()
menu()
assert 'Display: on paper' in g.texts()
keys('Cancel')
calc_mode('Basic')

# while typing nothing changes
keys('C', '1', '÷', '3')
texts, _ = area()
assert any(t[0] == '1 ÷ 3' for t in texts), texts
assert MODS() == ''
# after =: a stacked fraction, two pieces with a line between
keys('=')
texts, lines = area()
assert MODS() == 'modes.paper', MODS()                       # paper.lua alone (no ui, no fexpr)
one, three = at(texts, '1'), at(texts, '3')
assert one[2] < three[2] and abs(one[1] - three[1]) < 10, (one, three)
assert any(y1 == y2 and one[2] < y1 < three[2] and x1 <= one[1] and x2 >= one[1] + 10 for x1, y1, x2, y2 in lines), lines
assert '= 0.3333333333333333' in g.texts()
under_limit()
# no brackets around a whole numerator or denominator: (1 + 2) ÷ (3 + 4)
calc_mode('Sci')
keys('C', '(', '1', '+', '2', ')', '÷', '(', '3', '+', '4', '=')
texts, lines = area()
assert '(' not in ' '.join(t[0] for t in texts) and at(texts, '1')[2] < at(texts, '3')[2], texts
assert str(A().result()) == '0.4285714285714286'

# powers raised: 2^10 and 3²
keys('C', '2', 'x^y', '1', '0', '=')
texts, _ = area()
two, ten = at(texts, '2'), at(texts, '10')
assert ten[2] < two[2] and ten[1] > two[1], (two, ten)
keys('C', '3', 'x²', '=')
texts, _ = area()
three, sq = at(texts, '3'), at(texts, '2')
assert sq[2] < three[2] and sq[1] > three[1], (three, sq)
# a root with a bar over it
keys('C', 'sqrt', '2', '+', '7', '=')
texts, lines = area()
seven = at(texts, '7')
assert any(y1 == y2 and y1 < seven[2] and x1 <= seven[1] and x2 >= seven[1] + 10 for x1, y1, x2, y2 in lines), lines
assert any(x1 != x2 and y1 != y2 for x1, y1, x2, y2 in lines)       # the slanted stroke
# abs as |x|: two upright lines
keys('2nd', 'abs', '-', '5', '=', '2nd', '2nd')
texts, lines = area()
assert len([1 for x1, y1, x2, y2 in lines if x1 == x2]) >= 2, lines
assert str(A().result()) == '5'

# sum with its limits, drawn with lines (page 3)
keys('2nd', '2nd')
keys('C', 'sum(', 'X', 'x²', ',', '1', ',', '1', '0', '=')
assert str(A().result()) == '385'
texts, lines = area()
upper, lower = at(texts, '10'), [t for t in texts if t[0].startswith('X=')]
assert lower and upper[2] < lower[0][2], (upper, lower)
assert len(lines) >= 4, lines
# the bars of the sign stay clear of the limits (seen in Studio: the top bar underlined the "10" and
# the bottom one ran into "X=1"), and the lines are as heavy as the text (2 px)
small_h = int(g.g.ctx.fonts.small.line_height)
flat = sorted(y1 for x1, y1, x2, y2 in lines if y1 == y2)
assert flat and flat[0] >= upper[2] + small_h, (flat, upper, small_h)
assert flat[-1] < lower[0][2], (flat, lower)
in_area = [int(l.w) for l in g.g.lines.values() if 78 <= min(int(l.y1), int(l.y2)) and max(int(l.y1), int(l.y2)) < 150]
assert in_area and all(w >= 2 for w in in_area), in_area
# integ: lines and dX; d/dx as a small fraction
keys('C', 'integ(', 'X', ',', '0', ',', '1', '=')
texts, lines = area()
assert any('dX' in t[0] for t in texts) and len(lines) >= 3, (texts, lines)
keys('C', 'd/dx(', 'X', 'x²', ',', '3', '=')
texts, lines = area()
d, dx = at(texts, 'd'), at(texts, 'dX')
assert d[2] < dx[2], (d, dx)
under_limit()

# too wide: one line
keys('C', *'1234567890123456', '+', *'1234567890123456', '+', *'1234567890123456', '=')
texts, _ = area()
assert any(' + ' in t[0] for t in texts), texts
# too tall: fractions three deep, one line
keys('C', '1', '÷', '(', '2', '÷', '(', '3', '÷', '(', '4', '÷', '5', '=')
texts, _ = area()
assert any('÷' in t[0] for t in texts), texts
assert str(A().result()) == '1.875', A().result()

# History rows use it too (small font), and stay under the limit
keys('C', '1', '÷', '7', '=')
menu()
g.tap_label('History')
texts, lines = area(66, 146)                               # the first row
one, seven = at(texts, '1'), at(texts, '7')
assert one[2] < seven[2] and lines, (texts, lines)
assert MODS() == 'modes.fexpr modes.history modes.paper modes.ui', MODS()
under_limit()
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")

# a long expression with everything in it stays under the limit
keys('C', 'sum(', 'sqrt', 'X', ')', '÷', 'X', 'x^y', '2', ',', '1', ',', '9', ')', '+',
     'integ(', 'X', 'x²', ',', '0', ',', '1', ')', '=')
under_limit()
g.no_err()

# off again: one line after =
menu()
g.tap_label('Display: on paper')
assert not A().paper()
keys('C', '1', '÷', '3', '=')
texts, _ = area()
assert any(t[0] == '1 ÷ 3' for t in texts), texts
print('paper tests passed')
