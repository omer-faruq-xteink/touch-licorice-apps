-- FSRS-6, the open spaced-repetition scheduler Anki uses, with its default parameters, for any app
-- that reviews cards (Dictionary's looked-up words; Anki keeps its own copy in its main.lua).
-- A card has a stability S (days until recall drops to 90 %) and a difficulty D (1..10). Recall
-- after t days: R = (1 + FACTOR * t / S) ^ DECAY, so at 90 % retention the next interval is S days.
-- New and forgotten cards first go through steps of minutes in the same session (as in Anki).
-- Records of the FSRS 4.5 version (before 2026-12) have the same S and D and go on from there.
--
-- A record: { due, s, d, reps, lapses, last (time of the last review), state 'l' (learning steps)
-- or 'r' (review) }; a card never reviewed has no record. Times are epoch seconds.

local F = {}

local FW = { 0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
             1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542 }
local function w(i) return FW[i + 1] end
local DECAY = -w(20)
local FACTOR = 0.9 ^ (1 / DECAY) - 1
local MIN_S = 0.01                              -- a record as text keeps two decimals
-- the longest interval, in days: now + days * 86400 stays a 32-bit number, which the reader's Lua may use
F.MAX_IVL = 1000

local function clamp_d(x) return math.max(1, math.min(10, x)) end
local function init_d(g) return w(4) - math.exp(w(5) * (g - 1)) + 1 end
local function next_d(d, g)
  return clamp_d(w(7) * init_d(4) + (1 - w(7)) * (d - w(6) * (g - 3) * (10 - d) / 9))
end
local function recall(days, s) return (1 + FACTOR * days / s) ^ DECAY end
local function interval(s) return math.max(1, math.min(F.MAX_IVL, math.floor(s + 0.5))) end
-- the stability after rating g, days after the last review
local function next_s(d, s, days, g)
  s = math.max(s, MIN_S)
  local out
  if days < 1 then                              -- again on the same day
    local k = math.exp(w(17) * (g - 3 + w(18))) * s ^ (-w(19))
    out = s * (g > 1 and math.max(1, k) or k)
  elseif g == 1 then
    out = math.min(w(11) * d ^ (-w(12)) * ((s + 1) ^ w(13) - 1) * math.exp(w(14) * (1 - recall(days, s))),
                   s / math.exp(w(17) * w(18)))
  else
    local hard = g == 2 and w(15) or 1
    local easy = g == 4 and w(16) or 1
    out = s * (1 + math.exp(w(8)) * (11 - d) * s ^ (-w(9)) * (math.exp(w(10) * (1 - recall(days, s))) - 1) * hard * easy)
  end
  return math.max(MIN_S, out)
end

-- the record after rating g (1 Again, 2 Hard, 3 Good, 4 Easy) at time now; rec may be nil (new)
function F.schedule(rec, g, now)
  rec = rec or {}
  local s, d, state = rec.s, rec.d, rec.state
  local reps, lapses = (rec.reps or 0) + 1, rec.lapses or 0
  local due
  if not s then                                 -- a new card
    s, d = w(g - 1), clamp_d(init_d(g))
    if g == 4 then state = 'r' else state, due = 'l', now + ({ 60, 6 * 60, 10 * 60 })[g] end
  else
    s, d = next_s(d, s, math.max(0, now - (rec.last or now)) / 86400, g), next_d(d, g)
    if state == 'l' then                        -- in the steps; Good and Easy graduate
      if g == 1 then due = now + (lapses > 0 and 10 * 60 or 60)
      elseif g == 2 then due = now + 6 * 60
      else state = 'r' end
    elseif g == 1 then                          -- a review forgotten
      lapses = lapses + 1
      state, due = 'l', now + 10 * 60
    end
  end
  due = due or now + interval(s) * 86400
  return { due = due, s = s, d = d, reps = reps, lapses = lapses, last = now, state = state }
end

local function fmt(x) return (string.format('%.2f', x):gsub('%.?0+$', '')) end

-- a time span as the grade buttons show it: 1m, 6m, 3h, 4d, 2mo, 1.5y
function F.span(sec)
  if sec < 3600 then return math.max(1, sec // 60) .. 'm' end
  local days = sec / 86400
  if days < 1 then return (sec // 3600) .. 'h' end
  if days < 31 then return math.floor(days + 0.5) .. 'd' end
  if days < 365 then return math.floor(days / 30 + 0.5) .. 'mo' end
  return fmt(math.floor(days / 36.5 + 0.5) / 10) .. 'y'
end

-- a record as text ("due S D reps lapses last state") and back
function F.format(r)
  return r.due .. ' ' .. fmt(r.s) .. ' ' .. fmt(r.d) .. ' ' .. r.reps .. ' ' .. r.lapses .. ' ' .. r.last .. ' ' .. r.state
end
function F.parse(s)
  local due, a, b, reps, lapses, last, state = tostring(s or ''):match('^(%-?%d+) ([%d%.]+) ([%d%.]+) (%d+) (%d+) (%-?%d+) ([lr])$')
  if not due then return nil end
  return { due = tonumber(due), s = tonumber(a), d = tonumber(b), reps = tonumber(reps), lapses = tonumber(lapses),
           last = tonumber(last), state = state }
end

return F
