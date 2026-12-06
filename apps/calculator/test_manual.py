"""The README's Manual, checked: every worked example of the "## Manual" section in
apps/calculator/README.md is driven here key by key, as the manual writes it (the same labels,
in the same order), and the result the manual states is asserted. A change to a label, a default
or a result that the manual relies on fails here, so the manual cannot drift from the app.

Results worked out in floats are checked by their first digits, as the manual gives them: the
reader's floats carry fewer digits than the PC's, so it shows fewer.

  python -I apps/calculator/test_manual.py
"""
import datetime, math, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

PATH = f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path"
g = Game(HERE)
g.L.execute(PATH)
A = lambda: g.api
PX, PY, PW, PH = 12, 66, 456, 440                         # Graph's plot


def keys(*labels):
    for l in labels:
        g.tap_label(l)


def typed(*labels):
    """type on the calculator keys while a mode asks, then Done"""
    assert A().editing(), 'not asking'
    keys(*labels, 'Done')


def mode(name):
    """Mode -> name: the Mode button (top right), then a name in its list"""
    g.tap(480 - 60, 30)
    g.tap_label(name)


def back():
    g.L.execute("on_input(ctx, {type='key', key='back', phase='up'})")


def calc_button():
    g.tap(30, 20)                                          # Calc, top left: back to the calculator
    assert A().screen() is None


def text():
    return ' | '.join(g.texts())


def shows(prefix):
    """a text on the screen begins with prefix"""
    t = g.texts()
    assert any(s.startswith(prefix) for s in t), (prefix, t)


def has(sub):
    t = text()
    assert sub in t, (sub, t)


def mod(name):
    return A().mod(name).test


def G():
    return mod('graph')


def plot_xy(x, y):
    """the pixel of a point (x, y) of the graph's window"""
    w = G().win()
    return (round(PX + (x - w.xmin) / (w.xmax - w.xmin) * (PW - 1)),
            round(PY + (w.ymax - y) / (w.ymax - w.ymin) * (PH - 1)))


def slot_line(k, j=1, nf=1):
    """Y=: the line of slot k (j: its j-th expression of nf)"""
    top = 70 + (k - 1) * 112
    return (150, top + 4 + (j - 1) * 24 if nf > 1 else top + 10)


def slot_button(k, b, h=48):
    """Y=: slot k's b-th button (1 Edit, 2 On/Off, 3 style or form, 4 Clear); h: 48, 54 (two
    lines) or 66 (3D)"""
    bw = (480 - 24 - 3 * 8) // 4
    return (12 + (b - 1) * (bw + 8) + 20, 70 + (k - 1) * 112 + h + 10)


# ================================================================ Basic
# 1. 0.1 + 0.2 - 0.3 = 0
keys('0', '.', '1', '+', '0', '.', '2', '-', '0', '.', '3', '=')
shows('= 0')
assert str(A().result()) == '0'
# 2. 15 % of 200
keys('C', '2', '0', '0', '×', '1', '5', '%', '=')
shows('= 30')
# 3. going on from the result: + 1 0 =
keys('+', '1', '0', '=')
shows('= 40')
assert A().expr() == 'Ans + 10', A().expr()
# 4. ±
keys('C', '7', '±', '×', '2', '=')
shows('= -14')

# ================================================================ Sci
mode('Sci')
assert str(A().mode()) == 'sci'
has('degrees')
assert 'Deg' in g.texts()
# 1. sin 30 in degrees
keys('C', 'sin', '3', '0', '=')
shows('~ 0.5')
# 2. square root of 2, exact in decimal
keys('C', 'sqrt', '2', '=')
shows('= 1.414213562373095')
# 3. radians: sin(pi ÷ 2) = 1, then back to degrees
keys('Deg')
assert 'Rad' in g.texts()
has('radians')
keys('C', 'sin', 'pi', '÷', '2', '=')
shows('~ 1')
keys('Rad')
assert 'Deg' in g.texts()
# 4. the second page: 5 nCr 2 = 10, round(2.345, 2) = 2.35
keys('2nd')
assert '10^x' in g.texts()
keys('C', '5', 'nCr', '2', '=')
shows('= 10')
keys('C', 'round', '2', '.', '3', '4', '5', ',', '2', '=')
shows('= 2.35')

