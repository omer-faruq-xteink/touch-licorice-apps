"""The float compiler (modes/fexpr.lua) on its own (lupa): the variables X, Y and T, and the
calculus functions sum, prod, integ and deriv used by Graph, Table, Solve and the calculator.

  python -I apps/calculator/test_fexpr.py
"""
import math, os
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
L = lua54.LuaRuntime(unpack_returned_tuples=True)
src = HERE.replace(os.sep, '/')
L.execute(f"package.path = [[{src}/src/?.lua;{src}/?.lua;]] .. package.path")
L.execute("""
D = require('decimal')
deg_on = false
F = require('modes.fexpr')({ D = D, deg = function() return deg_on end, ans = function() return D.zero() end,
                             var = function() return nil end })
-- the reader's settings (FLOAT_DIGITS 6: its 32-bit floats) and a clock that runs one ms a reading
clk = 0
F6 = require('modes.fexpr')({ D = D, deg = function() return deg_on end, ans = function() return D.zero() end,
                              var = function() return nil end, FLOAT_DIGITS = 6,
                              now = function() clk = clk + 1; return clk end })
""")
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


# a small tokenizer for the tests: words are functions when followed by "(", x y t are the variables
def toks(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == ' ':
            i += 1
            continue
        if c in '0123456789.':
            j = i
            while j < len(s) and s[j] in '0123456789.':
                j += 1
            out.append(('num', s[i:j])); i = j; continue
        if c.isalpha():
            j = i
            while j < len(s) and s[j].isalpha():
                j += 1
            w = s[i:j]
            if j < len(s) and s[j] == '(':
                out.append(('func', w)); i = j + 1; continue
            out.append(('const', w)); i = j; continue
        kind = {'(': 'lp', ')': 'rp', ',': 'sep', '²': 'post', '³': 'post', '!': 'post'}.get(c, 'op')
        out.append((kind, {'*': '×', '/': '÷'}.get(c, c))); i += 1
    return L.table_from([L.table_from({'t': k, 's': v}) for k, v in out])


COMPILE = L.eval('function(t) local f, e = F.compile(t); return { f = f, e = e } end')
COMPILE6 = L.eval('function(t) local f, e = F6.compile(t); return { f = f, e = e } end')
MTYPE = L.eval('function(f, x, y) return math.type(f(x, y)) end')


def compile_(s, six=False):
    r = (COMPILE6 if six else COMPILE)(toks(s))
    return r.f, r.e


def fn(s, six=False):
    f, err = compile_(s, six)
    assert f is not None, (s, err)
    return f


def near(a, b, tol):
    return a == a and abs(a - b) <= tol * max(1.0, abs(b))


# the variables: X is the first value, Y the second, T the first too (polar and parametric)
check('x² + y² at (3, 4)', near(fn('x² + y²')(3, 4), 25, 1e-9))
check('t is the first value', near(fn('2 t + 1')(5), 11, 1e-9))
check('x alone still works', near(fn('x * 3')(2), 6, 1e-9))
# U and V (parametric 3D surfaces): U is the first value, V the second
check('10 u + v at (2, 3)', near(fn('10 u + v')(2, 3), 23, 1e-9))
check('cos(u) sin(v) in radians', near(fn('cos(u) * sin(v)')(0.5, 1.25), math.cos(0.5) * math.sin(1.25), 1e-9))

# sum and prod: X bound inside the first value, whole bounds (rounded inward)
check('sum(x², 1, 3) = 14', near(fn('sum(x², 1, 3)')(0), 14, 1e-9))
check('prod(x, 1, 5) = 120', near(fn('prod(x, 1, 5)')(0), 120, 1e-9))
check('sum bounds rounded inward: 2 + 3', near(fn('sum(x, 1.5, 3.5)')(0), 5, 1e-9))
check('sum empty range is 0', near(fn('sum(x, 5, 1)')(0), 0, 1e-9))
check('prod empty range is 1', near(fn('prod(x, 5, 1)')(0), 1, 1e-9))
big = fn('sum(x, 1, 1000000)')(0)
check('too many terms: not a number', big != big, big)
# the bounds may use the outer X (a graph of the running sum)
check('sum(x, 1, X) at X = 10 is 55', near(fn('sum(x, 1, x)')(10), 55, 1e-9))

# integ: adaptive Simpson; Rad
check('integ(sin(x), 0, pi) = 2', near(fn('integ(sin(x), 0, pi)')(0), 2, 1e-5))
check('integ(x², 0, 3) = 9', near(fn('integ(x², 0, 3)')(0), 9, 1e-6))
check('integ backwards is negative', near(fn('integ(x, 2, 0)')(0), -2, 1e-6))
check('integ(sin(x), 0, X) at X = pi is 2 (the area function)', near(fn('integ(sin(x), 0, x)')(math.pi), 2, 1e-5))
check('integ of exp over 0..1', near(fn('integ(exp(x), 0, 1)')(0), math.e - 1, 1e-6))
pole = fn('integ(1 / x, 0 - 1, 1)')(0)
check('integ across a pole: not a number', pole != pole, pole)

# deriv: central difference with Richardson
check('deriv(x³, 2) = 12', near(fn('deriv(x * x * x, 2)')(0), 12, 1e-6))
check('deriv(sin(x), 0) = 1', near(fn('deriv(sin(x), 0)')(0), 1, 1e-6))
check('deriv(sqrt(x), 4) = 0.25', near(fn('deriv(sqrt(x), 4)')(0), 0.25, 1e-6))
check('deriv at a large value', near(fn('deriv(x², 1000)')(0), 2000, 1e-6))
# in degrees, the derivative of sin at 0 is pi/180 per degree
L.execute('deg_on = true')
check('deriv(sin(x), 0) in degrees = pi/180', near(fn('deriv(sin(x), 0)')(0), math.pi / 180, 1e-5))
L.execute('deg_on = false')

# nested: an integral inside a sum
check('sum(integ(x, 0, 1), 1, 3) = 1.5', near(fn('sum(integ(x, 0, 1), 1, 3)')(0), 1.5, 1e-6))
# wrong number of values
f, err = compile_('integ(x, 1)')
check('integ with two values is refused', f is None and 'integ' in str(err), err)
f, err = compile_('deriv(x)')
check('deriv with one value is refused', f is None and 'deriv' in str(err), err)

# ---------------------------------------------------------------- review fixes (1.2.0)
# integ: a first split that happens to agree must not be taken (periodic and step functions)
PI = math.pi
for expr, want in (('integ(abs(sin(x)), 0, 4 pi)', 8.0), ('integ(sin(x)², 0, 8 pi)', 4 * PI),
                   ('integ(int(x), 0, 4)', 6.0), ('integ(x - int(x), 0, 4)', 2.0),
                   ('integ(abs(sin(x)), 0, 20 pi)', 40.0), ('integ(cos(x)², 0, 2 pi)', PI)):
    for six in (False, True):
        got = fn(expr, six)(0)
        check(expr + (' (6 digits)' if six else ''), near(got, want, 1e-4), got)
L.execute('deg_on = true')
got = fn('integ(abs(sin(x)), 0, 720)')(0)
check("integ(abs(sin(x)), 0, 720) in degrees = 8 * 180/pi", near(got, 1440 / PI, 1e-4), got)
L.execute('deg_on = false')

# deriv: the step must not grow with |at| (sin(X) at 100 is cos(100)); also on the reader's settings
for six in (False, True):
    tag = ' (6 digits)' if six else ''
    got = fn('deriv(sin(x), 100)', six)(0)
    check('deriv(sin(x), 100) = cos(100)' + tag, near(got, math.cos(100), 1e-4), got)
    got = fn('deriv(sin(x), 1000)', six)(0)
    check('deriv(sin(x), 1000) = cos(1000)' + tag, near(got, math.cos(1000), 1e-4), got)
    got = fn('deriv(x², 1000)', six)(0)
    check('deriv(x², 1000) = 2000' + tag, near(got, 2000, 1e-5), got)
    got = fn('deriv(ln(x), 1000)', six)(0)
    check('deriv(ln(x), 1000) = 0.001' + tag, near(got, 0.001, 1e-4), got)
    got = fn('deriv(exp(x), 3)', six)(0)
    check('deriv(exp(x), 3) = e^3' + tag, near(got, math.exp(3), 1e-5), got)
    got = fn('deriv(sqrt(x), 0.01)', six)(0)
    check('deriv(sqrt(x), 0.01) = 5' + tag, near(got, 5, 1e-4), got)

# 32-bit integers on the reader: every value is a float, so nothing wraps past 2^31 - 1
for expr, x, want in (('prod(x, 1, x)', 13, 6227020800), ('sum(x, 1, x)', 70000, 2450035000),
                      ('x³', 1300, 1300 ** 3), ('1300 * 1300 * 1300', 0, 1300 ** 3), ('x!', 13, 6227020800),
                      ('int(x) * 1000000', 5000, 5e9), ('round(x) * 1000000', 5000, 5e9),
                      ('gcd(x, 6) * 1000000000', 4, 2e9), ('integ(x³, 0, 1300)', 0, 1300 ** 4 / 4)):
    v = fn(expr)(x)
    t = MTYPE(fn(expr), x)
    check(f'{expr} at {x} is a float', t == 'float' and near(v, want, 1e-6), (t, v))
big = fn('sum(x, 0 - 2000000000, 2000000000)')(0)
check('sum over 4e9 terms: too many, not a number', big != big, big)

# a deadline (the reader's time budget): past it a value is not a number and too_slow() says so
L.execute('clk = 0; F6.deadline(200)')
slow = fn('sum(1 / x, 1, 100000)', True)(0)
check('a sum past the deadline: not a number', slow != slow, slow)
check('too_slow() after it', L.eval('F6.too_slow()') is True)
check('the clock stopped it early', L.eval('clk') < 400, L.eval('clk'))
got = fn('integ(sin(x), 0, 3)', True)(0)
check('after the deadline every value is not a number', got != got, got)
L.execute('F6.deadline(nil)')
check('too_slow() cleared by a new deadline', L.eval('F6.too_slow()') is False)
got = fn('sum(1 / x, 1, 1000)', True)(0)
check('no deadline: the sum is worked out', near(got, sum(1 / k for k in range(1, 1001)), 1e-9), got)
L.execute('clk = 0; F6.deadline(100)')
slow = fn('integ(integ(sin(x), 0, x), 0, 1000)', True)(0)
check('nested integ past the deadline: not a number', slow != slow and L.eval('F6.too_slow()') is True, slow)
L.execute('F6.deadline(nil)')

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
