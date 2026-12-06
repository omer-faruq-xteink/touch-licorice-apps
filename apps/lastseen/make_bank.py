"""Last Seen banks -> data/<level>.txt, one case a line (all lines of a bank the same length, so
the app seeks straight to case N).

A case: a house on an n x n grid from a theme in src/themes.lua, split into k rooms (random
connected regions, each with two cells side by side for its name), furniture on some cells
(blocking: table, bookshelf, piano, plant, wine rack; standable: chair, sofa, bed, rug), and n
people: suspects A.. and the victim, one in each row and column, nobody on blocking furniture,
exactly one suspect in the victim's room (the culprit). True clues are added at random until a
solver doing the player's reasoning places everyone, then each clue is dropped that is not
needed. Our own generator and themes, no third-party puzzles.

    easy    5 x 5, 3-4 rooms      medium  6 x 6, 4-5 rooms      hard    7 x 7, 5-6 rooms

The line:  T n k, then n digits: which of the two people of each letter (A, B, ...) and lastly
which victim (0-2); k base-36 digits: the rooms' names (their place in the theme); n*n digits:
the room of each cell (row by row, 0-based); n*n digits: the furniture of each cell (0 none,
1-9 the theme file's kinds); 2n digits: row and column of each person (A, B, ..., the victim
last); then ':' and the clues, ',' between them, padded with '.' to the bank's width. In a clue p
and q are people (0-based, the victim n - 1):

    Rpr  p was in room r              Qpr  p was not in room r
    Fpf  p was on furniture f         Apf  p was next to (beside, not diagonal) an f
    Wpf  p was in a row with an f     Kpf  p was in a column with an f
    Epd  p was in the top row, bottom row, left or right column (d = 0..3)
    Dpqd p was somewhere north, south, west or east of q (d = 0..3: a row above / below,
         a column to the left / right; one person a row and column, so never the same line)
    Mpq  p and q were in the same room (never the victim: that would name the culprit)
    Xp   nobody was diagonally next to p (nobody can be beside p: they would share a line)

The reasoning (Solver), each person's possible cells narrowed until one is left:
  tier 1 (all levels)
  - a person can never be on blocking furniture; Q, R, F, A, W, K, E clues keep their cells
  - a person whose cells all lie in one row (column) takes it: nobody else there
  - a row (column) only one person can still be in is theirs
  - D: p's row must be above some row q can still have, and so on; M: p's cell needs a cell of
    q in the same room (not in p's row or column), both ways; X: a cell for p is out when some
    person's cells all lie diagonally next to it, and the other way round
  tier 2 (medium): two people whose cells lie in the same two rows (columns) take them
  tier 3 (hard): the same for three people
A case is kept when this places everyone: its answer is then the only one (and make_bank checks
it by brute force too). Clue kinds by level are in LEVELS.

  python -I apps/lastseen/make_bank.py [COUNT]     # default 200 a level
"""
import collections, itertools, os, random, sys, time

from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
Level = collections.namedtuple('Level', 'name n rooms most seed tier need kinds')
LEVELS = [  # need: the case is not placed without that tier's reasoning; the clue kinds, how often each is drawn
    Level('easy', 5, (3, 4), 9, 5101, 1, 1, {'R': 2, 'Q': 2, 'F': 2, 'A': 2, 'E': 2}),
    Level('medium', 6, (4, 5), 12, 6202, 2, 1, {'R': 1, 'Q': 2, 'F': 2, 'A': 2, 'E': 1, 'W': 2, 'K': 2, 'D': 2, 'M': 2}),
    Level('hard', 7, (5, 6), 15, 7303, 3, 2, {'R': 1, 'Q': 2, 'F': 1, 'A': 2, 'E': 1, 'W': 2, 'K': 2, 'D': 3, 'M': 2, 'X': 2}),
]
B36 = '0123456789abcdefghijklmnopqrstuvwxyz'


def _lua_themes():
    L = lua54.LuaRuntime(unpack_returned_tuples=True)
    return L.execute(open(os.path.join(HERE, 'src', 'themes.lua'), encoding='utf-8').read())