# ================================================================ Calculus (page 3)
keys('2nd')
assert 'sum(' in g.texts() and 'integ(' in g.texts()
# 1. sum(X², 1, 10) = 385
keys('C', 'sum(', 'X', 'x²', ',', '1', ',', '1', '0', ')', '=')
shows('= 385')
assert A().expr() == 'sum(X², 1, 10)', A().expr()
# 2. integ(sin(X), 0, 180) in degrees: about 114.59 (360 / pi)
assert 'Deg' in g.texts()
keys('C', 'integ(', 'sin', 'X', ')', ',', '0', ',', '1', '8', '0', ')', '=')
shows('~ 114.59')
assert abs(float(A().result()) - 360 / math.pi) < 1e-4
# 3. d/dx(X^3, 2) = 12
keys('C', 'd/dx(', 'X', 'x^y', '3', ',', '2', ')', '=')
shows('~ 12')
assert abs(float(A().result()) - 12) < 1e-6
# 4. prod(X, 1, 5) = 120
keys('C', 'prod(', 'X', ',', '1', ',', '5', ')', '=')
shows('= 120')
# limits: too many terms; X outside
keys('C', 'sum(', 'X', ',', '1', ',', '2', '0', '0', '0', '0', '0', ')', '=')
shows('Error: too many terms')
keys('C', 'X', '=')
shows('Error: X only inside sum, prod, integ, d/dx')

# ================================================================ Variables and fractions (page 2)
keys('2nd', '2nd')
assert 'Frac' in g.texts() and 'Sto' in g.texts()
# 1. Frac: 0.75 = 3/4, and back
keys('C', '0', '.', '7', '5', '=', 'Frac')
shows('= 3/4')
keys('Frac')
shows('= 0.75')
# 2. Sto: 42 in B; Var B × 2 = 84
keys('C', '4', '2', 'Sto')
has('Store 42 in')
g.tap_label('B')
assert A().var('B') == '42'
keys('C', 'Var')
g.tap_label('B')
keys('×', '2', '=')
shows('= 84')
# 3. 1 ÷ 3 Frac
keys('C', '1', '÷', '3', 'Frac')
shows('= 1/3')
keys('2nd')                                                # page 3
keys('2nd')                                                # page 1
assert 'asin' in g.texts()

# ================================================================ History
mode('Basic')
keys('C', '1', '2', '×', '3', '=')
shows('= 36')
keys('C')
mode('History')
assert str(A().screen()) == 'History'
rows = [(str(d.s), int(d.y)) for d in g.draw() if 66 <= int(d.y) < 700]
y = [yy for s, yy in rows if s == '12 × 3'][0]
assert any(s == '= 36' for s, _ in rows), rows
g.tap(100, y + 4)
has('Use result')
has('Edit expression')
keys('Use result')
assert A().screen() is None and A().expr() == '36', A().expr()
# 2. Edit expression, Del, 4, =
keys('C')
mode('History')
g.tap(100, y + 4)
keys('Edit expression')
assert A().expr() == '12 × 3', A().expr()
keys('Del', '4', '=')
shows('= 48')
assert A().expr() == '12 × 4'

# ================================================================ Display on paper
mode('Display: one line')
assert A().paper()
keys('C', '1', '÷', '2', '+', '1', '÷', '3', '=')
shows('= 0.8333333333333333')
assert g.L.eval("package.loaded['modes.paper'] ~= nil")
area = [str(d.s) for d in g.draw() if 78 <= int(d.y) < 150]
assert '1 ÷ 2 + 1 ÷ 3' not in area and '2' in area and '3' in area, area     # stacked fractions
mode('Display: on paper')
assert not A().paper()
area = [str(d.s) for d in g.draw() if 78 <= int(d.y) < 150]
assert '1 ÷ 2 + 1 ÷ 3' in area, area

# ================================================================ Graph: functions
mode('Graph')
assert str(A().screen()) == 'Graph' and str(G().type()) == 'Function'
for l in ('Y=', 'Window', 'Zoom', 'Calc', '<<', '<', '>', '>>', 'Next Y', 'Table', 'Clear'):
    assert l in g.texts(), l
