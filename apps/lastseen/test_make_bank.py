"""Offline test of Last Seen's banks: every case parses (in Python and in the app's src/case.lua),
its house is sound (connected rooms, each with room for its name, one person a row and column,
nobody on blocking furniture, exactly one suspect alone with the victim), its clues are true and
of the level's kinds, the reasoning solver places everyone with no guessing, a sample has one
answer by brute force and no clue to spare, and every clue is worded from the templates.

  python -I apps/lastseen/test_make_bank.py
"""
import importlib.util, os, sys
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('make_bank', os.path.join(HERE, 'make_bank.py'))
mb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mb)

themes = mb.load_themes()
DATA = os.path.join(HERE, 'data')


def rc(case, i):
    return divmod(i, case.n)


def holds(case, c, pos):
    """the clue against positions pos[p] = cell, written apart from make_bank's Case.true"""
    n, t = case.n, c[0]
    r, col = rc(case, pos[c[1]])
    cells_of = lambda f: [i for i in range(n * n) if case.furn[i] == f]
    if t == 'R':
        return case.room[pos[c[1]]] == c[2]
    if t == 'Q':
        return case.room[pos[c[1]]] != c[2]
    if t == 'F':
        return case.furn[pos[c[1]]] == c[2]
    if t == 'A':
        return any(abs(rc(case, i)[0] - r) + abs(rc(case, i)[1] - col) == 1 for i in cells_of(c[2]))
    if t == 'W':
        return any(rc(case, i)[0] == r for i in cells_of(c[2]))
    if t == 'K':
        return any(rc(case, i)[1] == col for i in cells_of(c[2]))
    if t == 'E':
        return [r == 0, r == n - 1, col == 0, col == n - 1][c[2]]
    if t == 'D':
        r2, c2 = rc(case, pos[c[2]])
        return [r < r2, r > r2, col < c2, col > c2][c[3]]
    if t == 'M':
        return case.room[pos[c[1]]] == case.room[pos[c[2]]]
    if t == 'X':
        return all(not (abs(rc(case, pos[q])[0] - r) == 1 and abs(rc(case, pos[q])[1] - col) == 1)
                   for q in range(n) if q != c[1])
    raise ValueError(t)


def who(c):
    return [c[1], c[2]] if c[0] in 'DM' else ([q for q in range(20)] if c[0] == 'X' else [c[1]])


def count_answers(case, clues, stop=2):
    """placements with one person a row and column, nobody on blocking furniture, every clue true"""
    n = case.n
    free = [i for i in range(n * n) if not mb.FURN_BLOCK[case.furn[i]]]
    pos, rows, cols, found = [None] * n, set(), set(), [0]

    def ready(c, k):
        if c[0] == 'X':
            return k == n
        return all(p < k for p in who(c))

    by_k = {k: [c for c in clues if ready(c, k) and not ready(c, k - 1)] for k in range(1, n + 1)}

    def go(p):
        if found[0] >= stop:
            return
        if p == n:
            found[0] += 1
            return
        for i in free:
            r, c = divmod(i, n)
            if r in rows or c in cols:
                continue
            pos[p] = i
            if all(holds(case, cl, pos) for cl in by_k[p + 1]):
                rows.add(r); cols.add(c)
                go(p + 1)
                rows.discard(r); cols.discard(c)
            pos[p] = None
    go(0)
    return found[0]


def connected(cells, n):
    cells = set(cells)
    seen, todo = set(), [min(cells)]
    while todo:
        i = todo.pop()
        if i in seen:
            continue
        seen.add(i)
        r, c = divmod(i, n)
        for dr, dc in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            rr, cc = r + dr, c + dc
            if 0 <= rr < n and 0 <= cc < n and rr * n + cc in cells:
                todo.append(rr * n + cc)
    return seen == cells


