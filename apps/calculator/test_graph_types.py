"""Offline test of Graph's types (Function, Polar, Parametric, Implicit) in the gamekit harness:
the curves are checked point by point against the equations, Trace and Calc per type, the Type and
the slots kept in graph.txt (an old graph.txt still loads as Function), and every new screen under
the reader's 1024 draw commands.

  python -I apps/calculator/test_graph_types.py
"""
import math, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

PATH = f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path"
g = Game(HERE)
g.L.execute(PATH)
A = lambda: g.api
PX, PY, PW, PH = 12, 66, 456, 440


def keys(*labels):
    for l in labels:
        g.tap_label(l)


def typed(*labels):
    assert A().editing(), 'not asking'
    keys(*labels, 'Done')


def open_mode(name):
    g.tap(480 - 60, 30)
    g.tap_label(name)
    assert str(A().screen()) == name, A().screen()


def under_limit():
    n = g.commands()
    assert n < 1024, n
    return n


def loaded(name):
    return g.L.eval(f"package.loaded['modes.{name}'] ~= nil")


def G():
    return A().mod('graph').test


def world(px, py):
    w = G().win()
    x = w.xmin + (px - PX) / (PW - 1) * (w.xmax - w.xmin)
    y = w.ymax - (py - PY) / (PH - 1) * (w.ymax - w.ymin)
    return x, y


def unit():
    """world units per pixel (the larger of the two ways)"""
    w = G().win()
    return max((w.xmax - w.xmin) / (PW - 1), (w.ymax - w.ymin) / (PH - 1))


def polylines(k):
    c = G().curves()[k]
    assert c is not None, 'no curve %d' % k
    out = []
    for line in c.values():
        p = list(line.values())
        out.append([world(p[i], p[i + 1]) for i in range(0, len(p), 2)])
    return out


def points(k):
    return [p for l in polylines(k) for p in l]


def set_win(xmin, xmax, ymin, ymax):
    w = G().win()
    w.xmin, w.xmax, w.ymin, w.ymax = xmin, xmax, ymin, ymax
    G().compute()


def all_text():
    return ' '.join(g.texts())


open_mode('Graph')
assert str(G().type()) == 'Function'
assert not loaded('implicit')

# ---------------------------------------------------------------- the Type row on Y=
keys('Y=')
for t in ('Function', 'Polar', 'Parametric', 'Implicit'):
    assert t in g.texts(), g.texts()
keys('Polar')
assert str(G().type()) == 'Polar'
assert 'r1 =' in all_text(), g.texts()
under_limit()
g.tap(100, 80)                                             # r1's line
assert A().editing() and 'T' in g.texts()                  # T takes Ans's place
typed('2')
keys('Graph')
assert 'Polar' in all_text()
pts = points(1)
assert len(pts) > 100
u = unit()
assert all(abs(math.hypot(x, y) - 2) <= 1.5 * u for x, y in pts), max(abs(math.hypot(x, y) - 2) for x, y in pts)
# all the way round: points in every quadrant
assert all(any(sx * x > 0.5 and sy * y > 0.5 for x, y in pts) for sx in (1, -1) for sy in (1, -1))
tr = G().trange()
assert tr.tmin == 0 and tr.tmax == 360 and abs(tr.tstep - 1.5) < 1e-12   # Deg: 0..360 step 1.5
under_limit()

# Trace steps T
G().trace.t = 0
keys('>')
assert abs(G().trace.t - 1.5) < 1e-9, G().trace.t
keys('>>')
assert abs(G().trace.t - 1.5 * 16) < 1e-9, G().trace.t
t = all_text()
assert 'T = 24' in t and 'r = 2' in t, g.texts()
keys('<')
assert abs(G().trace.t - 22.5) < 1e-9
# a tap on the plot picks the nearest point of the curve: (0, 2) is T = 90
w = G().win()
cx = PX + (0 - w.xmin) / (w.xmax - w.xmin) * (PW - 1)
cy = PY + (w.ymax - 2) / (w.ymax - w.ymin) * (PH - 1)
g.tap(round(cx), round(cy))
assert abs(G().trace.t - 90) <= 1.5, G().trace.t
# Calc: value at T and dy/dx
keys('Calc')
assert 'Value' in g.texts() and 'dy/dx' in g.texts() and 'Zero' not in g.texts()
g.tap_label('Value')
typed('4', '5')
assert abs(G().trace.t - 45) < 1e-9
t = all_text()
assert 'X = 1.41421' in t and 'Y = 1.41421' in t, g.texts()
keys('Calc', 'dy/dx')                                      # circle at 45 degrees: slope -1
assert '~ -1' in all_text(), g.texts()
keys('Clear')

# a rose r = cos(2T): four petals, every point on |cos 2 theta|
keys('Y=')
g.tap(150, 70 + 112 + 10)                                  # r2
keys('cos', '2', 'T')
keys('Done')
g.tap(150, 70 + 48 + 10)                                   # r1 off (its On/Off button)
assert not G().S()['Polar'][1].on
keys('Graph')
set_win(-1.2, 1.2, -1.2, 1.2)
assert G().curves()[1] is None or len(list(G().curves()[1].values())) == 0
pts = points(2)
u = unit()
dense = [(math.cos(2 * a) * math.cos(a), math.cos(2 * a) * math.sin(a))
         for a in (math.radians(i / 20) for i in range(7200))]
