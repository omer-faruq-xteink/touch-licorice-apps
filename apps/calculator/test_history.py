"""Offline test of the Calculator's History (modes/history.lua) in the gamekit harness: 100
entries kept with their tokens (a third field in calc.txt; old lines without it still load),
newest first, Prev / Next, Use result, Edit expression, Clear (asked once more), kept across a
restart, opened from Modes and by a long press on the two result lines; one frame per tap.

  python -I apps/calculator/test_history.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

g = Game(HERE)
g.L.execute(f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path")
A = lambda: g.api


def keys(*labels):
    for l in labels:
        g.tap_label(l)


def hist():
    return [(str(e[1]), str(e[2])) for e in A().history().values()]


def loaded(name):
    return g.L.eval(f"package.loaded['modes.{name}'] ~= nil")


def open_history():
    g.tap(480 - 60, 30)                    # the Mode button
    g.tap_label('History')
    assert str(A().screen()) == 'History', A().screen()


def row_texts():
    """the History rows' texts, top to bottom (below the header, above the buttons)"""
    return [(str(d.s), int(d.y)) for d in g.draw() if 66 <= int(d.y) < 700]


def under_limit():
    n = g.commands()
    assert n < 1024, n
    return n


# 103 calculations: n + 1 for n = 1..103; 100 are kept, newest last in the list
for n in range(1, 104):
    keys('C', *str(n), '+', '1', '=')
h = hist()
assert len(h) == 100, len(h)
assert h[-1] == ('103 + 1', '104') and h[0] == ('4 + 1', '5'), (h[0], h[-1])
assert not loaded('history')

# the screen: newest first
open_history()
assert loaded('history')
rows = row_texts()
s = ' | '.join(t for t, _ in rows)
assert '103 + 1' in s and '= 104' in s, s
y103 = [y for t, y in rows if '103 + 1' in t][0]
y102 = [y for t, y in rows if '102 + 1' in t][0]
assert y103 < y102, (y103, y102)
assert '4 + 1' not in s
under_limit()
assert 'Prev' in g.texts() and 'Next' in g.texts() and 'Clear' in g.texts()
# Next shows older ones; Prev goes back
keys('Next')
s2 = ' | '.join(t for t, _ in row_texts())
assert '103 + 1' not in s2 and '= ' in s2, s2
keys('Prev')
assert '103 + 1' in ' | '.join(t for t, _ in row_texts())
for _ in range(20):
    keys('Next')
assert '4 + 1' in ' | '.join(t for t, _ in row_texts())      # the last page has the oldest
for _ in range(20):
    keys('Prev')

# Back: to the calculator as it was left
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")
keys('C', '7', '×')
open_history()
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")
assert A().screen() is None and A().expr() == '7 × ', A().expr()


def tap_row(text):
    for t, y in row_texts():
        if text in t:
            g.tap(100, y + 4)
            return
    raise AssertionError((text, row_texts()))


# a row: Use result (its value goes into the expression, as tapping one of the two lines)
open_history()
tap_row('103 + 1')
t = g.texts()
assert 'Use result' in t and 'Edit expression' in t and 'Cancel' in t, t
keys('Use result')
assert A().screen() is None and A().expr() == '7 × 104', A().expr()
keys('=')
assert str(A().result()) == '728'
# Edit expression: its tokens back in the display, not worked out
open_history()
tap_row('102 + 1')
keys('Edit expression')
assert A().screen() is None and A().expr() == '102 + 1' and A().result() is None, A().expr()
keys('×', '2', '=')
assert str(A().result()) == '104'                        # 102 + 1 × 2
# Cancel changes nothing
open_history()
tap_row('101 + 1')
keys('Cancel')
assert str(A().screen()) == 'History' and len(hist()) == 100
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")

