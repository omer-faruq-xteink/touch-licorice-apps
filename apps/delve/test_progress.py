"""Delve 1.1's progression rules (src/progress.lua) on their own: backgrounds, perks and their
offers, achievements and when they are earned, reward boxes, and the narrator's lines.

  python -I apps/delve/test_progress.py
"""
import os, random, re
import lupa.lua55 as lupa

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, 'src', 'progress.lua')
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)[:300]))
    if not cond:
        fails.append(name)


L = lupa.LuaRuntime(unpack_returned_tuples=True)
P = L.execute(open(SRC, encoding='utf-8').read())


def dice(seed):
    rnd = random.Random(seed)
    return L.table_from({
        'int': lambda a, b: rnd.randint(int(a), int(b)),
        'pick': lambda t: t[rnd.randint(1, len(t))],
        'chance': lambda p: rnd.randint(1, 100) <= int(p),
    })


def lua_list(t): return [t[i] for i in range(1, len(t) + 1)]
def tset(ids): return L.table_from({i: True for i in ids})


# ---------------------------------------------------------------- backgrounds
bgs = lua_list(P.BACKGROUNDS)
check('three backgrounds in order', [b.id for b in bgs] == ['soldier', 'thief', 'apprentice'], [b.id for b in bgs])
check('hp 26/18/16', [b.hp for b in bgs] == [26, 18, 16], [b.hp for b in bgs])
check('recharge 15/12/10', [b.cd for b in bgs] == [15, 12, 10], [b.cd for b in bgs])
check('moves shove/backstab/spark', [b.move for b in bgs] == ['shove', 'backstab', 'spark'])
check('soldier gear t2/t2, thief t1/t1, apprentice dagger and no armour',
      (bgs[0].weapon, bgs[0].armour, bgs[1].weapon, bgs[1].armour, bgs[2].weapon, bgs[2].armour) == (2, 2, 1, 1, 1, None))
check('thief ignore +20, apprentice 2 scrolls', bgs[1].ignore == 20 and bgs[2].scrolls == 2)
check('background(id) and unknown id', P.background('thief').hp == 18 and P.background('wizard') is None)
check('every background has a name and text', all(b.name and b.text for b in bgs))
check('background texts short enough for 3 lines on the reader (<= 70 chars)', all(len(b.text) <= 70 for b in bgs), [len(b.text) for b in bgs])
check('MOVES names', (P.MOVES.shove.name, P.MOVES.backstab.name, P.MOVES.spark.name) == ('Shove', 'Backstab', 'Spark'))
check('MOVES short names for the recharge label', (P.MOVES.shove.short, P.MOVES.backstab.short, P.MOVES.spark.short) == ('Shove', 'Stab', 'Spark'))

# ---------------------------------------------------------------- perks
PERK_IDS = 'skin brawler vamp longtorch nighteyes lucky wind healer keeneye alchemist hardy study sense lightstep stomach'.split()
perks = lua_list(P.PERKS)
check('15 perks in the spec order', [p.id for p in perks] == PERK_IDS, [p.id for p in perks])
check('every perk has a name and text', all(p.name and p.text for p in perks))
check('perk(id)', P.perk('vamp').name == 'Vampiric' and P.perk('nope') is None)

bad = []
for seed in range(200):
    r = dice(seed)
    rnd = random.Random(seed * 7 + 1)
    taken = rnd.sample(PERK_IDS, rnd.randint(0, 15))
    got = lua_list(P.offer(tset(taken), r))
    want = min(3, 15 - len(taken))
    if len(got) != want or len(set(got)) != len(got) or any(g in taken for g in got) or any(g not in PERK_IDS for g in got):
        bad.append((seed, taken, got))
check('offer: up to 3 distinct untaken perks, over 200 seeds', not bad, bad[:2])
check('offer with 14 taken gives the last one', lua_list(P.offer(tset(PERK_IDS[:-1]), dice(1))) == ['stomach'])
check('offer with all taken gives none', len(P.offer(tset(PERK_IDS), dice(1))) == 0)
seen = set()
for seed in range(100):
    seen.update(lua_list(P.offer(tset([]), dice(seed))))
