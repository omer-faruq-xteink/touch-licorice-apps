"""Offline test of Graph against the reader's time budget (gamekit harness, a simulated clock): a
heavy formula (sum(1/X, 1, X) up to X = 10000) stops with "too slow" instead of overrunning the
host's limit; on_draw only draws (trace, shading and Table cells are worked out in the input
callback); opening Graph at start cannot overrun on_load, nor redraw a picture that ran out of time
last time; Solve stops in time too; a damaged graph.txt still opens.

The clock runs 0.45 µs per Lua VM instruction (a count hook every 1000), storage writes at 120 ms
per 4 KB; the budget: on_input 1000 ms (extend: 11 s from the call, at most 30 s a callback),
on_draw 1500 ms, on_load 2000 ms and on_leave 1000 ms without extension.

  python -I apps/calculator/test_graph_budget.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

PATH = f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path"
IDX = os.path.join(HERE, 'index.lua').replace(os.sep, '/')
SIM = r'''
SIM = { on = false }
fake_ms = 100000.0
ctx.clock = { millis = function(self) return math.floor(fake_ms) end }
ctx.budget = { extend = function(self) if SIM.on and SIM.extendable then SIM.ext = fake_ms + 11000 end end }
do
  local w = ctx.storage.write
  ctx.storage.write = function(self, n, d)
    fake_ms = fake_ms + 120 * math.max(1, #d) / 4096
    return w(self, n, d)
  end
end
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

g = Game(HERE)
g.L.execute(PATH)
g.L.execute(SIM)
A = lambda: g.api


def restart_sim():
    g.L.execute(f"dofile([[{IDX}]])")
    g.L.execute('SIM.wrap()')
    g.g.on_load(g.g.ctx)
    g.api = g.L.eval('__TEST.api')


def blown():
    b = g.L.eval('SIM.blown')
    g.L.execute('SIM.blown = nil')
    return b


def ok_budget():
    b = blown()
    assert b is None, b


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


def G():
    return A().mod('graph').test


def all_text():
    return ' '.join(g.texts())


def drawn_curves():
    c = G().curves()
    return sum(len(list(c[k].values())) for k in range(1, 5) if c[k])


restart_sim()
open_mode('Graph')
keys('Y=')
g.tap(100, 70 + 8)                                          # Y1
typed('2nd', '2nd', 'sum(', '1', '÷', 'X', ',', '1', ',', 'X')
ok_budget()
assert G().fns[1] is not None
keys('Graph')
assert drawn_curves() > 0                                   # X up to 10: quick
ok_budget()

# C1: X up to 10000 needs about 18 s on the reader: stopped at the deadline, said so, no overrun
keys('Window')
g.tap_label('Xmax')
typed('C', '1', '0', '0', '0', '0')
ok_budget()
keys('Graph')
ok_budget()
t = all_text()
assert 'Too slow' in t, g.texts()
assert drawn_curves() == 0
g.draw()
ok_budget()
# on_draw only draws: trace values, shading and Table cells come from the input callback
assert float(g.g.SIM.last) < 300, g.g.SIM.last
keys('Table')
g.tap_label('Start')
typed('C', '9', '0', '0', '0')
ok_budget()
assert '9000' in all_text(), g.texts()
ok_budget()
assert float(g.g.SIM.last) < 300, g.g.SIM.last              # 13 sums of 9000 terms: not in on_draw
assert str(A().screen()) == 'Graph'
keys('Graph')

# C1: back at start with Graph open (calc.txt says so): on_load cannot overrun, the picture waits
g.g.on_leave(g.g.ctx)
ok_budget()
restart_sim()
ok_budget()
assert str(A().screen()) == 'Graph'
g.draw()
ok_budget()
t = all_text()
assert 'tap the plot' in t.lower(), g.texts()
g.tap(200, 300)                                             # on the plot: now it is worked out (and too slow)
ok_budget()
assert 'Too slow' in all_text(), g.texts()

# C1: a picture that ran out of time last time (the run marker was left behind) is not redrawn
keys('Window')
g.tap_label('Xmax')
typed('C', '1', '0')
keys('Graph')
assert drawn_curves() > 0
ok_budget()
g.g.on_leave(g.g.ctx)
g.store['graphrun.txt'] = '1'
restart_sim()
ok_budget()
assert str(A().screen()) == 'Graph' and drawn_curves() == 0
t = all_text()
assert 'last time' in t, g.texts()
g.tap(200, 300)                                             # on the plot: drawn again
ok_budget()
assert drawn_curves() > 0 and 'last time' not in all_text()
assert not g.store['graphrun.txt']                          # the marker is cleared

# the marker is written while a long picture is worked out, and cleared when it ends in time
writes = []
g.L.execute("runs = {}; local w = ctx.storage.write; ctx.storage.write = function(self, n, d) if n == 'graphrun.txt' then runs[#runs + 1] = d end; return w(self, n, d) end")
keys('Window')
g.tap_label('Xmax')
typed('C', '1', '0', '0', '0', '0')
keys('Graph')
ok_budget()
runs = [str(v) for v in g.g.runs.values()]
assert runs and runs[0] != '' and runs[-1] == '', runs
g.tap(30, 20)                                               # back to the calculator

# Solve: a heavy side stops in time too
open_mode('Solve')
g.tap_label('Left')
typed('2nd', '2nd', 'integ(', 'integ(', 'sin', 'X', ')', ',', '0', ',', 'X', ')', ',', '0', ',', 'X')
g.tap_label('Solve')
ok_budget()
assert 'slow' in all_text().lower(), g.texts()
g.tap(30, 20)

# a damaged graph.txt: Graph still opens, without an error
for bad in ('y1=1|9|const:x\nwin=1,0,1,5,-5,1\ntype=Nowhere', 'y1=x|y|z\ny2=1|1|\x00\x01\nwin=a,b\ntbl=,\nwin3=1,2\nview3=0,0,0,0',
            '\x00\xff\n=\n==\ny9=1|1|const:x\nf1=uv\nf5=uv\ntpol=5,1,0\nuv3=1,1,1,1\nttbl=x,0',
            'win=-1e999,1e999,1,-1,1,1\ntbl=0,0\nwin3=-3,3,-3,3,a,a,99\ntype=3D', 'type=3D\nf1=uv\na1=1|1|const:u\nb1=func:sin\nc1=op:+',
            'y1=1|1|func:sum\tconst:x\tsep:,\tnum:1\tsep:,\tnum:1e99\ny2=1|1|func:integ\ttype=Function'):
    g.store['graph.txt'] = bad
    g.store['calc.txt'] = 'mode=sci\n--\n'
    restart_sim()
    open_mode('Graph')
    ok_budget()
    g.no_err()
    for v in ('Y=', 'Window', 'Table'):
        keys(v)
        g.no_err()
        keys('Graph')
    g.tap(200, 300)
    ok_budget()
    g.no_err()
    g.tap(30, 20)
g.no_err()
print('calculator graph budget tests passed')