_T = _lua_themes()
FURN_BLOCK = [False] + [bool(_T.furniture[i].block) for i in range(1, len(_T.furniture) + 1)]
BLOCKING = [f for f in range(1, len(FURN_BLOCK)) if FURN_BLOCK[f]]
STANDING = [f for f in range(1, len(FURN_BLOCK)) if not FURN_BLOCK[f]]


def load_themes():
    out = []
    for i in range(1, len(_T.themes) + 1):
        th = _T.themes[i]
        out.append({'rooms': len(th.rooms), 'cast': [len(th.cast[j]) for j in range(1, len(th.cast) + 1)],
                    'victims': len(th.victims), 'furn': [int(th.furn[j]) for j in range(1, len(th.furn) + 1)]})
    return out


class Case:
    """theme, n, k, names (n digits), roomnames (k), room[cell], furn[cell], pos[person] = cell"""

    def __init__(self, theme, n, k, names, roomnames, room, furn, pos):
        self.theme, self.n, self.k, self.names, self.roomnames = theme, n, k, names, roomnames
        self.room, self.furn, self.pos = room, furn, pos

    def rc(self, i):
        return divmod(i, self.n)

    def true(self, c):
        n, t = self.n, c[0]
        cell = self.pos[c[1]]
        r, col = self.rc(cell)
        if t == 'R':
            return self.room[cell] == c[2]
        if t == 'Q':
            return self.room[cell] != c[2]
        if t == 'F':
            return self.furn[cell] == c[2]
        if t in 'AWK':
            return cell in unary_cells(self, c)
        if t == 'E':
            return cell in unary_cells(self, c)
        if t == 'D':
            r2, c2 = self.rc(self.pos[c[2]])
            return [r < r2, r > r2, col < c2, col > c2][c[3]]
        if t == 'M':
            return self.room[cell] == self.room[self.pos[c[2]]]
        if t == 'X':
            return not any(self.pos[q] in diag(n, cell) for q in range(n) if q != c[1])
        raise ValueError(t)


def diag(n, i):
    r, c = divmod(i, n)
    return {rr * n + cc for rr, cc in ((r - 1, c - 1), (r - 1, c + 1), (r + 1, c - 1), (r + 1, c + 1))
            if 0 <= rr < n and 0 <= cc < n}


def beside(n, i):
    r, c = divmod(i, n)
    return {rr * n + cc for rr, cc in ((r - 1, c), (r + 1, c), (r, c - 1), (r, c + 1)) if 0 <= rr < n and 0 <= cc < n}


