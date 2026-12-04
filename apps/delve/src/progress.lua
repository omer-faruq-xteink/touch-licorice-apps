-- Delve 1.1: character progression, kept out of main.lua (its main chunk is near the 200-locals
-- limit). Data and pure rules only: backgrounds and their special moves, perks and level-up offers,
-- achievements and when they are earned, reward boxes, and the narrator's lines.
--
-- Every random draw here takes the run's progression dice `r` (main.lua's PD), never the
-- dungeon's R, so today's dungeon stays the same whatever a player picks.

local P = {}

------------------------------------------------------------------ backgrounds
P.BACKGROUNDS = {
  { id = 'soldier', name = 'Soldier', hp = 26, weapon = 2, armour = 2, move = 'shove', cd = 15,
    text = 'Short sword, studded leather. Shove: push a monster back, stun it.' },
  { id = 'thief', name = 'Thief', hp = 18, weapon = 1, armour = 1, move = 'backstab', cd = 12, ignore = 20,
    text = 'Dagger, leather, hard to notice. Backstab: x3 on an unaware foe.' },
  { id = 'apprentice', name = 'Apprentice', hp = 16, weapon = 1, armour = nil, move = 'spark', cd = 10, scrolls = 2,
    text = 'Dagger, 2 scrolls, knows scrolls. Spark: hits the nearest foe.' },
}

function P.background(id)
  for _i, b in ipairs(P.BACKGROUNDS) do
    if b.id == id then return b end
  end
  return nil
end

-- short: the button's label while it recharges ("Stab 11"; "Backstab 11" does not fit the button)
P.MOVES = {
  shove = { name = 'Shove', short = 'Shove' },
  backstab = { name = 'Backstab', short = 'Stab' },
  spark = { name = 'Spark', short = 'Spark' },
}

------------------------------------------------------------------ perks
P.PERKS = {
  { id = 'skin', name = 'Thick Skin', text = '+1 defence.' },
  { id = 'brawler', name = 'Brawler', text = '+1 damage.' },
  { id = 'vamp', name = 'Vampiric', text = 'Heal 1 HP per kill.' },
  { id = 'longtorch', name = 'Long Torch', text = 'The torch burns every second turn.' },
  { id = 'nighteyes', name = 'Night Eyes', text = 'Light radius +1.' },
  { id = 'lucky', name = 'Lucky', text = 'Monsters drop more gold, now and then a potion or scroll.' },
  { id = 'wind', name = 'Second Wind', text = 'Once a depth, a killing blow leaves you at 1 HP.' },
  { id = 'healer', name = 'Quick Healer', text = 'Heal twice as fast.' },
  { id = 'keeneye', name = 'Keen Eye', text = '+10 to hit.' },
  { id = 'alchemist', name = 'Alchemist', text = 'Potions are known when picked up.' },
  { id = 'hardy', name = 'Hardy', text = '+8 max HP now.' },
  { id = 'study', name = 'Quick Study', text = 'Your special move recharges twice as fast.' },
  { id = 'sense', name = 'Treasure Sense', text = 'Items show on the map on each new depth.' },
  { id = 'lightstep', name = 'Light Step', text = 'Monsters notice you less.' },
  { id = 'stomach', name = 'Iron Stomach', text = 'Poison does not hurt; healing heals 5 more.' },
}

function P.perk(id)
  for _i, p in ipairs(P.PERKS) do
    if p.id == id then return p end
  end
  return nil
end