check('offers reach every perk', seen == set(PERK_IDS), set(PERK_IDS) - seen)

# ---------------------------------------------------------------- achievements
ACH_IDS = ('firstblood exterminator taster bookworm goingdown closecall halfway bones hoarder untouched '
           'trolltoll lightsout deepend butcher').split()
achs = lua_list(P.ACH)
check('14 achievements in the spec order', [a.id for a in achs] == ACH_IDS, [a.id for a in achs])
tiers = [a.tier for a in achs]
check('5 bronze, 5 silver, 4 gold', (tiers.count('bronze'), tiers.count('silver'), tiers.count('gold')) == (5, 5, 4), tiers)
check('every achievement has a name and a note', all(a.name and a.note for a in achs))
check('ach(id)', P.ach('trolltoll').tier == 'gold' and P.ach('nope') is None)


def base_G(**kw):
    g = {'kills': 0, 'kk': L.table_from({}), 'depth': 1, 'tasted': False, 'read': 0, 'gold': 0, 'hp': 20,
         'closecall': False, 'clean': False, 'ach': L.table_from({})}
    g.update(kw)
    return L.table_from(g)


check('nothing earned at the start', len(P.earned(base_G())) == 0, lua_list(P.earned(base_G())))
CASES = {
    'firstblood': dict(kills=1, kk=L.table_from({'bat': 1})),
    'exterminator': dict(kills=4, kk=L.table_from({'rat': 4})),
    'taster': dict(tasted=True),
    'bookworm': dict(read=3),
    'goingdown': dict(depth=3),
    'closecall': dict(closecall=True),
    'halfway': dict(depth=6),
    'bones': dict(kills=5, kk=L.table_from({'skeleton': 5})),
    'hoarder': dict(gold=150),
    'untouched': dict(clean=True),
    'trolltoll': dict(kills=1, kk=L.table_from({'troll': 1})),
    'lightsout': dict(kills=1, kk=L.table_from({'wraith': 1})),
    'deepend': dict(depth=9),
    'butcher': dict(kills=40, kk=L.table_from({'bat': 40})),
}
# what else each case earns as a side effect (the depth ones earn the shallower ones, kills earn First Blood)
ALSO = {'exterminator': {'firstblood'}, 'bones': {'firstblood'}, 'trolltoll': {'firstblood'}, 'lightsout': {'firstblood'},
        'butcher': {'firstblood'}, 'halfway': {'goingdown'}, 'deepend': {'goingdown', 'halfway'}}
for aid, kw in CASES.items():
    got = set(lua_list(P.earned(base_G(**kw))))
    check(f'earned: {aid}', got == {aid} | ALSO.get(aid, set()), got)
    have = set(ALSO.get(aid, set())) | {aid}
    got2 = lua_list(P.earned(base_G(ach=tset(have), **kw)))
    check(f'earned: {aid} not again once in G.ach', len(got2) == 0, got2)
check('not earned one short', len(P.earned(base_G(kills=3, kk=L.table_from({'rat': 3}), read=2, gold=149, depth=2))) == 1)
check('Exterminator: 4 rats (10 is hardly ever met: rats live on depths 1-3)', P.ach('exterminator').note.startswith('Four rats'))

# ---------------------------------------------------------------- boxes
def draws(tier, n=300, wt=1, at=1, depth=4, armour=True):
    out = []
    for s in range(n):
        g = base_G(depth=depth, weapon=L.table_from({'t': wt, 'plus': 0}),
                   armour=L.table_from({'t': at, 'plus': 0}) if armour else None)
        it = P.box(tier, g, dice(s))
        out.append({k: it[k] for k in ('k', 't', 'n', 'plus')})
    return out


