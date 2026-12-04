# Delve 1.1 Progression Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Delve 1.1 with backgrounds and special moves, a perk choice on each level-up, per-run achievements with reward boxes, and a narrator, without changing today's dungeon.

**Architecture:** The data and pure rules go in a new module `apps/delve/src/progress.lua` (bundled like `sprites.lua`); `main.lua` keeps the game loop and calls into it. All progression draws use a second Park-Miller generator `PD` (seeded `mix(seed, 9191)`, saved as `prng=`); the dungeon's `R` is never used for them.

**Tech Stack:** Lua 5.5 (device), lupa tests, `tools/gamekit` (kit, harness, bundle).

**Spec:** `docs/superpowers/specs/2026-12-04-delve-progression-design.md`

## Global Constraints

- Device Lua 5.5: 32-bit integers, no literal above 2^31-1, at most 200 locals in the main chunk (new state lives in `G` fields and the module), no assignment to a for-loop variable.
- `R` (the dungeon's dice) is never called by backgrounds, perks, boxes or the narrator; today's dungeon (map, monsters, floor items of every depth) is identical whatever is picked.
- Notes are one or two short sentences, our own words; nothing from Dungeon Crawler Carl.
- A 1.0.x `run.txt` keeps loading (new fields absent = empty); `stats.txt` likewise.
- `manifest.json` version `1.1.0`; the API stays as it is.

## Review Focus

- Several levels gained at once (a big kill): one perk box per level, shown one after another (Task 3 test).
- An achievement earned while a perk box is open, or both on one turn: neither box is lost; they queue (Task 4 test).
- A box earned with a full Bag (12 items): it lies at the hero's feet, or, if that tile holds an item, the next free floor tile next to it (Task 4 test).
- Death on the turn an achievement is earned: no achievement box over the end screen (Task 4 test).
- The app left while a perk box is open: on Continue the same three offers come back (Task 3 test).

---

### Task 1: `progress.lua`, the data and pure rules

**Files:**
- Create: `apps/delve/src/progress.lua`
- Test: `apps/delve/test_progress.py` (loads the module alone with lupa; a small rng stub with `int(a, b)` and `pick(t)` from Python's `random.Random(seed)`)

**Interfaces:**
- Produces (module table `P`):
  - `P.BACKGROUNDS`: ordered `{ {id='soldier', name='Soldier', hp=26, weapon=2, armour=2, move='shove', cd=15, text}, {id='thief', hp=18, weapon=1, armour=1, move='backstab', cd=12, ignore=20}, {id='apprentice', hp=16, weapon=1, armour=nil, move='spark', cd=10, scrolls=2} }`; `P.background(id)` → entry or nil.
  - `P.MOVES = { shove = {name='Shove'}, backstab = {name='Backstab'}, spark = {name='Spark'} }`.
  - `P.PERKS`: the spec's 15 in its order, ids `skin brawler vamp longtorch nighteyes lucky wind healer keeneye alchemist hardy study sense lightstep stomach`, each `{id, name, text}`; `P.perk(id)`.
  - `P.offer(taken: set<id,true>, r) -> {id...}`: up to 3 distinct untaken ids, drawn with `r`.
  - `P.ACH`: the spec's 14 in its table order, ids `firstblood exterminator taster bookworm goingdown closecall halfway bones hoarder untouched trolltoll lightsout deepend butcher`, each `{id, name, tier ('bronze'|'silver'|'gold'), note}`; `P.ach(id)`.
  - `P.earned(G) -> {id...}`: ids whose condition holds now and that are not in `G.ach`. Conditions read: `G.kills`, `G.kk[kind]` (kills by kind), `G.depth`, `G.tasted` (bool), `G.read` (count), `G.gold`, `G.hp`, `G.closecall` (bool set by main), `G.clean` (bool: a depth 4+ was left unhit). firstblood `kills>=1`; exterminator `kk.rat>=10`; taster; bookworm `read>=3`; goingdown `depth>=3`; closecall; halfway `depth>=6`; bones `kk.skeleton>=5`; hoarder `gold>=150`; untouched `clean`; trolltoll `kk.troll>=1`; lightsout `kk.wraith>=1`; deepend `depth>=9`; butcher `kills>=40`.
  - `P.box(tier, G, r) -> item`: bronze → one of `{k='potion', t=1}`, `{k='torch'}`, `{k='gold', n=20*G.depth}`; silver → an unknown potion (`t` 1..5) or scroll (`t` 1..6), or `{k='weapon'|'armour', t=current+1}` (capped at the top); gold → weapon/armour `t=current+2` capped, `plus=2` when already at the top, or `{k='potion', t=4}` (life). Item tables use main.lua's bag shapes.
  - `P.depth_line(depth, r) -> string` (2–3 lines per depth, 1..10) and `P.MOMENTS = { poison=..., lowhp=..., dragon=... }`.

- [ ] **Step 1: Write the failing tests** `test_progress.py`: background table has the three ids with the spec's hp 26/18/16 and recharge 15/12/10; 15 perks, 14 achievements with 5 bronze, 5 silver, 4 gold; `P.offer` over 200 seeds never returns a taken id or a repeat and returns `min(3, untaken)` ids (taken = 14 → 1, taken = 15 → 0); `P.earned` for each of the 14 conditions just met returns that id, and returns nothing once it is in `G.ach`; `P.box` bronze/silver/gold over 300 draws only gives the listed kinds, silver gear is exactly current+1, gold at `t=5` gives `plus=2`; every depth 1..10 has a line; the module has no integer literal above 2^31-1.
- [ ] **Step 2: Run** `python -I apps/delve/test_progress.py` — Expected: FAIL (module missing).
- [ ] **Step 3: Implement** `apps/delve/src/progress.lua` (data, then the five functions). Notes and depth lines are our own, in the spec's tone.
- [ ] **Step 4: Run** it and `python -I tools/lualint55.py apps/delve/src/progress.lua` — Expected: all pass, no problems.
- [ ] **Step 5: Commit** (only when the user asks).

### Task 2: Backgrounds, the move button, the second dice, saving

**Files:**
- Modify: `apps/delve/src/main.lua` (`new_run`, `start`, title flow, a `'class'` screen, `BUTTONS`/`button_rect`/`draw_game`/`tap_game`, `hero_attack`, `end_turn`, `save`/`read_run`, `__TEST.api`)
- Test: `apps/delve/test_progress_game.py` (harness as `test_delve.py`, its layer stub copied)

**Interfaces:**
- Consumes: Task 1's `P.BACKGROUNDS`, `P.background`, `P.MOVES`.
- Produces: `new_run(seed, daily, bg_id)`; `G.bg` (id or nil), `G.cd` (turns left), `G.armed` (bool), `PD` (the progression dice, `rng(mix(seed, 9191))`, its state saved as `prng=`); `use_move()`; the move button is the fifth bottom button, labelled `name` or `name .. ' ' .. cd`; `__TEST.api.PD`, `.use_move`, `.new_run`.
- Flow: **New run** and **Today's dungeon** open the background screen (four buttons: the three with their one-line text, then Random); a pick starts the run. Random picks with `PD`.
- Moves: Shove pushes the adjacent monster (nearest when several; ties by `DIRS` order) one tile away along the line from the hero if that tile is passable, empty and not the stairs, and sets its `sleep = 2` (stunned); no push when blocked, the stun still lands. Backstab arms; the next `hero_attack` on a monster with `sleep > 0` or not `awake` hits for sure with ×3 damage and disarms; on an aware monster it is a normal blow and stays armed. Spark: `3..6 + (lvl-1)//2` damage to the nearest visible monster, no miss roll. A move with no target: message, no turn, no recharge. Recharge counts down in `end_turn`.
- Save: `bg=`, `cd=`, `armed=`, `prng=`; absent → `G.bg = nil` and no fifth button.

- [ ] **Step 1: Write the failing tests**: (a) **today's dungeon unchanged**: for a fixed daily seed, the map, monster kinds/positions and floor items of depths 1–3 are identical for soldier, thief, apprentice and Random (walk down with `go_down` after teleporting to the stairs, as `test_delve.py` does); (b) starts: soldier `max == 26`, weapon t 2, armour t 2; thief 18/1/1; apprentice 16, no armour, 2 extra scrolls in the bag, scrolls known on pick-up; (c) the background screen shows the three names and Random, and a tap starts that run; (d) Shove moves an adjacent rat one tile and it skips its next 2 turns; blocked: no move, still stunned; (e) Backstab on a sleeping monster: `dmg == 3 * roll` and no miss over 50 seeds; on an awake one: still armed; (f) Spark with nothing in sight: message, `turns` and `cd` unchanged; with a monster: hp drops, `cd == 10`; (g) the fifth button reads `Spark 9` after use and `Spark` when ready; (h) a 1.0.x save (written by the old `save`, no new keys) loads, plays, and shows four buttons; (i) save and Continue keep `bg`, `cd`, `armed` and `PD`'s state.
- [ ] **Step 2: Run** `python -I apps/delve/bundle.py && python -I apps/delve/test_progress_game.py` — Expected: FAIL.
- [ ] **Step 3: Implement** in `main.lua`. Keep new locals few: put move helpers in a `MV = {}` table.
- [ ] **Step 4: Run** it, `python -I apps/delve/test_delve.py`, and the lint on `apps/delve/index.lua` — Expected: all pass, no problems. `new_run(seed, daily)` with no `bg_id` keeps the 1.0 hero (20 HP, dagger, leather, no move): old saves read through it, and `test_delve.py`'s runs started through the API stay as they are. Where `test_delve.py` starts a run by tapping New run or Today's dungeon, add the tap on **Random** and assert only what does not depend on the background.
- [ ] **Step 5: Commit** (only when the user asks).

### Task 3: Perks on level-up

**Files:**
- Modify: `apps/delve/src/main.lua` (`gain_xp`, a perk queue and box, the effect hooks, Bag text, save/load)
- Test: `apps/delve/test_progress_game.py` (add)

**Interfaces:**
- Consumes: `P.offer`, `P.perk`; Task 2's `PD`.
- Produces: `G.perks` (set), `G.offers` (the open offer, a list of ids, or nil), `G.pending_lv` (levels still to choose for); `choose_perk(id)`; save `perks=`, `offers=`, `plv=`.
- Effects: skin +1 to `hero_def`; brawler +1 to both ends of `hero_dmg_range`; vamp +1 HP per kill (to max); longtorch: the torch burns only on even turns; nighteyes `radius()+1`; lucky gold-drop chance 25→45 and 10% a potion/scroll (kind via `PD`, position as now); wind: the first killing blow on a depth leaves 1 HP (`G.wind = depth`); healer regen twice as fast; keeneye `hero_hit()+10` (cap 95); alchemist potions known on pick-up; hardy `max+8, hp+8` at once; study the move recharges 2 a turn; sense on `enter_level` marks floor items' tiles seen; lightstep monsters' notice +15 like the thief's; stomach poison 0 damage and healing potions +5.

- [ ] **Step 1: Write the failing tests**: a level-up opens a box with three perk rows; picking Hardy gives `max+8`; Back leaves the box open; a taken perk is never offered again over the run (force 14 level-ups); a gain of three levels at once shows three boxes in turn; leaving and Continue with a box open shows the same three offers; each effect: skin def +1, brawler range +1, vamp +1 on a kill, wind leaves 1 HP once per depth, keeneye +10, stomach poison does no damage; and **today's dungeon unchanged** after perk picks (depths 1–3 as in Task 2).
- [ ] **Step 2: Run** the test file — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the test files and lint — Expected: pass.
- [ ] **Step 5: Commit** (only when the user asks).

### Task 4: Achievements, boxes, narrator, title and menu

**Files:**
- Modify: `apps/delve/src/main.lua` (counters, `end_turn` check, achievement queue and box, `box` bag items and their use, `enter_level` narrator line, moments, `menu` → Achievements, title count, `stats.ach`, save/load)
- Test: `apps/delve/test_progress_game.py` (add)

**Interfaces:**
- Consumes: `P.earned`, `P.ach`, `P.box`, `P.depth_line`, `P.MOMENTS`; `PD`.
- Produces: `G.ach` (set), `G.kk`, `G.read`, `G.tasted`, `G.closecall`, `G.clean`, `G.hit_here` (hit on this depth), `G.said` (moments said); a bag item `{k='box', t=1|2|3}` (bronze/silver/gold), named "Bronze box" etc.; `stats.ach` (ids ever earned, `ach=` in `stats.txt`); the title line `Achievements n/14`; Menu row **Achievements**.
- One queue for perk and achievement boxes (`G.queue`), shown one at a time; nothing is shown on the end screen.

- [ ] **Step 1: Write the failing tests**: the first kill shows "First Blood" with its note and **Open now** / **Later**; Later puts a Bronze box in the Bag, Open now puts its item there; opening from the Bag replaces the box in the same slot; a box with a full Bag lies at the feet (or the next free tile); an achievement on the turn a perk box is open waits and shows after it; death on the turn of an achievement: the end screen, no box; each achievement once per run, again in a new run; `stats.txt` keeps ever-earned ids and the title shows `Achievements 1/14`; Menu → Achievements lists all 14 with earned ones' notes; entering depth 2 adds a message starting `»`; the poison moment once per run; **today's dungeon unchanged** with boxes opened (depths 1–3).
- [ ] **Step 2: Run** — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** all Delve tests and the lint; `python -I tools/gamekit/test_folders.py` — Expected: pass.
- [ ] **Step 5: Commit** (only when the user asks).

### Task 5: How to play, docs, version, release

**Files:**
- Modify: `apps/delve/src/main.lua` (`how_to` lines: backgrounds, moves, perks, achievements), `apps/delve/manifest.json` (`1.1.0`), `apps/delve/README.md`, root `README.md` (Delve row and section, tests list), `RELEASE_NOTES.md` and `release/v0.30.0/RELEASE_v0.30.0.md` (bullet "**Delve 1.1.0: ...**", Files row), `release/v0.30.0/` (package, SHA256SUMS).

- [ ] **Step 1: Update** the texts above.
- [ ] **Step 2: Run** all Delve tests, `python -I site/test/test_whatsnew.py`, the lint and a Lua 5.5 compile of `apps/delve/index.lua` — Expected: pass.
- [ ] **Step 3: Build** `xtpack.pack('apps/delve', 'dist/delve.xtapp')`, copy into `release/v0.30.0/`, recompute `SHA256SUMS.txt` (`<sha> *<file>`), copy `RELEASE_NOTES.md` into the folder.
- [ ] **Step 4: Commit and push** only when the user asks; copy to the card when USB is on; the store update is a separate step after the user's device test.