for x, y in pts:                                           # every point within a pixel or so of the rose
    assert min(math.hypot(x - p, y - q) for p, q in dense) <= 1.5 * u, (x, y)
for ang in (0, 90, 180, 270):                              # the petal tips
    a = math.radians(ang)
    assert any(math.hypot(x - math.cos(a), y - math.sin(a)) < 3 * u for x, y in pts), ang
assert not any(math.hypot(x - math.cos(math.pi / 4), y - math.sin(math.pi / 4)) < 0.3 for x, y in pts)
under_limit()
keys('Zoom', 'Standard')

# Window: the T fields, refused when Tmin >= Tmax or Tstep <= 0
keys('Window')
t = g.texts()
assert 'Tmin' in t and 'Tmax' in t and 'Tstep' in t, t
under_limit()
g.tap_label('Tstep')
typed('0')
assert abs(G().trange().tstep - 1.5) < 1e-12 and 'Tstep' in all_text()
g.tap_label('Tmax')
typed('1', '8', '0')
assert G().trange().tmax == 180
keys('Graph')
keys('Window')
g.tap_label('Tmax')
typed('3', '6', '0')
keys('Graph')

# Table: T with r
keys('Table')
t = g.texts()
assert 'T' in t and 'r2' in t and 'r1' not in t, t
assert '0' in t and '15' in t and '1' in t and '0.5' in t, t    # cos(2*15) = 0.866..., cos(60) = 0.5 at T = 30
under_limit()
keys('Graph')

# ---------------------------------------------------------------- Parametric
keys('Y=', 'Parametric')
assert str(G().type()) == 'Parametric'
t = all_text()
assert 'X1 =' in t and 'Y1 =' in t, g.texts()
under_limit()
g.tap(100, 70 + 4)                                         # X1's line
assert 'T' in g.texts()
keys('cos', 'T')
keys('Done')
g.tap(100, 70 + 28)                                        # Y1's line
keys('sin', 'T')
keys('Done')
assert 'X1 = cos(T' in all_text() and 'Y1 = sin(T' in all_text(), g.texts()
keys('Graph')
pts = points(1)
u = unit()
assert len(pts) > 100
assert all(abs(math.hypot(x, y) - 1) <= 1.5 * u for x, y in pts)
assert all(any(sx * x > 0.3 and sy * y > 0.3 for x, y in pts) for sx in (1, -1) for sy in (1, -1))
under_limit()
G().trace.t = 90
keys('>')
t = all_text()
assert 'T = 91.5' in t and 'X = ' in t and 'Y = ' in t, g.texts()
keys('Calc', 'dy/dx')                                      # at T = 91.5: dy/dx = -cot(T)
assert abs(float(all_text().split('~ ')[1].split()[0]) - (-1 / math.tan(math.radians(91.5)))) < 1e-3, g.texts()
keys('Clear', 'Table')
t = g.texts()
assert 'T' in t and 'X1' in t and 'Y1' in t, t
under_limit()
keys('Graph')
# the Edit button asks for X(T), then Y(T)
keys('Y=')
g.tap_label('Edit')
assert A().editing()
keys('Done')
assert A().editing()
keys('Done')
assert not A().editing()
keys('Graph')

# ---------------------------------------------------------------- Implicit
keys('Y=', 'Implicit')
assert str(G().type()) == 'Implicit'
assert not loaded('implicit')                              # no curve yet: not loaded
under_limit()
g.tap(100, 70 + 4)                                         # Left
assert 'X' in g.texts() and 'Y' in g.texts()               # Y takes n!'s place
keys('X', 'x²', '+', 'Y', 'x²')
keys('Done')
g.tap(100, 70 + 28)                                        # Right
keys('C', '2', '5')
keys('Done')
assert loaded('implicit')                                  # loaded once there is an implicit curve to draw
keys('Graph')
u = unit()
lines = polylines(1)
pts = [p for l in lines for p in l]
assert len(pts) > 100
assert all(abs(math.hypot(x, y) - 5) <= 2 * u for x, y in pts), max(abs(math.hypot(x, y) - 5) for x, y in pts)
assert all(any(sx * x > 3 and sy * y > 3 for x, y in pts) for sx in (1, -1) for sy in (1, -1))
assert len(lines) <= 4, len(lines)                         # joined into a few polylines, not cells
evals = int(G().evals())
cmds = under_limit()
print('implicit X^2+Y^2=25: %d F evaluations, %d polylines, %d draw commands' % (evals, len(lines), cmds))
assert evals < 14000, evals
# Trace: a tap gives the nearest point of the curve
w = G().win()
g.tap(round(PX + (5.3 - w.xmin) / (w.xmax - w.xmin) * (PW - 1)), round(PY + (w.ymax - 0.2) / (w.ymax - w.ymin) * (PH - 1)))
ix, iy = G().trace.ix, G().trace.iy
assert abs(math.hypot(ix, iy) - 5) < 1e-4 and ix > 4.9, (ix, iy)
assert 'X = ' in all_text() and 'Y = ' in all_text()
keys('>')                                                  # along the curve
assert abs(math.hypot(G().trace.ix, G().trace.iy) - 5) < 1e-4 and (G().trace.ix, G().trace.iy) != (ix, iy)
keys('Calc')
assert 'no Calc' in all_text(), g.texts()
keys('Table')
assert 'no table' in all_text(), g.texts()
under_limit()
keys('Graph')