-- up to 3 distinct perks not in `taken` (a set of ids), drawn with r
function P.offer(taken, r)
  local pool = {}
  for _i, p in ipairs(P.PERKS) do
    if not taken[p.id] then pool[#pool + 1] = p.id end
  end
  local out = {}
  while #out < 3 and #pool > 0 do
    local i = r.int(1, #pool)
    out[#out + 1] = pool[i]
    table.remove(pool, i)
  end
  return out
end

------------------------------------------------------------------ achievements
P.ACH = {
  { id = 'firstblood', name = 'First Blood', tier = 'bronze', note = "It was a rat. Probably. We'll put 'beast' on the form." },
  { id = 'exterminator', name = 'Exterminator', tier = 'bronze', note = 'Four rats. The rats have filed a complaint.' },
  { id = 'taster', name = 'Taste Tester', tier = 'bronze', note = 'You drank it without knowing. Bold. Not wise. Bold.' },
  { id = 'bookworm', name = 'Bookworm', tier = 'bronze', note = 'Three scrolls read. Your mother would be proud.' },
  { id = 'goingdown', name = 'Going Down', tier = 'bronze', note = 'Depth 3. Most people turn back here. Most people are alive.' },
  { id = 'closecall', name = 'Close Call', tier = 'silver', note = 'Down to 3 HP. The dungeon had the eulogy half written.' },
  { id = 'halfway', name = 'Halfway', tier = 'silver', note = 'Depth 6. The dungeon is starting to take you seriously.' },
  { id = 'bones', name = 'Bone Collector', tier = 'silver', note = 'Five skeletons. They were already dead. You were thorough.' },
  { id = 'hoarder', name = 'Hoarder', tier = 'silver', note = "150 gold. It won't stop a troll. It will impress one." },
  { id = 'untouched', name = 'Untouched', tier = 'silver', note = 'Nobody laid a finger on you on that depth. Rude of them.' },
  { id = 'trolltoll', name = 'Troll Toll', tier = 'gold', note = "A troll. It healed. You didn't let it." },
  { id = 'lightsout', name = 'Lights Out', tier = 'gold', note = 'Something in the dark is now nothing in the dark.' },
  { id = 'deepend', name = 'Deep End', tier = 'gold', note = 'Depth 9. Nobody remembers depth nine. Make them.' },
  { id = 'butcher', name = 'Butcher', tier = 'gold', note = 'Forty kills. The dungeon is running out of staff.' },
}

function P.ach(id)
  for _i, a in ipairs(P.ACH) do
    if a.id == id then return a end
  end
  return nil
end

local function kk(G, kind) return (G.kk and G.kk[kind]) or 0 end

local WHEN = {
  firstblood = function(G) return (G.kills or 0) >= 1 end,
  exterminator = function(G) return kk(G, 'rat') >= 4 end,
  taster = function(G) return G.tasted end,
  bookworm = function(G) return (G.read or 0) >= 3 end,
  goingdown = function(G) return (G.depth or 1) >= 3 end,
  closecall = function(G) return G.closecall end,
  halfway = function(G) return (G.depth or 1) >= 6 end,
  bones = function(G) return kk(G, 'skeleton') >= 5 end,
  hoarder = function(G) return (G.gold or 0) >= 150 end,
  untouched = function(G) return G.clean end,
  trolltoll = function(G) return kk(G, 'troll') >= 1 end,
  lightsout = function(G) return kk(G, 'wraith') >= 1 end,
  deepend = function(G) return (G.depth or 1) >= 9 end,
  butcher = function(G) return (G.kills or 0) >= 40 end,
}

-- ids whose condition holds now and that are not yet in G.ach (a set), in the list's order
function P.earned(G)
  local out, have = {}, G.ach or {}
  for _i, a in ipairs(P.ACH) do
    if not have[a.id] and WHEN[a.id](G) then out[#out + 1] = a.id end
  end
  return out
end

------------------------------------------------------------------ boxes
local TOP = 5     -- the best weapon and armour (main.lua's WEAPONS / ARMOURS)

-- step tiers better than the hero's; at the top, the same tier with `step` more on its plus
local function gear(kind, cur, curplus, step)
  local t = cur + step
  local plus = 0
  if cur >= TOP then plus = curplus + step end
  if t > TOP then t = TOP end
  return { k = kind, t = t, plus = plus }
end

-- a box's content: an item in main.lua's bag shapes
function P.box(tier, G, r)
  local wt, wp = (G.weapon and G.weapon.t) or 1, (G.weapon and G.weapon.plus) or 0
  local at, ap = (G.armour and G.armour.t) or 0, (G.armour and G.armour.plus) or 0
  if tier == 'bronze' then
    local n = r.int(1, 3)
    if n == 1 then return { k = 'potion', t = 1 } end
    if n == 2 then return { k = 'torch' } end
    return { k = 'gold', n = 20 * (G.depth or 1) }
  elseif tier == 'silver' then
    local n = r.int(1, 4)
    if n == 1 then return { k = 'potion', t = r.int(1, 5) } end
    if n == 2 then return { k = 'scroll', t = r.int(1, 6) } end
    if n == 3 then return gear('weapon', wt, wp, 1) end
    return gear('armour', at, ap, 1)
  end
  local n = r.int(1, 3)
  if n == 1 then return gear('weapon', wt, wp, 2) end
  if n == 2 then return gear('armour', at, ap, 2) end
  return { k = 'potion', t = 4 }
end

------------------------------------------------------------------ the narrator
local DEPTH_LINES = {
  { 'Welcome to the dungeon. Please keep your limbs inside the torchlight.',
    'Depth one. The rats have been told you are coming. They did not care.',
    'A fresh delver. The dungeon licks its lips, metaphorically.' },
  { 'Depth two. Still close enough to the sun to remember it.',
    'The snakes down here are not venomous. That is a lie, but a kind one.' },
  { 'Depth three. The goblins keep the gold. And yours, if you let them.',
    'Deeper now. The stairs only go one way, like most decisions.' },
  { 'Depth four. The skeletons work nights. All of them.',
    'Something rattles. It is either bones or your nerves.' },
  { 'Depth five. The orcs here have opinions, mostly about you.',
    'Halfway to the bottom, if the bottom is real. It is.' },
  { 'Depth six. The dungeon has stopped calling you a visitor.',
    'The walls here have seen better delvers. They have also eaten them.' },
  { 'Depth seven. Trolls heal. Hit harder than they heal.',
    'It smells of troll down here. Trolls smell of worse.' },
  { 'Depth eight. The dark has teeth now, and it eats torches.',
    'Wraiths drift through the halls. Keep the light close.' },
  { 'Depth nine. Very few names are carved this deep. Bring a knife.',
    'The air is warm. Something big is breathing below.' },
  { 'Depth ten. The dragon has been expecting someone. It hoped for more.',
    'The bottom. There is an amulet here, and a dragon on it.' },
}

function P.depth_line(depth, r)
  local d = depth
  if d < 1 then d = 1 end
  if d > #DEPTH_LINES then d = #DEPTH_LINES end
  return r.pick(DEPTH_LINES[d])
end

P.MOMENTS = {
  poison = 'Poison. The label was unclear, but so was your judgement.',
  lowhp = 'A quarter of your blood is still inside you. Keep it there.',
  dragon = 'There it is. Try not to look edible.',
}

return P
