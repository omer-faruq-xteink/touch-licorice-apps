# Delve 1.1: character progression and a LitRPG feel (design)

Status: approved approach 2026-12-04 (the user picked items 1, 2 and 4 of the proposal).

## Why

A Reddit comment on Delve (apps/delve, the roguelike): "would definitely love more character
progression depth and more DCC vibes!" DCC is most likely *Dungeon Crawler Carl*, the LitRPG book
series: a snarky dungeon voice, achievements, loot boxes. Today a level-up only adds +5 HP (and
+1 damage every second level) and every hero starts the same, so runs differ only by the dungeon.
Goal: each run's hero grows differently, and the run reads like a game show the dungeon is
narrating, with all names and text our own.

## Goals

1. **Background** chosen at the start of a run: Soldier, Thief, Apprentice, or Random. Each has its
   own start (HP, gear) and one **special move** on a fifth button, recharging over turns.
2. **Perks**: each level-up offers 3 perks to choose 1 from, out of a pool of 15; a perk is taken at
   most once a run. Level-ups keep their +5 HP.
3. **Achievements** earned during a run, each with a short dry-humoured note and a **reward box**
   (bronze, silver, gold) that goes into the Bag and is opened there for a random item. The title
   counts the achievements ever earned.
4. **Narrator**: one dry line when entering each depth, and at a few notable moments.

## Non-goals

- Unlocks carried from run to run (new backgrounds, starting items) — not chosen this time.
- Shops, an audience or sponsors, floors with timers.
- Anything from the books: no names, characters, catchphrases or the book's AI voice.

## Anti-goals (a failure even if it works)

- **Today's dungeon stops being the same for everyone.** The map, monsters and floor items must not
  depend on the background, the perks or the boxes.
- Walls of text on e-ink: notes are one or two short sentences.
- A save from 1.0.x that no longer loads, or `on_draw` / a callback past the reader's time budget.

## Constraints

- Device Lua 5.5, 32-bit integers (dice are Park-Miller under 2^31), at most 200 locals in the main
  chunk: the new data and rules go in a module of their own, `src/progress.lua` (bundled like
  `src/sprites.lua`), with main.lua calling into it.
- The map layer is drawn in calls of at most 600 commands; new screens are text and buttons only.
- Saves are `key=value` lines in `run.txt`; stats in `stats.txt`.

## Approaches

1. **All progression on its own dice, in its own module** (chosen): a second generator `P`,
   seeded from the run seed (`mix(seed, 9191)`) and saved as `prng=`, makes perk offers, Random's
   pick, box contents and the narrator's lines. The dungeon's `R` is never called by these, so
   today's dungeon stays identical whatever the player picks. (My call: the offers and boxes need not
   match between players on a day; one generator is enough. Only the dungeon must match.)
2. Draw them from `R`: simplest, but every choice would reshape the rest of the dungeon and break
   today's dungeon — rejected.
3. Fixed offers (no dice, e.g. by level): fair but samey, against the point of the change — rejected.

Achievements are **per run** (each run can earn them and their boxes again), with a persistent
"ever earned" set for the title count — the user's pick between run and lifetime trophies was left to
me; per run keeps the boxes a regular part of play.

## The design

### Backgrounds (new screen after **New run** and **Today's dungeon**)

| Background | Start | Special move (button) | Recharge |
|---|---|---|---|
| Soldier | 26 HP, short sword, studded leather | **Shove**: the monster next to you (the nearest one if several) is pushed one tile away when that tile is free, and stunned 2 turns; no damage | 15 turns |
| Thief | 18 HP, dagger, leather; monsters notice the thief less (+20 to their *ignore* chance) | **Backstab**: the next blow on a monster that has not noticed you (or sleeps) hits for sure and does ×3 damage; the button arms it, a blow uses it | 12 turns |
| Apprentice | 16 HP, dagger, no armour, 2 random scrolls; scrolls are known when picked up | **Spark**: 3–6 damage (+1 per two levels) to the nearest monster in sight; never misses | 10 turns |
| Random | one of the three, picked with `P` | | |

Every background keeps the healing potion. The move button shows the move's name, or its name and
the turns left while it recharges (`Spark 4`). A move with no target says so in the messages and
does not use the turn or the charge. A 1.0.x save has no background: no move button, as before.

### Perks (a box on level-up: three rows, each "Name: what it does", a tap picks)