# the app's parser and wording, under Lua
L = lua54.LuaRuntime(unpack_returned_tuples=True)
L.execute(f'''
local mods = {{ themes = [[{os.path.join(HERE, 'src', 'themes.lua').replace(os.sep, '/')}]] }}
local loaded = {{}}
function require(n) if not loaded[n] then loaded[n] = dofile(mods[n]) end return loaded[n] end
Case = dofile([[{os.path.join(HERE, 'src', 'case.lua').replace(os.sep, '/')}]])
''')
Case = L.globals().Case

longest = ''
for lv in mb.LEVELS:
    name, n, (kmin, kmax), most, tier, kinds = lv.name, lv.n, lv.rooms, lv.most, lv.tier, lv.kinds
    lines = open(os.path.join(DATA, name + '.txt'), encoding='ascii').read().split('\n')[:-1]
    assert len(lines) == 200, (name, len(lines))
    assert len({len(l) for l in lines}) == 1 and len(set(lines)) == len(lines), name
    counts = []
    for li, line in enumerate(lines):
        case, clues = mb.decode(line, themes)
        assert case.n == n and kmin <= case.k <= kmax, (name, li)
        assert mb.encode(case, clues) == line.rstrip('.'), (name, li)
        # the house
        for g in range(case.k):
            cells = [i for i in range(n * n) if case.room[i] == g]
            assert cells and connected(cells, n), (name, li, 'room', g)
            assert any(i % n < n - 1 and case.room[i + 1] == g for i in cells), (name, li, 'no room for the name', g)
        assert len(set(case.roomnames)) == case.k
        assert sorted(rc(case, p)[0] for p in case.pos) == list(range(n)), (name, li, 'rows')
        assert sorted(rc(case, p)[1] for p in case.pos) == list(range(n)), (name, li, 'columns')
        assert not any(mb.FURN_BLOCK[case.furn[p]] for p in case.pos), (name, li, 'on blocking furniture')
        vroom = case.room[case.pos[n - 1]]
        with_victim = [p for p in range(n - 1) if case.room[case.pos[p]] == vroom]
        assert len(with_victim) == 1, (name, li, 'suspects with the victim', with_victim)
        assert all(f == 0 or f in themes[case.theme]['furn'] for f in case.furn), (name, li)
        # the clues
        assert len(clues) <= most, (name, li, len(clues))
        for c in clues:
            assert c[0] in kinds, (name, li, c)
            assert holds(case, c, case.pos), (name, li, c)
            assert case.true(c), (name, li, c)
            if c[0] == 'M':
                assert n - 1 not in (c[1], c[2]), 'no "same room as the victim": it names the culprit'
        assert mb.solve(case, clues, tier)[0] == 'solved', (name, li)
        counts.append(len(clues))
        # the app reads the same case and words every clue
        p = Case.parse(line)
        assert p is not None and int(p.n) == n and int(p.k) == case.k and len(p.clues) == len(clues), (name, li)
        for q in range(n):
            assert int(p.sol[q + 1]) == case.pos[q] + 1, (name, li)
        assert int(Case.culprit(p)) == with_victim[0] + 1
        for ci in range(len(clues)):
            s = str(Case.text(p, p.clues[ci + 1]))
            assert s.endswith('.') and '%' not in s and 'nil' not in s and s[0].isupper(), s
            longest = max(longest, s, key=len)
    for li in range(0, len(lines), 10):
        case, clues = mb.decode(lines[li], themes)
        assert count_answers(case, clues) == 1, (name, li, 'not unique')
    for li in range(0, len(lines), 20):
        case, clues = mb.decode(lines[li], themes)
        for c in clues:
            rest = [x for x in clues if x is not c]
            assert mb.solve(case, rest, tier)[0] != 'solved', (name, li, 'a clue to spare', c)
    print(f'{name}: {len(lines)} cases, clues {min(counts)}-{max(counts)}, sample unique by brute force')
print('the longest clue:', longest)
print('all good')
