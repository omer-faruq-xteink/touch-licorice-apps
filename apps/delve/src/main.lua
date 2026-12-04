-- Delve: a small roguelike for XTOS Licorice, API 2.0 (uses tools/gamekit).
--
-- Ten depths of rooms and corridors, a new dungeon every run (or today's dungeon, the same for
-- everyone on a day). Find the stairs down; on depth 10 a dragon guards the amulet. A depth is
-- 15 x 19 tiles; the screen shows 10 x 12 of them at 48 px (a fingertip), pictures from
-- sprites.lua (16 x 16 pixel art drawn at 3x), and the view moves half a screen when the hero
-- comes near its edge.
--
-- Turn-based: each step or blow is a turn, and the monsters move after it. A tap within two tiles
-- of the hero steps that way (one of eight directions, so it need not hit the tile): it opens a
-- door or hits a monster there. A tap further away walks there (it stops when a monster comes
-- into view); a tap on the hero waits, or goes down on the stairs. Tap a monster further away, or
-- hold one, to see what a fight would cost.
--
-- The torch is the clock: it burns one a turn and lights 5 tiles around the hero, 3 once it runs
-- low, 1 when it is out (and with no light, no healing). Torches lie about. Potions and scrolls are
-- unknown until tried (their colours and labels change every run). Death ends the run.
--
-- The map's still part (walls, doors, items) is drawn into an off-screen layer after each turn, in
-- calls of at most LAYER_BUDGET commands (the reader drops what one call draws past about 1024);
-- each frame draws the layer back, the monsters and the hero over it, then the status lines and
-- buttons. Nothing large is filled black: big black areas ghost on e-ink.

local SP = require('sprites')
local PG = require('progress')      -- 1.1: backgrounds, perks, achievements, the narrator

local W, H = kit.W, kit.H
local COLS, ROWS = 15, 19          -- a depth, in tiles
local T, ART = 48, 3               -- a tile on screen; screen pixels a picture pixel
local VCOLS, VROWS = 10, 12        -- the view, in tiles
local MAP_Y = 56
local MAP_H = VROWS * T
local MSG_Y = MAP_Y + MAP_H + 6
local BTN_Y, BTN_H = 726, 62
local LAST_DEPTH = 10
local TORCH_MAX, TORCH_START = 600, 300
local BAG_MAX = 12
local LAYER_BUDGET = 600         -- drawing commands a layer:draw call (the reader drops past ~1024)
local ROCK, FLOOR, DOOR, OPEN, STAIRS = 0, 1, 2, 3, 4

-- patience: turns a monster follows the hero's trail out of sight before it gives up and wanders;
-- coward: runs off when down to a third of its HP; ignore: % chance it notices the hero and does not
-- care; guard: does not wander
local MONSTERS = {
  rat      = { name = 'rat', hp = 4, lo = 1, hi = 3, def = 0, xp = 2, from = 1, to = 3, patience = 3, ignore = 30, coward = true,
               note = 'Soon loses interest; runs off when hurt.' },
  bat      = { name = 'bat', hp = 3, lo = 1, hi = 2, def = 0, xp = 2, from = 1, to = 4, patience = 2, ignore = 30, erratic = true,
               note = 'Flits about at random.' },
  snake    = { name = 'snake', hp = 7, lo = 2, hi = 4, def = 1, xp = 4, from = 2, to = 5, patience = 5, ignore = 20 },
  goblin   = { name = 'goblin', hp = 9, lo = 2, hi = 4, def = 1, xp = 6, from = 3, to = 6, patience = 6, ignore = 10, thief = true,
               coward = true, note = 'Steals gold, then runs off. Flees when hurt.' },
  skeleton = { name = 'skeleton', hp = 14, lo = 3, hi = 6, def = 2, xp = 9, from = 4, to = 8, patience = 15,
               note = 'Never tires of the chase.' },
  orc      = { name = 'orc', hp = 18, lo = 4, hi = 7, def = 3, xp = 13, from = 5, to = 9, patience = 7 },
  troll    = { name = 'troll', hp = 28, lo = 5, hi = 9, def = 3, xp = 20, from = 7, to = 10, patience = 6, regen = true,
               note = 'Heals a little every turn.' },
  wraith   = { name = 'wraith', hp = 20, lo = 4, hi = 8, def = 4, xp = 24, from = 8, to = 10, patience = 20, dark = true,
               note = 'Its touch eats your torch. It does not give up.' },
  dragon   = { name = 'dragon', hp = 60, lo = 7, hi = 12, def = 5, xp = 50, from = 99, to = 99, patience = 3, guard = true,
               note = 'Guards the amulet.' },
}
local KINDS = { 'rat', 'bat', 'snake', 'goblin', 'skeleton', 'orc', 'troll', 'wraith' }

local WEAPONS = { { 'Dagger', 1, 4 }, { 'Short sword', 2, 6 }, { 'Mace', 3, 7 }, { 'Axe', 4, 9 }, { 'Great sword', 5, 11 } }
local ARMOURS = { { 'Leather', 1 }, { 'Studded leather', 2 }, { 'Chain mail', 3 }, { 'Splint mail', 4 }, { 'Plate', 5 } }
local POTIONS = { 'healing', 'extra healing', 'strength', 'life', 'poison' }
local COLOURS = { 'Red', 'Blue', 'Green', 'Yellow', 'Murky', 'Pink', 'Silver' }
local SCROLLS = { 'teleport', 'enchant weapon', 'enchant armour', 'light', 'map', 'sleep' }
local SYLL = { 'ka', 'zor', 'mel', 'vu', 'ith', 'ro', 'bal', 'nek', 'xu', 'tam', 'ol', 'dra', 'phe', 'gim' }

------------------------------------------------------------------ dates

