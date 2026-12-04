# Delve — XTOS Licorice mini app (API 2.0)

A small roguelike: go down ten depths of rooms, corridors and monsters and take the Amulet from
the dragon on the last one. Every run is a new dungeon; **Today's dungeon** is the same for
everyone on a day: the reader's own date, so it changes at midnight local time and players in other
time zones may be a day ahead or behind. Death ends the run.

Each run starts with a **background** and its special move, a **perk** is chosen on each level-up,
and **achievements** give reward boxes, while a dry voice comments on the way down.

## Playing

- The screen shows 10 x 12 tiles of the 15 x 19 depth, 48 px each; the view moves to keep the
  hero away from its edges.
- Every step or blow is a turn, and the monsters move after it.
- **A tap near the hero** (within two tiles) steps that way: one of eight directions, so the
  finger need not hit the tile. It opens a closed door, or hits a monster standing there.
- **A tap further away** walks there over the tiles you have seen; the walk stops when a monster
  comes into view, or when you pick something up.
- **A tap on the hero** waits a turn, or goes down when you stand on the stairs.
- **A tap on a monster further away** (or holding one) shows its card: its HP, how hard it hits,
  your chance and damage, about how many blows a fight takes, and its habits. A small z means it
  has not noticed you yet.
- **Bag**: weapon, armour, level and the things you carry; tap one to drink, read, wield, wear or
  drop it. **Rest** waits until you are healed, up to 40 turns, unless a monster is in sight.
  **Down** / **To stairs** goes down, or walks to the stairs once you have seen them. **Menu**:
  How to play, Achievements, Give up, Title. With a background, the fifth button is its special move.

## Heroes and rewards

- **Background**, picked after New run or Today's dungeon (or **Random**):

  | background | start | special move | recharge |
  |---|---|---|---|
  | Soldier | 26 HP, short sword, studded leather | **Shove**: the monster next to you goes one tile back (when there is room) and is stunned for two turns | 15 turns |
  | Thief | 18 HP, dagger, leather; monsters notice you less | **Backstab**: arms your next blow; on a monster that has not noticed you (or sleeps) it hits for sure, for three times the damage | 12 turns |
  | Apprentice | 16 HP, dagger, no armour, two scrolls; scrolls are known when picked up | **Spark**: 3-6 damage (+1 per two levels) to the nearest monster in sight, never misses | 10 turns |

  The button shows the turns left while it recharges (`Spark 4`). A move with no target costs nothing.
- **Perks**: each level gained still gives +5 HP, and offers three perks to pick one from, out of 15
  (each at most once a run): Thick Skin, Brawler, Vampiric, Long Torch, Night Eyes, Lucky, Second
  Wind, Quick Healer, Keen Eye, Alchemist, Hardy, Quick Study, Treasure Sense, Light Step, Iron
  Stomach. The Bag lists the ones you have.
- **Achievements**: 14, each once a run (First Blood, Exterminator, Taste Tester, Bookworm, Going
  Down, Close Call, Halfway, Bone Collector, Hoarder, Untouched, Troll Toll, Lights Out, Deep End,
  Butcher), each with a short note and a bronze, silver or gold **box**: open it now, or later
  from the Bag (with a full Bag it lies at your feet). Bronze: a healing potion, a torch or gold;
  silver: an unknown potion or scroll, or gear one step better than yours; gold: gear two steps
  better, or a potion of life. The title counts the ones you have ever earned.
- **The narrator**: a line (`»`) on each new depth and at a few moments.

Today's dungeon stays the same for everyone whatever you pick: the map, monsters and items do not
depend on the background, the perks or the boxes (those have their own dice).

## The dungeon

- **The torch** burns a point a turn and lights 5 tiles around the hero, 3 once it is below
  100, 1 when it is out; in the dark you do not heal. Torches lie on every depth (+200).
- **Potions and scrolls** are unknown until tried: their colours and labels change every run.
  Potions: healing, extra healing, strength, life, poison. Scrolls: teleport, enchant weapon,
  enchant armour, light, map, sleep.
- **Weapons** (dagger to great sword) and **armour** (leather to plate) turn up deeper down.
- **Monsters**: rat, bat, snake, goblin, skeleton, orc, troll, wraith, and the dragon on depth 10.
  A monster that has not noticed you wanders now and then; one that has may still ignore you
  (rats, bats, snakes, goblins). Out of sight it follows your trail for a few turns and then gives
  up: rats and bats soon, skeletons and wraiths hardly ever. Rats and goblins run off when badly
  hurt; goblins steal gold, trolls heal, wraiths eat your torch.
- You level up on experience: more HP, and more damage every second level.

The run is saved on every new depth, every 10 turns and when you leave; **Continue** goes on with
it (an open perk or achievement box comes back too). The title shows runs, wins, the deepest depth,
today's best and the achievements earned.

## How it is made

- `src/progress.lua`: backgrounds, perks, achievements, boxes and the narrator's lines (1.1).
- `src/sprites.lua`: the pictures, 16 x 16 pixel art written as text (`#` ink), drawn at 3x as
  runs of rects. The icon is the hero (`tools/make_icons.py`).
- `src/main.lua`: rooms placed at random and joined by corridors, doors where a corridor goes
  straight through a wall; field of view by lines to every tile in the torch's radius; monsters
  move down a distance map to the hero. The dice are Park-Miller (every value under 2^31), so the
  dungeons are the same with the reader's 32-bit Lua integers as with 64-bit ones, and today's
  dungeon is everyone's.
- The map's still part is drawn into an off-screen layer after each turn, in calls of at most 600
  drawing commands (the reader drops what one call draws past about 1024); the monsters and the
  hero are drawn over it every frame.

## Files

| file | content |
|---|---|
| `run.txt` | the run in progress (`key=value` lines: the hero, the bag, the map, the monsters, the background, perks and achievements) |
| `stats.txt` | runs, wins, deepest depth, today's best, the achievements ever earned |

## Test

    python -I apps/delve/test_delve.py
    python -I apps/delve/test_progress.py
    python -I apps/delve/test_progress_game.py