# 1. Y1 = X² - 4: Value, Zero, Minimum
keys('Y=')
g.tap(*slot_line(1))
assert A().editing() and 'X' in g.texts()
typed('X', 'x²', '-', '4')
has('Y1 = X² - 4')
keys('Graph')
keys('Calc', 'Value')
typed('5')
shows('Y1(5) = 21')
g.tap(*plot_xy(2.5, 2))                                    # the plot, near the right crossing
keys('Calc', 'Zero')
shows('Zero of Y1: X = 2')
assert abs(G().trace.x - 2) < 1e-9
keys('Calc', 'Minimum')
shows('Minimum of Y1')
shows('X = 0   Y = -4')
# 2. the integral from 0 to 2: 8/3 - 8 = -5.3333
keys('Calc', 'Integral')
typed('0')
typed('2')
shows('Integral of Y1 from 0 to 2')
shows('~ -5.33333')
keys('Clear')
# 3. Y2 = X, and where the two meet: (1 + sqrt 17) / 2 = 2.56155
keys('Y=')
g.tap(*slot_line(2))
typed('X')
keys('Graph')
g.tap(*plot_xy(2.5, 2.5))
keys('Calc', 'Intersect')
has('meets')
shows('X = 2.56155')
assert abs(G().trace.x - (1 + math.sqrt(17)) / 2) < 1e-9
assert 'Y = 2.56155' in text()
# trace keys and Zoom
keys('Clear')
x0 = G().trace.x
keys('>')
assert G().trace.x > x0
keys('Zoom', 'Standard')
assert G().win().xmin == -10 and G().win().ymax == 10
keys('Zoom')
for z in ('Standard', 'Trig', 'In', 'Out', 'Square', 'Fit'):
    assert z in g.texts(), z
g.tap_label('Cancel')
# Window: Xmin above Xmax is refused
keys('Window')
for f in ('Xmin', 'Xmax', 'Xscl', 'Ymin', 'Ymax', 'Yscl'):
    assert f in g.texts(), f
keys('Graph')

# ================================================================ Polar
keys('Y=', 'Polar')
assert str(G().type()) == 'Polar'
has('r1 =')
g.tap(*slot_line(1))
assert 'T' in g.texts()
typed('2')
keys('Graph')
keys('Zoom', 'Square')
w = G().win()
assert abs((w.xmax - w.xmin) / PW - (w.ymax - w.ymin) / PH) < 1e-9          # the same units both ways
keys('Calc', 'Value')
typed('4', '5')
has('T = 45')
has('r = 2')
has('X = 1.41421')
has('Y = 1.41421')
# the T range by Deg: 0 to 360 by 1.5
keys('Window')
tr = G().trange()
assert tr.tmin == 0 and tr.tmax == 360 and tr.tstep == 1.5
assert 'Tmin' in g.texts() and 'Tstep' in g.texts()
keys('Graph')
# 2. a rose: r1 = cos(2T)
keys('Y=')
g.tap(*slot_line(1))
keys('C', 'cos', '2', 'T')
keys('Done')
has('r1 = cos(2T')
keys('Graph')
keys('>')                                                  # T = 1.5 after Value 45: 46.5
assert abs(G().trace.t - 46.5) < 1e-9

# ================================================================ Parametric
keys('Y=', 'Parametric')
assert str(G().type()) == 'Parametric'
g.tap(*slot_line(1, 1, 2))                                 # X1
keys('cos', 'T', 'Done')
g.tap(*slot_line(1, 2, 2))                                 # Y1
keys('sin', 'T', 'Done')
has('X1 = cos(T')
has('Y1 = sin(T')
keys('Graph', 'Zoom', 'Square')
keys('Calc', 'Value')
typed('6', '0')
has('T = 60')
has('X = 0.5 ')
has('Y = 0.866025')
keys('Calc', 'dy/dx')                                      # -cot 60 = -0.57735
shows('~ -0.5773')
keys('Clear')
# 2. Edit asks for X(T), then Y(T): an ellipse 3 cos T, 2 sin T in slot 2
keys('Y=')
g.tap(*slot_button(2, 1, 54))                              # slot 2's Edit
assert A().editing()
keys('3', 'cos', 'T', 'Done')
assert A().editing()
keys('2', 'sin', 'T', 'Done')
assert not A().editing()
has('X2 = 3cos(T')
keys('Graph', 'Zoom', 'Fit')
w = G().win()
assert w.xmin < -3 and w.xmax > 3 and w.ymin < -2 and w.ymax > 2 and w.xmin > -3.5