local function days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = (y >= 0 and y or y - 399) // 400
  local yoe = y - era * 400
  local doy = (153 * (m > 2 and m - 3 or m + 9) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end

local function civil(z)
  z = z + 719468
  local era = (z >= 0 and z or z - 146096) // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end

local MONTHS = { 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' }
local WDAYS = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }
local function date_label(day)
  local _y, m, d = civil(day)
  return WDAYS[(day + 4) % 7 + 1] .. ' ' .. d .. ' ' .. MONTHS[m]
end

-- local days since 1970 (the clock's wall time decides the time zone)
local function local_day()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if not ok or type(t) ~= 'table' or not tonumber(t.epoch_sec) then return days_from_civil(2026, 11, 1) end
  local e = math.floor(tonumber(t.epoch_sec))
  if tonumber(t.hour) then
    local wall = tonumber(t.hour) * 3600 + (tonumber(t.minute) or 0) * 60 + (tonumber(t.second) or 0)
    local off = (wall - e % 86400) % 86400
    if off > 14 * 3600 then off = off - 86400 end
    off = math.floor(off / 900 + 0.5) * 900
    return (e + off) // 86400
  end
  return e // 86400
end

------------------------------------------------------------------ random

-- Park-Miller with Schrage's step: every value stays under 2^31, so it gives the same numbers
-- with 32-bit Lua integers (Studio's preview, and likely the reader) as with 64-bit ones, and
-- today's dungeon is everyone's
local M31 = 2147483647
local function seed31(x) return math.floor(math.abs(tonumber(x) or 1) % (M31 - 1)) + 1 end
local function rng(seed)
  local r = { s = seed31(seed) }
  function r.next()
    local s = 16807 * (r.s % 127773) - 2836 * (r.s // 127773)
    if s <= 0 then s = s + M31 end
    r.s = s
    return s
  end
  function r.int(a, b) return a + r.next() % (b - a + 1) end
  function r.chance(pct) return r.next() % 100 < pct end
  function r.pick(t) return t[r.int(1, #t)] end
  return r
end
local function mix(a, b)
  local r = rng(a)
  r.next()
  r.s = seed31(r.s + seed31(b) % 1000003)
  r.next(); r.next()
  return r.next()
end

------------------------------------------------------------------ state

local screen = 'title'        -- 'title', 'class' (the background), 'game', 'bag', 'end'
local G = nil                 -- the run (see new_run)
local R = rng(1)              -- the run's dice
local PD = rng(1)             -- the progression dice (perk offers, boxes, Random, the narrator): never the dungeon's
local pending = nil           -- the run the background screen will start: { seed, daily }
local MV = {}                 -- the special moves
local stats = { runs = 0, wins = 0, best = 0, day = 0, day_best = 0 }
local msgs = {}               -- this turn's messages, then the last ones
local layer, map_dirty = nil, true
local cam_x, cam_y = 0, 0     -- the view's top-left tile
local recentre = false        -- put the hero in the middle of the view at the next fov()
local ERR = nil

local function idx(x, y) return y * COLS + x + 1 end
local function inside(x, y) return x >= 0 and y >= 0 and x < COLS and y < ROWS end
local function tile(x, y) return inside(x, y) and G.map[idx(x, y)] or ROCK end
local function passable(t) return t ~= ROCK end
local function opaque(t) return t == ROCK or t == DOOR end
local function say(s) msgs[#msgs + 1] = s end

local function monster_at(x, y)
  for _k, m in ipairs(G.mons) do if m.x == x and m.y == y then return m end end
  return nil
end
local function item_at(x, y)
  for k, it in ipairs(G.items) do if it.x == x and it.y == y then return it, k end end
  return nil
end

-- names: unknown potions by colour, scrolls by their label
local function item_name(it)
  if it.k == 'potion' then
    return G.known_p[it.t] and ('Potion of ' .. POTIONS[it.t]) or (G.colours[it.t] .. ' potion')
  elseif it.k == 'scroll' then
    return G.known_s[it.t] and ('Scroll of ' .. SCROLLS[it.t]) or ('Scroll "' .. G.labels[it.t] .. '"')
  elseif it.k == 'weapon' then
    return WEAPONS[it.t][1] .. (it.plus > 0 and (' +' .. it.plus) or '')
  elseif it.k == 'armour' then
    return ARMOURS[it.t][1] .. (it.plus > 0 and (' +' .. it.plus) or '')
  elseif it.k == 'torch' then return 'Torch'
  elseif it.k == 'gold' then return it.n .. ' gold'
  elseif it.k == 'amulet' then return 'the Amulet'
  elseif it.k == 'box' then return MV.TIERS[it.t] or 'Box' end
  return '?'
end
local SPRITE_OF = { potion = 'potion', scroll = 'scroll', weapon = 'sword', armour = 'armour', torch = 'torch', gold = 'gold', amulet = 'amulet',
                    box = 'box' }
MV.TIERS = { 'Bronze box', 'Silver box', 'Gold box' }       -- a reward box's t: 1 bronze, 2 silver, 3 gold
MV.TIER_OF = { bronze = 1, silver = 2, gold = 3 }
MV.ever = {}                                                 -- achievement ids ever earned (stats.txt ach=)
MV.RAQUO = '\u{BB}'                                          -- the narrator's mark

-- a perk taken this run (1.1), and 1 or 0 for adding it
function MV.has(id) return G ~= nil and G.perks ~= nil and G.perks[id] == true end
function MV.n(id) return MV.has(id) and 1 or 0 end
local function hero_bonus() return G.str + (G.lvl - 1) // 2 + MV.n('brawler') end
local function hero_def() return ((G.armour and ARMOURS[G.armour.t][2] + G.armour.plus) or 0) + MV.n('skin') end
local function hero_dmg_range()
  local w = WEAPONS[G.weapon.t]
  return w[2] + G.weapon.plus + hero_bonus(), w[3] + G.weapon.plus + hero_bonus()
end
local function hero_hit() return math.min(95, 75 + 2 * (G.lvl - 1) + 10 * MV.n('keeneye')) end
-- the hero's background (nil for a 1.0 hero) and what it adds
function MV.bg() return G and G.bg and PG.background(G.bg) or nil end
function MV.unseen() local b = MV.bg(); return (b and b.ignore or 0) + 15 * MV.n('lightstep') end   -- + monsters' ignore chance
function MV.recharge() local b = MV.bg(); return b and b.cd or 0 end           -- turns, set on use
local function xp_next(l) return 5 * l * (l + 3) // 2 end
local function radius() return (G.torch >= 100 and 5 or G.torch > 0 and 3 or 1) + MV.n('nighteyes') end

------------------------------------------------------------------ the dungeon

local function carve_room(map, r)
  for y = r.y, r.y + r.h - 1 do for x = r.x, r.x + r.w - 1 do map[idx(x, y)] = FLOOR end end
end

local function in_ring(r, x, y)
  return x >= r.x - 1 and x <= r.x + r.w and y >= r.y - 1 and y <= r.y + r.h
     and not (x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h)
end

-- distances over passable tiles from (x, y), 8 ways (past wall corners too), not diagonally through doors
local function can_step(map, x, y, dx, dy)
  local nx, ny = x + dx, y + dy
  if not inside(nx, ny) then return false end
  local t = map[idx(nx, ny)]
  if not passable(t) then return false end
  if dx ~= 0 and dy ~= 0 then
    local here = map[idx(x, y)]
    if t == DOOR or t == OPEN or here == DOOR or here == OPEN then return false end
  end
  return true
end
local DIRS = { { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }

local function distances(map, sx, sy, ok)
  local d = { [idx(sx, sy)] = 0 }
  local q, h = { { sx, sy } }, 1
  while h <= #q do
    local x, y = q[h][1], q[h][2]
    h = h + 1
    local base = d[idx(x, y)]
    for _k, v in ipairs(DIRS) do
      local nx, ny = x + v[1], y + v[2]
      if can_step(map, x, y, v[1], v[2]) and d[idx(nx, ny)] == nil and (not ok or ok(nx, ny)) then
        d[idx(nx, ny)] = base + 1
        q[#q + 1] = { nx, ny }
      end
    end
  end
  return d
end

local function make_level(depth)
  local r = rng(mix(G.seed, depth))
  local map, rooms
  for _try = 1, 20 do
    map, rooms = {}, {}
    for i = 1, COLS * ROWS do map[i] = ROCK end
    for _k = 1, 80 do
      if #rooms >= 7 then break end
      local w, h = r.int(3, 6), r.int(3, 5)
      local x, y = r.int(1, COLS - 1 - w), r.int(1, ROWS - 1 - h)
      local clear = true
      for _j, q in ipairs(rooms) do
        if not (x - 1 > q.x + q.w or x + w < q.x - 1 or y - 1 > q.y + q.h or y + h < q.y - 1) then clear = false; break end
      end
      if clear then rooms[#rooms + 1] = { x = x, y = y, w = w, h = h } end
    end
    if #rooms >= 4 then break end
  end
  for _k, rm in ipairs(rooms) do carve_room(map, rm) end
  table.sort(rooms, function(a, b) return a.x + a.w / 2 < b.x + b.w / 2 end)
  local corr = {}
  local function dig(x, y) if map[idx(x, y)] == ROCK then map[idx(x, y)] = FLOOR; corr[#corr + 1] = { x, y } end end
  local function join(a, b)
    local ax, ay = a.x + r.int(0, a.w - 1), a.y + r.int(0, a.h - 1)
    local bx, by = b.x + r.int(0, b.w - 1), b.y + r.int(0, b.h - 1)
    if r.chance(50) then
      for x = math.min(ax, bx), math.max(ax, bx) do dig(x, ay) end
      for y = math.min(ay, by), math.max(ay, by) do dig(bx, y) end
    else
      for y = math.min(ay, by), math.max(ay, by) do dig(ax, y) end
      for x = math.min(ax, bx), math.max(ax, bx) do dig(x, by) end
    end
  end
  for k = 1, #rooms - 1 do join(rooms[k], rooms[k + 1]) end
  join(rooms[r.int(1, #rooms)], rooms[r.int(1, #rooms)])
  -- doors where a corridor goes through a room's wall, straight
  for _k, c in ipairs(corr) do
    local x, y = c[1], c[2]
    for _j, rm in ipairs(rooms) do
      if in_ring(rm, x, y) then
        local f = function(a, b) return passable(map[idx(a, b)]) end
        local across = f(x - 1, y) and f(x + 1, y) and not f(x, y - 1) and not f(x, y + 1)
        local down = f(x, y - 1) and f(x, y + 1) and not f(x - 1, y) and not f(x + 1, y)
        if (across or down) and r.chance(70) then map[idx(x, y)] = DOOR end
        break
      end
    end
  end
  return map, rooms, r
end

local function free_spot(r, rooms, taken, skip_room)
  for _k = 1, 200 do
    local rm = rooms[r.int(1, #rooms)]
    if rm ~= skip_room then
      local x, y = rm.x + r.int(0, rm.w - 1), rm.y + r.int(0, rm.h - 1)
      if not taken[idx(x, y)] then taken[idx(x, y)] = true; return x, y end
    end
  end
  return nil
end

local function add_monster(kind, x, y)
  local M = MONSTERS[kind]
  G.mons[#G.mons + 1] = { kind = kind, x = x, y = y, hp = M.hp, awake = false, sleep = 0 }
end

local fov

local function enter_level(depth)
  G.depth = depth
  local map, rooms, r = make_level(depth)
  G.map, G.mons, G.items, G.seen = map, {}, {}, {}
  G.hit_here = false
  local start = rooms[1]
  G.x, G.y = start.x + start.w // 2, start.y + start.h // 2
  local taken = { [idx(G.x, G.y)] = true }
  -- the far room: the stairs, or on the last depth the amulet and its dragon
  local d = distances(map, G.x, G.y)
  local far, fx, fy = -1, nil, nil
  for _k, rm in ipairs(rooms) do
    if rm ~= start then
      for y = rm.y, rm.y + rm.h - 1 do for x = rm.x, rm.x + rm.w - 1 do
        local v = d[idx(x, y)]
        if v and v > far then far, fx, fy = v, x, y end
      end end
    end
  end
  fx, fy = fx or G.x + 1, fy or G.y
  taken[idx(fx, fy)] = true
  if depth < LAST_DEPTH then
    map[idx(fx, fy)] = STAIRS
  else
    G.items[#G.items + 1] = { x = fx, y = fy, k = 'amulet' }
    for _k, v in ipairs(DIRS) do
      local nx, ny = fx + v[1], fy + v[2]
      if inside(nx, ny) and map[idx(nx, ny)] == FLOOR and not taken[idx(nx, ny)] then
        taken[idx(nx, ny)] = true
        add_monster('dragon', nx, ny)
        break
      end
    end
  end
  local kinds = {}
  for _k, kd in ipairs(KINDS) do
    local M = MONSTERS[kd]
    if depth >= M.from and depth <= M.to then kinds[#kinds + 1] = kd end
  end
  for _k = 1, 3 + depth // 2 do
    local x, y = free_spot(r, rooms, taken, start)
    if x then add_monster(r.pick(kinds), x, y) end
  end
  local function put(it)
    local x, y = free_spot(r, rooms, taken)
    if x then it.x, it.y = x, y; G.items[#G.items + 1] = it end
  end
  for _k = 1, r.int(1, 2) do put({ k = 'potion', t = r.int(1, #POTIONS) }) end
  if depth >= 2 or r.chance(50) then put({ k = 'scroll', t = r.int(1, #SCROLLS) }) end
  for _k = 1, 2 do put({ k = 'gold', n = r.int(3, 8) * depth }) end
  put({ k = 'torch' })
  if r.chance(30) then put({ k = 'torch' }) end
  if r.chance(35) then
    local tier = math.max(1, math.min(5, 1 + depth // 2 + r.int(-1, 1)))
    put({ k = r.chance(50) and 'weapon' or 'armour', t = tier, plus = r.chance(25) and 1 or 0 })
  end
  if MV.has('sense') then for _k, it in ipairs(G.items) do G.seen[idx(it.x, it.y)] = true end end
  recentre = true
  fov()
  map_dirty = true
end

------------------------------------------------------------------ sight

-- a tile is seen when the line to it passes no wall or closed door
local function clear_line(x0, y0, x1, y1)
  local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
  local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
  local err, x, y = dx + dy, x0, y0
  while true do
    if x == x1 and y == y1 then return true end
    if not (x == x0 and y == y0) and opaque(tile(x, y)) then return false end
    local e2 = 2 * err
    if e2 >= dy then err = err + dy; x = x + sx end
    if e2 <= dx then err = err + dx; y = y + sy end
  end
end

-- the view follows the hero: when it comes within two tiles of an edge (or anew), the view moves
-- to put it in the middle, as far as the level goes
local function follow_camera(center)
  local function axis(c, p, view, size)
    if center or p < c + 2 or p > c + view - 3 then c = p - view // 2 end
    return math.max(0, math.min(size - view, c))
  end
  cam_x = axis(cam_x, G.x, VCOLS, COLS)
  cam_y = axis(cam_y, G.y, VROWS, ROWS)
end

fov = function()
  follow_camera(recentre)
  recentre = false
  local rr = radius()
  G.vis = {}
  for y = math.max(0, G.y - rr), math.min(ROWS - 1, G.y + rr) do
    for x = math.max(0, G.x - rr), math.min(COLS - 1, G.x + rr) do
      local dx, dy = x - G.x, y - G.y
      if dx * dx + dy * dy <= rr * rr + rr and clear_line(G.x, G.y, x, y) then
        G.vis[idx(x, y)] = true
        G.seen[idx(x, y)] = true
      end
    end
  end
end

local function visible_monsters()
  local n = 0
  for _k, m in ipairs(G.mons) do if G.vis[idx(m.x, m.y)] then n = n + 1 end end
  return n
end

------------------------------------------------------------------ the run

-- bg_id: a background's id, 'random', or nil for the 1.0 hero (20 HP, dagger, leather, no move)
local function new_run(seed, daily, bg_id)
  seed = seed31(seed)
  G = { seed = seed, daily = daily, depth = 1, turns = 0, kills = 0, gold = 0,
        hp = 20, max = 20, lvl = 1, xp = 0, str = 0, torch = TORCH_START, regen = 0,
        weapon = { t = 1, plus = 0 }, armour = { t = 1, plus = 0 }, bag = {},
        known_p = {}, known_s = {}, mons = {}, items = {}, seen = {}, vis = {}, dead = nil, won = false,
        perks = {}, queue = {}, offers = nil, wind = nil,    -- queue: boxes to show ({ kind = 'perk', lv } or { kind = 'ach', id })
        ach = {}, kk = {}, read = 0, tasted = false, closecall = false, clean = false, hit_here = false, said = {} }
  local r = rng(mix(seed, 777))
  local cols = {}
  for k, c in ipairs(COLOURS) do cols[k] = c end
  for k = #cols, 2, -1 do local j = r.int(1, k); cols[k], cols[j] = cols[j], cols[k] end
  G.colours = cols
  G.labels = {}
  for k = 1, #SCROLLS do
    local w = {}
    for _j = 1, 2 do w[#w + 1] = r.pick(SYLL) .. r.pick(SYLL) end
    G.labels[k] = table.concat(w, ' '):upper()
  end
  R = rng(mix(seed, 4242))
  PD = rng(mix(seed, 9191))
  G.bag = { { k = 'potion', t = 1 } }
  G.known_p[1] = true
  if bg_id == 'random' then bg_id = PD.pick(PG.BACKGROUNDS).id end
  local b = bg_id and PG.background(bg_id)
  if b then
    G.bg, G.cd, G.armed = b.id, 0, false
    G.hp, G.max = b.hp, b.hp
    G.weapon = { t = b.weapon, plus = 0 }
    G.armour = b.armour and { t = b.armour, plus = 0 } or nil
    for _k = 1, b.scrolls or 0 do
      local t = PD.int(1, #SCROLLS)
      G.bag[#G.bag + 1] = { k = 'scroll', t = t }
      G.known_s[t] = true
    end
  end
  stats.runs = stats.runs + 1
  msgs = {}
  enter_level(1)
  say('You enter the dungeon. Find the stairs down.')
  say(MV.RAQUO .. ' ' .. PG.depth_line(1, PD))
end

local save, save_stats

local function finish(won, by)
  G.won, G.dead = won, by
  if G.depth > stats.best then stats.best = G.depth end
  if won then stats.wins = stats.wins + 1 end
  if G.daily then
    if stats.day ~= G.daily then stats.day, stats.day_best = G.daily, 0 end
    local reached = won and LAST_DEPTH + 1 or G.depth
    if reached > stats.day_best then stats.day_best = reached end
  end
  save_stats()
  kit.write('run.txt', '')
  MV.saved = false
  screen = 'end'
end

local function gain_xp(n)
  G.xp = G.xp + n
  while G.xp >= xp_next(G.lvl) do
    G.lvl = G.lvl + 1
    G.max = G.max + 5
    G.hp = math.min(G.max, G.hp + 5)
    say('You reach level ' .. G.lvl .. '.')
    G.queue[#G.queue + 1] = { kind = 'perk', lv = G.lvl }
  end
end

local function kill(m)
  for k, q in ipairs(G.mons) do if q == m then table.remove(G.mons, k); break end end
  G.kills = G.kills + 1
  G.kk[m.kind] = (G.kk[m.kind] or 0) + 1
  say('The ' .. MONSTERS[m.kind].name .. ' dies.')
  if MV.has('vamp') and G.hp < G.max then G.hp = G.hp + 1 end
  gain_xp(MONSTERS[m.kind].xp)
  if m.kind ~= 'dragon' and R.chance(MV.has('lucky') and 45 or 25) and not item_at(m.x, m.y) then
    G.items[#G.items + 1] = { x = m.x, y = m.y, k = 'gold', n = R.int(2, 6) * G.depth }
  elseif m.kind ~= 'dragon' and MV.has('lucky') and PD.chance(10) and not item_at(m.x, m.y) then
    local pot = PD.chance(50)
    G.items[#G.items + 1] = { x = m.x, y = m.y, k = pot and 'potion' or 'scroll', t = PD.int(1, pot and #POTIONS or #SCROLLS) }
  end
end

local function hero_attack(m)
  local M = MONSTERS[m.kind]
  -- Backstab (armed by the Thief's move): a monster that has not noticed you, or sleeps, is hit
  -- for sure and for three times the damage; an aware one gets a normal blow and it stays armed
  local stab = G.armed and (m.sleep > 0 or not m.awake)
  m.awake, m.sleep = true, 0
  if not stab and not R.chance(hero_hit()) then say('You miss the ' .. M.name .. '.'); return end
  local lo, hi = hero_dmg_range()
  local dmg = math.max(1, R.int(lo, hi) - R.int(0, M.def))
  if stab then
    dmg = dmg * 3
    G.armed, G.cd = false, MV.recharge()
    say('Backstab!')
  end
  m.hp = m.hp - dmg
  if m.hp <= 0 then kill(m) else say('You hit the ' .. M.name .. ' (' .. dmg .. ').') end
end

local function monster_attack(m)
  local M = MONSTERS[m.kind]
  if not R.chance(70) then say('The ' .. M.name .. ' misses.'); return end
  local dmg = math.max(1, R.int(M.lo, M.hi) - R.int(0, hero_def()))
  G.hp = G.hp - dmg
  G.hit_here = true
  say('The ' .. M.name .. ' hits you (' .. dmg .. ').')
  if G.hp <= 0 and MV.has('wind') and G.wind ~= G.depth then
    G.hp, G.wind = 1, G.depth
    say('Second Wind: you stay on your feet.')
  end
  if G.hp <= 0 then return end
  if M.thief and G.gold > 0 and R.chance(40) then
    local n = math.min(G.gold, R.int(5, 15) * G.depth)
    G.gold = G.gold - n
    for k, q in ipairs(G.mons) do if q == m then table.remove(G.mons, k); break end end
    say('It grabs ' .. n .. ' gold and runs off.')
  elseif M.dark then
    G.torch = math.max(0, G.torch - 15)
    say('Your torch gutters.')
  end
end

local function monsters_act()
  local d = distances(G.map, G.x, G.y)
  local occupied = {}
  for _k, m in ipairs(G.mons) do occupied[idx(m.x, m.y)] = true end
  for _k, m in ipairs({ table.unpack(G.mons) }) do
    if G.hp <= 0 then return end
    local M = MONSTERS[m.kind]
    local still_here = false
    for _j, q in ipairs(G.mons) do if q == m then still_here = true end end
    if still_here then
      if M.regen and m.hp < M.hp then m.hp = m.hp + 1 end
      local adjacent = math.abs(m.x - G.x) <= 1 and math.abs(m.y - G.y) <= 1
      local function move_to(nx, ny)
        occupied[idx(m.x, m.y)] = nil
        m.x, m.y = nx, ny
        occupied[idx(nx, ny)] = true
        if G.map[idx(nx, ny)] == DOOR then G.map[idx(nx, ny)] = OPEN end
      end
      local function free(v)
        local nx, ny = m.x + v[1], m.y + v[2]
        return can_step(G.map, m.x, m.y, v[1], v[2]) and not occupied[idx(nx, ny)] and not (nx == G.x and ny == G.y)
      end
      local function wander()
        local v = DIRS[R.int(1, 8)]
        if free(v) and G.map[idx(m.x + v[1], m.y + v[2])] ~= DOOR then move_to(m.x + v[1], m.y + v[2]) end
      end
      -- one step down the distances to the hero (sign 1), or up them to get away (sign -1)
      local function follow(sign)
        local here = d[idx(m.x, m.y)]
        if not here then return false end
        local best, bv = here * sign, nil
        for _j, v in ipairs(DIRS) do
          local dv = d[idx(m.x + v[1], m.y + v[2])]
          if dv and dv * sign < best and free(v) then best, bv = dv * sign, v end
        end
        if bv then move_to(m.x + bv[1], m.y + bv[2]) end
        return bv ~= nil
      end
      local sees = G.vis[idx(m.x, m.y)]
      if (m.stun or 0) > 0 then
        m.stun = m.stun - 1
      elseif m.sleep > 0 then
        m.sleep = m.sleep - 1
      elseif not m.awake then
        local near = adjacent and G.bg ~= 'thief'       -- the Thief can stand next to one unnoticed (Backstab)
        if sees and (near or R.chance(35)) then
          if near or not R.chance((M.ignore or 0) + MV.unseen()) then m.awake, m.lost = true, 0 end
        elseif not M.guard and R.chance(25) then wander() end
      else
        -- out of sight it follows the trail for a while (sometimes less), then gives up
        m.lost = sees and 0 or (m.lost or 0) + 1
        if m.lost > M.patience or (m.lost > 0 and R.chance(10)) then
          m.awake, m.lost = false, 0
        elseif M.coward and m.hp * 3 <= M.hp then
          if not follow(-1) and adjacent then monster_attack(m) end   -- runs off; cornered, it bites
        elseif M.erratic and R.chance(50) then
          wander()
        elseif adjacent and can_step(G.map, m.x, m.y, G.x - m.x, G.y - m.y) then
          monster_attack(m)
        else
          follow(1)
        end
      end
    end
  end
end

local function end_turn()
  G.turns = G.turns + 1
  if G.cd and G.cd > 0 then G.cd = math.max(0, G.cd - 1 - MV.n('study')) end
  monsters_act()
  if G.hp <= 0 then
    MV.check()                    -- it counts in the stats; no box on the end screen
    local by = 'monster'
    for _k, s in ipairs(msgs) do local n = s:match('^The (.-) hits you') if n then by = n end end
    finish(false, 'Killed by ' .. (by:match('^[aeiou]') and 'an ' or 'a ') .. by)
    return
  end
  if G.torch > 0 then
    if not MV.has('longtorch') or G.turns % 2 == 0 then
      G.torch = G.torch - 1
      if G.torch == 100 then say('Your torch burns low.') elseif G.torch == 0 then say('Your torch goes out.') end
    end
    G.regen = G.regen + 1
    local every = math.max(3, 9 - G.lvl)
    if MV.has('healer') then every = (every + 1) // 2 end
    if G.regen >= every then
      G.regen = 0
      if G.hp < G.max then G.hp = G.hp + 1 end
    end
  end
  fov()
  map_dirty = true
  if G.hp <= 3 then G.closecall = true end
  if G.hp * 4 < G.max then MV.moment('lowhp') end
  for _k, m in ipairs(G.mons) do if m.kind == 'dragon' and G.vis[idx(m.x, m.y)] then MV.moment('dragon') end end
  MV.check()
  if G.turns % 10 == 0 then save() end
end

-- the special move (the fifth button). With no target it says so and costs neither the turn nor
-- the charge; Backstab only arms (or disarms) and is spent by the next blow on an unaware monster
function MV.use()
  local b = MV.bg()
  if not b then return end
  local name = PG.MOVES[b.move].name
  if G.cd > 0 then say(name .. ' is not ready: ' .. G.cd .. (G.cd == 1 and ' turn.' or ' turns.')); return end
  if b.move == 'backstab' then
    G.armed = not G.armed
    say(G.armed and 'Backstab ready: your next blow on a monster that has not noticed you.' or 'Backstab put away.')
    return
  end
  local m
  if b.move == 'shove' then
    for _k, v in ipairs(DIRS) do
      local q = monster_at(G.x + v[1], G.y + v[2])
      if q and (v[1] == 0 or v[2] == 0 or can_step(G.map, G.x, G.y, v[1], v[2])) then m = q; break end
    end
    if not m then say('There is nothing next to you to shove.'); return end
    local dx, dy = m.x - G.x, m.y - G.y
    local nx, ny = m.x + dx, m.y + dy
    local name_m = MONSTERS[m.kind].name
    if can_step(G.map, m.x, m.y, dx, dy) and G.map[idx(nx, ny)] ~= DOOR and G.map[idx(nx, ny)] ~= STAIRS
       and not monster_at(nx, ny) then
      m.x, m.y = nx, ny
      say('You shove the ' .. name_m .. ' back. It reels.')
    else
      say('You shove the ' .. name_m .. '. It cannot go back, but it reels.')
    end
    m.awake, m.stun = true, 3             -- stunned: this turn and its next two (a blow does not end it)
  else
    local best
    for _k, q in ipairs(G.mons) do
      if G.vis[idx(q.x, q.y)] then
        local d = math.max(math.abs(q.x - G.x), math.abs(q.y - G.y))
        if not best or d < best then m, best = q, d end
      end
    end
    if not m then say('No monster in sight for a spark.'); return end
    local dmg = R.int(3, 6) + (G.lvl - 1) // 2
    m.awake, m.sleep = true, 0
    m.hp = m.hp - dmg
    if m.hp <= 0 then say('Sparks fly.'); kill(m) else say('Sparks hit the ' .. MONSTERS[m.kind].name .. ' (' .. dmg .. ').') end
  end
  G.cd = b.cd
  end_turn()
end
-- the fifth button's label: the move's name, and the turns left while it recharges
function MV.label()
  local b = MV.bg()
  if not b then return nil end
  local mv = PG.MOVES[b.move]
  if G.cd > 0 then return mv.short .. ' ' .. G.cd end
  return G.armed and (mv.name .. '!') or mv.name
end

-- the boxes waiting after a turn (1.1), one at a time: a perk to choose for each level gained.
-- A perk box has no way out but a pick (Back and taps outside leave it open)
function MV.flush()
  if not G or screen ~= 'game' or kit.modal() then return end
  while G.queue[1] do
    local q = G.queue[1]
    if q.kind == 'perk' then
      G.offers = G.offers or PG.offer(G.perks, PD)
      if #G.offers > 0 then MV.perk_box(q.lv); return end
      G.offers = nil
    elseif q.kind == 'ach' and PG.ach(q.id) then
      MV.ach_box(q.id)
      return
    end
    table.remove(G.queue, 1)
  end
end
-- achievements (1.1): earned now -> this run's set, the ever-earned set, and a box in the queue
function MV.check()
  if not G or G.dead or G.won then return end
  local got = PG.earned(G)
  for _k, aid in ipairs(got) do
    G.ach[aid] = true
    MV.ever[aid] = true
    G.queue[#G.queue + 1] = { kind = 'ach', id = aid }
  end
  if #got > 0 then save_stats() end
end
function MV.moment(k)
  if G.said[k] then return end
  G.said[k] = true
  say(MV.RAQUO .. ' ' .. PG.MOMENTS[k])
end
-- an item for the hero: into the Bag, or (full) at the feet or the next free floor tile
function MV.give(it, quiet)
  if it.k == 'gold' then G.gold = G.gold + it.n; if not quiet then say('You get ' .. it.n .. ' gold.') end; return end
  if it.k == 'torch' then G.torch = math.min(TORCH_MAX, G.torch + 200); if not quiet then say('You light a fresh torch.') end; return end
  if #G.bag < BAG_MAX then
    G.bag[#G.bag + 1] = it
    say('Into the Bag: ' .. item_name(it) .. '.')
    return
  end
  for k = 0, #DIRS do
    local v = DIRS[k] or { 0, 0 }
    local x, y = G.x + v[1], G.y + v[2]
    if inside(x, y) and (G.map[idx(x, y)] == FLOOR or G.map[idx(x, y)] == OPEN) and not item_at(x, y) then
      it.x, it.y = x, y
      G.items[#G.items + 1] = it
      map_dirty = true
      say('Your bag is full: ' .. item_name(it) .. ' lies ' .. (k == 0 and 'at your feet.' or 'next to you.'))
      return
    end
  end
  local d, best, bi = distances(G.map, G.x, G.y), nil, nil
  for i = 1, COLS * ROWS do
    local x, y = (i - 1) % COLS, (i - 1) // COLS
    if d[i] and (G.map[i] == FLOOR or G.map[i] == OPEN) and not item_at(x, y) and (not best or d[i] < best) then best, bi = d[i], i end
  end
  if bi then
    it.x, it.y = (bi - 1) % COLS, (bi - 1) // COLS
    G.items[#G.items + 1] = it
    map_dirty = true
    say('Your bag is full: ' .. item_name(it) .. ' lies ' .. best .. ' steps away.')
  else
    say('Your bag is full, and there is no room for ' .. item_name(it) .. '.')
  end
end
-- what a box holds: the tier's draw with the progression dice
function MV.box_item(t)
  local it = PG.box(({ 'bronze', 'silver', 'gold' })[t] or 'bronze', G, PD)
  if it.k == 'weapon' or it.k == 'armour' then it.plus = it.plus or 0 end
  if it.k == 'potion' and (MV.has('alchemist') or t == 3) then G.known_p[it.t] = true end
  if it.k == 'scroll' and G.bg == 'apprentice' then G.known_s[it.t] = true end
  return it
end
-- a box in the Bag opens in its slot (gold and a torch are used at once); no turn
function MV.open_box(k)
  local box = G.bag[k]
  local it = MV.box_item(box.t)
  local name = item_name(it)
  if it.k == 'gold' or it.k == 'torch' then
    table.remove(G.bag, k)
    MV.give(it, true)
  else
    G.bag[k] = it
  end
  say('The box held: ' .. name .. '.')
  kit.show({ title = 'The box held: ' .. name .. '.', rows = { { { 'Close', kit.close } } }, cancel = kit.close })
end
function MV.ach_box(id)
  local a = PG.ach(id)
  local t = MV.TIER_OF[a.tier]
  local function done(open)
    kit.close()
    table.remove(G.queue, 1)
    if open then
      MV.give(MV.box_item(t))
    else
      MV.give({ k = 'box', t = t })
    end
    MV.flush()
  end
  kit.show({ title = a.name, lines = { a.note, 'Achievement. Reward: a ' .. MV.TIERS[t]:lower() .. '.' },
             rows = { { { 'Open now', function() done(true) end }, { 'Later', function() done(false) end } } },
             cancel = function() done(false) end })
end

function MV.perk_box(lv)
  local lines, rows = {}, {}
  for _k, id in ipairs(G.offers) do
    local p = PG.perk(id)
    lines[#lines + 1] = p.name .. ': ' .. p.text
    rows[#rows + 1] = { { p.name, function() MV.choose_perk(id) end } }
  end
  kit.show({ title = 'Level ' .. (lv or G.lvl) .. ': choose a perk', lines = lines, rows = rows, cancel = function() end })
end
function MV.choose_perk(id)
  local p = PG.perk(id)
  if not p or G.perks[id] then return end
  G.perks[id] = true
  if id == 'hardy' then G.max = G.max + 8; G.hp = G.hp + 8 end
  say('Perk: ' .. p.name .. '.')
  if G.offers then
    G.offers = nil
    table.remove(G.queue, 1)
    kit.close()
    MV.flush()
  end
end

local function pick_up()
  local it, k = item_at(G.x, G.y)
  if not it then return false end
  if it.k == 'scroll' and G.bg == 'apprentice' then G.known_s[it.t] = true end
  if it.k == 'potion' and MV.has('alchemist') then G.known_p[it.t] = true end
  if it.k == 'gold' then
    G.gold = G.gold + it.n
    say('You pick up ' .. it.n .. ' gold.')
  elseif it.k == 'torch' then
    G.torch = math.min(TORCH_MAX, G.torch + 200)
    say('You light a fresh torch.')
  elseif it.k == 'amulet' then
    table.remove(G.items, k)
    say('You hold the Amulet!')
    finish(true, nil)
    return true
  else
    if #G.bag >= BAG_MAX then say('Your bag is full: ' .. item_name(it) .. '.'); return false end
    G.bag[#G.bag + 1] = { k = it.k, t = it.t, plus = it.plus }
    say('You pick up: ' .. item_name(it) .. '.')
  end
  table.remove(G.items, k)
  return true
end

-- one step (or a door opened, or a blow); false when nothing happened
local function step(dx, dy)
  local nx, ny = G.x + dx, G.y + dy
  local m = monster_at(nx, ny)
  if m then
    if dx ~= 0 and dy ~= 0 and not can_step(G.map, G.x, G.y, dx, dy) then say('Not diagonally there.'); return false end
    hero_attack(m)
    end_turn()
    return true
  end
  local t = tile(nx, ny)
  if t == DOOR then
    if dx ~= 0 and dy ~= 0 then say('Doors open straight on.'); return false end
    G.map[idx(nx, ny)] = OPEN
    say('The door opens.')
    end_turn()
    return true
  end
  if not can_step(G.map, G.x, G.y, dx, dy) then return false end
  G.x, G.y = nx, ny
  pick_up()
  if screen ~= 'end' then
    if G.map[idx(nx, ny)] == STAIRS then say('Stairs down. Tap yourself to go down.') end
    end_turn()
  end
  return true
end

local function go_down()
  if G.map[idx(G.x, G.y)] ~= STAIRS then say('There are no stairs here.'); return end
  msgs = {}
  if G.depth >= 4 and not G.hit_here then G.clean = true end
  enter_level(G.depth + 1)
  if G.depth > stats.best then stats.best = G.depth; save_stats() end
  say(G.depth == LAST_DEPTH and 'Depth 10. Somewhere here lies the Amulet.' or ('You go down to depth ' .. G.depth .. '.'))
  say(MV.RAQUO .. ' ' .. PG.depth_line(G.depth, PD))
  MV.check()
  save()
end

local function rest()
  local start = G.turns
  if visible_monsters() > 0 then say('Not with a monster in sight.'); return end
  repeat
    end_turn()
  until screen == 'end' or G.hp >= G.max or visible_monsters() > 0 or G.turns - start >= 40
  if screen ~= 'end' then say('You rest ' .. (G.turns - start) .. ' turns.') end
end

-- walk to (tx, ty) over seen tiles; stops when a monster comes into view
local function walk_to(tx, ty)
  local d = distances(G.map, tx, ty, function(x, y) return G.seen[idx(x, y)] end)
  if not d[idx(G.x, G.y)] then say('You do not know a way there.'); return end
  local had = visible_monsters()
  for _k = 1, 60 do
    if G.x == tx and G.y == ty then break end
    local best, bdx, bdy = d[idx(G.x, G.y)], nil, nil
    for _j, v in ipairs(DIRS) do
      local dv = d[idx(G.x + v[1], G.y + v[2])]
      if dv and dv < best and can_step(G.map, G.x, G.y, v[1], v[2]) then best, bdx, bdy = dv, v[1], v[2] end
    end
    if not bdx then break end
    local hp, nb = G.hp, #G.bag
    if not step(bdx, bdy) or screen == 'end' then break end
    if had > 0 or visible_monsters() > 0 or G.hp < hp or #G.bag ~= nb or item_at(G.x, G.y) or G.queue[1] then break end
  end
end

------------------------------------------------------------------ items

local function use_item(k)
  local it = G.bag[k]
  if not it then return end
  if it.k == 'box' then MV.open_box(k); return end
  if it.k == 'potion' then
    table.remove(G.bag, k)
    local p = POTIONS[it.t]
    if not G.known_p[it.t] then G.tasted = true end
    G.known_p[it.t] = true
    if p == 'poison' then MV.moment('poison') end
    if p == 'healing' then G.hp = math.min(G.max, G.hp + 15 + 5 * MV.n('stomach')); say('You feel better.')
    elseif p == 'extra healing' then G.max = G.max + 2; G.hp = G.max; say('You feel much better.')
    elseif p == 'strength' then G.str = G.str + 1; say('You feel strong.')
    elseif p == 'life' then G.max = G.max + 5; G.hp = G.max; say('Life surges through you.')
    elseif p == 'poison' and MV.has('stomach') then say('Your stomach shrugs it off.')
    elseif p == 'poison' then G.hp = G.hp - 5; say('You feel sick.') end
    say('It was a potion of ' .. p .. '.')
    if G.hp <= 0 then MV.check(); finish(false, 'Poisoned'); return end
  elseif it.k == 'scroll' then
    table.remove(G.bag, k)
    local s = SCROLLS[it.t]
    G.known_s[it.t] = true
    G.read = G.read + 1
    if s == 'teleport' then
      local spots = {}
      for y = 0, ROWS - 1 do for x = 0, COLS - 1 do
        if G.map[idx(x, y)] == FLOOR and not monster_at(x, y) then spots[#spots + 1] = { x, y } end
      end end
      local p = R.pick(spots)
      G.x, G.y = p[1], p[2]
      say('You are somewhere else.')
    elseif s == 'enchant weapon' then G.weapon.plus = G.weapon.plus + 1; say('Your weapon glows.')
    elseif s == 'enchant armour' then
      if G.armour then G.armour.plus = G.armour.plus + 1; say('Your armour glows.') else say('Your skin tingles.') end
    elseif s == 'light' then G.torch = math.min(TORCH_MAX, G.torch + 150); say('Your torch flares up.')
    elseif s == 'map' then
      for y = 0, ROWS - 1 do for x = 0, COLS - 1 do
        if G.map[idx(x, y)] ~= ROCK then
          for _j, v in ipairs(DIRS) do if inside(x + v[1], y + v[2]) then G.seen[idx(x + v[1], y + v[2])] = true end end
          G.seen[idx(x, y)] = true
        end
      end end
      say('A map forms in your mind.')
    elseif s == 'sleep' then
      local n = 0
      for _j, m in ipairs(G.mons) do if G.vis[idx(m.x, m.y)] then m.sleep, m.awake = 12, false; n = n + 1 end end
      say(n > 0 and 'The monsters around you fall asleep.' or 'You hear distant snoring.')
    end
    say('It was a scroll of ' .. s .. '.')
  elseif it.k == 'weapon' then
    table.remove(G.bag, k)
    G.bag[#G.bag + 1] = { k = 'weapon', t = G.weapon.t, plus = G.weapon.plus }
    G.weapon = { t = it.t, plus = it.plus or 0 }
    say('You wield the ' .. item_name(it) .. '.')
  elseif it.k == 'armour' then
    table.remove(G.bag, k)
    if G.armour then G.bag[#G.bag + 1] = { k = 'armour', t = G.armour.t, plus = G.armour.plus } end
    G.armour = { t = it.t, plus = it.plus or 0 }
    say('You put on the ' .. item_name(it) .. '.')
  end
  screen = 'game'
  end_turn()
end

local function drop_item(k)
  local it = G.bag[k]
  if not it then return end
  if item_at(G.x, G.y) or G.map[idx(G.x, G.y)] == STAIRS then say('There is no room to drop it here.'); return end
  table.remove(G.bag, k)
  G.items[#G.items + 1] = { x = G.x, y = G.y, k = it.k, t = it.t, plus = it.plus }
  say('You drop: ' .. item_name(it) .. '.')
  screen = 'game'
  end_turn()
end

------------------------------------------------------------------ saving

local function enc_items(list, with_xy)
  local out = {}
  for _k, it in ipairs(list) do
    local f = { it.k, it.t or 0, it.plus or 0, it.n or 0 }
    if with_xy then table.insert(f, 1, it.y); table.insert(f, 1, it.x) end
    out[#out + 1] = table.concat(f, ',')
  end
  return table.concat(out, ';')
end
local function dec_items(s, with_xy)
  local out = {}
  for part in (s or ''):gmatch('[^;]+') do
    local f = {}
    for v in part:gmatch('[^,]+') do f[#f + 1] = v end
    local o = with_xy and 2 or 0
    local it = { k = f[o + 1], t = tonumber(f[o + 2]), plus = tonumber(f[o + 3]), n = tonumber(f[o + 4]) }
    if it.t == 0 then it.t = nil end
    if it.n == 0 then it.n = nil end
    if with_xy then it.x, it.y = tonumber(f[1]), tonumber(f[2]) end
    out[#out + 1] = it
  end
  return out
end
local function enc_set(t) local s = {} for k, v in pairs(t) do if v then s[#s + 1] = k end end table.sort(s) return table.concat(s, ',') end
local function dec_set(s) local t = {} for v in (s or ''):gmatch('%d+') do t[tonumber(v)] = true end return t end

function MV.perk_ids()
  local t = {}
  for _k, p in ipairs(PG.PERKS) do if G.perks[p.id] then t[#t + 1] = p.id end end
  return table.concat(t, ',')
end
function MV.enc_queue()
  local t = {}
  for _k, q in ipairs(G.queue) do t[#t + 1] = q.kind .. '.' .. (q.lv or q.id) end
  return table.concat(t, ',')
end
function MV.ach_ids(set)
  local t = {}
  for _k, a in ipairs(PG.ACH) do if set[a.id] then t[#t + 1] = a.id end end
  return table.concat(t, ',')
end
function MV.enc_kk()
  local t = {}
  for _k, kd in ipairs(KINDS) do if G.kk[kd] then t[#t + 1] = kd .. ':' .. G.kk[kd] end end
  return table.concat(t, ',')
end
function MV.said_ids()
  local t = {}
  for _k, m in ipairs({ 'poison', 'lowhp', 'dragon' }) do if G.said[m] then t[#t + 1] = m end end
  return table.concat(t, ',')
end

function MV.read(kv)
  for id in (kv.perks or ''):gmatch('[a-z]+') do if PG.perk(id) then G.perks[id] = true end end
  for tok in (kv.queue or ''):gmatch('[^,]+') do
    local kd, v = tok:match('^([a-z]+)%.([a-z0-9]+)$')
    if kd == 'perk' then G.queue[#G.queue + 1] = { kind = 'perk', lv = tonumber(v) }
    elseif kd == 'ach' and PG.ach(v) then G.queue[#G.queue + 1] = { kind = 'ach', id = v } end
  end
  for id in (kv.ach or ''):gmatch('[a-z]+') do if PG.ach(id) then G.ach[id] = true end end
  for kd, c in (kv.kk or ''):gmatch('([a-z]+):(%d+)') do if MONSTERS[kd] then G.kk[kd] = tonumber(c) end end
  G.read = tonumber(kv.read) or 0
  G.tasted, G.closecall, G.clean, G.hit_here = kv.tasted == '1', kv.closecall == '1', kv.clean == '1', kv.hit == '1'
  for m in (kv.said or ''):gmatch('[a-z]+') do if PG.MOMENTS[m] then G.said[m] = true end end
  local o = {}
  for id in (kv.offers or ''):gmatch('[a-z]+') do if PG.perk(id) and not G.perks[id] then o[#o + 1] = id end end
  G.offers = (#o > 0 and G.queue[1] and G.queue[1].kind == 'perk') and o or nil
  G.wind = tonumber(kv.wind)
end

save = function()
  if not G or G.dead or G.won then return end
  local map, seen = {}, {}
  for i = 1, COLS * ROWS do map[i] = tostring(G.map[i]); seen[i] = G.seen[i] and '1' or '0' end
  local mons = {}
  for _k, m in ipairs(G.mons) do mons[#mons + 1] = table.concat({ m.kind, m.x, m.y, m.hp, m.awake and 1 or 0, m.sleep, m.stun or 0 }, ',') end
  local f = {
    'seed=' .. G.seed, 'daily=' .. (G.daily or 0), 'rng=' .. R.s, 'depth=' .. G.depth, 'turns=' .. G.turns,
    'kills=' .. G.kills, 'gold=' .. G.gold, 'x=' .. G.x, 'y=' .. G.y, 'hp=' .. G.hp, 'max=' .. G.max, 'lvl=' .. G.lvl,
    'xp=' .. G.xp, 'str=' .. G.str, 'torch=' .. G.torch, 'regen=' .. G.regen,
    'weapon=' .. G.weapon.t .. ',' .. G.weapon.plus,
    'armour=' .. (G.armour and (G.armour.t .. ',' .. G.armour.plus) or ''),
    'bag=' .. enc_items(G.bag), 'items=' .. enc_items(G.items, true), 'mons=' .. table.concat(mons, ';'),
    'known_p=' .. enc_set(G.known_p), 'known_s=' .. enc_set(G.known_s),
    'map=' .. table.concat(map), 'seen=' .. table.concat(seen),
    'prng=' .. PD.s,
    'perks=' .. MV.perk_ids(), 'offers=' .. table.concat(G.offers or {}, ','), 'wind=' .. (G.wind or ''),
    'queue=' .. MV.enc_queue(), 'ach=' .. MV.ach_ids(G.ach), 'kk=' .. MV.enc_kk(), 'read=' .. G.read,
    'tasted=' .. (G.tasted and 1 or 0), 'closecall=' .. (G.closecall and 1 or 0), 'clean=' .. (G.clean and 1 or 0),
    'hit=' .. (G.hit_here and 1 or 0), 'said=' .. MV.said_ids(),
  }
  if G.bg then f[#f + 1] = 'bg=' .. G.bg; f[#f + 1] = 'cd=' .. G.cd; f[#f + 1] = 'armed=' .. (G.armed and 1 or 0) end
  kit.write('run.txt', table.concat(f, '\n') .. '\n')
  MV.saved = true
end

local function read_run()
  local kv = kit.kv(kit.read('run.txt'))
  if not tonumber(kv.seed) or not kv.map or #kv.map ~= COLS * ROWS then return false end
  local daily = tonumber(kv.daily)
  local bg = PG.background(kv.bg or '') and kv.bg or nil       -- none in a 1.0 save
  new_run(tonumber(kv.seed), daily ~= 0 and daily or nil, bg)
  stats.runs = stats.runs - 1                       -- new_run counted it again
  local n = function(k) return tonumber(kv[k]) or 0 end
  local rs = tonumber(kv.rng)
  if rs and rs >= 1 and rs < M31 then R.s = math.floor(rs) end
  local ps = tonumber(kv.prng)
  if ps and ps >= 1 and ps < M31 then PD.s = math.floor(ps) end
  if bg then G.cd, G.armed = math.max(0, n('cd')), kv.armed == '1' end
  MV.read(kv)
  G.depth, G.turns, G.kills, G.gold = n('depth'), n('turns'), n('kills'), n('gold')
  G.x, G.y, G.hp, G.max, G.lvl, G.xp, G.str, G.torch, G.regen = n('x'), n('y'), n('hp'), n('max'), n('lvl'), n('xp'), n('str'), n('torch'), n('regen')
  local wt, wp = (kv.weapon or ''):match('(%d+),(%d+)')
  G.weapon = { t = tonumber(wt) or 1, plus = tonumber(wp) or 0 }
  local at, ap = (kv.armour or ''):match('(%d+),(%d+)')
  G.armour = at and { t = tonumber(at), plus = tonumber(ap) } or nil
  G.bag = dec_items(kv.bag)
  G.items = dec_items(kv.items, true)
  G.mons = {}
  for part in (kv.mons or ''):gmatch('[^;]+') do
    local kind, x, y, hp, aw, sl, st = part:match('^(%a+),(%d+),(%d+),(%-?%d+),(%d),(%d+),?(%d*)$')   -- stun: 1.1
    if kind and MONSTERS[kind] then
      G.mons[#G.mons + 1] = { kind = kind, x = tonumber(x), y = tonumber(y), hp = tonumber(hp), awake = aw == '1', sleep = tonumber(sl),
                              stun = tonumber(st) or 0 }
    end
  end
  G.known_p, G.known_s = dec_set(kv.known_p), dec_set(kv.known_s)
  G.map, G.seen = {}, {}
  for i = 1, COLS * ROWS do
    G.map[i] = tonumber(kv.map:sub(i, i)) or ROCK
    G.seen[i] = kv.seen and kv.seen:sub(i, i) == '1' or nil
  end
  -- a damaged save (a half-written file, a hand edit) is not a run: no depth, no life, a hero in rock
  if G.depth < 1 or G.depth > LAST_DEPTH or G.max < 1 or G.hp < 1 or G.x < 0 or G.x >= COLS or G.y < 0
     or G.y >= ROWS or G.map[G.y * COLS + G.x + 1] == ROCK or G.weapon.t < 1 or G.weapon.t > #WEAPONS
     or (G.armour and (G.armour.t < 1 or G.armour.t > #ARMOURS)) then return false end
  msgs = { 'Welcome back. Depth ' .. G.depth .. '.' }
  recentre = true
  fov()
  map_dirty = true
  return true
end

-- Continue: the saved run, or, when it does not read, nothing: the save is dropped (so the title
-- no longer offers it) and New run starts as ever
local function load_run()
  local keep = {}
  for k, v in pairs(stats) do keep[k] = v end
  local ok, res = pcall(read_run)
  if ok and res then return true end
  for k, v in pairs(keep) do stats[k] = v end
  kit.write('run.txt', '')
  MV.saved = false
  msgs = {}
  kit.show({ title = 'Continue', lines = { 'The saved run could not be read.' },
             rows = { { { 'Close', kit.close } } }, cancel = kit.close })
  return false
end

save_stats = function()
  kit.write('stats.txt', 'runs=' .. stats.runs .. '\nwins=' .. stats.wins .. '\nbest=' .. stats.best ..
            '\nday=' .. stats.day .. '\nday_best=' .. stats.day_best .. '\nach=' .. MV.ach_ids(MV.ever) .. '\n')
end
local function load_stats()
  local kv = kit.kv(kit.read('stats.txt'))
  for k in pairs(stats) do stats[k] = tonumber(kv[k]) or 0 end
  MV.ever = {}
  for id in (kv.ach or ''):gmatch('[a-z]+') do if PG.ach(id) then MV.ever[id] = true end end
end
-- whether run.txt holds a run: read once (on_load), then kept up to date by save / finish / a bad Continue,
-- so drawing the title never reads the card
function MV.has_run()
  if MV.saved == nil then local s = kit.read('run.txt'); MV.saved = s ~= nil and s:match('seed=%d') ~= nil end
  return MV.saved
end
local function has_run() return MV.has_run() end

------------------------------------------------------------------ drawing

local function sprite(gg, name, x, y, scale)
  scale = scale or 2
  for _k, r in ipairs(SP.runs[name]) do
    gg:rect(x + r[1] * scale, y + r[2] * scale, r[3] * scale, scale, { fill = true })
  end
end

-- rock is drawn only where it borders a room or corridor
local function edge(x, y)
  for _k, v in ipairs(DIRS) do if tile(x + v[1], y + v[2]) ~= ROCK then return true end end
  return false
end

-- the map's still part, view rows v0..v1: walls, doors, stairs, lit floor and items. Walls are
-- bricks 16 px high: the three courses of a row of walls are one rect each across the whole run,
-- and each tile adds three staggered joints
local function draw_map(gg, oy, v0, v1)
  local F = { fill = true }
  for vy = v0 or 0, v1 or VROWS - 1 do
    local y = cam_y + vy
    local py, run = oy + vy * T, nil
    for vx = 0, VCOLS do
      local x = cam_x + vx
      local i = idx(x, y)
      local wall = vx < VCOLS and G.seen[i] and G.map[i] == ROCK and edge(x, y)
      if wall then
        run = run or vx
        gg:rect(vx * T + 24, py + 2, 2, 14, F)
        gg:rect(vx * T, py + 18, 2, 14, F)
        gg:rect(vx * T + 24, py + 34, 2, 14, F)
      else
        if run then
          for k = 0, 2 do gg:rect(run * T, py + k * 16, (vx - run) * T, 2, F) end
          run = nil
        end
        if vx < VCOLS and G.seen[i] then
          local px, t = vx * T, G.map[i]
          if t == DOOR then sprite(gg, 'door', px, py, ART)
          elseif t == OPEN then
            local busy = (x == G.x and y == G.y) or (G.vis[i] and monster_at(x, y)) or item_at(x, y)
            if not busy then sprite(gg, 'open_door', px, py, ART) end
          elseif t == STAIRS then sprite(gg, 'stairs', px, py, ART)
          elseif t ~= ROCK and G.vis[i] and not item_at(x, y) then gg:rect(px + 22, py + 22, 4, 4, F) end
        end
      end
    end
  end
  for _k, it in ipairs(G.items) do
    local vx, vy = it.x - cam_x, it.y - cam_y
    if vx >= 0 and vx < VCOLS and vy >= (v0 or 0) and vy <= (v1 or VROWS - 1) and G.seen[idx(it.x, it.y)] then
      sprite(gg, SPRITE_OF[it.k], vx * T, oy + vy * T, ART)
    end
  end
end

local function in_view(x, y) return x >= cam_x and x < cam_x + VCOLS and y >= cam_y and y < cam_y + VROWS end

-- what moves, drawn every frame over the map: the monsters in sight and the hero
local function draw_actors(gg, oy)
  for _k, m in ipairs(G.mons) do
    if G.vis[idx(m.x, m.y)] and in_view(m.x, m.y) then
      local px, py = (m.x - cam_x) * T, oy + (m.y - cam_y) * T
      sprite(gg, m.kind, px, py, ART)
      if m.sleep > 0 or not m.awake or (m.stun or 0) > 0 then   -- a small z in the corner: not after you (yet)
        local zx, zy, F = px + 37, py + 1, { fill = true }
        gg:rect(zx, zy, 9, 2, F); gg:rect(zx + 5, zy + 2, 2, 2, F); gg:rect(zx + 3, zy + 4, 2, 2, F)
        gg:rect(zx + 1, zy + 6, 2, 2, F); gg:rect(zx, zy + 8, 9, 2, F)
      end
    end
  end
  sprite(gg, 'hero', (G.x - cam_x) * T, oy + (G.y - cam_y) * T, ART)
end

local function rebuild_map()
  if not G or not G.map or not map_dirty then return end
  if not layer and ctx.layers then
    local ok, l = pcall(function() return ctx.layers:create(W, MAP_H) end)
    layer = ok and l or false
  end
  if layer then
    -- the reader keeps about 1024 drawing commands of one layer:draw (as of a frame) and drops
    -- the rest, so the rows go in a few calls of at most LAYER_BUDGET commands; the layer keeps
    -- what each call drew
    local cost, n = {}, 0
    local counter = setmetatable({}, { __index = function() return function() n = n + 1 end end })
    for y = 0, VROWS - 1 do n = 0; draw_map(counter, 0, y, y); cost[y] = n end
    local ok, e = pcall(function()
      layer:draw(function(lg) lg:clear(0) end)
      local y = 0
      while y < VROWS do
        local y1, sum = y, cost[y]
        while y1 + 1 < VROWS and sum + cost[y1 + 1] <= LAYER_BUDGET do y1 = y1 + 1; sum = sum + cost[y1] end
        local a, b = y, y1
        layer:draw(function(lg) draw_map(lg, 0, a, b) end)
        y = y1 + 1
      end
    end)
    if not ok then ERR = 'map: ' .. tostring(e); layer = false end
  end
  map_dirty = false
end

local BUTTONS = { 'Bag', 'Rest', 'Stairs', 'Menu' }
-- k 1..4 as BUTTONS, 5 the special move (a hero with a background), drawn between Stairs and Menu
local function button_rect(k)
  if MV.bg() then
    local ws, x = { 72, 76, 112, 80, 116 }, 4
    for _j, b in ipairs({ 1, 2, 3, 5, 4 }) do
      if b == k then return x, BTN_Y, ws[b], BTN_H end
      x = x + ws[b] + 4
    end
  end
  local gap = 8
  local bw = (W - gap * 5) // 4
  return gap + (k - 1) * (bw + gap), BTN_Y, bw, BTN_H
end
local function stairs_label()
  if G.map[idx(G.x, G.y)] == STAIRS then return 'Down' end
  for i = 1, COLS * ROWS do if G.map[i] == STAIRS and G.seen[i] then return 'To stairs' end end
  return 'Stairs'
end

local function draw_game(gg)
  local small, med = kit.font('small'), kit.font('medium')
  gg:text(8, 4, 'Depth ' .. G.depth, { font = med })
  local right = 'Lv ' .. G.lvl .. '   Gold ' .. G.gold
  gg:text(W - 8 - kit.width(med, right), 4, right, { font = med })
  gg:text(8, 32, 'HP ' .. math.max(0, G.hp) .. '/' .. G.max, { font = small })
  gg:rect(110, 35, 110, 12)
  local fillw = math.max(0, math.floor(106 * G.hp / G.max))
  if fillw > 0 then gg:rect(112, 37, fillw, 8, { fill = true }) end
  local torch = 'Torch ' .. G.torch
  gg:text(W - 8 - kit.width(small, torch), 32, torch, { font = small })
  local lo, hi = hero_dmg_range()
  gg:text(232, 32, 'Hit ' .. lo .. '-' .. hi .. '  Def ' .. hero_def(), { font = small })
  gg:line(0, MAP_Y - 3, W, MAP_Y - 3)
  if layer then gg:image(layer, 0, MAP_Y) else draw_map(gg, MAP_Y) end
  draw_actors(gg, MAP_Y)
  gg:line(0, MAP_Y + MAP_H + 2, W, MAP_Y + MAP_H + 2)
  local lines = {}
  for _k, s in ipairs(msgs) do for _j, l in ipairs(kit.wrap(s, 'small', W - 16)) do lines[#lines + 1] = l end end
  local first = math.max(1, #lines - 2)
  for k = first, #lines do gg:text(8, MSG_Y + (k - first) * 26, lines[k], { font = small }) end
  for k = 1, MV.bg() and 5 or 4 do
    local x, y, bw, bh = button_rect(k)
    local label = (k == 5 and MV.label()) or (k == 3 and stairs_label()) or BUTTONS[k]
    kit.button(gg, x, y, bw, bh, label, { font = kit.width(med, label) <= bw - 10 and 'medium' or 'small' })
  end
end

local BAG_Y, BAG_ROW = 196, 42
local function draw_bag(gg)
  local small, med = kit.font('small'), kit.font('medium')
  gg:text(12, 10, 'Bag', { font = kit.font('large') })
  local cnt = #G.bag .. ' / ' .. BAG_MAX
  gg:text(W - 12 - kit.width(med, cnt), 16, cnt, { font = med })
  gg:line(0, 52, W, 52)
  local lo, hi = hero_dmg_range()
  sprite(gg, 'sword', 12, 64)
  gg:text(56, 68, kit.short(item_name({ k = 'weapon', t = G.weapon.t, plus = G.weapon.plus }) .. '   hits ' .. lo .. '-' .. hi, 40), { font = med })
  sprite(gg, 'armour', 12, 106)
  gg:text(56, 110, G.armour and kit.short(item_name({ k = 'armour', t = G.armour.t, plus = G.armour.plus }) .. '   def ' .. hero_def(), 40) or 'No armour', { font = med })
  gg:text(12, 140, 'Level ' .. G.lvl .. ' (' .. G.xp .. '/' .. xp_next(G.lvl) .. ' xp)   strength +' .. G.str .. '   turns ' .. G.turns, { font = small })
  local names = {}
  for _k, p in ipairs(PG.PERKS) do if G.perks[p.id] then names[#names + 1] = p.name end end
  if #names > 0 then
    local l = kit.wrap('Perks: ' .. table.concat(names, ', '), 'small', W - 24)
    gg:text(12, 164, l[1] .. (#l > 1 and ' ...' or ''), { font = small })
  end
  gg:line(0, BAG_Y - 8, W, BAG_Y - 8)
  if #G.bag == 0 then gg:text(12, BAG_Y + 8, 'Nothing in the bag.', { font = med }) end
  for k, it in ipairs(G.bag) do
    local y = BAG_Y + (k - 1) * BAG_ROW
    sprite(gg, SPRITE_OF[it.k], 12, y + 4, 2)
    gg:text(56, y + 8, kit.short(item_name(it), 36), { font = med })
    gg:line(12, y + BAG_ROW - 1, W - 12, y + BAG_ROW - 1)
  end
  kit.button(gg, 12, BTN_Y, W - 24, BTN_H, 'Back')
end

local function today_label() return "Today's dungeon (" .. date_label(local_day()) .. ')' end
local function title_buttons()
  local b = {}
  if has_run() then b[#b + 1] = 'Continue' end
  b[#b + 1] = 'New run'
  b[#b + 1] = today_label()
  b[#b + 1] = 'How to play'
  return b
end
local TB_Y, TB_H = 470, 60
local function draw_title(gg)
  local large, med, small = kit.font('large'), kit.font('medium'), kit.font('small')
  local t = 'Delve'
  gg:text((W - kit.width(large, t)) // 2, 40, t, { font = large })
  sprite(gg, 'hero', W // 2 - 104, 110, 6)
  sprite(gg, 'torch', W // 2 + 8, 150, 4)
  sprite(gg, 'dragon', W // 2 + 60, 190, 4)
  local sub = 'Ten depths. One torch. Find the Amulet.'
  gg:text((W - kit.width(small, sub)) // 2, 322, sub, { font = small })
  local st = 'Runs ' .. stats.runs .. '   Wins ' .. stats.wins .. '   Deepest ' .. stats.best
  gg:text((W - kit.width(med, st)) // 2, 358, st, { font = med })
  local n = 0
  for _k, a in ipairs(PG.ACH) do if MV.ever[a.id] then n = n + 1 end end
  local ac = 'Achievements ' .. n .. '/' .. #PG.ACH
  gg:text((W - kit.width(small, ac)) // 2, 396, ac, { font = small })
  if stats.day == local_day() and stats.day_best > 0 then
    local d = "Today's best: " .. (stats.day_best > LAST_DEPTH and 'won' or ('depth ' .. stats.day_best))
    gg:text((W - kit.width(small, d)) // 2, 426, d, { font = small })
  end
  for k, b in ipairs(title_buttons()) do kit.button(gg, 40, TB_Y + (k - 1) * (TB_H + 12), W - 80, TB_H, b) end
end

local function draw_end(gg)
  local large, med = kit.font('large'), kit.font('medium')
  local head = G.won and 'You won!' or ('You died on depth ' .. G.depth)
  gg:text((W - kit.width(large, head)) // 2, 60, head, { font = large })
  sprite(gg, G.won and 'amulet' or 'hero', W // 2 - 48, 120, 6)
  local sub = G.won and 'The Amulet is yours.' or (G.dead or '')
  gg:text((W - kit.width(med, sub)) // 2, 240, sub, { font = med })
  local rows = { { 'Level', G.lvl }, { 'Turns', G.turns }, { 'Gold', G.gold }, { 'Monsters', G.kills }, { 'Deepest ever', stats.best } }
  for k, r in ipairs(rows) do
    local y = 300 + (k - 1) * 36
    gg:text(80, y, r[1], { font = med })
    local v = tostring(r[2])
    gg:text(W - 80 - kit.width(med, v), y, v, { font = med })
  end
  kit.button(gg, 40, 560, W - 80, 60, 'New run')
  kit.button(gg, 40, 632, W - 80, 60, 'Title')
end

-- the background screen (after New run or Today's dungeon): the three, each with a line, and Random
local function class_rect(k) return 40, 96 + (k - 1) * 146, W - 80, 60 end
local function draw_class(gg)
  local large, small = kit.font('large'), kit.font('small')
  local t = 'Choose your background'
  gg:text((W - kit.width(large, t)) // 2, 30, t, { font = large })
  for k = 1, 4 do
    local x, y, w, h = class_rect(k)
    local b = PG.BACKGROUNDS[k]
    kit.button(gg, x, y, w, h, b and b.name or 'Random')
    local text = b and (b.hp .. ' HP. ' .. b.text) or 'One of the three, by the dice.'
    for j, l in ipairs(kit.wrap(text, 'small', w)) do
      if j <= 3 then gg:text(x, y + h + 6 + (j - 1) * 24, l, { font = small }) end
    end
  end
  kit.button(gg, 12, BTN_Y, W - 24, BTN_H, 'Back')
end

MV.page, MV.PER_PAGE = 1, 7
function MV.draw_ach(gg)
  local large, med, small = kit.font('large'), kit.font('medium'), kit.font('small')
  gg:text(12, 10, 'Achievements', { font = large })
  local pages = (#PG.ACH + MV.PER_PAGE - 1) // MV.PER_PAGE
  local pg = math.min(MV.page, pages) .. '/' .. pages
  gg:text(W - 12 - kit.width(med, pg), 16, pg, { font = med })
  gg:line(0, 52, W, 52)
  local y = 62
  for k = (MV.page - 1) * MV.PER_PAGE + 1, math.min(#PG.ACH, MV.page * MV.PER_PAGE) do
    local a = PG.ACH[k]
    local status = (G.ach[a.id] and 'this run') or (MV.ever[a.id] and 'earned before') or 'not yet'
    gg:text(12, y, a.name, { font = med })
    local right = a.tier .. ', ' .. status
    gg:text(W - 12 - kit.width(small, right), y + 4, right, { font = small })
    y = y + 30
    if G.ach[a.id] or MV.ever[a.id] then
      for j, l in ipairs(kit.wrap(a.note, 'small', W - 36)) do
        if j <= 2 then gg:text(24, y, l, { font = small }); y = y + 22 end
      end
    end
    y = y + 8
  end
  local bw = (W - 36) // 2
  kit.button(gg, 12, BTN_Y, bw, BTN_H, 'Back')
  kit.button(gg, 24 + bw, BTN_Y, bw, BTN_H, 'More')
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    if screen == 'game' and G then draw_game(gg)
    elseif screen == 'bag' and G then draw_bag(gg)
    elseif screen == 'end' and G then draw_end(gg)
    elseif screen == 'class' then draw_class(gg)
    elseif screen == 'ach' and G then MV.draw_ach(gg)
    else draw_title(gg) end
    if kit.modal() then kit.draw_modal(gg) end
    if ERR then
      local lines = kit.wrap('ERR ' .. ERR, 'small', W - 16)
      for k = 1, math.min(3, #lines) do gg:text(8, H - 72 + (k - 1) * 22, lines[k], { font = kit.font('small') }) end
    end
  end)
  if not ok then pcall(function() gg:text(8, H - 60, kit.short('draw ERR ' .. tostring(e), 46)) end) end
end

------------------------------------------------------------------ input

local function how_to()
  kit.show({ title = 'How to play', lines = {
    'Go down ten depths and take the Amulet from the dragon. Death ends the run.',
    'Tap near the hero to step that way, open a door or fight. Tap further away to walk there. Tap the hero to wait, or to go down on the stairs. The view follows you.',
    'Tap a distant monster (or hold one) to see what a fight costs. A small z: it has not noticed you yet.',
    'Your torch burns a turn at a time; when it runs low you see less, and in the dark you do not heal. Pick up torches.',
    'Potions and scrolls are unknown until you try them.',
    "Today's dungeon is the same for everyone on the same date; it changes at midnight on the reader's clock.",
  }, rows = { { { 'Heroes', MV.how_to_2 }, { 'Close', kit.close } } }, cancel = kit.close })
end
function MV.how_to_2()
  kit.show({ title = 'Heroes and rewards', lines = {
    'Each run you pick a background: the Soldier (Shove), the Thief (Backstab) or the Apprentice (Spark). Its move is the fifth button and recharges over some turns.',
    'Each level gained offers three perks; pick one. They last the run.',
    'Achievements give a box: open it now, or later from the Bag. Menu, Achievements lists them all.',
  }, rows = { { { 'Back', how_to }, { 'Close', kit.close } } }, cancel = kit.close })
end

local function start(seed, daily, bg_id)
  kit.close()
  pending = nil
  new_run(seed, daily, bg_id)
  save_stats()
  save()
  screen = 'game'
end

local function monster_info(m)
  local M = MONSTERS[m.kind]
  local lo, hi = hero_dmg_range()
  local avg = math.max(1, (lo + hi) / 2 - M.def / 2)
  local hits = math.ceil(m.hp / avg)
  local lines = {
    'HP ' .. m.hp .. ' of ' .. M.hp .. ((m.stun or 0) > 0 and ', stunned' or m.sleep > 0 and ', asleep' or not m.awake and ', not noticed you' or ''),
    'It hits ' .. math.max(1, M.lo - hero_def()) .. '-' .. M.hi .. ' (70%).',
    'You hit ' .. math.max(1, lo - M.def) .. '-' .. hi .. ' (' .. hero_hit() .. '%), about ' .. hits .. (hits == 1 and ' blow.' or ' blows.'),
  }
  if M.note then lines[#lines + 1] = M.note end
  kit.show({ title = M.name:sub(1, 1):upper() .. M.name:sub(2), lines = lines, rows = { { { 'Close', kit.close } } }, cancel = kit.close })
end

local function menu()
  kit.show({ title = 'Delve', lines = { 'Depth ' .. G.depth .. ', turn ' .. G.turns .. (G.daily and (", today's dungeon") or '') .. '.' },
    rows = { { { 'How to play', how_to }, { 'Achievements', function() kit.close(); MV.page = 1; screen = 'ach' end } },
             { { 'Give up', function()
      kit.show({ title = 'Give up this run?', lines = { 'It counts as a death.' },
                 rows = { { { 'Give up', function() kit.close(); finish(false, 'Gave up') end }, { 'Cancel', kit.close } } }, cancel = kit.close })
    end }, { 'Title', function() kit.close(); save(); screen = 'title' end } }, { { 'Close', kit.close } } },
    cancel = kit.close })
end

local function in_rect(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end

local function tap_game(x, y, long)
  msgs = {}
  for k = 1, MV.bg() and 5 or 4 do
    if in_rect(x, y, button_rect(k)) then
      if k == 5 then MV.use()
      elseif k == 1 then screen = 'bag'
      elseif k == 2 then rest()
      elseif k == 3 then
        if G.map[idx(G.x, G.y)] == STAIRS then go_down()
        else
          local target = nil
          for i = 1, COLS * ROWS do if G.map[i] == STAIRS and G.seen[i] then target = i end end
          if target then walk_to((target - 1) % COLS, (target - 1) // COLS) else say('You have not found the stairs yet.') end
        end
      else menu() end
      return
    end
  end
  if y < MAP_Y or y >= MAP_Y + MAP_H then return end
  local tx, ty = cam_x + x // T, cam_y + (y - MAP_Y) // T
  local m = monster_at(tx, ty)
  if m and G.vis[idx(tx, ty)] and (long or math.abs(tx - G.x) > 1 or math.abs(ty - G.y) > 1) then monster_info(m); return end
  -- near the hero the tap picks a direction (eight sectors round the hero's middle)
  local ddx = x - ((G.x - cam_x) * T + T // 2)
  local ddy = y - (MAP_Y + (G.y - cam_y) * T + T // 2)
  local ax, ay = math.abs(ddx), math.abs(ddy)
  if ax < T // 2 and ay < T // 2 then
    if G.map[idx(G.x, G.y)] == STAIRS then go_down() else say('You wait.'); end_turn() end
  elseif ax <= T * 5 // 2 and ay <= T * 5 // 2 then
    local sx = ax > 0.414 * ay and (ddx > 0 and 1 or -1) or 0
    local sy = ay > 0.414 * ax and (ddy > 0 and 1 or -1) or 0
    if not step(sx, sy) and #msgs == 0 then say('You cannot go there.') end
  elseif G.seen[idx(tx, ty)] then
    walk_to(tx, ty)
  end
end

local function tap_bag(x, y)
  if in_rect(x, y, 12, BTN_Y, W - 24, BTN_H) then screen = 'game'; return end
  if y >= 158 and y < BAG_Y - 8 and next(G.perks) then
    local lines = {}
    for _k, p in ipairs(PG.PERKS) do if G.perks[p.id] then lines[#lines + 1] = kit.short(p.name .. ': ' .. p.text, 40) end end
    kit.show({ title = 'Perks', lines = lines, rows = { { { 'Close', kit.close } } }, cancel = kit.close })
    return
  end
  local k = (y - BAG_Y) // BAG_ROW + 1
  if y < BAG_Y or k < 1 or k > #G.bag then return end
  local it = G.bag[k]
  local verb = (it.k == 'potion' and 'Drink') or (it.k == 'scroll' and 'Read') or 'Use'
  if it.k == 'weapon' then verb = 'Wield' elseif it.k == 'armour' then verb = 'Wear' elseif it.k == 'box' then verb = 'Open' end
  kit.show({ title = item_name(it), rows = { { { verb, function() kit.close(); msgs = {}; use_item(k) end },
                                               { 'Drop', function() kit.close(); msgs = {}; drop_item(k) end } },
                                             { { 'Close', kit.close } } }, cancel = kit.close })
end

-- New run and Today's dungeon go through the background screen
local function choose(seed, daily)
  kit.close()
  pending = { seed, daily }
  screen = 'class'
end
local function tap_class(x, y)
  if in_rect(x, y, 12, BTN_Y, W - 24, BTN_H) or not pending then screen = 'title'; return end
  for k = 1, 4 do
    if in_rect(x, y, class_rect(k)) then
      local b = PG.BACKGROUNDS[k]
      start(pending[1], pending[2], b and b.id or 'random')
      return
    end
  end
end

function MV.tap_ach(x, y)
  local bw = (W - 36) // 2
  if in_rect(x, y, 12, BTN_Y, bw, BTN_H) then screen = 'game'
  elseif in_rect(x, y, 24 + bw, BTN_Y, bw, BTN_H) then
    MV.page = MV.page % ((#PG.ACH + MV.PER_PAGE - 1) // MV.PER_PAGE) + 1
  end
end

local function tap_title(x, y)
  for k, b in ipairs(title_buttons()) do
    if in_rect(x, y, 40, TB_Y + (k - 1) * (TB_H + 12), W - 80, TB_H) then
      if b == 'Continue' then
        if load_run() then screen = 'game' end
      elseif b == 'New run' then
        local s = (kit.now_ms() or 0) + stats.runs * 7919 + local_day()
        if has_run() then
          kit.show({ title = 'Start a new run?', lines = { 'The run you are in will be lost.' },
                     rows = { { { 'New run', function() choose(s, nil) end }, { 'Cancel', kit.close } } }, cancel = kit.close })
        else choose(s, nil) end
      elseif b == today_label() then
        local d = local_day()
        local go = function() choose(mix(d, 1), d) end
        if has_run() then
          kit.show({ title = "Start today's dungeon?", lines = { 'The run you are in will be lost.' },
                     rows = { { { 'Start', go }, { 'Cancel', kit.close } } }, cancel = kit.close })
        else go() end
      else how_to() end
      return
    end
  end
end

local function tap_end(x, y)
  if in_rect(x, y, 40, 560, W - 80, 60) then choose((kit.now_ms() or 0) + stats.runs * 7919 + local_day(), nil)
  elseif in_rect(x, y, 40, 632, W - 80, 60) then screen = 'title' end
end

local KEY_DIRS = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
local down_at = nil

function on_input(c, ev)
  ERR = nil
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      if ev.phase == 'down' then down_at = { x = ev.x, y = ev.y, long = false }
      elseif ev.phase == 'hold' and ev.gesture == 'long' and down_at and not down_at.long then
        down_at.long = true
        if screen == 'game' and not kit.modal() then tap_game(ev.x or 0, ev.y or 0, true) end
      elseif ev.phase == 'up' then
        local was_long = down_at and down_at.long
        down_at = nil
        if was_long then return end
        local x, y = ev.x or 0, ev.y or 0
        if kit.tap_modal(x, y) then return end
        if screen == 'game' then tap_game(x, y)
        elseif screen == 'bag' then tap_bag(x, y)
        elseif screen == 'end' then tap_end(x, y)
        elseif screen == 'class' then tap_class(x, y)
        elseif screen == 'ach' then MV.tap_ach(x, y)
        else tap_title(x, y) end
      end
    elseif ev.type == 'key' and ev.key == 'back' then
      -- Back acts on its release (the host reads only the up event's answer)
      if ev.phase ~= 'up' and ev.phase ~= nil then return end
      -- it closes a box or the bag; in the game (saved) and on the title it is left to the host
      if kit.modal() then
        if kit.modal().cancel then kit.modal().cancel() end
      elseif screen == 'bag' or screen == 'ach' then screen = 'game'
      elseif screen == 'game' then save(); handled = false
      elseif screen == 'end' or screen == 'class' then screen = 'title'
      else handled = false end
    elseif ev.type == 'key' and kit.key_accepted(ev) then
      if not kit.modal() and screen == 'game' and KEY_DIRS[ev.key] then
        msgs = {}
        step(KEY_DIRS[ev.key][1], KEY_DIRS[ev.key][2])
      end
    end
  end)
  if not ok then ERR = tostring(e) end
  local okb, eb = pcall(MV.flush)
  if not okb then ERR = tostring(eb) end
  pcall(rebuild_map)
  kit.refresh()
  return handled
end

function on_load(c)
  local ok, e = pcall(function()
    load_stats()
    MV.saved = nil
    MV.has_run()
    screen = 'title'
  end)
  if not ok then ERR = tostring(e) end
end
function on_leave() pcall(save) end

if rawget(_G, '__TEST') then
  __TEST.api = { G = function() return G end, screen = function() return screen end, msgs = function() return msgs end,
                 stats = function() return stats end, new_run = new_run, enter_level = enter_level, step = step,
                 end_turn = end_turn, fov = fov, save = save, load_run = load_run, use_item = use_item,
                 walk_to = walk_to, go_down = go_down, distances = distances, idx = idx, add_monster = add_monster,
                 item_name = item_name, radius = radius, rng = rng, mix = mix, rebuild = function() map_dirty = true; rebuild_map() end,
                 draw_map = draw_map, draw_actors = draw_actors, layer = function() return layer end, monster_at = monster_at, item_at = item_at,
                 MAP_Y = MAP_Y, T = T, COLS = COLS, ROWS = ROWS, VCOLS = VCOLS, VROWS = VROWS,
                 cam = function() return cam_x, cam_y end, set_screen = function(s) screen = s end,
                 R = function() return R end, PD = function() return PD end, use_move = function() MV.use() end,
                 gain_xp = gain_xp, boxes = function() MV.flush() end, choose_perk = function(id) MV.choose_perk(id) end,
                 hero_def = hero_def, hero_dmg_range = hero_dmg_range, hero_hit = hero_hit, kill = kill,
                 unseen = function() return MV.unseen() end, close = function() kit.close() end,
                 check = function() MV.check() end }
end
