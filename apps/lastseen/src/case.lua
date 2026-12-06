-- A case from a bank line (make_bank.py writes them; its docstring has the format) and its clues
-- in words.

local T = require('themes')

local C = {}
local B36 = '0123456789abcdefghijklmnopqrstuvwxyz'
local function b36(ch) return (B36:find(ch, 1, true) or 0) - 1 end
local LETTERS = 'ABCDEF'
local COUNTS = { R = 2, Q = 2, F = 2, A = 2, W = 2, K = 2, E = 2, D = 3, M = 2, X = 1 }

C.furniture = T.furniture

-- the case: theme, n, k; people[i] = { name, role, letter, victim } (the victim last, letter V);
-- rooms[g] = { name, short }; room[cell] = g; furn[cell] = 0..9; sol[i] = cell; clues = { { t,
-- p, q, r (room), f (furniture), d (direction / edge) } }. Cells are 1-based, row by row.
function C.parse(line)
  if type(line) ~= 'string' then return nil end
  line = line:gsub('%.+$', '')
  local head, cl = line:match('^(%w+):([%u%d,]+)$')
  if not head then return nil end
  local th = T.themes[b36(head:sub(1, 1)) + 1]
  local n, k = tonumber(head:sub(2, 2)), tonumber(head:sub(3, 3))
  if not th or not n or not k or n < 3 or n > 7 or k < 1 or #head ~= 3 + n + k + 2 * n * n + 2 * n then return nil end
  local p = { theme = th, n = n, k = k, people = {}, rooms = {}, room = {}, furn = {}, sol = {}, clues = {} }
  local pos = 4
  for i = 1, n do
    local w = tonumber(head:sub(pos, pos)); pos = pos + 1
    local who
    if i < n then who = th.cast[i] and th.cast[i][w + 1] else who = th.victims[w + 1] end
    if not who then return nil end
    p.people[i] = { name = who[1], role = who[2], letter = i < n and LETTERS:sub(i, i) or 'V', victim = i == n }
  end
  for g = 1, k do
    local r = th.rooms[b36(head:sub(pos, pos)) + 1]; pos = pos + 1
    if not r then return nil end
    p.rooms[g] = { name = r[1], short = r[2] }
  end
  for i = 1, n * n do
    local g = tonumber(head:sub(pos, pos)); pos = pos + 1
    if not g or g >= k then return nil end
    p.room[i] = g + 1
  end
  for i = 1, n * n do
    local f = tonumber(head:sub(pos, pos)); pos = pos + 1
    if not f or (f > 0 and not T.furniture[f]) then return nil end
    p.furn[i] = f
  end
  for i = 1, n do
    local r, c = tonumber(head:sub(pos, pos)), tonumber(head:sub(pos + 1, pos + 1)); pos = pos + 2
    if not r or not c or r >= n or c >= n then return nil end
    p.sol[i] = r * n + c + 1
  end
  for code in cl:gmatch('[^,]+') do
    local t = code:sub(1, 1)
    local m = COUNTS[t]
    if not m or #code ~= m + 1 then return nil end
    local v = {}
    for j = 1, m do v[j] = tonumber(code:sub(j + 1, j + 1)) end
    local c = { t = t, p = v[1] + 1 }
    if v[1] >= n then return nil end
    if t == 'R' or t == 'Q' then
      c.r = v[2] + 1
      if c.r > k then return nil end
    elseif t == 'F' or t == 'A' or t == 'W' or t == 'K' then
      c.f = v[2]
      if not T.furniture[c.f] then return nil end
    elseif t == 'E' then
      c.d = v[2]
    elseif t == 'D' then
      c.q, c.d = v[2] + 1, v[3]
    elseif t == 'M' then
      c.q = v[2] + 1
    end
    if (c.q and c.q > n) or (c.d and c.d > 3) then return nil end
    p.clues[#p.clues + 1] = c
  end
  return p
end

function C.rc(p, cell) return (cell - 1) // p.n + 1, (cell - 1) % p.n + 1 end
function C.blocking(p, cell) local f = T.furniture[p.furn[cell]]; return f ~= nil and f.block == true end

-- the suspect alone with the victim in the answer
function C.culprit(p)
  local vroom = p.room[p.sol[p.n]]
  for i = 1, p.n - 1 do if p.room[p.sol[i]] == vroom then return i end end
  return nil
end

-- how many people pos (person -> cell) has in the wrong place
function C.wrong(p, pos)
  local w = 0
  for i = 1, p.n do if pos[i] ~= p.sol[i] then w = w + 1 end end
  return w
end

local function who(p, i) return p.people[i].victim and 'the victim' or p.people[i].name end

local KEY = { R = 'inroom', Q = 'notin', F = 'on', A = 'near', W = 'row', K = 'col', E = 'edge', D = 'dir', M = 'same', X = 'apart' }

-- a clue in words, from the theme's templates (or the shared ones)
function C.text(p, c)
  local key = KEY[c.t]
  local tpl = (p.theme.say and p.theme.say[key]) or T.say[key]
  if type(tpl) == 'table' then tpl = tpl[(c.d or 0) + 1] end
  local f = c.f and T.furniture[c.f]
  local s = tpl:gsub('%%(%a)', function(ch)
    if ch == 'p' then return who(p, c.p)
    elseif ch == 'q' then return c.q and who(p, c.q) or '?'
    elseif ch == 'r' then return c.r and p.rooms[c.r].name or '?'
    elseif ch == 'f' then return f and f.name or '?'
    elseif ch == 'o' then return f and (f.on or ('stood by a ' .. f.name)) or '?'
    end
    return '%' .. ch
  end)
  return (s:gsub('^%l', string.upper))
end

return C