# ================================================================ Implicit
keys('Y=', 'Implicit')
assert str(G().type()) == 'Implicit'
g.tap(*slot_line(1, 1, 2))                                 # Left
assert 'Y' in g.texts() and 'X' in g.texts()
keys('X', 'x²', '+', 'Y', 'x²', 'Done')
g.tap(*slot_line(1, 2, 2))                                 # Right
keys('2', '5', 'Done')
has('C1:  X² + Y²')
keys('Graph', 'Zoom', 'Standard', 'Zoom', 'Square')
g.tap(*plot_xy(5, 0))
ix, iy = G().trace.ix, G().trace.iy
assert abs(math.hypot(ix, iy) - 5) < 1e-4 and abs(ix - 5) < 0.05, (ix, iy)
has('C1:  X = ')
keys('Calc')
has('Implicit curves have no Calc')
keys('Zoom')
assert 'Fit' not in g.texts()
g.tap_label('Cancel')

# ================================================================ 3D
keys('Y=', '3D')
assert str(G().type()) == '3D'
for l in ('Edit', 'On', 'z(X,Y)', 'Clear'):
    assert l in g.texts(), l
g.tap(*slot_line(1))                                       # z1
assert 'X' in g.texts() and 'Y' in g.texts()
keys('X', 'x²', '+', 'Y', 'x²', 'Done')
has('z1 = X² + Y²')
keys('Graph')
for l in ('Y=', 'Window', 'Calc', 'Table', '-', '+', 'Box', 'Reset', '<', '>', 'Up', 'Down'):
    assert l in g.texts(), l
has('Turn 35, tilt 25')
has('(Auto)')
keys('>')
has('Turn 50')
keys('Up')
has('tilt 40')
keys('Reset')
has('Turn 35, tilt 25')
keys('Box')
assert not G().view3().box
keys('Box')
# 2. Window: Grid 25 puts X = 0 and Y = 0 on the grid: Z from 0 to 18
keys('Window')
for f in ('Xmin', 'Xmax', 'Ymin', 'Ymax', 'Zmin', 'Zmax', 'Umin', 'Vmax', 'Grid'):
    assert f in g.texts(), f
assert 'Auto' in g.texts()
g.tap_label('Grid')
typed('2', '5')
assert int(G().w3().n) == 25
keys('Graph')
has('Z from 0 to 18  (Auto)')
# 3. a sphere in slot 2: x, y, z of U and V
keys('Y=')
g.tap(*slot_button(2, 3, 66))                              # z(X,Y) -> xyz(U,V)
assert str(G().S()['3D'][2].form) == 'uv'
has('xyz(U,V)')
g.tap(*slot_button(2, 1, 66))                              # Edit: x2, y2, z2 in turn
assert 'U' in g.texts() and 'V' in g.texts()
keys('cos', 'U', ')', '×', 'sin', 'V', 'Done')
keys('sin', 'U', ')', '×', 'sin', 'V', 'Done')
keys('cos', 'V', 'Done')
assert not A().editing()
has('x2 = cos(U) × sin(V')
has('z2 = cos(V')
g.tap(*slot_button(1, 2, 66))                              # slot 1 Off
assert not G().S()['3D'][1].on
keys('Graph')
d = G().data3().surf[2]
X, Y, Z = list(d.X.values()), list(d.Y.values()), list(d.Z.values())
assert all(abs(math.sqrt(x * x + y * y + z * z) - 1) < 1e-9 for x, y, z in zip(X, Y, Z))
b = G().box3()
assert abs((b.x1 - b.x0) - (b.z1 - b.z0)) < 1e-9 and abs((b.y1 - b.y0) - (b.z1 - b.z0)) < 1e-9
keys('Calc')
has('3D has no Trace, Calc or Table')
# back to functions for the Table
keys('Y=', 'Function', 'Graph')
assert str(G().type()) == 'Function'
calc_button()