def unary_cells(case, c):
    """the cells a one-person clue allows"""
    n, t = case.n, c[0]
    allc = range(n * n)
    if t == 'R':
        return {i for i in allc if case.room[i] == c[2]}
    if t == 'Q':
        return {i for i in allc if case.room[i] != c[2]}
    if t == 'F':
        return {i for i in allc if case.furn[i] == c[2]}
    if t == 'A':
        return {j for i in allc if case.furn[i] == c[2] for j in beside(n, i)}
    if t == 'W':
        rows = {i // n for i in allc if case.furn[i] == c[2]}
        return {i for i in allc if i // n in rows}
    if t == 'K':
        cols = {i % n for i in allc if case.furn[i] == c[2]}
        return {i for i in allc if i % n in cols}
    if t == 'E':
        d = c[2]
        return {i for i in allc if [i // n == 0, i // n == n - 1, i % n == 0, i % n == n - 1][d]}
    return None


class Contra(Exception):
    pass


class Solver:
    def __init__(self, case, tier):
        self.case, self.tier, self.n = case, tier, case.n
        free = {i for i in range(case.n * case.n) if not FURN_BLOCK[case.furn[i]]}
        self.dom = [set(free) for _ in range(case.n)]
        self.binary = []
        self.changed = False

    def copy(self):
        s = Solver.__new__(Solver)
        s.case, s.tier, s.n, s.changed = self.case, self.tier, self.n, False
        s.dom = [set(d) for d in self.dom]
        s.binary = list(self.binary)
        return s

    def keep(self, p, cells):
        d = self.dom[p]
        nd = d & cells
        if nd != d:
            if not nd:
                raise Contra()
            self.dom[p] = nd
            self.changed = True

    def drop(self, p, cells):
        self.keep(p, self.dom[p] - cells)

    def add(self, c):
        cells = unary_cells(self.case, c)
        if cells is not None:
            self.keep(c[1], cells)
        else:
            self.binary.append(c)

    def done(self):
        return all(len(d) == 1 for d in self.dom)

    def line_cells(self, axis, v):
        n = self.n
        return {i for i in range(n * n) if (i // n if axis == 0 else i % n) == v}

    def lines(self):
        n = self.n
        for axis in (0, 1):
            f = (lambda i: i // n) if axis == 0 else (lambda i: i % n)
            for p in range(n):
                vs = {f(i) for i in self.dom[p]}
                if len(vs) == 1:
                    v = vs.pop()
                    for q in range(n):
                        if q != p:
                            self.drop(q, self.line_cells(axis, v))
            for v in range(n):
                who = [p for p in range(n) if any(f(i) == v for i in self.dom[p])]
                if not who:
                    raise Contra()
                if len(who) == 1:
                    self.keep(who[0], self.line_cells(axis, v))

    def subsets(self, size):
        n = self.n
        for axis in (0, 1):
            f = (lambda i: i // n) if axis == 0 else (lambda i: i % n)
            vals = [{f(i) for i in self.dom[p]} for p in range(n)]
            open_ = [p for p in range(n) if len(vals[p]) > 1]
            for group in itertools.combinations(open_, size):
                u = set().union(*(vals[p] for p in group))
                if len(u) < size:
                    raise Contra()
                if len(u) == size:
                    cells = set().union(*(self.line_cells(axis, v) for v in u))
                    for q in range(n):
                        if q not in group:
                            self.drop(q, cells)

    def pair_rule(self, c):
        n, case, t = self.n, self.case, c[0]
        if t == 'D':
            p, q, d = c[1], c[2], c[3]
            f = (lambda i: i // n) if d < 2 else (lambda i: i % n)
            before = d in (0, 2)                    # p's line is smaller than q's
            if not before:
                p, q = q, p
            hi = max(f(i) for i in self.dom[q])
            self.keep(p, {i for i in self.dom[p] if f(i) < hi})
            lo = min(f(i) for i in self.dom[p])
            self.keep(q, {i for i in self.dom[q] if f(i) > lo})
        elif t == 'M':
            for p, q in ((c[1], c[2]), (c[2], c[1])):
                ok = set()
                for i in self.dom[p]:
                    ri, ci = divmod(i, n)
                    if any(case.room[j] == case.room[i] and j // n != ri and j % n != ci for j in self.dom[q]):
                        ok.add(i)
                self.keep(p, ok)
        elif t == 'X':
            p = c[1]
            for q in range(n):
                if q == p:
                    continue
                self.keep(p, {i for i in self.dom[p] if not self.dom[q] <= diag(n, i)})
                self.keep(q, {i for i in self.dom[q] if not self.dom[p] <= diag(n, i)})

    def run(self):
        try:
            while True:
                self.changed = False
                self.lines()
                for c in self.binary:
                    self.pair_rule(c)
                if not self.changed and self.tier >= 2:
                    self.subsets(2)
                if not self.changed and self.tier >= 3:
                    self.subsets(3)
                if not self.changed:
                    break
        except Contra:
            return 'contradiction'
        return 'solved' if self.done() else 'stuck'


def solve(case, clues, tier):
    s = Solver(case, tier)
    try:
        for c in clues:
            s.add(c)
    except Contra:
        return 'contradiction', s
    return s.run(), s


def count_answers(case, clues, stop=2):
    """brute force: placements that keep every rule and clue (at most stop)"""
    n = case.n
    s = Solver(case, 1)
    for c in clues:
        s.add(c)
    dom = [sorted(d) for d in s.dom]
    pos, rows, cols, found = [None] * n, set(), set(), [0]
    probe = Case(case.theme, n, case.k, case.names, case.roomnames, case.room, case.furn, pos)
    last = lambda c: n - 1 if c[0] == 'X' else max(c[1], c[2])
    at = [[c for c in s.binary if last(c) == p] for p in range(n)]

    def go(p):
        if found[0] >= stop:
            return
        if p == n:
            found[0] += 1
            return
        for i in dom[p]:
            r, c = divmod(i, n)
            if r in rows or c in cols:
                continue
            pos[p] = i
            if all(probe.true(cl) for cl in at[p]):
                rows.add(r); cols.add(c)
                go(p + 1)
                rows.discard(r); cols.discard(c)
        pos[p] = None
    go(0)
    return found[0]


def make_rooms(rng, n, k):
    """k random connected rooms covering the grid, none tiny or huge, each with two cells side by
    side (for its name); None when the draw fails"""
    cells = n * n
    room = [-1] * cells
    seeds = rng.sample(range(cells), k)
    for g, i in enumerate(seeds):
        room[i] = g
    size = [1] * k
    cap = (2 * cells) // k
    left = cells - k
    while left:
        opts = []
        for i in range(cells):
            if room[i] < 0:
                for j in beside(n, i):
                    g = room[j]
                    if g >= 0 and size[g] < cap:
                        opts.append((i, g))
        if not opts:
            return None
        sm = min(size[g] for _i, g in opts)
        # the smaller rooms grow first now and then, so sizes stay even-ish
        if rng.random() < 0.5:
            opts = [o for o in opts if size[o[1]] == sm] or opts
        i, g = rng.choice(opts)
        room[i] = g
        size[g] += 1
        left -= 1
    if min(size) < 3:
        return None
    for g in range(k):
        if not any(room[i] == g and i % n < n - 1 and room[i + 1] == g for i in range(cells)):
            return None
    return room


def all_clues(case, kinds):
    """every true clue of the given kinds"""
    n, out = case.n, []
    victim = n - 1
    present = set(case.furn)
    for p in range(n):
        cell = case.pos[p]
        r, col = case.rc(cell)
        if 'R' in kinds:
            out.append(('R', p, case.room[cell]))
        if 'Q' in kinds:
            out += [('Q', p, g) for g in range(case.k) if g != case.room[cell]]
        if 'F' in kinds and case.furn[cell]:
            out.append(('F', p, case.furn[cell]))
        for t in 'AWK':
            if t in kinds:
                for f in BLOCKING:
                    if f in present and case.true((t, p, f)):
                        out.append((t, p, f))
        if 'E' in kinds:
            out += [('E', p, d) for d in range(4) if case.true(('E', p, d))]
        if 'D' in kinds:
            for q in range(n):
                if q != p:
                    out += [('D', p, q, d) for d in range(4) if case.true(('D', p, q, d))]
        if 'M' in kinds and p != victim:
            out += [('M', p, q) for q in range(p + 1, victim) if case.true(('M', p, q))]
        if 'X' in kinds and case.true(('X', p)):
            out.append(('X', p))
    return out


def make_case(rng, themes, lv):
    n = lv.n
    while True:
        ti = rng.randrange(len(themes))
        th = themes[ti]
        k = rng.randint(*lv.rooms)
        room = make_rooms(rng, n, k)
        if room is None:
            continue
        rows, cols = rng.sample(range(n), n), rng.sample(range(n), n)
        pos = [rows[p] * n + cols[p] for p in range(n)]
        vroom = room[pos[n - 1]]
        if sum(1 for p in range(n - 1) if room[pos[p]] == vroom) != 1:
            continue
        # furniture: one or two blocking pieces a room on free cells, seats under some people
        furn = [0] * (n * n)
        taken = set(pos)
        block = [f for f in th['furn'] if FURN_BLOCK[f]]
        stand = [f for f in th['furn'] if not FURN_BLOCK[f]]
        for g in range(k):
            free = [i for i in range(n * n) if room[i] == g and i not in taken]
            want = min(len(free), rng.choice((1, 1, 2, 2, 3)))
            for i in rng.sample(free, want):
                furn[i] = rng.choice(block)
        for p in range(n):
            if rng.random() < 0.45:
                furn[pos[p]] = rng.choice(stand)
        empty = [i for i in range(n * n) if furn[i] == 0 and i not in taken]
        for i in rng.sample(empty, min(len(empty), rng.randint(1, 3))):
            furn[i] = rng.choice(stand)
        names = [rng.randrange(th['cast'][p]) for p in range(n - 1)] + [rng.randrange(th['victims'])]
        roomnames = rng.sample(range(th['rooms']), k)
        case = Case(ti, n, k, names, roomnames, room, furn, pos)
        # clues at random (weighted by kind) while they narrow something, until all are placed
        pool = collections.defaultdict(list)
        for c in all_clues(case, lv.kinds):
            pool[c[0]].append(c)
        cands = []
        while pool:                                 # a kind by its weight, then one of its clues
            kinds = sorted(pool)
            t = rng.choices(kinds, [lv.kinds[x] for x in kinds])[0]
            cands.append(pool[t].pop(rng.randrange(len(pool[t]))))
            if not pool[t]:
                del pool[t]
        s = Solver(case, lv.tier)
        clues = []
        for c in cands:
            assert case.true(c), c
            t = s.copy()
            t.add(c)
            r = t.run()
            assert r != 'contradiction', (c, clues)
            if t.dom != s.dom:
                clues.append(c)
                s = t
                if r == 'solved':
                    break
        if not s.done():
            continue
        rng.shuffle(clues)
        for c in list(clues):
            rest = [x for x in clues if x is not c]
            if solve(case, rest, lv.tier)[0] == 'solved':
                clues = rest
        if len(clues) > lv.most:
            continue
        if lv.need > 1 and solve(case, clues, lv.need - 1)[0] == 'solved':
            continue
        if count_answers(case, clues) != 1:
            raise AssertionError('solver placed everyone but the answer is not unique')
        rank = 'REFAWKQDMX'
        clues.sort(key=lambda c: rank.index(c[0]))
        return case, clues


def encode(case, clues):
    s = [B36[case.theme], str(case.n), str(case.k), ''.join(str(x) for x in case.names),
         ''.join(B36[x] for x in case.roomnames), ''.join(str(x) for x in case.room),
         ''.join(str(x) for x in case.furn), ''.join(f'{p // case.n}{p % case.n}' for p in case.pos)]
    return ''.join(s) + ':' + ','.join(c[0] + ''.join(str(x) for x in c[1:]) for c in clues)


def decode(line, themes):
    line = line.rstrip('\r\n').rstrip('.')
    head, cl = line.split(':')
    ti, n, k = B36.index(head[0]), int(head[1]), int(head[2])
    pos = 3
    names = [int(ch) for ch in head[pos:pos + n]]; pos += n
    roomnames = [B36.index(ch) for ch in head[pos:pos + k]]; pos += k
    room = [int(ch) for ch in head[pos:pos + n * n]]; pos += n * n
    furn = [int(ch) for ch in head[pos:pos + n * n]]; pos += n * n
    sol = [int(head[pos + 2 * p]) * n + int(head[pos + 2 * p + 1]) for p in range(n)]
    assert pos + 2 * n == len(head), line
    case = Case(ti, n, k, names, roomnames, room, furn, sol)
    clues = [(code[0],) + tuple(int(ch) for ch in code[1:]) for code in cl.split(',')]
    return case, clues


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    themes = load_themes()
    os.makedirs(os.path.join(HERE, 'data'), exist_ok=True)
    t0 = time.time()
    for lv in LEVELS:
        rng = random.Random(lv.seed)
        lines, seen = [], set()
        while len(lines) < count:
            case, clues = make_case(rng, themes, lv)
            line = encode(case, clues)
            if line in seen:
                continue
            seen.add(line)
            lines.append(line)
        width = max(len(l) for l in lines)
        with open(os.path.join(HERE, 'data', lv.name + '.txt'), 'w', encoding='ascii', newline='\n') as f:
            for l in lines:
                f.write(l.ljust(width, '.') + '\n')
        counts = [l.count(',') + 1 for l in lines]
        print(f'{lv.name}: {len(lines)} cases, width {width}, clues {min(counts)}-{max(counts)} '
              f'(mean {sum(counts) / len(counts):.1f}), {time.time() - t0:.0f} s')


if __name__ == '__main__':
    main()