# a Sci expression with functions comes back as tokens too
keys('Basic')
g.tap_label('Sci')
keys('C', 'sqrt', '1', '6', ')', '+', 'sin', '3', '0', '=')
assert str(A().result()) == '4.5'
keys('C')
open_history()
tap_row('sqrt(16) + sin(30')
keys('Edit expression')
assert A().expr() == 'sqrt(16) + sin(30', A().expr()
keys('=')
assert str(A().result()) == '4.5'

# kept across a restart, tokens included
before = hist()
g.restart()
assert hist() == before
last = g.store['calc.txt'].split('\n--\n')[1].split('\n')[-1].split('\t')
assert len(last) == 3 and last[0] == 'sqrt(16) + sin(30' and last[2], last
open_history()
tap_row('sqrt(16) + sin(30')
keys('Edit expression')
assert A().expr() == 'sqrt(16) + sin(30', A().expr()

# old calc.txt lines (no tokens) still load, and can only give their result
g.store['calc.txt'] = 'mode=basic\ndeg=true\nans=0\nvars=\nscreen=\n--\n1 + 1\t2\n2 × 3\t6'
g.restart()
assert hist() == [('1 + 1', '2'), ('2 × 3', '6')], hist()
open_history()
tap_row('2 × 3')
t = g.texts()
assert 'Use result' in t and 'Edit expression' not in t, t
keys('Use result')
assert A().expr() == '6'
keys('+', '1', '=')
assert hist()[-1] == ('6 + 1', '7')

# Clear: asks once more
open_history()
keys('Clear')
t = g.texts()
assert any('Clear' in x and '?' in x for x in t), t
keys('Cancel')
assert len(hist()) == 3
keys('Clear')
g.tap_label('Clear')                                       # the box's Clear (drawn last)
assert len(hist()) == 0 and str(A().screen()) == 'History'
assert g.store['calc.txt'].endswith('\n--\n'), g.store['calc.txt']
assert 'History' in ' '.join(g.texts())                    # an empty list still has its screen
under_limit()
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")

# a long press on the two result lines opens History (one frame); a tap still uses a result
for n in (5, 6):
    keys('C', str(n), '+', '1', '=')
keys('C')
g.L.execute("frames = 0; ctx.invalidate = function() frames = frames + 1 end")
g.L.execute("on_input(ctx, {type='pointer', phase='down', x=40, y=12})")
g.L.execute("on_input(ctx, {type='pointer', phase='hold', x=40, y=12, down_x=40, down_y=12})")
assert str(A().screen()) == 'History' and int(g.g.frames) == 1, (A().screen(), int(g.g.frames))
g.L.execute("on_input(ctx, {type='pointer', phase='up', gesture='long', x=40, y=12, down_x=40, down_y=12})")
assert str(A().screen()) == 'History' and int(g.g.frames) == 1 and A().expr() == '', int(g.g.frames)
assert not loaded('paper')                                 # the display setting is off
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")
# an up marked long without a hold (the host may skip it) also opens it
g.L.execute("on_input(ctx, {type='pointer', phase='down', x=40, y=38})")
g.L.execute("on_input(ctx, {type='pointer', phase='up', gesture='long', x=40, y=38, down_x=40, down_y=38})")
assert str(A().screen()) == 'History'
g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")
# a long press on a key still types it, on the up
g.L.execute("frames = 0")
x, y = g.recs()['7']
g.L.execute(f"on_input(ctx, {{type='pointer', phase='down', x={x + 3}, y={y + 5}}})")
g.L.execute(f"on_input(ctx, {{type='pointer', phase='hold', x={x + 3}, y={y + 5}}})")
g.L.execute(f"on_input(ctx, {{type='pointer', phase='up', gesture='long', x={x + 3}, y={y + 5}}})")
assert A().expr() == '7' and int(g.g.frames) == 1, (A().expr(), int(g.g.frames))
# a plain tap on a line still uses its value
keys('C')
g.tap(40, 38)
assert A().expr() == '7', A().expr()                       # the newer line: 6 + 1 = 7
g.no_err()
print('history tests passed')