# ================================================================ Table
mode('Table')
assert str(A().screen()) == 'Table'
t = g.texts()
assert 'X' in t and 'Y1' in t and 'Y2' in t, t
for l in ('Start', 'Step', 'Up', 'Down'):
    assert l in t, l
has('Start 0,  Step 1')
# X = 3: Y1 = 5, Y2 = 3 (row 4)
rows = {}
for dd in g.draw():
    if 100 < int(dd.y) < 560:
        rows.setdefault(int(dd.y), []).append(str(dd.s))
row = [r for yy, r in sorted(rows.items())]
assert row[0] == ['0', '-4', '0'] and row[3] == ['3', '5', '3'], row[:4]
keys('Start')
typed('-', '2')
keys('Step')
typed('0', '.', '5')
has('Start -2,  Step 0.5')
rows = {}
for dd in g.draw():
    if 100 < int(dd.y) < 560:
        rows.setdefault(int(dd.y), []).append(str(dd.s))
row = [r for yy, r in sorted(rows.items())]
assert row[0] == ['-2', '0', '-2'] and row[1] == ['-1.5', '-1.75', '-1.5'], row[:2]
keys('Graph')
assert str(G().view()) == 'graph'
# put the Table back as it was
keys('Table', 'Start')
typed('0')
keys('Step')
typed('1')
calc_button()

# ================================================================ Stats
mode('Stats')
S = mod('stats')
for l in ('Up', 'Down', 'Clear L1', 'Clear L2', '1-Var L1', '1-Var L2', '2-Var', 'Plot', 'Distr'):
    assert l in g.texts(), l


def cell(c, r):
    """list c's row r (from 1) on the first page"""
    cw = (480 - 24 - 70) // 2
    return (12 + 70 + (c - 1) * cw + 40, 104 + (r - 1) * 36 + 10)


def enter(c, values):
    for r, v in enumerate(values, 1):
        assert g.texts().count('+') >= 1
        g.tap(*cell(c, r))
        typed(*v)


def results():
    return {str(l[1]): str(A().D.format(l[2], 16)) if not isinstance(l[2], float) else l[2]
            for l in S.res()['lines'].values()}


# 1. 1-Var of 2, 4, 4, 4, 5, 5, 7, 9
enter(1, ['2', '4', '4', '4', '5', '5', '7', '9'])
has('L1 (8)')
keys('1-Var L1')
r = results()
assert r['n'] == '8' and r['mean'] == '5' and r['SD (population)'] == '2' and r['median'] == '4.5', r
assert r['Q1'] == '4' and r['Q3'] == '6' and r['min'] == '2' and r['max'] == '9', r
assert r['SD (sample)'].startswith('2.13808993'), r
for s in ('mean', 'SD (sample)', 'SD (population)', 'median', 'Q1', 'Q3'):
    assert s in g.texts(), s
assert '2.138089935299395' in g.texts(), g.texts()
g.tap(20, 72 + 1 * 40 + 5)                                 # tap "mean": Ans
has('Ans = mean')
assert str(A().ans()) == '5'
# 2. LinReg of (1, 3), (2, 5), (3, 7), (4, 9): y = 2x + 1
keys('Lists')
keys('Clear L1', 'Delete')
keys('Clear L2', 'Delete')
assert len(S.L[1]) == 0 and len(S.L[2]) == 0
enter(1, ['1', '2', '3', '4'])
enter(2, ['3', '5', '7', '9'])
keys('2-Var')
for l in ('LinReg', 'QuadReg', 'ExpReg', 'Plot'):
    assert l in g.texts(), l
r = results()
assert r['y = ax + b:  a'] == '2' and r['b'] == '1' and r['r'] == '1' and r['r²'] == '1', r
keys('Plot')
assert str(A().screen()) == 'Graph'
calc_button()

# ================================================================ Distributions
mode('Distributions')
for l in ('normalpdf', 'normalcdf', 'invNorm', 'tcdf', 'invT', 'chi²cdf', 'binompdf', 'binomcdf',
          'poissonpdf', 'poissoncdf', 'geometpdf', 'geometcdf'):
    assert l in g.texts(), l
