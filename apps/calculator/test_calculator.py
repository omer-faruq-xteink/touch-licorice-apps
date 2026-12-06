"""Offline test of the Calculator (gamekit harness): the decimal module against Python's Decimal,
exact results (0.1 + 0.2 - 0.3, 1/3 * 3), precedence, brackets, implicit multiplication, the
scientific functions in degrees and radians, square roots refined in decimal, n!, errors, Ans,
the history, the modes and the draw-command count.

  python -I apps/calculator/test_calculator.py
"""
import math, os, random, sys
from decimal import Decimal, getcontext
from fractions import Fraction
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

getcontext().prec = 60
g = Game(HERE)
# the package's own require: modes/<name>.lua next to index.lua (so a stray require would succeed)
g.L.execute(f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path")
A = lambda: g.api
D = A().D

# the decimal module: + - * / against Python's Decimal, to 20 significant digits
rng = random.Random(5)


def rnd():
    digits = rng.randint(1, 18)
    s = str(rng.randint(1, 10 ** digits))
    e = rng.randint(-12, 12)
    return ('-' if rng.random() < 0.4 else '') + s + 'e' + str(e)


for _ in range(500):
    a, b = rnd(), rnd()
    da, db = D.parse(a), D.parse(b)
    pa, pb = Decimal(a), Decimal(b)
    for name, op, want in (('add', D.add, pa + pb), ('sub', D.sub, pa - pb), ('mul', D.mul, pa * pb), ('div', D.div, pa / pb)):
        got = Decimal(str(D.format(op(da, db), 22)))
        if want == 0:
            assert got == 0, (name, a, b, got)
        else:
            assert abs((got - want) / want) < Decimal('1e-20'), (name, a, b, got, want)
assert D.format(D.parse('0.1'), 16) == '0.1' and D.format(D.parse('123e-8'), 16) == '0.00000123'
assert D.format(D.parse('1e25'), 16) == '1e+25' and D.format(D.parse('-2.50'), 16) == '-2.5'


def keys(*labels):
    for l in labels:
        g.tap_label(l)


def mode(name):
    g.tap(480 - 60, 30)                     # the Mode button, then a name in its list
    g.tap_label(name)


def run(*labels):
    keys('C', *labels, '=')
    return str(A().result()) if A().result() else None


# exact decimal arithmetic
assert run('0', '.', '1', '+', '0', '.', '2', '-', '0', '.', '3') == '0'
assert run('1', '÷', '3', '×', '3') == '1'
assert run('2', '+', '3', '×', '4') == '14'
assert run('9', '9', '9', '9', '9', '9', '9', '9', '9', '9', '9', '×', '9', '9', '9', '9', '9', '9', '9', '9', '9', '9', '9') == '9.9999999998e+21'
assert run('5', '0', '%') == '0.5'
assert run('7', '±', '×', '2') == '-14'
t = g.texts()
assert '= -14' in t and any('7' in s and '×' in s for s in t), t
# division by zero: an error, not a crash
assert run('1', '÷', '0') is None and str(A().err()) == 'division by zero'
assert 'Error: division by zero' in g.texts()
# backspace and going on from the answer
keys('C', '1', '2', '3', 'Del', '=')
assert str(A().result()) == '12'
keys('+', '1', '=')
assert str(A().result()) == '13' and 'Ans + 1' in A().expr()

# the scientific mode
assert 'Basic' in g.texts()                # the button is named after the mode
mode('Sci')
assert str(A().mode()) == 'sci' and 'sin' in g.texts() and 'Sci' in g.texts()
assert run('(', '2', '+', '3', ')', '×', '4') == '20'
assert run('2', 'pi') == '6.283185307179586'
assert run('sqrt', '2') == '1.414213562373095'               # refined in decimal: no "~"
assert run('sqrt', '1', '6', '9') == '13'
assert run('1', '0', 'n!') == '3628800'
assert run('2', 'x^y', '1', '0') == '1024'
assert run('2', 'x^y', '0', '.', '5').startswith('1.41421356237') and '~' in ' '.join(g.texts())
assert run('3', 'x²') == '9' and run('4', '1/x') == '0.25'
assert run('sin', '3', '0') == '0.5' and run('cos', '9', '0') == '0' and run('tan', '4', '5') == '1'
assert run('asin', '1') == '90'
assert run('ln', 'e') == '1' and run('log', '1', '0', '0', '0') == '3'
g.tap_label('2nd')
assert run('1', 'EE', '3', '+', '1') == '1001'
keys('2nd', '2nd')                                          # 2nd cycles three pages: 2 -> 3 -> 1
assert 'asin' in g.texts()
assert run('-', '2', 'x^y', '2') == '-4'
assert run('sin', '9', '0', ')', '+', '1') == '2'
g.tap_label('Deg')                                          # radians
assert 'Rad' in g.texts()
assert run('sin', 'pi', '÷', '2') == '1'
assert run('sqrt', '-', '4') is None and 'square root' in str(A().err())
assert run('ln', '0') is None and run('tan', '4', '5') is not None
g.tap_label('Rad')

# history: the last results stay; a tap uses one
h = list(A().history().values())
assert len(h) >= 10 and str(h[-1][2]).startswith('~1.6197')  # tan(45) in radians, the last one worked out
keys('C')
g.tap(30, 34 + 4)                                           # the newer of the two lines
assert A().expr() != ''
# kept between visits (history.txt is written as the app leaves)
g.g.on_leave(g.g.ctx)
g.restart()
assert str(A().mode()) == 'sci' and len(list(A().history().values())) == len(h)

# the draw commands stay well under the reader's limit
assert g.commands() < 300, g.commands()
mode('Basic')
assert str(A().mode()) == 'basic' and 'sin' not in g.texts()

# Sci's 2nd page
mode('Sci')
g.tap_label('2nd')
assert '10^x' in g.texts() and 'sin' not in g.texts()
assert run('10^x', '3') == '1000'
assert run('³sqrt', '2', '7') == '3' and run('³sqrt', '-', '8') == '-2'
assert run('root', '8', '1', ',', '4') == '3'
assert run('2', 'x³') == '8'
assert run('abs', '-', '5') == '5'
assert run('int', '-', '2', '.', '5') == '-3'
assert run('round', '2', '.', '3', '4', '5', ',', '2') == '2.35' and run('round', '2', '.', '5') == '3'
assert run('1', '7', 'mod', '5') == '2' and run('-', '7', 'mod', '3') == '2'
assert run('5', 'nCr', '2') == '10' and run('5', 'nPr', '2') == '20' and run('5', '2', 'nCr', '5') == '2598960'
assert run('gcd', '1', '2', ',', '1', '8') == '6' and run('lcm', '4', ',', '6') == '12'
assert run('e^x', '0') == '1'
assert run('gcd', '1', '2') is None and 'comma' in str(A().err())
# Frac: 0.75 -> 3/4, 1/3 -> 1/3 (exact decimals, continued fractions)
keys('C', '0', '.', '7', '5', '=', 'Frac')
assert str(A().frac()) == '3/4' and '= 3/4' in g.texts()
keys('Frac')
assert A().frac() is None
keys('C', '1', '÷', '3', 'Frac')
assert str(A().frac()) == '1/3'
keys('C', '2', 'Frac')
assert str(A().frac()) == 'no simple fraction'
# variables: Sto puts the result in A-F, Var puts a letter in the expression
keys('C', '4', '2', 'Sto')
g.tap_label('B')
assert A().var('B') == '42'
keys('C', 'Var')
g.tap_label('B')
keys('×', '2', '=')
assert str(A().result()) == '84'
g.tap_label('2nd')
g.restart()
assert A().var('B') == '42'

# Back: the host's question on the calculator itself (not handled), one frame per tap
back = g.L.eval("function() return on_input(ctx, {type='key', key='back', phase='up'}) end")
assert back() is False
g.L.execute("frames = 0; ctx.invalidate = function() frames = frames + 1 end")
keys('7')
assert int(g.g.frames) == 1, int(g.g.frames)                 # down + up: one frame, for the up

# Basic and Sci never load a mode's file
assert int(A().loaded()) == 0
assert g.L.eval("package.loaded['modes.ui'] == nil and package.loaded['modes.graph'] == nil")
MODS = g.L.eval("function() local n = {} for k in pairs(package.loaded) do if tostring(k):find('^modes%.') then n[#n + 1] = k end end return table.concat(n, ' ') end")
assert MODS() == '', MODS()

# ---------------------------------------------------------------- calculus (Sci's third page)
# a gg that also records each rect's line width (bold keys)
g.L.execute('''
local base = gg
widths = {}
gg = setmetatable({}, { __index = function(_, k) return function(_, ...)
  if k == 'rect' then local x, y, w, h, o = ...; widths[#widths + 1] = { x = x, y = y, lw = type(o) == 'table' and o.line_width or 2 } end
  return base[k](base, ...)
end end })
''')


def width_at(xy):
    g.L.execute('widths = {}')
    g.draw()
    for r in g.g.widths.values():
        if int(r.x) <= xy[0] < int(r.x) + 90 and int(r.y) <= xy[1] < int(r.y) + 56:
            return int(r.lw)
    return None


R22 = lambda: str(A().result22())
mode('Sci')
p1 = g.recs()['2nd']
assert width_at(p1) == 2                                    # page 1: 2nd drawn plain
keys('2nd')
assert '10^x' in g.texts() and g.recs()['2nd'] == p1 and width_at(p1) == 3
keys('2nd')
t = g.texts()
for label in ('sum(', 'prod(', 'integ(', 'd/dx(', 'X', '(', ')', ',', 'x²', 'x^y', 'sqrt', 'pi', 'e', 'sin', 'cos', 'ln'):
    assert label in t, (label, t)
assert '10^x' not in t and 'asin' not in t
assert g.recs()['2nd'] == p1 and width_at(p1) == 3          # same place, bold
assert [k.k[1] for k in A().layout().values()].index('2nd') == 17   # index 18 (from 1)
keys('2nd')
assert 'asin' in g.texts() and 'sum(' not in g.texts()      # back to page 1
keys('2nd', '2nd')                                          # page 3 again
# sum and prod: exact in decimal
assert run('sum(', 'X', ',', '1', ',', '1', '0', '0', ')') == '5050'
assert A().expr() == 'sum(X, 1, 100)', A().expr()
assert '~' not in ' '.join(g.texts())
run('prod(', 'X', ',', '1', ',', '2', '0')
assert R22() == str(math.factorial(20)) == '2432902008176640000', R22()
run('sum(', '1', '÷', 'X', ',', '1', ',', '3')
assert abs(Decimal(R22()) - Decimal(11) / Decimal(6)) < Decimal('1e-21'), R22()
want = sum(Fraction(1, k * k) for k in range(1, 51))
run('sum(', '1', '÷', 'X', 'x²', ',', '1', ',', '5', '0')
assert abs(Decimal(R22()) - Decimal(want.numerator) / Decimal(want.denominator)) < Decimal('1e-19'), R22()
assert run('sum(', 'X', 'x²', ',', '1', ',', '1', '0') == '385'
assert run('sum(', 'X', ',', '1', '.', '5', ',', '3', '.', '5') == '5'      # bounds rounded inward
assert run('sum(', 'X', ',', '5', ',', '1') == '0' and run('prod(', 'X', ',', '5', ',', '1') == '1'
# nested: the inner bounds see the outer X; the inner X is its own
assert run('sum(', 'sum(', 'X', ',', '1', ',', 'X', ')', ',', '1', ',', '4') == '20'
assert run('sum(', 'X', '×', 'prod(', 'X', ',', '1', ',', '3', ')', ',', '1', ',', '2') == '18'
# integ and d/dx: floats (modes/fexpr), marked ~
assert g.L.eval("package.loaded['modes.fexpr'] == nil")
keys('Deg')                                                 # radians
assert 'Rad' in g.texts()
v = run('integ(', 'sin', 'X', ')', ',', '0', ',', 'pi', ')')
assert v and abs(float(v) - 2) < 1e-6, v
assert '~ ' + v in g.texts(), g.texts()
assert g.L.eval("package.loaded['modes.fexpr'] ~= nil")
assert A().expr() == 'integ(sin(X), 0, pi)', A().expr()
v = run('d/dx(', 'X', 'x^y', '3', ',', '2', ')')
assert v and abs(float(v) - 12) < 1e-6 and '~ ' + v in g.texts(), v
assert A().expr() == 'd/dx(X^3, 2)', A().expr()
v = run('sum(', 'd/dx(', 'X', 'x²', ',', 'X', ')', ',', '1', ',', '3')
assert v and abs(float(v) - 12) < 1e-6, v
v = run('integ(', 'sum(', 'X', ',', '1', ',', '3', ')', '×', 'X', ',', '0', ',', '1')
assert v and abs(float(v) - 3) < 1e-6, v                       # sum(3 terms of 1..3) = 6, times X over 0..1
keys('Rad')
# errors
assert run('sum(', 'X', ',', '1', ',', '2', '0', '0', '0', '0', '0') is None and str(A().err()) == 'too many terms'
assert run('X', '+', '1') is None and str(A().err()) == 'X only inside sum, prod, integ, d/dx', A().err()
assert run('sum(', 'X', ',', '1') is None and 'three values' in str(A().err()), A().err()
assert run('d/dx(', 'X') is None and 'two values' in str(A().err()), A().err()
assert run('integ(', 'X', ',', '1', ',', '2', ',', '3') is None and 'three values' in str(A().err()), A().err()
g.tap_label('2nd')                                          # back to page 1 for the rest
print('float digits here:', int(A().FLOAT_DIGITS))
g.no_err()
# ---------------------------------------------------------------- the reader's time budget
# A clock that runs 0.45 µs per Lua VM instruction (a count hook every 1000), storage writes at
# 120 ms per 4 KB, and the host's budget: on_input 1000 ms (extend: 11 s from the call, at most
# 30 s a callback), on_draw 1500 ms, on_load 2000 ms and on_leave 1000 ms without extension.
SIM = r'''
SIM = { on = false }
fake_ms = 100000.0
ctx.clock = { millis = function(self) return math.floor(fake_ms) end }
ctx.budget = { extend = function(self) if SIM.on and SIM.extendable then SIM.ext = fake_ms + 11000 end end }
do
  local w = ctx.storage.write
  ctx.storage.write = function(self, n, d)
    fake_ms = fake_ms + 120 * math.max(1, #d) / 4096
    written[#written + 1] = { n = n, size = #d }
    return w(self, n, d)
  end
end
written = {}
debug.sethook(function()
  fake_ms = fake_ms + 0.45
  if SIM.on and not SIM.blown then
    local lim = SIM.start + SIM.limit
    if SIM.ext then lim = math.max(lim, math.min(SIM.ext, SIM.start + 30000)) end
    if fake_ms > lim then SIM.blown = SIM.name .. ' ran ' .. math.floor(fake_ms - SIM.start) .. ' ms'; error('time budget', 0) end
  end
end, '', 1000)
function SIM.wrap()
  local function w(name, fn, limit, extendable)
    return function(...)
      SIM.on, SIM.name, SIM.start, SIM.limit, SIM.ext, SIM.extendable = true, name, fake_ms, limit, nil, extendable
      local r = fn(...)
      SIM.on = false
      SIM.last = fake_ms - SIM.start
      return r
    end
  end
  on_input = w('on_input', on_input, 1000, true)
  on_draw = w('on_draw', on_draw, 1500, false)
  on_leave = w('on_leave', on_leave, 1000, false)
  on_load = w('on_load', on_load, 2000, false)
end
'''
IDX = os.path.join(HERE, 'index.lua').replace(os.sep, '/')


def restart_sim():
    g.L.execute(f"dofile([[{IDX}]])")
    g.L.execute('SIM.wrap()')
    g.g.on_load(g.g.ctx)
    g.api = g.L.eval('__TEST.api')


def leave():
    g.g.on_leave(g.g.ctx)


def blown():
    b = g.L.eval('SIM.blown')
    g.L.execute('SIM.blown = nil')
    return b


g.L.execute(SIM)
leave()
restart_sim()
mode('Sci')
keys('2nd', '2nd')                                          # the calculus page
assert 'sum(' in g.texts()
# I3: 100000 terms in decimal would take about 28 s: over to floats (fexpr), marked ~, in time
v = run('sum(', '1', ',', '1', ',', '1', '0', '0', '0', '0', '0')
assert blown() is None and v == '100000' and '~ 100000' in g.texts(), (v, A().err(), g.texts())
assert float(g.g.SIM.last) < 25000, g.g.SIM.last
v = run('sum(', '1', '÷', 'X', ',', '1', ',', '1', '0', '0', '0', '0', '0')
assert blown() is None and v and abs(float(v) - 12.090146129863) < 1e-6, (v, A().err())
# I2: a few heavy terms (X! up to 400): the clock is read every term; it ends or says so, in time
keys('C', 'sum(', 'X')
keys('2nd')
keys('n!')
keys('2nd', '2nd', ',', '1', ',', '4', '0', '0', '=')
b = blown()
assert b is None, b
assert A().result() is not None or str(A().err()) in ('takes too long', 'takes too long (too large for floats)'), A().err()
# I1: integ and d/dx get the host's extra time, and stop at the deadline
keys('Deg')                                                 # radians
v = run('integ(', 'abs', 'sin', 'X', ')', ')', ',', '0', ',', '1', '0', '0', '0', '0', '0')
b = blown()
assert b is None, b
n_ = math.floor(1e5 / math.pi)
true_ = 2 * n_ + 1 - math.cos(1e5 - n_ * math.pi)
assert (v and abs(float(v) - true_) / true_ < 1e-4) or 'converge' in str(A().err()) \
    or str(A().err()) == 'takes too long', (v, A().err())
v = run('integ(', 'integ(', 'sin', 'X', ')', ',', '0', ',', 'X', ')', ',', '0', ',', '1', '0', '0', '0')
b = blown()
assert b is None and v is None and str(A().err()) == 'takes too long', (b, v, A().err())
v = run('d/dx(', 'sin', 'X', ')', ',', '1', '0', '0')
assert blown() is None and v and abs(float(v) - math.cos(100)) < 1e-6, v
keys('Rad')

# M3: an = writes calc.txt only, and as little as 1.1.0 did (its 20 entries without tokens)
for n in range(1, 101):
    keys('C', *str(n), '+', '1', '=')
assert len(list(A().history().values())) == 100
g.L.execute('written = {}')
keys('C', '7', '×', '6', '=')
w = [(str(e.n), int(e.size)) for e in g.g.written.values()]
old = len('mode=sci\ndeg=true\nans=42\nvars=B:42\nscreen=\ndisplay=line\n--\n') + \
    sum(len(f'{n} + 1\t{n + 1}\n') for n in range(81, 101))
assert [n for n, _ in w] == ['calc.txt'] and w[0][1] <= old, (w, old)
print('bytes written per =: %d (1.1.0: about %d)' % (w[0][1], old))
# ... and nothing is lost on a normal exit: history.txt is written as the app leaves, in time
h = [(str(e[1]), str(e[2])) for e in A().history().values()]
leave()
assert blown() is None, g.g.SIM.last
restart_sim()
assert [(str(e[1]), str(e[2])) for e in A().history().values()] == h
assert str(A().history()[100][1]) == '7 × 6'
t = g.texts()
assert any('7 × 6 = 42' in s for s in t), t                 # the last two lines from calc.txt alone

# a damaged calc.txt (or history.txt): the calculator opens without an error and works
for bad in ('mode=sc', 'mode=sci\ndeg=tr', '\x00\x01\xff garbage \t\t\n--\n\t\t\t\n\x7f',
            'mode=42\ndeg=maybe\nans=hello\nvars=A:zz,B:,C:1e5,Q:3\nscreen=Nowhere\ndisplay=7\nhist=file\n--\nonly one field\n\t\t\t\na\tb\tf\x01 n2',
            'ans=1e400\nvars=A:-1e-400\n--\n1\t2\t' + 'n1 ' * 300, 'hist=file\n--\n1 + 1\t2'):
    g.store['calc.txt'] = bad
    g.store['history.txt'] = '\x00\tnot\ta\thistory\n\n' + bad
    restart_sim()
    g.no_err()
    mode('Sci')
    assert run('2', '+', '3') == '5', (bad, A().err())
    open_hist = g.L.eval("function() __TEST.api.history() end")
    open_hist()
    g.no_err()
    leave()
g.no_err()
print('calculator tests passed')
