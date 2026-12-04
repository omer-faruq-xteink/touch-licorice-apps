"""Delve 1.1 in the game (gamekit harness): backgrounds and their special moves, the background
screen, the move button, today's dungeon unchanged by the choice, and saves (old and new).

  python -I apps/delve/test_progress_game.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402

fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)[:300]))
    if not cond:
        fails.append(name)


g = Game(HERE)
A = lambda: g.api
LAYER_STUB = """
ctx.layers = { create = function(self, w, h)
  local L = { width = w, height = h }
  function L.draw(self, fn) fn(setmetatable({}, { __index = function() return function() end end })) end
  return L
end }
"""
g.L.execute(LAYER_STUB)
G = lambda: A().G()
T, MAP_Y, COLS, ROWS = int(A().T), int(A().MAP_Y), int(A().COLS), int(A().ROWS)
idx = lambda x, y: y * COLS + x + 1
def tile_xy(x, y):
    cx, cy = A().cam()
    return (x - int(cx)) * T + T // 2, MAP_Y + (y - int(cy)) * T + T // 2
def tap_tile(x, y): g.tap(*tile_xy(x, y))
def msgs(): return [str(m) for m in A().msgs().values()]
def floor_tiles():
    return [(x, y) for y in range(ROWS) for x in range(COLS) if int(G().map[idx(x, y)]) != 0]
def clear_level():
    gm = G()
    for i in range(len(gm.mons), 0, -1): gm.mons[i] = None
    for i in range(len(gm['items']), 0, -1): gm['items'][i] = None
def open_spot(width=2):
    """a floor tile with floor `width` tiles to its right and all around it; the hero put there"""
    gm = G()
    for x, y in floor_tiles():
        if 0 < x < COLS - 1 - width and 0 < y < ROWS - 1 and \
           all(int(gm.map[idx(x + a, y + b)]) == 1 for a in range(-1, width + 1) for b in (-1, 0, 1)):
            gm.x, gm.y = x, y
            A().fov()
            return x, y
    raise AssertionError('no open spot')
def fresh(seed, bg):
    A().new_run(seed, None, bg)
    g.api.set_screen('game')
    if A().close: A().close()
    for s in range(1, 30):
        try:
            clear_level(); return open_spot()
        except AssertionError:
            A().new_run(seed + s * 101, None, bg); g.api.set_screen('game')
    raise AssertionError('no level with an open spot')
def mon(kind, x, y, hp=None):
    A().add_monster(kind, x, y)
    m = G().mons[len(G().mons)]
    if hp: m.hp = hp
    A().fov()
    return m
def snapshot():
    gm = G()
    mons = sorted((str(m.kind), int(m.x), int(m.y)) for m in gm.mons.values())
    items = sorted((str(it.k), int(it.x), int(it.y), int(it.t or 0), int(it.n or 0), int(it.plus or 0)) for it in gm['items'].values())
    return [int(v) for v in gm.map.values()], mons, items
def stairs_down():
    gm = G()
    s = [i for i in range(1, COLS * ROWS + 1) if int(gm.map[i]) == 4][0]
    gm.x, gm.y = (s - 1) % COLS, (s - 1) // COLS
    A().go_down()
def bottom_buttons():
    BTN_Y = 726
    return [r for r in g.rects() if int(r.y) == BTN_Y]

# ---------------------------------------------------------------- (a) today's dungeon unchanged
DAY = int(A().mix(20393, 1))
runs = {}
for bg in (None, 'soldier', 'thief', 'apprentice', 'random'):
    A().new_run(DAY, 20393, bg)
    snaps = [snapshot()]
    for _d in (2, 3):
        stairs_down()
        snaps.append(snapshot())
    runs[bg] = snaps
check("today's dungeon: depths 1-3 identical for every background",
      all(runs[bg] == runs[None] for bg in runs), [bg for bg in runs if runs[bg] != runs[None]])

# ---------------------------------------------------------------- (b) starts
A().new_run(5, None, 'soldier'); gm = G()
check('soldier: 26 HP, short sword, studded leather', (int(gm.hp), int(gm.max), int(gm.weapon.t), int(gm.armour.t)) == (26, 26, 2, 2))
A().new_run(5, None, 'thief'); gm = G()
check('thief: 18 HP, dagger, leather', (int(gm.hp), int(gm.max), int(gm.weapon.t), int(gm.armour.t)) == (18, 18, 1, 1))
A().new_run(5, None, 'apprentice'); gm = G()
bag = [(str(it.k), int(it.t)) for it in gm.bag.values()]
check('apprentice: 16 HP, dagger, no armour', (int(gm.hp), int(gm.max), int(gm.weapon.t), gm.armour) == (16, 16, 1, None))
check('apprentice: the potion and 2 scrolls, the scrolls known', bag[0] == ('potion', 1) and [k for k, _t in bag[1:]] == ['scroll', 'scroll']
      and all(gm.known_s[t] for _k, t in bag[1:]), bag)
A().new_run(5, None, None); gm = G()
check('no background: the 1.0 hero', (int(gm.hp), int(gm.weapon.t), int(gm.armour.t), gm.bg) == (20, 1, 1, None))
x, y = fresh(77, 'apprentice')
gm = G()
unknown = [t for t in range(1, 7) if not gm.known_s[t]][0]
gm['items'][1] = g.L.table_from({'k': 'scroll', 't': unknown, 'x': x + 1, 'y': y})
A().step(1, 0)
check('apprentice: a scroll is known when picked up', bool(G().known_s[unknown]) and any('Scroll of' in m for m in msgs()), msgs())
x, y = fresh(77, 'soldier')
gm = G()
unknown = [t for t in range(1, 7) if not gm.known_s[t]][0]
gm['items'][1] = g.L.table_from({'k': 'scroll', 't': unknown, 'x': x + 1, 'y': y})
A().step(1, 0)
check('soldier: a scroll stays unknown', not G().known_s[unknown])

# ---------------------------------------------------------------- (c) the background screen
g.store['run.txt'] = ''
g.restart()
g.tap_label('New run')
t = g.texts()
check('New run opens the background screen', str(A().screen()) == 'class' and all(n in t for n in ('Soldier', 'Thief', 'Apprentice', 'Random')), t)
g.tap_label('Thief')
check('a pick starts that run', str(A().screen()) == 'game' and str(G().bg) == 'thief' and G().daily is None)
g.tap_label('Menu'); g.tap_label('Title')
g.tap_label("Today's dungeon (Sun 1 Nov)"); g.tap_label('Start')
check("Today's dungeon opens the background screen too", str(A().screen()) == 'class')
g.tap_label('Random')
check('Random picks one of the three', str(A().screen()) == 'game' and str(G().bg) in ('soldier', 'thief', 'apprentice') and int(G().daily) > 0)
g.tap_label('Menu'); g.tap_label('Title'); g.tap_label('New run'); g.tap_label('New run')
back = g.L.eval("function(p) return on_input(ctx, {type='key', key='back', phase=p}) end")
back('down'); back('up')
check('Back on the background screen: the title', str(A().screen()) == 'title')
picks = set()
for s in range(40):
    A().new_run(1000 + s, None, 'random')
    picks.add(str(G().bg))
check('Random reaches all three', picks == {'soldier', 'thief', 'apprentice'}, picks)

# ---------------------------------------------------------------- (d) Shove
x, y = fresh(11, 'soldier')
rat = mon('rat', x + 1, y)
rat.awake = True
t0 = int(G().turns)
A().use_move()
check('shove: the rat goes one tile back', (int(rat.x), int(rat.y)) == (x + 2, y), (int(rat.x), int(rat.y)))
check('shove: a turn, recharging', int(G().turns) == t0 + 1 and int(G().cd) == 14, (int(G().turns), int(G().cd)))
hp0 = int(G().hp)
for _k in range(2):
    A().end_turn()
check('shove: the rat skips its next 2 turns', (int(rat.x), int(rat.y)) == (x + 2, y) and int(G().hp) == hp0 and int(rat.stun or 0) == 0)
x, y = fresh(12, 'soldier')
rat = mon('rat', x + 1, y); mon('bat', x + 2, y)
A().use_move()
check('shove blocked: no move, still stunned', (int(rat.x), int(rat.y)) == (x + 1, y) and int(rat.stun or 0) == 2, (int(rat.x), rat.stun))
x, y = fresh(13, 'soldier')
t0 = int(G().turns)
A().use_move()
check('shove with nobody next to you: a message, no turn, no charge', int(G().turns) == t0 and int(G().cd) == 0 and msgs(), msgs())

# ---------------------------------------------------------------- (e) Backstab
bad = []
for s in range(50):
    x, y = fresh(200 + s, 'thief')
    orc = mon('orc', x + 1, y, hp=999)
    t0 = int(G().turns)
    A().use_move()
    if not G().armed or int(G().turns) != t0:
        bad.append(('arm', s)); continue
    r2 = A().rng(1); r2.s = A().R().s
    want = 3 * max(1, int(r2.int(1, 4)) - int(r2.int(0, 3)))
    A().step(1, 0)
    if 999 - int(orc.hp) != want or G().armed or int(G().cd) != 11:
        bad.append((s, 999 - int(orc.hp), want, G().armed, int(G().cd)))
check('backstab on an unaware monster: a sure hit for 3 x the roll, then recharging', not bad, bad[:3])
x, y = fresh(300, 'thief')
orc = mon('orc', x + 1, y, hp=999)
orc.awake = True
A().use_move()
A().step(1, 0)
check('backstab on an aware monster: a normal blow, still armed', bool(G().armed) and int(G().cd) == 0)

# ---------------------------------------------------------------- (f, g) Spark and the button
x, y = fresh(400, 'apprentice')
t0 = int(G().turns)
A().use_move()
check('spark with nothing in sight: a message, no turn, no charge', int(G().turns) == t0 and int(G().cd) == 0 and msgs(), msgs())
check('the fifth button reads Spark', 'Spark' in g.texts() and len(bottom_buttons()) == 5, g.texts())
bat = mon('bat', x + 2, y, hp=99)
A().use_move()
check('spark hits the nearest monster in sight, never misses', 99 - 6 <= int(bat.hp) <= 99 - 3 and int(G().turns) == t0 + 1 and int(G().cd) == 9,
      (int(bat.hp), int(G().cd)))
check('the button reads Spark 9 after use', 'Spark 9' in g.texts(), g.texts())
clear_level()
for _k in range(9):
    A().end_turn()
check('the button reads Spark when ready', 'Spark' in g.texts() and int(G().cd) == 0, g.texts())
G().lvl = 5
bat = mon('bat', x + 2, y, hp=99)
lo = []
for _k in range(30):
    G().cd = 0; G().hp = G().max
    bat.hp, bat.x, bat.y = 99, x + 2, y
    A().fov()
    A().use_move()
    lo.append(99 - int(bat.hp))
check('spark: +1 per two levels (level 5: 5-8)', min(lo) >= 5 and max(lo) <= 8, lo)

# ---------------------------------------------------------------- (h) a 1.0.x save
A().new_run(4242, None, None)
g.api.set_screen('game')
A().save()
old = '\n'.join(l for l in g.store['run.txt'].split('\n') if not l.startswith(('bg=', 'cd=', 'armed=', 'prng=')))
g.store['run.txt'] = old
g.restart()
g.tap_label('Continue')
check('a 1.0 save loads', str(A().screen()) == 'game' and G().bg is None)
check('a 1.0 save shows four buttons', len(bottom_buttons()) == 4, len(bottom_buttons()))
for _k in range(5):
    A().end_turn()
g.no_err()

# ---------------------------------------------------------------- (i) save and Continue
A().new_run(999, None, 'thief')
g.api.set_screen('game')
G().cd, G().armed = 5, True
for _k in range(7): A().PD().next()
ps = int(A().PD().s)
A().save()
g.restart()
g.tap_label('Continue')
check('Continue keeps bg, cd, armed and the progression dice',
      (str(G().bg), int(G().cd), bool(G().armed), int(A().PD().s)) == ('thief', 5, True, ps),
      (G().bg, G().cd, G().armed, A().PD().s, ps))
g.no_err()

# ================================================================ Task 3: perks
PERKS = {'skin': 'Thick Skin', 'brawler': 'Brawler', 'vamp': 'Vampiric', 'longtorch': 'Long Torch', 'nighteyes': 'Night Eyes',
         'lucky': 'Lucky', 'wind': 'Second Wind', 'healer': 'Quick Healer', 'keeneye': 'Keen Eye', 'alchemist': 'Alchemist',
         'hardy': 'Hardy', 'study': 'Quick Study', 'sense': 'Treasure Sense', 'lightstep': 'Light Step', 'stomach': 'Iron Stomach'}
xp_next = lambda l: 5 * l * (l + 3) // 2
def level_up(n=1):
    gm = G()
    gm.xp = xp_next(int(gm.lvl)) - 1
    A().gain_xp(1)
    for _k in range(n - 1):
        gm.xp = xp_next(int(gm.lvl)) - 1
        A().gain_xp(1)
def offers(): return [str(v) for v in G().offers.values()] if G().offers else []
def box_title(): return [s for s in g.texts() if 'choose a perk' in s]

x, y = fresh(500, 'soldier')
level_up()
tap_tile(x, y)                                            # any action: the box opens after it
t = g.texts()
check('a level-up opens a perk box with three perks', len(box_title()) == 1 and len(offers()) == 3
      and all(PERKS[i] in t for i in offers()), (t, offers()))
check('each perk with what it does', all(any(s.startswith(PERKS[i] + ': ') for s in t) for i in offers()), t)
o0 = offers()
back('down'); back('up')
check('Back leaves the box open', len(box_title()) == 1 and offers() == o0)
g.tap(5, 5)
check('a tap outside leaves it open', len(box_title()) == 1 and offers() == o0)
G().offers = g.L.table_from({1: 'hardy', 2: 'skin', 3: 'vamp'})
A().close(); A().boxes()                                  # the box again, with these three
mx = int(G().max)
g.tap_label('Hardy')
check('picking Hardy: +8 max HP, the box closes', int(G().max) == mx + 8 and not box_title() and G().perks.hardy and not G().offers)

x, y = fresh(501, 'thief')
taken, bad = [], []
for k in range(16):
    level_up()
    A().boxes()
    o = offers()
    if k < 15:
        if not o or any(i in taken for i in o) or len(set(o)) != len(o) or len(o) != min(3, 15 - k):
            bad.append((k, o, taken))
        if o:
            g.tap_label(PERKS[o[0]]); taken.append(o[0])
    elif o or box_title():
        bad.append(('16th', o))
check('a taken perk is never offered again; all 15 then no more boxes', not bad and len(set(taken)) == 15, bad[:3])

x, y = fresh(502, 'apprentice')
G().xp = 0
A().gain_xp(xp_next(3))                                   # level 1 -> 4 at once
A().boxes()
titles = []
for _k in range(4):
    bt = box_title()
    if not bt: break
    titles.append(bt[0])
    g.tap_label(PERKS[offers()[0]])
check('three levels at once: three boxes in turn', int(G().lvl) == 4 and len(titles) == 3 and len(set(titles)) == 3 and len(list(G().perks.values())) == 3,
      (int(G().lvl), titles))

x, y = fresh(503, 'soldier')
level_up()
A().boxes()
o0 = offers()
g.g.on_leave()
g.restart()
g.tap_label('Continue')
check('leaving with a box open: Continue shows the same three', offers() == o0 and len(box_title()) == 1, (offers(), o0, g.texts()))
g.tap_label(PERKS[o0[1]])
check('and a pick there works', bool(G().perks[o0[1]]) and not box_title())

# the effects
x, y = fresh(510, 'soldier')
d0 = int(A().hero_def()); lo0, hi0 = A().hero_dmg_range(); h0 = int(A().hero_hit()); r0 = int(A().radius())
for p in ('skin', 'brawler', 'keeneye', 'nighteyes'): A().choose_perk(p)
lo1, hi1 = A().hero_dmg_range()
check('Thick Skin: def +1', int(A().hero_def()) == d0 + 1)
check('Brawler: damage +1 both ends', (int(lo1), int(hi1)) == (int(lo0) + 1, int(hi0) + 1))
check('Keen Eye: to hit +10', int(A().hero_hit()) == h0 + 10)
check('Night Eyes: light +1', int(A().radius()) == r0 + 1)
G().armour = None
check('Thick Skin with no armour: def 1', int(A().hero_def()) == 1)

x, y = fresh(511, 'soldier')
A().choose_perk('vamp')
G().hp = 10
rat = mon('rat', x + 1, y)
A().kill(rat)
check('Vampiric: +1 HP per kill', int(G().hp) == 11, int(G().hp))
G().hp = G().max
A().kill(mon('rat', x + 1, y))
check('Vampiric: not past max', int(G().hp) == int(G().max))

x, y = fresh(512, 'thief')
A().choose_perk('wind')
troll = mon('troll', x + 1, y, hp=999); troll.awake = True
saved = None
for _k in range(60):
    G().hp = 1
    A().end_turn()
    if G().wind is not None: saved = (int(G().hp), str(A().screen())); break
check('Second Wind: the first killing blow leaves 1 HP', saved == (1, 'game'), (saved, msgs()))
for _k in range(60):
    if str(A().screen()) == 'end': break
    G().hp = 1
    A().end_turn()
check('Second Wind: once a depth', str(A().screen()) == 'end')
x, y = fresh(513, 'thief')
A().choose_perk('wind')
G().wind = 0                                              # used on an earlier depth
troll = mon('troll', x + 1, y, hp=999); troll.awake = True
for _k in range(60):
    G().hp = 1
    A().end_turn()
    if int(G().wind) == int(G().depth): break
check('Second Wind: again on a new depth', int(G().wind) == int(G().depth) and str(A().screen()) == 'game')

x, y = fresh(514, 'soldier')
A().choose_perk('stomach')
G().bag[len(G().bag) + 1] = g.L.table_from({'k': 'potion', 't': 5})
hp0 = int(G().hp)
A().use_item(len(G().bag))
check('Iron Stomach: poison does no harm', int(G().hp) == hp0 and str(A().screen()) == 'game', msgs())
G().hp = 5
G().bag[len(G().bag) + 1] = g.L.table_from({'k': 'potion', 't': 1})
A().use_item(len(G().bag))
check('Iron Stomach: healing heals 20', int(G().hp) == min(int(G().max), 25), int(G().hp))

x, y = fresh(515, 'soldier')
A().choose_perk('longtorch')
t0 = int(G().torch)
for _k in range(4): A().end_turn()
check('Long Torch: burns every second turn', int(G().torch) == t0 - 2, (t0, int(G().torch)))

x, y = fresh(516, 'apprentice')
A().choose_perk('study')
G().cd = 8
A().end_turn()
check('Quick Study: recharges 2 a turn', int(G().cd) == 6)

x, y = fresh(517, 'soldier')
A().choose_perk('alchemist')
unknown = [t for t in range(1, 6) if not G().known_p[t]][0]
G()['items'][1] = g.L.table_from({'k': 'potion', 't': unknown, 'x': x + 1, 'y': y})
A().step(1, 0)
check('Alchemist: a potion is known when picked up', bool(G().known_p[unknown]))

x, y = fresh(518, 'soldier')
A().choose_perk('sense')
A().enter_level(2)
check('Treasure Sense: the items of a new depth show on the map',
      all(G().seen[idx(int(it.x), int(it.y))] for it in G()['items'].values()))

x, y = fresh(519, 'thief')
A().choose_perk('lightstep')
check('Light Step: monsters notice you less (+15, with the thief +35)', int(A().unseen()) == 35)

# today's dungeon unchanged after perk picks
A().new_run(DAY, 20393, 'soldier')
g.api.set_screen('game')
for _k in range(3):
    level_up(); A().boxes(); g.tap_label(PERKS[offers()[0]])
snaps = [snapshot()]
for _d in (2, 3):
    stairs_down(); snaps.append(snapshot())
check("today's dungeon unchanged after perk picks", snaps == runs[None])
g.no_err()

# ================================================================ Task 4: achievements, boxes, the narrator
RAQUO = '»'
def bag_list(): return [(str(it.k), int(it.t or 0)) for it in G().bag.values()]
def ach_box(): return 'Open now' in g.texts() and 'Later' in g.texts()

x, y = fresh(600, 'soldier')
rat = mon('rat', x + 1, y, hp=1)
for _k in range(30):
    if int(G().kills) >= 1: break
    tap_tile(x + 1, y)
t = g.texts()
check('the first kill: First Blood with its note, Open now and Later',
      'First Blood' in t and "put 'beast' on the form" in ' '.join(t) and ach_box(), t)
nb = len(G().bag)
g.tap_label('Later')
check('Later: a Bronze box in the Bag', bag_list()[-1] == ('box', 1) and len(G().bag) == nb + 1
      and str(A().item_name(G().bag[len(G().bag)])) == 'Bronze box' and not ach_box(), bag_list())

x, y = fresh(601, 'soldier')
G().kills = 1
A().check(); A().boxes()
nb, gold0, torch0 = len(G().bag), int(G().gold), int(G().torch)
g.tap_label('Open now')
got = (len(G().bag) == nb + 1 and bag_list()[-1] == ('potion', 1)) or int(G().gold) == gold0 + 20 or int(G().torch) > torch0
check('Open now: the box opened at once (a healing potion, gold or a torch)', got and ('box', 1) not in bag_list(), (bag_list(), int(G().gold)))

x, y = fresh(602, 'soldier')
G().bag[2] = g.L.table_from({'k': 'box', 't': 2}); G().bag[3] = g.L.table_from({'k': 'potion', 't': 1})
g.tap_label('Bag')
g.tap(100, 196 + 1 * 42 + 20)
g.tap_label('Open')
b = bag_list()
check('opening from the Bag: the box becomes its content in the same slot',
      len(b) == 3 and b[1][0] in ('potion', 'scroll', 'weapon', 'armour') and b[2] == ('potion', 1), b)
g.tap_label('Back')

x, y = fresh(603, 'soldier')
for i in range(len(G().bag) + 1, 13): G().bag[i] = g.L.table_from({'k': 'potion', 't': 1})
G().kills = 1
A().check(); A().boxes(); g.tap_label('Later')
it = A().item_at(x, y)
it = it[0] if isinstance(it, tuple) else it
check('a full Bag: the box lies at your feet', len(G().bag) == 12 and it is not None and str(it.k) == 'box', bag_list())
G().depth = 3
A().check(); A().boxes(); g.tap_label('Later')
near = [A().item_at(x + a, y + b) for a in (-1, 0, 1) for b in (-1, 0, 1) if (a, b) != (0, 0)]
near = [i[0] if isinstance(i, tuple) else i for i in near]
check('... or on the next free tile', sum(1 for i in near if i is not None and str(i.k) == 'box') == 1)

x, y = fresh(604, 'thief')
G().xp = 9
A().kill(mon('rat', x + 1, y))
A().end_turn()
A().boxes()
first = box_title()
g.tap_label(PERKS[offers()[0]])
check('an achievement on the turn of a level-up waits for the perk box', len(first) == 1 and 'First Blood' in g.texts() and ach_box(), g.texts())
g.tap_label('Later')

x, y = fresh(605, 'soldier')
G().hp = 3
G().bag[len(G().bag) + 1] = g.L.table_from({'k': 'potion', 't': 5})
A().use_item(len(G().bag))
A().boxes()
check('death on the turn of an achievement: the end screen, no box', str(A().screen()) == 'end' and not ach_box(), g.texts())

x, y = fresh(606, 'soldier')
G().kills = 1
A().check(); A().check()
q = [str(e.kind) for e in G().queue.values()]
check('an achievement once a run', q == ['ach'], q)
A().close()
x, y = fresh(607, 'soldier')
G().kills = 1
A().check()
check('... and again in a new run', [str(e.id) for e in G().queue.values()] == ['firstblood'])

g.store['stats.txt'] = ''; g.store['run.txt'] = ''
g.restart()
check('the title counts achievements', 'Achievements 0/14' in g.texts(), g.texts())
x, y = fresh(608, 'soldier')
G().kills = 1
A().check()
check('stats.txt keeps the ids ever earned', 'firstblood' in (g.store['stats.txt'] or ''), g.store['stats.txt'])
g.store['run.txt'] = ''
g.restart()
check('the title: Achievements 1/14', 'Achievements 1/14' in g.texts(), g.texts())

x, y = fresh(609, 'soldier')
G().ach.firstblood = True
G().ach.exterminator = True
g.tap_label('Menu'); g.tap_label('Achievements')
t1 = g.texts()
g.tap_label('More')
t2 = g.texts()
ACH_NAMES = ['First Blood', 'Exterminator', 'Taste Tester', 'Bookworm', 'Going Down', 'Close Call', 'Halfway', 'Bone Collector',
             'Hoarder', 'Untouched', 'Troll Toll', 'Lights Out', 'Deep End', 'Butcher']
check('Menu, Achievements: all 14 over its pages', str(A().screen()) == 'ach' and all(n in t1 + t2 for n in ACH_NAMES), t1 + t2)
check('earned ones with their notes, the rest without', 'filed a complaint' in ' '.join(t1 + t2)
      and 'Most people are alive' not in ' '.join(t1 + t2), t1)
back('down'); back('up')
check('Back: the game', str(A().screen()) == 'game')

x, y = fresh(610, 'soldier')
stairs_down()
check('entering depth 2: the narrator', any(m.startswith(RAQUO) for m in msgs()), msgs())
x, y = fresh(611, 'soldier')
G().hp = 99; G().max = 99
for k in range(2):
    G().bag[len(G().bag) + 1] = g.L.table_from({'k': 'potion', 't': 5})
    A().use_item(len(G().bag))
    if k == 0: m1 = msgs()
m2 = msgs()
pm = lambda ms: sum(1 for m in ms if m.startswith(RAQUO + ' Poison'))
check('the poison moment once a run (the messages pile up here)', pm(m1) == 1 and pm(m2) == 1 and len(m2) > len(m1), (m1, m2))

A().new_run(DAY, 20393, 'apprentice')
g.api.set_screen('game'); A().close()
G().kills, G().read, G().gold = 1, 3, 150
A().check()
for _k in range(3):
    A().boxes(); g.tap_label('Open now')
snaps = [snapshot()]
for _d in (2, 3):
    stairs_down(); snaps.append(snapshot())
    A().close(); G().queue = g.L.table_from({})
check("today's dungeon unchanged with boxes opened", snaps == runs[None])
g.no_err()

# ================================================================ final review fixes
x, y = fresh(800, 'soldier')
rat = mon('rat', x + 1, y, hp=999); rat.awake = True
bat = mon('bat', x + 2, y); bat.sleep = 99
A().use_move()                                            # blocked by the bat: stunned in place
hp0 = int(G().hp)
A().step(1, 0); A().step(1, 0)                            # two blows on the stunned rat
check('a blow does not end the stun: no bite back for two turns', int(G().hp) == hp0 and int(rat.stun or 0) == 0, (hp0, int(G().hp), rat.stun))
A().save(); g.restart(); g.tap_label('Continue')
x, y = fresh(801, 'soldier')
rat = mon('rat', x + 1, y, hp=999); rat.awake = True
A().use_move()
A().save(); g.restart(); g.tap_label('Continue')
r2 = [m for m in G().mons.values() if str(m.kind) == 'rat'][0]
check('the stun is saved', int(r2.stun or 0) == 2, r2.stun)

x, y = fresh(802, 'soldier')
A().choose_perk('alchemist')
G().bag[2] = g.L.table_from({'k': 'box', 't': 2})
hits = 0
for s_ in range(40):
    G().bag[2] = g.L.table_from({'k': 'box', 't': 2})
    for t_ in range(1, 6): G().known_p[t_] = None
    A().use_item(2)
    it = G().bag[2]
    if str(it.k) == 'potion':
        hits += 1
        if not G().known_p[int(it.t)]: hits = -999
check('Alchemist knows the potions from boxes too', hits > 0, hits)
A().close()
x, y = fresh(803, 'soldier')
ok = None
for s_ in range(60):
    for t_ in range(1, 6): G().known_p[t_] = None
    G().bag[2] = g.L.table_from({'k': 'box', 't': 3})
    A().use_item(2)
    it = G().bag[2]
    if str(it.k) == 'potion': ok = bool(G().known_p[4]); break
    A().close()
check("a gold box's potion of life is known", ok is True, ok)
A().close()

x, y = fresh(804, 'soldier')
for i in range(len(G().bag) + 1, 13): G().bag[i] = g.L.table_from({'k': 'potion', 't': 1})
n = 0
for a in (-1, 0, 1):
    for b in (-1, 0, 1):
        n += 1
        G()['items'][n] = g.L.table_from({'k': 'torch', 'x': x + a, 'y': y + b})
G().kills = 1
A().check(); A().boxes(); g.tap_label('Later')
boxes = [it for it in G()['items'].values() if str(it.k) == 'box']
check('full Bag, no room around: the box lies on the nearest free tile', len(boxes) == 1, msgs())

x, y = fresh(805, 'soldier')
A().choose_perk('healer')
G().lvl, G().hp, G().max, G().regen = 6, 10, 99, 0
for _k in range(6): A().end_turn()
check('Quick Healer: twice as fast (level 6: every 2 turns, not 1)', int(G().hp) == 13, int(G().hp))

g.store['stats.txt'] = ''; g.store['run.txt'] = ''
g.restart()
x, y = fresh(806, 'soldier')
G().hp = 3
G().bag[len(G().bag) + 1] = g.L.table_from({'k': 'potion', 't': 5})
A().use_item(len(G().bag))
check('death by poison: Taste Tester still counts in the stats', str(A().screen()) == 'end' and 'taster' in (g.store['stats.txt'] or ''), g.store['stats.txt'])
x, y = fresh(807, 'soldier')
G().kills, G().hp = 1, -5
A().end_turn()
A().boxes()
check('death on the turn of First Blood: counted, no box over the end screen',
      str(A().screen()) == 'end' and 'firstblood' in (g.store['stats.txt'] or '') and not ach_box(), g.texts())

x, y = fresh(808, 'soldier')
G().bag[2] = g.L.table_from({'k': 'box', 't': 1})
g.tap_label('Bag'); g.tap(100, 196 + 1 * 42 + 20); g.tap_label('Open')
check('opening a box in the Bag says what it held', any(s_.startswith('The box held') for s_ in g.texts()), g.texts())
g.tap_label('Close')
for p_ in PERKS: A().choose_perk(p_)
g.draw()
check('the Bag offers the whole list of perks', 'Perks' in ' '.join(g.texts()), g.texts())
g.tap(100, 170)
t = ' '.join(g.texts())
check('... a tap there lists them all', all(nm in t for nm in PERKS.values()), t)
g.tap_label('Close'); g.tap_label('Back')
g.no_err()

# ================================================================ Studio play-test fixes
def notice_trials(bg, n=40):
    unaware = 0
    for s_ in range(n):
        x, y = fresh(900 + s_, bg)
        rat = mon('rat', x + 1, y)
        A().end_turn()
        if not rat.awake: unaware += 1
    return unaware
check('a monster next to the Soldier always notices him', notice_trials('soldier') == 0)
u = notice_trials('thief')
check('next to the Thief it often does not (Backstab has a chance)', u >= 15, u)

x, y = fresh(950, 'soldier')
G().bag[2] = g.L.table_from({'k': 'box', 't': 1})
got = None
for s_ in range(40):
    A().PD().s = 1000 + s_ * 7
    G().bag[2] = g.L.table_from({'k': 'box', 't': 1})
    g.L.execute('for k in pairs(__TEST.api.msgs()) do __TEST.api.msgs()[k] = nil end')
    A().use_item(2); A().close()
    m = msgs()
    if any('gold' in x_ for x_ in m) and not G().bag[2]: got = m; break
check('gold from a box in the Bag: one message, not two', got is not None and len(got) == 1 and got[0].startswith('The box held'), got)

g.L.execute("""
reads = 0
local S0 = ctx.storage
ctx.storage = setmetatable({}, { __index = function(_, k)
  return function(self, ...) if k == 'read' then reads = reads + 1 end return S0[k](S0, ...) end
end })
""")
g.store['run.txt'] = ''
g.restart()
g.L.execute('reads = 0')
for _k in range(3): g.draw()
check('the title does not read the card while drawing', int(g.L.eval('reads')) == 0, int(g.L.eval('reads')))
check('... and still offers no Continue without a run', 'Continue' not in g.texts())
x, y = fresh(951, 'soldier')
A().save(); g.api.set_screen('title')
check('... and offers Continue once a run is saved', 'Continue' in g.texts(), g.texts())
g.tap_label('Continue')
check('... which works', str(A().screen()) == 'game')

x, y = fresh(952, 'soldier')
A().choose_perk('skin')
g.tap_label('Bag')
pos = g.recs()
lvl_y = [v[1] for k_, v in pos.items() if k_.startswith('Level ')][0]
perk_y = [v[1] for k_, v in pos.items() if k_.startswith('Perks:')][0]
check('the Bag: the perks line clear of the level line (Studio fonts are ~22 px)', perk_y - lvl_y >= 22, (lvl_y, perk_y))
g.tap_label('Back')

x, y = fresh(953, 'thief')
G().cd = 11
check('recharging Backstab: a short label that fits the button (Stab 11)', 'Stab 11' in g.texts(), [t_ for t_ in g.texts() if 'tab' in t_])
G().cd = 0
check('... and the full name when ready', 'Backstab' in g.texts())

# How to play: a second page on heroes and rewards
x, y = fresh(700, 'thief')
g.tap_label('Menu'); g.tap_label('How to play'); g.tap_label('Heroes')
t = ' '.join(g.texts())
check('How to play, Heroes: backgrounds, perks, achievements', 'Heroes and rewards' in t and 'Backstab' in t and 'perks' in t and 'Achievements' in t, t)
g.tap_label('Back')
check('... and Back to the first page', any('ten depths' in s.lower() for s in g.texts()))
g.tap_label('Close')

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
