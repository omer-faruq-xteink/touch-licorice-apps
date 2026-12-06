"""Offline test of Graph's 3D type (modes/surface.lua) in the gamekit harness: z = f(X, Y) and
parametric x, y, z of U and V as wireframes, the projection checked against a hand-computed
orthographic one, a pole left open, the view (drag as the reader reports it: down, move, up; a
press that slides off a button is still a tap; < >, - +, Reset, Box), the 3D Window, every screen
under the reader's 1024 draw commands (four 40 x 40 surfaces too, and four broken into many pieces:
shared fairly, none left out), the view written to graph.txt on leaving, not on every turn.

  python -I apps/calculator/test_graph_3d.py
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
# graph.txt writes, counted
g.L.execute("""gw = 0
local w = ctx.storage.write
ctx.storage.write = function(self, n, d) if n == 'graph.txt' then gw = gw + 1 end; return w(self, n, d) end""")


def drag(x0, y0, x1, y1):
    """a finger as the reader reports it (4-Input.md): down, a move, up with down_x / down_y and the
    gesture of the displacement"""
    dx, dy = x1 - x0, y1 - y0
    if abs(dx) >= 50 and abs(dx) >= abs(dy):
        gest = 'swipe_right' if dx > 0 else 'swipe_left'
    elif abs(dy) >= 50:
        gest = 'swipe_down' if dy > 0 else 'swipe_up'
    else:
        gest = 'tap'
    g.L.execute(f"on_input(ctx, {{type='pointer', phase='down', x={x0}, y={y0}}})")
    g.L.execute(f"on_input(ctx, {{type='pointer', phase='move', x={(x0 + x1) // 2}, y={(y0 + y1) // 2}, down_x={x0}, down_y={y0}}})")
    g.L.execute(f"on_input(ctx, {{type='pointer', phase='up', gesture='{gest}', x={x1}, y={y1}, down_x={x0}, down_y={y0}}})")


def keys(*labels):
    for l in labels:
        g.tap_label(l)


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


def all_text():
    return ' '.join(g.texts())


def vertices(k):
    c = G().curves()[k]
    out = []
    for line in (c.values() if c else []):
        p = list(line.values())
        out.append([(p[i], p[i + 1]) for i in range(0, len(p), 2)])
    return out


def set_view(turn, tilt, zoom=1):
    v = G().view3()
    v.turn, v.tilt, v.zoom = turn, tilt, zoom
    G().reproject()


open_mode('Graph')
keys('Y=', '3D')
assert str(G().type()) == '3D'
assert 'z1 =' in all_text(), g.texts()
assert not loaded('surface')
under_limit()
g.tap(100, 70 + 4)                                         # z1's line
assert A().editing() and 'X' in g.texts() and 'Y' in g.texts()
keys('X', 'x²', '+', 'Y', 'x²', 'Done')
assert loaded('surface')
keys('Graph')
assert '3D' in all_text()
under_limit()

# ---------------------------------------------------------------- the projection, by hand
w = G().w3()
w.xmin, w.xmax, w.ymin, w.ymax = -2, 2, -2, 2
G().compute()
set_view(30, 20)
N = int(w.n)
assert N == 24
xs = [-2 + 4 * i / (N - 1) for i in range(N)]
zs = [x * x + y * y for x in xs for y in xs]
zmin, zmax = min(zs), max(zs)
b = G().box3()
assert abs(b.z0 - zmin) < 1e-12 and abs(b.z1 - zmax) < 1e-12, (b.z0, b.z1, zmin, zmax)   # Z: Auto
s, cx, cy = G().scale3()
assert abs(s - min(PW, PH) / 2 / 1.8) < 1e-9 and cx == PX + PW / 2 and cy == PY + PH / 2
t, p = math.radians(30), math.radians(20)
hand = []
for x in xs:
    for y in xs:
        nx, ny = 2 * (x + 2) / 4 - 1, 2 * (y + 2) / 4 - 1
        nz = 2 * (x * x + y * y - zmin) / (zmax - zmin) - 1
        hx = cx + s * (nx * math.cos(t) - ny * math.sin(t))
        hy = cy - s * (nz * math.cos(p) + (nx * math.sin(t) + ny * math.cos(t)) * math.sin(p))
        hand.append((hx, hy))
lines = vertices(1)
assert len(lines) == 2 * N, len(lines)                     # N lines each way
drawn = [q for l in lines for q in l]
assert len(drawn) == 2 * N * N
for qx, qy in drawn:
    assert min(abs(qx - hx) + abs(qy - hy) for hx, hy in hand) <= 1.0, (qx, qy)
assert 'Turn 30' in all_text() and 'tilt 20' in all_text(), g.texts()

# ---------------------------------------------------------------- the view
n_box = g.commands()
assert 'x' in g.texts() and 'y' in g.texts() and 'z' in g.texts()
keys('Box')
assert g.commands() <= n_box - 12 and 'x' not in g.texts()
keys('Box')
assert g.commands() == n_box
drag(200, 300, 300, 330)                                   # a drag on the plot turns it
v = G().view3()
assert v.turn != 30 and v.tilt != 20, (v.turn, v.tilt)
turned = [q for l in vertices(1) for q in l]
assert turned != drawn
keys('Reset')
assert v.turn == 35 and v.tilt == 25 and v.zoom == 1
keys('>')
assert v.turn == 50
g.L.execute("on_input(ctx, {type='key', key='left', phase='up'})")
assert v.turn == 35
keys('Up')
assert v.tilt == 40
keys('+')
assert v.zoom > 1
keys('-', 'Reset')
drag(200, 520, 300, 540)                                   # not on the plot: no turn
assert v.turn == 35
# a press on a button that slides a little is still a tap (it did not start on the plot)
for label in ('+', 'Box', 'Up'):
    bx, by = g.recs()[label]
    z, box, tilt = v.zoom, v.box, v.tilt
    drag(bx + 3, by + 5, bx + 3 + 16, by + 5 + 4)
    assert (label != '+' or v.zoom > z) and (label != 'Box' or v.box != box) and (label != 'Up' or v.tilt == tilt + 15), \
        (label, v.zoom, z, v.box, box, v.tilt, tilt)
keys('Box', 'Reset')
# turning, zooming and Box do not write graph.txt each time: the view is written on leaving
g.L.execute('gw = 0')
drag(200, 300, 260, 320)
keys('>', '+', 'Box', 'Box', 'Up', 'Reset', '<')
assert int(g.g.gw) == 0, int(g.g.gw)
turn0 = float(v.turn)
g.g.on_leave(g.g.ctx)
assert int(g.g.gw) == 1 and ('view3=%.9g' % turn0) in str(g.store['graph.txt']), (int(g.g.gw), str(g.store['graph.txt'])[-80:])
g.g.on_leave(g.g.ctx)
assert int(g.g.gw) == 1                                    # unchanged since: not written again
keys('>', 'Y=')
g.tap(100, 70 + 4)                                         # z1 asked for: the app leaves while typing
assert A().editing()
g.g.on_leave(g.g.ctx)
assert int(g.g.gw) == 2 and ('view3=%.9g' % v.turn) in str(g.store['graph.txt'])
keys('Cancel')                                             # stop typing
keys('Graph', '<')
# no Trace, Calc or Table
keys('Calc')
assert 'no Trace, Calc or Table' in all_text(), g.texts()
keys('Table')
assert 'no table' in all_text(), g.texts()
under_limit()
keys('Graph')

# ---------------------------------------------------------------- a pole: z = 1/X leaves no line across x = 0
keys('Y=')
g.tap(100, 70 + 4)
keys('C', 'X', '1/x', 'Done')
keys('Graph')
set_view(0, 0)                                             # looking along y: the screen's x is X
w = G().w3()
w.xmin, w.xmax = -3, 3
G().compute()
s, cx, cy = G().scale3()
lines = vertices(1)
assert len(lines) > 2 * 24
for l in lines:
    for (x0, y0), (x1, y1) in zip(l, l[1:]):
        assert not ((x0 - cx) * (x1 - cx) < 0), (x0, x1, cx)
under_limit()
keys('Reset')

# ---------------------------------------------------------------- a parametric sphere
keys('Y=')
g.tap(270, 70 + 112 + 66 + 10)                             # slot 2's form button
assert 'xyz(U,V)' in g.texts(), g.texts()
g.tap(100, 70 + 112 + 4)                                   # x2
assert 'U' in g.texts() and 'V' in g.texts()               # U in Ans's place, V in n!'s
keys('cos', 'U', ')', '×', 'sin', 'V', 'Done')
g.tap(100, 70 + 112 + 25)                                  # y2
keys('sin', 'U', ')', '×', 'sin', 'V', 'Done')
g.tap(100, 70 + 112 + 46)                                  # z2
keys('cos', 'V', 'Done')
t = all_text()
assert 'x2 = cos(U) × sin(V' in t and 'z2 = cos(V' in t, g.texts()
under_limit()
g.tap(150, 70 + 66 + 10)                                   # slot 1 off
keys('Graph')
d = G().data3().surf[2]
X, Y, Z = list(d.X.values()), list(d.Y.values()), list(d.Z.values())
assert len(X) == 24 * 24
assert all(abs(math.sqrt(x * x + y * y + z * z) - 1) < 1e-9 for x, y, z in zip(X, Y, Z))
b = G().box3()
assert abs((b.x1 - b.x0) - (b.y1 - b.y0)) < 1e-12 and abs((b.x1 - b.x0) - (b.z1 - b.z0)) < 1e-12   # equal scales: a round sphere
assert len(vertices(2)) >= 2 * 24
under_limit()

# ---------------------------------------------------------------- the 3D Window
keys('Window')
t = g.texts()
for f in ('Xmin', 'Ymax', 'Zmin', 'Auto', 'Umin', 'Vmax', 'Grid'):
    assert f in t, (f, t)
under_limit()
g.tap_label('Grid')
keys('C', '5', '0', 'Done')
assert int(G().w3().n) == 24 and '8 to 40' in all_text()
g.tap_label('Grid')
keys('C', '4', '0', 'Done')
assert int(G().w3().n) == 40
g.tap_label('Zmin')
keys('C', '-', '1', 'Done')
assert G().w3().zmin == -1 and G().w3().zmax is not None
g.tap_label('Zmin')
keys('C', 'Done')                                          # empty: Auto again
assert G().w3().zmin is None and G().w3().zmax is None
keys('Graph')

# ---------------------------------------------------------------- four surfaces at 40 x 40: still under the limit
g.L.execute("""local T = __TEST.api.mod('graph').test
  local S = T.S()['3D']
  local function k(t, s) return { t = t, s = s } end
  S[1].on, S[1].form = true, 'z'
  S[1].a = { k('func', 'sin'), k('const', 'x'), k('op', '×'), k('const', 'y'), k('rp', ')') }
  S[3].on, S[3].form = true, 'z'
  S[3].a = { k('func', 'sqrt'), k('const', 'x'), k('op', '×'), k('const', 'y'), k('rp', ')') }
  S[4].on, S[4].form = true, 'z'
  S[4].a = { k('const', 'x'), k('op', '-'), k('const', 'y') }
  T.compute()""")
assert int(G().w3().n) == 40
n = under_limit()
print('four 40 x 40 surfaces: %d draw commands' % n)

# ---------------------------------------------------------------- kept between visits
drag(150, 200, 250, 200)
turn = float(G().view3().turn)
keys('Box')
g.g.on_leave(g.g.ctx)                                      # the app leaves: the view is written
g.restart()
g.L.execute(PATH)
assert str(A().screen()) == 'Graph' and str(G().type()) == '3D'
S = G().S()['3D']
assert str(S[2].form) == 'uv' and len(list(S[2].c.values())) == 2 and str(S[1].form) == 'z'
v = G().view3()
assert abs(v.turn - turn) < 1e-9 and not v.box and int(G().w3().n) == 40
assert len(vertices(2)) >= 2 * 40
g.tap(30, 20)

# an older graph.txt (no 3D lines) still loads, with the starting view
g.L.execute("store['graph.txt'] = 'y1=1|1|const:x\\ny2=0|2|\\ny3=1|3|\\ny4=1|1|\\nwin=-5,5,1,-5,5,1\\ntbl=0,1\\ntype=Implicit'")
g.L.execute("store['calc.txt'] = nil")
g.restart()
g.L.execute(PATH)
open_mode('Graph')
assert str(G().type()) == 'Implicit'
v = G().view3()
assert v.turn == 35 and v.tilt == 25 and v.box and int(G().w3().n) == 24
keys('Y=', '3D', 'Graph')
under_limit()

# four surfaces cut into many pieces by a set Z range: shared fairly (thinned), none left out
g.L.execute("""local T = __TEST.api.mod('graph').test
  local S = T.S()['3D']
  local function k(t, s) return { t = t, s = s } end
  for j = 1, 4 do
    S[j].on, S[j].form = true, 'z'
    S[j].a = { k('func', 'sin'), k('num', tostring(400 + 10 * j)), k('const', 'x'), k('rp', ')'), k('op', '+'),
               k('const', 'y'), k('op', '×'), k('num', '0.01') }
  end
  local w = T.w3()
  w.zmin, w.zmax, w.n = -0.9, 0.9, 40
  T.compute()""")
pieces = [len(list(G().curves()[k].values())) for k in range(1, 5)]
cap = int(G().CURVE_DRAWS)
assert sum(pieces) <= cap and min(pieces) >= cap // 8, (pieces, cap)
under_limit()
g.L.execute("local w = __TEST.api.mod('graph').test.w3(); w.zmin, w.zmax = nil, nil")
g.tap(30, 20)
g.no_err()
print('calculator 3D graph tests passed')
