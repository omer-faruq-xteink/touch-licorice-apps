"""Y= screen layout with the reader's taller fonts (Studio's medium line is about 28 px, the
harness's 24): a two-line slot (Parametric X and Y, Implicit Left and Right) keeps both lines
clear of its buttons.

  python -I apps/calculator/test_graph_layout.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

READER_MEDIUM = 28
g = Game(HERE)
g.L.execute(f"package.path = [[{HERE.replace(os.sep, '/')}/?.lua;]] .. package.path")
g.tap(480 - 60, 30)
g.tap_label('Graph')
g.tap_label('Y=')
for t, first, second in (('Parametric', 'X1 =', 'Y1 ='), ('Implicit', 'C1:', '=')):
    g.tap_label(t)
    d = g.draw()
    y1 = min(int(v.y) for v in d if str(v.s).strip().startswith(first))
    line2 = min(int(v.y) for v in d if str(v.s).strip().startswith(second) and int(v.y) > y1)
    ey = min(int(v.y) for v in d if str(v.s) == 'Edit')
    edit = max(int(r.y) for r in g.rects() if int(r.y) <= ey < int(r.y) + int(r.h))   # the button's top edge
    assert line2 + READER_MEDIUM <= edit, (t, line2, edit)
    print('ok', t, line2, edit)
print('graph layout tests passed')
