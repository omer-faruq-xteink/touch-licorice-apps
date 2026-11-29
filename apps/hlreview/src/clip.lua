-- Highlight Review's core, without screens: reading Public/MyClippings.txt (the reading apps'
-- archive, in Kindle's layout), the index of highlights kept in the app's files, the review
-- schedule, the hidden words of a recall card, and which highlights show outside the app.
--
-- An item: { id, h (its article in heads), title, source, place, state = 'new'|'seen'|'done',
-- step, due, born, seq, shard, text / note / added (loaded on demand) }. Days are local day
-- numbers (C.day).
--
-- Files (small enough for 2000 highlights: a private file holds at most 256 KB): sched.txt, one
-- line per item "id \t step \t due \t state \t born \t h \t place"; heads.txt, "title \t source"
-- per article; text shards tN.txt of 100 items, "id \t text \t note \t added" (\t, \n, \ escaped).

local C = {}

local SEP = '==========\n'
local PER_SHARD = 100

local function esc(s) return (tostring(s or ''):gsub('\\', '\\\\'):gsub('\n', '\\n'):gsub('\t', '\\t')) end
local function unesc(s)
  return (s:gsub('\\(.)', function(c) return c == 'n' and '\n' or c == 't' and '\t' or c end))
end
local function fields(line)
  local f = {}
  for v in (line .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = v end
  return f
end

-- 8 hex characters from the highlight's head line and text: two 16-bit sums, each kept below
-- 65536 with a prime remainder (the device's Lua has 32-bit integers: no bigger numbers here)
function C.id(head, text)
  local a, b = 1, 0
  local s = head .. '\n' .. text
  for i = 1, #s do
    local c = s:byte(i)
    a = (a * 31 + c) % 65521
    b = (b * 37 + c + a) % 65519
  end
  return string.format('%04x%04x', a, b)
end

---------------------------------------------------------------- reading the clippings

-- the entries of complete blocks (each ends with "==========\n") and how many bytes they take;
-- a block still being written at the end is left for the next read
function C.parse(text)
  local out, pos, used = {}, 1, 0
  text = tostring(text or '')
  while true do
    local s, e = text:find(SEP, pos, true)
    if not s then break end
    local block = text:sub(pos, s - 1):gsub('\r', '')
    pos, used = e + 1, e
    local head, meta, body = block:match('^\n*([^\n]*)\n([^\n]*)\n\n?(.-)\n*$')
    local kind, place, added
    if meta then kind, place, added = meta:match('^%- Your (%a+) (.-) | Added on (.*)$') end
    if kind == 'Highlight' or kind == 'Note' then
      local title, source = head:match('^(.*) %((.-)%)$')
      out[#out + 1] = { head = head, title = title or head, source = source or '', kind = kind, place = place,
                        added = added, text = body }
    end
  end
  return out, used
end

---------------------------------------------------------------- the index

function C.new() return { items = {}, byid = {}, heads = {}, headno = {} } end

local function head_of(it) return it.source ~= '' and (it.title .. ' (' .. it.source .. ')') or it.title end

-- the number of an article (title and source) in heads.txt, added when new
local function head_number(ix, title, source)
  local key = title .. '\1' .. source
  local n = ix.headno[key]
  if not n then
    ix.heads[#ix.heads + 1] = { title = title, source = source }
    n = #ix.heads
    ix.headno[key], ix.heads_dirty = n, true
  end
  return n
end

-- new highlights join the index (state new, due today); a note goes to the nearest earlier
-- highlight with the same head line and place, a later note replacing it; the number added
function C.merge(ix, entries, today)
  if not ix.lastkey then                         -- head + place -> the latest such highlight
    ix.lastkey = {}
    for _, it in ipairs(ix.items) do ix.lastkey[head_of(it) .. '\1' .. it.place] = it end
  end
  local added = 0
  for _, e in ipairs(entries) do
    local key = e.head .. '\1' .. e.place
    if e.kind == 'Highlight' then
      local id = C.id(e.head, e.text)
      local it = ix.byid[id]
      if not it then
        local h = head_number(ix, e.title, e.source)
        it = { id = id, h = h, title = ix.heads[h].title, source = ix.heads[h].source, place = e.place, added = e.added,
               text = e.text, state = 'new', step = 0, due = today, born = today, seq = #ix.items + 1, dirty = true }
        it.shard = (it.seq - 1) // PER_SHARD + 1
        ix.items[#ix.items + 1] = it
        ix.byid[id] = it
        added = added + 1
      end
      ix.lastkey[key] = it
    else
      local it = ix.lastkey[key]
      if it then it.note, it.dirty = e.text, true end
    end
  end
  return added
end

-- the files to write: sched.txt always, heads.txt when an article was added, the text shards
-- whose items changed (read(name) gives the unchanged items' texts from the old shard). The
-- texts stay in memory until C.committed: a write may fail.
function C.encode(ix, read)
  local lines, dirty = {}, {}
  for i, it in ipairs(ix.items) do
    it.seq, it.shard = i, (i - 1) // PER_SHARD + 1
    if it.dirty then dirty[it.shard] = true end
  end
  local files = {}
  for n in pairs(dirty) do
    local old = {}
    if read then
      for line in (read('t' .. n .. '.txt') or ''):gmatch('[^\n]+') do
        local f = fields(line)
        old[f[1]] = { unesc(f[2] or ''), unesc(f[3] or ''), unesc(f[4] or '') }
      end
    end
    local out = {}
    for i = (n - 1) * PER_SHARD + 1, math.min(#ix.items, n * PER_SHARD) do
      local it = ix.items[i]
      local o = old[it.id] or {}
      out[#out + 1] = it.id .. '\t' .. esc(it.text or o[1]) .. '\t' .. esc(it.note or o[2]) .. '\t' .. esc(it.added or o[3])
    end
    files['t' .. n .. '.txt'] = table.concat(out, '\n')
  end
  for _, it in ipairs(ix.items) do
    lines[#lines + 1] = table.concat({ it.id, it.step, it.due, it.state, it.born, it.h, esc(it.place) }, '\t')
  end
  files['sched.txt'] = table.concat(lines, '\n')
  if ix.heads_dirty then
    local hs = {}
    for _, h in ipairs(ix.heads) do hs[#hs + 1] = esc(h.title) .. '\t' .. esc(h.source) end
    files['heads.txt'] = table.concat(hs, '\n')
  end
  return files
end

-- the files of C.encode are written: the texts can go from memory (they live in the shards)
function C.committed(ix)
  for _, it in ipairs(ix.items) do it.dirty, it.text, it.added = nil, nil, nil end
  ix.heads_dirty, ix.shard_cache = nil, nil
end

function C.decode(files)
  local ix = C.new()
  for line in (files['heads.txt'] or ''):gmatch('[^\n]+') do
    local f = fields(line)
    ix.heads[#ix.heads + 1] = { title = unesc(f[1] or ''), source = unesc(f[2] or '') }
    ix.headno[ix.heads[#ix.heads].title .. '\1' .. ix.heads[#ix.heads].source] = #ix.heads
  end
  for line in (files['sched.txt'] or ''):gmatch('[^\n]+') do
    local f = fields(line)
    local hd = ix.heads[tonumber(f[6]) or 0]
    if #f >= 7 and hd then
      local it = { id = f[1], step = tonumber(f[2]) or 0, due = tonumber(f[3]) or 0, state = f[4], born = tonumber(f[5]) or 0,
                   h = tonumber(f[6]), title = hd.title, source = hd.source, place = unesc(f[7]) }
      it.seq = #ix.items + 1
      it.shard = (it.seq - 1) // PER_SHARD + 1
      ix.items[#ix.items + 1] = it
      ix.byid[it.id] = it
    end
  end
  return ix
end

-- an item's text, note and "Added on" date: from memory when not written yet, else from its
-- shard (one shard is kept; the date stays on the item)
function C.text(ix, id, read)
  local it = ix.byid[id]
  if not it then return nil end
  if it.text then return it.text, it.note, it.added end
  local sc = ix.shard_cache
  if not sc or sc.n ~= it.shard then
    sc = { n = it.shard, map = {} }
    for line in (read('t' .. it.shard .. '.txt') or ''):gmatch('[^\n]+') do
      local f = fields(line)
      sc.map[f[1]] = { unesc(f[2] or ''), unesc(f[3] or ''), unesc(f[4] or '') }
    end
    ix.shard_cache = sc
  end
  local t = sc.map[id]
  if not t then return nil end
  it.added = it.added or t[3]
  return t[1], it.note or t[2], it.added
end

---------------------------------------------------------------- the schedule

C.LADDER = { 1, 3, 7, 21, 60, 180 }

-- the local day number of a moment (utc_offset in seconds)
function C.day(epoch_sec, utc_offset) return (math.floor(epoch_sec) + math.floor(utc_offset or 0)) // 86400 end

-- remembered / ok: one step up the ladder; forgot / important: back to a day; done: retired
function C.grade(it, answer, today)
  if answer == 'done' then it.state = 'done'; return end
  if answer == 'remembered' or answer == 'ok' then it.step = math.min(#C.LADDER, (it.step or 0) + 1)
  else it.step = 1 end
  it.due = today + C.LADDER[it.step]
  it.state = 'seen'
end

-- today's highlights: the due ones, most overdue first, then new ones, newest first
function C.daily(ix, today, n)
  local due, new = {}, {}
  for _, it in ipairs(ix.items) do
    if it.state == 'seen' and it.due <= today then due[#due + 1] = it
    elseif it.state == 'new' then new[#new + 1] = it end
  end
  table.sort(due, function(a, b) if a.due ~= b.due then return a.due < b.due end return a.seq < b.seq end)
  table.sort(new, function(a, b) if a.born ~= b.born then return a.born > b.born end return a.seq > b.seq end)
  local out = {}
  for _, list in ipairs({ due, new }) do
    for _, it in ipairs(list) do
      if #out >= n then return out end
      out[#out + 1] = it.id
    end
  end
  return out
end

---------------------------------------------------------------- the recall card

local STOP = {}
for w in ([[about after again against because before being below between could every other their there these
  those through under until which while would should where without within still never always often really
  olarak sonra kadar ancak bunun onların şöyle böyle çünkü bütün diğer sadece böylece arasında üzerinde]]):gmatch('%S+') do
  STOP[w] = true
end
local function chars(s) return #(s:gsub('[\128-\191]', '')) end

-- two words hidden (three in a passage of 25 words or more): the longest word of 5 characters or
-- more, not a common one, from each third of the passage; masked text and the hidden words in order
function C.cloze(text)
  local words = {}
  for at, w in text:gmatch('()(%S+)') do
    local pre, core = w:match('^([%p]*)(.-)[%p]*$')
    words[#words + 1] = { s = at + #pre, core = core }
  end
  if #words < 5 then return text, {} end
  local want = #words >= 25 and 3 or 2
  local picks = {}
  for third = 0, 2 do
    local best
    for i = third * #words // 3 + 1, (third + 1) * #words // 3 do
      local c = words[i].core
      local n = chars(c)
      if n >= 5 and not STOP[c:lower()] and (not best or n > chars(words[best].core)) then best = i end
    end
    if best then picks[#picks + 1] = best end
  end
  while #picks > want do                         -- the shortest of the three goes
    local k = 1
    for j = 2, #picks do if chars(words[picks[j]].core) < chars(words[picks[k]].core) then k = j end end
    table.remove(picks, k)
  end
  local out, hidden, pos = {}, {}, 1
  for _, i in ipairs(picks) do
    local w = words[i]
    out[#out + 1] = text:sub(pos, w.s - 1) .. '______'
    hidden[#hidden + 1] = w.core
    pos = w.s + #w.core
  end
  out[#out + 1] = text:sub(pos)
  return table.concat(out), hidden
end

---------------------------------------------------------------- outside the app

-- for the lock screen, the cover and the widget: highlights already reviewed that are not in
-- today's set, then new ones not in it, then today's; mixed by the day (the same all day)
function C.outside(ix, today_ids, k, today)
  local in_today = {}
  for _, id in ipairs(today_ids or {}) do in_today[id] = true end
  local seen, new, tod = {}, {}, {}
  for _, it in ipairs(ix.items) do
    if it.state ~= 'done' then
      if in_today[it.id] then -- later, in today's order
      elseif it.state == 'seen' then seen[#seen + 1] = it.id
      else new[#new + 1] = it.id end
    end
  end
  for _, id in ipairs(today_ids or {}) do
    local it = ix.byid[id]
    if it and it.state ~= 'done' then tod[#tod + 1] = id end
  end
  local r = (math.floor(today or 0) * 1103515245 + 12345) & 0x7fffffff
  local function shuffle(t)
    for i = #t, 2, -1 do
      r = (r * 1103515245 + 12345) & 0x7fffffff
      local j = r % i + 1
      t[i], t[j] = t[j], t[i]
    end
  end
  shuffle(seen); shuffle(new)
  local out = {}
  for _, list in ipairs({ seen, new, tod }) do
    for _, id in ipairs(list) do
      if #out >= k then return out end
      out[#out + 1] = id
    end
  end
  return out
end

return C