The pool (numbers are the builder's to tune by play-testing; keep the effects):

1. **Thick Skin**: +1 defence.
2. **Brawler**: +1 damage.
3. **Vampiric**: heal 1 HP per kill.
4. **Long Torch**: the torch burns every second turn.
5. **Night Eyes**: light radius +1.
6. **Lucky**: monsters drop gold more often, and now and then a potion or scroll.
7. **Second Wind**: once per depth, a killing blow leaves you at 1 HP instead.
8. **Quick Healer**: heal twice as fast.
9. **Keen Eye**: +10 to your chance to hit.
10. **Alchemist**: potions are known when picked up.
11. **Hardy**: +8 max HP now.
12. **Quick Study**: the special move recharges twice as fast.
13. **Treasure Sense**: on each new depth, the floor items show on the map.
14. **Light Step**: monsters notice you less (+15 *ignore*).
15. **Iron Stomach**: poison does not hurt you, and healing potions heal 5 more. (My call: the
    only poison is the potion, so poison alone would make a near-empty pick; no new poison mechanic.)

Offers draw 3 untaken perks with `P` (fewer when fewer are left; none: the level-up is as today).
The box cannot be dismissed without a pick (Back picks nothing and keeps it open). Bag shows the
perks taken under the level.

### Achievements and boxes

Each achievement is earned once per run. On earning: a box over the game with its name, its note
and its reward, with **Open now** and **Later**; a walk stops as for a pick-up. The box item goes in
the Bag (a full Bag: it lies at your feet). Opening a box (from the Bag, or Open now) replaces it with
its content in the same slot, using `P`:

- **Bronze**: healing potion, a torch (+200), or gold (20 × depth).
- **Silver**: a random unknown potion or scroll, or the next better weapon or armour than yours.
- **Gold**: weapon or armour two steps better (or +2 on yours at the top), or a potion of life.

The list (tier, condition, note — notes are examples of the tone, the builder may polish):

| Achievement | Tier | When | Note |
|---|---|---|---|
| First Blood | bronze | the first kill | "It was a rat. Probably. We'll put 'beast' on the form." |
| Exterminator | bronze | 10 rats | "The rats have filed a complaint." |
| Taste Tester | bronze | drink an unknown potion | "Bold. Not wise. Bold." |
| Bookworm | bronze | read 3 scrolls | "Reading in a dungeon. Your mother would be proud." |
| Going Down | bronze | reach depth 3 | "Most people turn back here. Most people are alive." |
| Close Call | silver | survive a turn at 3 HP or less | "The dungeon had the eulogy half written." |
| Halfway | silver | reach depth 6 | "Halfway. The dungeon is starting to take you seriously." |
| Bone Collector | silver | 5 skeletons | "They were already dead. You were thorough." |
| Hoarder | silver | 150 gold at once | "Gold won't stop a troll. It will impress one." |
| Untouched | silver | leave a depth (4 or deeper) without being hit on it | "Nobody laid a finger on you. Rude of them." |
| Troll Toll | gold | kill a troll | "It healed. You didn't let it." |
| Lights Out | gold | kill a wraith | "Something in the dark is now nothing in the dark." |
| Deep End | gold | reach depth 9 | "Nobody remembers depth nine. Make them." |
| Butcher | gold | 40 kills in a run | "The dungeon is running out of staff." |

`stats.txt` keeps the ids ever earned; the title shows "Achievements n/14". Menu gets
**Achievements**: the list, each marked earned this run / earned before / not yet (names only for
those not yet earned, notes for the earned ones).

### Narrator

One line from a small list on entering each depth (2–3 per depth, picked with `P`), and one each the
first time a run: drinking poison, HP under a quarter, the dragon coming into view. Shown in the
message area with a leading `»`, like other messages. About 30 lines in all, our own.

### Saving

`run.txt` gains `bg=`, `perks=` (ids), `ach=` (ids this run), `cd=` (recharge turns left), `armed=`
(Backstab armed), `wind=` (Second Wind used on this depth), `prng=`, and the counters the achievements
need (`rats=`, `skels=`, `scrolls=`, `hitdepth=`). Box items are a new bag item kind (`box`, tier as
its type). A 1.0.x save reads with all of these empty.

## Left to the builder

- Exact balance numbers (HP, recharge, chances), within the effects above.
- The narrator's lines and the polish of the notes.
- Layout of the background screen and the achievements list (text and kit buttons).
- Tests: the existing `test_delve.py` keeps passing; new tests for the rules in `progress.lua`
  (offers never repeat a taken perk; today's dungeon's map, monsters and items identical with
  each background and any perk picks; boxes give their tier's items; a 1.0.x save loads).
- Version 1.1.0, README, release notes (v0.30.0), store screenshots and a store update afterwards.