# X·Y = 4: two branches in quadrants I and III, no segment across an axis
keys('Y=')
g.tap(100, 70 + 112 + 4)                                   # Left 2
keys('X', '×', 'Y')
keys('Done')
g.tap(100, 70 + 112 + 28)
keys('C', '4')
keys('Done')
g.tap(150, 70 + 48 + 10)                                   # slot 1 off
keys('Graph')
lines = polylines(2)
u = unit()
assert len(lines) >= 2
for l in lines:
    for (x0, y0), (x1, y1) in zip(l, l[1:]):
        assert x0 * x1 > 0 and y0 * y1 > 0, (x0, y0, x1, y1)
pts = [p for l in lines for p in l]
assert any(x > 0 and y > 0 for x, y in pts) and any(x < 0 and y < 0 for x, y in pts)
assert not any(x * y < 0 for x, y in pts)
assert all(abs(x * y - 4) <= 2 * u * (abs(x) + abs(y)) for x, y in pts)
under_limit()

# a pole: 1/X = Y draws no line across x = 0 (nor along it); 1/X = 0 draws nothing
keys('Y=')
g.tap(100, 70 + 2 * 112 + 4)                               # Left 3
keys('X', '1/x')
keys('Done')
g.tap(100, 70 + 2 * 112 + 28)
keys('C', 'Y')
keys('Done')
for k in (1, 2, 4):
    G().S()['Implicit'][k].on = False
G().compute()
lines = polylines(3)
assert len(lines) >= 2
for l in lines:
    for (x0, y0), (x1, y1) in zip(l, l[1:]):
        assert x0 * x1 > 0, (x0, y0, x1, y1)
assert all(abs(x) >= 0.09 for l in lines for x, y in l), min(abs(x) for l in lines for x, y in l)
keys('Y=')
g.tap(100, 70 + 2 * 112 + 28)
keys('C', '0')
keys('Done')
keys('Graph')
assert G().curves()[3] is None or len(list(G().curves()[3].values())) == 0, polylines(3)
# int(X) = Y: steps without the risers
g.L.execute("""local s = __TEST.api.mod('graph').test.S().Implicit[3]
  s.a = { {t='func', s='int'}, {t='const', s='x'}, {t='rp', s=')'} }
  s.b = { {t='const', s='y'} }
  __TEST.api.mod('graph').test.compute()""")
assert len(polylines(3)) >= 10
for l in polylines(3):
    for (x0, y0), (x1, y1) in zip(l, l[1:]):
        assert abs(y1 - y0) < 3 * unit(), (x0, y0, x1, y1)
under_limit()
# four dense contours, dashed: the picture still stays under the limit
g.L.execute("""local T = __TEST.api.mod('graph').test
  for k = 1, 4 do
    local s = T.S().Implicit[k]
    s.on, s.style, s.b = true, 3, {}
    s.a = { {t='func', s='sin'}, {t='num', s=tostring(20 * k)}, {t='const', s='x'}, {t='op', s='×'}, {t='const', s='y'}, {t='rp', s=')'} }
  end
  T.compute()""")
under_limit()

# ---------------------------------------------------------------- kept between visits
assert 'type=Implicit' in str(g.store['graph.txt'])
g.restart()
g.L.execute(PATH)
assert str(A().screen()) == 'Graph'
assert str(G().type()) == 'Implicit'
S = G().S()
assert not S['Implicit'][1].on
assert len(list(S['Polar'][2].a.values())) == 3 and len(list(S['Parametric'][1].b.values())) == 2
assert abs(G().trange().tmax - 360) < 1e-9
keys('Y=', 'Polar', 'Graph')
assert len(points(2)) > 50
keys('Y=', 'Function', 'Graph')
assert str(G().type()) == 'Function'
g.tap(30, 20)

# an old graph.txt (1.1) loads as Function
g.L.execute("store['graph.txt'] = 'y1=1|1|const:x\\tpost:²\\ny2=0|2|\\ny3=1|3|\\ny4=1|1|\\nwin=-5,5,1,-5,5,1\\ntbl=0,1'")
g.L.execute("store['calc.txt'] = nil")
g.restart()
g.L.execute(PATH)
open_mode('Graph')
assert str(G().type()) == 'Function'
assert abs(G().fns[1](3) - 9) < 1e-9 and G().win().xmin == -5
under_limit()
keys('Y=')
assert 'Y1 = X²' in all_text(), g.texts()
g.tap(30, 20)
g.no_err()
print('calculator graph type tests passed')
