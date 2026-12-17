"""Test of fsrs.lua (the review scheduler Dictionary bundles): FSRS-6 with its default parameters,
against a separate Python version, and records kept as text.

  python -I tools/gamekit/test_fsrs.py
"""
import math, os
import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
L = lupa.LuaRuntime(unpack_returned_tuples=True)
F = L.execute(open(os.path.join(HERE, 'fsrs.lua'), encoding='utf-8').read())
s = F.schedule
rec = lambda **k: L.table_from(k)

FW = [0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796, 1.4835,
      0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542]
DAY = 86400
clamp = lambda x: max(1, min(10, x))
d0 = lambda g: FW[4] - math.exp(FW[5] * (g - 1)) + 1
nd = lambda d, g: clamp(FW[7] * d0(4) + (1 - FW[7]) * (d - FW[6] * (g - 3) * (10 - d) / 9))
ivl = lambda x: max(1, min(1000, math.floor(x + 0.5)))
R = lambda t, x: (1 + (0.9 ** (-1 / FW[20]) - 1) * t / x) ** -FW[20]


def py_review(x, d, t, g):
    """(stability, difficulty) after rating g, t days after the last review"""
    if t < 1:                                       # the same day
        k = math.exp(FW[17] * (g - 3 + FW[18])) * x ** -FW[19]
        return max(0.01, x * (max(1, k) if g > 1 else k)), nd(d, g)
    r = R(t, x)
    if g == 1:
        return max(0.01, min(FW[11] * d ** -FW[12] * ((x + 1) ** FW[13] - 1) * math.exp(FW[14] * (1 - r)),
                             x / math.exp(FW[17] * FW[18]))), nd(d, 1)
    k = (FW[15] if g == 2 else 1) * (FW[16] if g == 4 else 1)
    return x * (1 + math.exp(FW[8]) * (11 - d) * x ** -FW[9] * (math.exp(FW[10] * (1 - r)) - 1) * k), nd(d, g)


# a new card: minutes, and Easy 8 days
assert [s(None, g, 0).due for g in (1, 2, 3, 4)] == [60, 360, 600, 8 * DAY], [s(None, g, 0).due for g in (1, 2, 3, 4)]
r = s(None, 3, 0)
assert r.state == 'l' and abs(r.s - FW[2]) < 1e-9 and abs(r.d - d0(3)) < 1e-9
# after Good, ten minutes later: Good 2 days, Easy 4
assert s(r, 3, 600).due == 600 + 2 * DAY and s(r, 4, 600).due == 600 + 4 * DAY
r = s(r, 3, 600)
assert r.state == 'r'
# reviews on their due day, one of them forgotten, and one done early on the same day
now = r.due
for g in (3, 2, 3, 4, 1, 3):
    x, d = py_review(r.s, r.d, (now - r.last) / DAY, g)
    r = s(r, g, now)
    assert abs(r.s - x) < 1e-6 and abs(r.d - d) < 1e-9, (g, r.s, x, r.d, d)
    if g == 1:
        assert r.state == 'l' and r.due == now + 600 and r.lapses == 1
        x, d = py_review(r.s, r.d, 600 / DAY, 3)
        r = s(r, 3, now + 600)
        assert r.state == 'r' and abs(r.s - x) < 1e-6 and abs(r.d - d) < 1e-9
    else:
        assert r.due == now + ivl(x) * DAY
    now = r.due
x, d = py_review(r.s, r.d, 3600 / DAY, 3)
early = s(r, 3, r.last + 3600)
assert abs(early.s - x) < 1e-6 and early.due == r.last + 3600 + ivl(x) * DAY
# Again over and over leaves a stability the text (two decimals) can hold
low = s(None, 1, 0)
for k in range(1, 30):
    low = F.parse(F.format(s(low, 1, 60 * k)))
    assert low is not None and low.s >= 0.01, k
assert s(low, 3, 1860).due == 1860 + DAY
# at most 1000 days: times stay 32-bit numbers
assert s(rec(s=5000, d=1, state='r', last=0, reps=9, lapses=0), 4, 0).due == 1000 * DAY
# a record of the FSRS 4.5 version reads and goes on from its stability
old = F.parse('1794000600 13.82 2.7 3 1 1793000000 r')
assert old.s == 13.82 and old.lapses == 1 and s(old, 3, 1794000600).due > 1794000600 + 13 * DAY
# a stability written as 0 by the older version does no harm
assert s(F.parse('100 0 5 3 1 0 l'), 3, 100).due == 100 + DAY
assert F.span(90) == '1m' and F.span(7200) == '2h' and F.span(3 * DAY) == '3d' and F.span(90 * DAY) == '3mo'
print('fsrs ok')