br = draws('bronze')
check('bronze: healing potion, torch or 20 x depth gold',
      all((d['k'], d['t']) == ('potion', 1) or d['k'] == 'torch' or (d['k'], d['n']) == ('gold', 80) for d in br), br[:5])
check('bronze gives all three', {d['k'] for d in br} == {'potion', 'torch', 'gold'})
sv = draws('silver', wt=2, at=3)
ok = all((d['k'] == 'potion' and 1 <= d['t'] <= 5) or (d['k'] == 'scroll' and 1 <= d['t'] <= 6)
         or (d['k'] == 'weapon' and d['t'] == 3) or (d['k'] == 'armour' and d['t'] == 4) for d in sv)
check('silver: an unknown potion or scroll, or gear exactly one better', ok, sv[:5])
check('silver gives potions, scrolls, weapons and armour', {d['k'] for d in sv} == {'potion', 'scroll', 'weapon', 'armour'})
check('silver gear comes with plus 0', all((d['plus'] or 0) == 0 for d in sv if d['k'] in ('weapon', 'armour')))
sv5 = draws('silver', wt=5, at=5)
check('silver at the top is capped at 5', all(d['t'] == 5 for d in sv5 if d['k'] in ('weapon', 'armour')))
svn = draws('silver', armour=False)
check('silver with no armour gives leather (t1)', all(d['t'] == 1 for d in svn if d['k'] == 'armour'))
gd = draws('gold', wt=2, at=1)
check('gold: gear two better, or a potion of life',
      all((d['k'] == 'weapon' and d['t'] == 4) or (d['k'] == 'armour' and d['t'] == 3) or (d['k'], d['t']) == ('potion', 4) for d in gd), gd[:5])
check('gold gives all three kinds', {d['k'] for d in gd} == {'weapon', 'armour', 'potion'})
def draw_plus(tier, wt, wp, at, ap, n=200):
    out = []
    for s in range(n):
        g = base_G(weapon=L.table_from({'t': wt, 'plus': wp}), armour=L.table_from({'t': at, 'plus': ap}))
        it = P.box(tier, g, dice(s))
        if it.k in ('weapon', 'armour'): out.append((it.k, it.t, it.plus))
    return out
tp = draw_plus('gold', 5, 2, 5, 1)
check('gold at the top: +2 on your own plus', all(p == (('weapon', 5, 4) if k == 'weapon' else ('armour', 5, 3)) for p in tp for k in [p[0]]) and tp, tp[:4])
tp = draw_plus('silver', 5, 3, 2, 0)
check('silver at the top: +1 on your own plus', all(p == ('weapon', 5, 4) or p == ('armour', 3, 0) for p in tp) and tp, tp[:4])
gd4 = draws('gold', wt=4, at=5)
check('gold capped at 5, plus 2 at the top', all((d['t'], d['plus']) == (5, 0) for d in gd4 if d['k'] == 'weapon')
      and all((d['t'], d['plus']) == (5, 2) for d in gd4 if d['k'] == 'armour'), gd4[:6])

# ---------------------------------------------------------------- narrator
ok = True
for depth in range(1, 11):
    lines = {P.depth_line(depth, dice(s)) for s in range(30)}
    if not lines or any(not isinstance(x, str) or not x for x in lines) or len(lines) < 2:
        ok = False
        print('  depth', depth, lines)
check('every depth 1..10 has 2-3 lines', ok)
check('moments: poison, lowhp, dragon', all(isinstance(P.MOMENTS[k], str) and P.MOMENTS[k] for k in ('poison', 'lowhp', 'dragon')))

# ---------------------------------------------------------------- device limits
src = open(SRC, encoding='utf-8').read()
big = [n for n in re.findall(r'(?<![\w.])\d+(?![\w.])', src) if int(n) > 2**31 - 1]
check('no integer literal past 2^31-1 (32-bit device)', not big, big)
check('ASCII-only except the narrator mark', all(ord(c) < 128 or c in '»’' for c in src))

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