# 1. normalcdf(-1, 1) = 0.6827
keys('normalcdf')
assert 'infinity' in g.texts() and '-infinity' in g.texts()    # lower and upper start open
g.tap_label('lower')
typed('-', '1')
g.tap_label('upper')
typed('1')
keys('Work it out')
shows('~ 0.68268')
back()
# 2. invNorm(0.975) = 1.96
keys('invNorm')
g.tap_label('area')
typed('0', '.', '9', '7', '5')
keys('Work it out')
shows('~ 1.95996')
back()
# 3. binompdf: n 10, p 0.5, k 5 (the values it starts with) = 0.246
keys('binompdf')
assert ['10', '0.5', '5'] == [s for s in g.texts() if s in ('10', '0.5', '5')], g.texts()
keys('Work it out')
shows('~ 0.246')
assert abs(float(mod('stats').form().result) - 252 / 1024) < 1e-12
calc_button()

# ================================================================ Solve
mode('Solve')
for l in ('Left', 'Right', 'From', 'To', 'Solve'):
    assert l in g.texts(), l
assert '-10' in g.texts() and '10' in g.texts() and '0' in g.texts()
# 1. X² - 4 = 0
g.tap_label('Left')
typed('X', 'x²', '-', '4')
keys('Solve')
assert 'X = -2' in g.texts() and 'X = 2' in g.texts(), g.texts()
# 2. X² = 2
g.tap_label('Left')
typed('C', 'X', 'x²')
g.tap_label('Right')
typed('C', '2')
keys('Solve')
shows('X = -1.41421')
shows('X = 1.41421')
g.tap(20, 344 + 36 + 5)                                    # the second solution: Ans
has('Ans = 1.41421')
calc_button()

# ================================================================ Matrix
mode('Matrix')
X_ = mod('matrix')
for l in ('A', 'B', 'C', '2 x 2', 'det', 'inverse', 'transpose', 'rref', '+', '-', '×', 'k ×'):
    assert l in g.texts(), l


def mcell(i, j):
    return (12 + (j - 1) * 114 + 20, 124 + (i - 1) * 48 + 10)


def fmt(v):
    return str(A().D.format(v, 16))


for (i, j), v in (((1, 1), '2'), ((1, 2), '1'), ((2, 1), '1'), ((2, 2), '3')):
    g.tap(*mcell(i, j))
    typed('C', v)
keys('det')
has('det(A)')
assert fmt(X_.result()) == '5' and '5' in g.texts()
keys('inverse')
has('A inverse')
res = X_.result()
assert [[fmt(res.v[i][j]) for j in (1, 2)] for i in (1, 2)] == [['0.6', '-0.2'], ['-0.2', '0.4']]
# 2. rref of [[2, 1, 5], [1, 3, 10]]: x = 1, y = 3
g.tap_label('2 x 2')
g.tap_label('2')
g.tap_label('3')
has('2 x 3')
g.tap(*mcell(1, 3))
typed('C', '5')
g.tap(*mcell(2, 3))
typed('C', '1', '0')
keys('rref')
res = X_.result()
assert [[fmt(res.v[i][j]) for j in (1, 2, 3)] for i in (1, 2)] == [['1', '0', '1'], ['0', '1', '3']]
calc_button()

# ================================================================ Units
mode('Units')
has('Units: Length')
for l in ('Kind', 'Unit', 'Value'):
    assert l in g.texts(), l
# 1. 1 inch = 2.54 cm
keys('Unit')
g.tap_label('in')
keys('Value')
typed('1')
has('1 in is')
t = g.texts()
assert t[t.index('cm') + 1] == '2.54', t
assert t[t.index('mm') + 1] == '25.4', t
# 2. 100 °C = 212 °F = 373.15 K
keys('Kind')
g.tap_label('Temperature')
has('Units: Temperature')
keys('Value')
typed('1', '0', '0')
has('100 °C is')
t = g.texts()
assert t[t.index('°F') + 1] == '212' and t[t.index('K') + 1] == '373.15', t
# 3. tap a line to type in its unit
g.tap(*(20, 196 + 1 * 46 + 10))                            # °F
has('212 °F is')
calc_button()

# ================================================================ Base
mode('Base')
B = mod('base')
for l in ('HEX', 'DEC', 'OCT', 'BIN', 'AND', 'OR', 'XOR', 'NOT', '<<', '>>', 'mod', 'Clr', 'Ans', 'Keep'):
    assert l in g.texts(), l
# 1. 255 = FF
keys('DEC', 'Clr', '2', '5', '5', '=')
t = g.texts()
assert 'FF' in t and '377' in t and '0000 0000 0000 0000' in t and '0000 0000 1111 1111' in t, t
# 2. hex: FF AND 0F = F (15)
keys('HEX', 'Clr', 'F', 'F', 'AND', '0', 'F', '=')
assert int(B.value()) == 15
t = g.texts()
assert 'F' in t[:12] and '15' in t, t
# 3. Keep: 15 as Ans
keys('Keep')
has('Ans = 15')
assert str(A().ans()) == '15'
calc_button()

# ================================================================ Finance
mode('Finance')
Fi = mod('finance')
for l in ('N', 'I% (a year)', 'PV', 'PMT', 'FV', 'P/Y', 'End', 'Schedule', 'Percent'):
    assert l in g.texts(), l
assert g.texts().count('Solve') == 5
# 1. a loan of 10000 at 6 % a year, 12 monthly payments
g.tap_label('N')
typed('C', '1', '2')
g.tap_label('I% (a year)')
typed('C', '6')
g.tap_label('PV')
typed('C', '1', '0', '0', '0', '0')
g.tap_label('FV')
typed('C', '0')
g.tap_label('P/Y')
typed('C', '1', '2')
g.tap(480 - 12 - 104 + 20, 70 + 3 * 66 + 20)               # Solve, beside PMT
pmt = float(str(A().D.format(Fi.tvm.pmt, 16)))
want = -10000 * 0.005 / (1 - 1.005 ** -12)
assert abs(pmt - want) < 1e-9, (pmt, want)
shows('-860.66')                                           # -860.6642...
# 2. the schedule: total interest 327.97
keys('Schedule')
shows('Total interest: 327.97')
assert abs(-want * 12 - 10000 - 327.97) < 0.01
for l in ('#', 'Interest', 'Principal', 'Balance', 'Up', 'Down'):
    assert l in g.texts(), l
keys('TVM')
# 3. Percent: 50 to 65 is +30 %; 20 % of 80
keys('Percent')
g.tap_label('Old')
typed('5', '0')
g.tap_label('New')
typed('6', '5')
has('Change: +30 %')
g.tap_label('Value')
typed('8', '0')
g.tap_label('Percent')
typed('2', '0')
has('20 % of the value: 16')
has('Value + 20 %: 96')
has('Value - 20 %: 64')
back()
calc_button()

# ================================================================ Dates
mode('Dates')
assert g.texts().count('Today') == 2
# 1. 1 January 2026 to 25 December 2026
g.tap(100, 70 + 10)
typed('C', '2', '0', '2', '6', '0', '1', '0', '1')
has('Thu 1 Jan 2026')
has('Thursday, day 1 of the year, ISO week 1')
g.tap(100, 202 + 10)
typed('C', '2', '0', '2', '6', '1', '2', '2', '5')
has('Fri 25 Dec 2026')
wk = datetime.date(2026, 12, 25).isocalendar()[1]
has('Friday, day 359 of the year, ISO week %d' % wk)
n = (datetime.date(2026, 12, 25) - datetime.date(2026, 1, 1)).days
assert n == 358
has('358 days  =  51 weeks 1 day')
has('11 months, 24 days')
has('Counting both days: 359 days')
# 2. 100 days after the first date
g.tap(100, 500 + 10)
typed('1', '0', '0')
d = datetime.date(2026, 1, 1) + datetime.timedelta(days=100)
assert d == datetime.date(2026, 4, 11) and d.weekday() == 5
has('First + 100:  Sat 11 Apr 2026')
d = datetime.date(2026, 1, 1) - datetime.timedelta(days=100)
assert d == datetime.date(2025, 9, 23) and d.weekday() == 1
has('First - 100:  Tue 23 Sep 2025')
calc_button()

g.no_err()
print('calculator manual tests passed')
