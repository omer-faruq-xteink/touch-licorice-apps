-- Highlight Review: the reader's "Export highlight" button (manifest reader_actions, API 2.39).
-- A tap stores the excerpt in ctx.inbox; here each one is appended to Public/MyClippings.txt in
-- Kindle's layout ("<book title>", "- Your Highlight in the book | Added on <date>", the text,
-- "=========="), where the review then finds it like any other highlight.
--
-- Used by the app (which acknowledges the records) and by its lock screen (which may read the
-- inbox but not acknowledge it): exp_seq.txt keeps the last record handled, so nothing is written
-- twice; exported.txt keeps the ids of the passages written, so a passage exported again (from
-- the reader's excerpts list) is skipped.

local X = {}
local NAME = 'MyClippings.txt'
local KEEP_IDS = 2000
local DAYS = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }
local MONTHS = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
                 'October', 'November', 'December' }

local function sread(n)
  local ok, s = pcall(function() return ctx.storage:read(n) end)
  return ok and type(s) == 'string' and s or nil
end
local function swrite(n, s) pcall(function() ctx.storage:write(n, s) end) end
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

-- the same 8 hex characters as clip.lua's C.id (32-bit safe)
function X.id(head, text)
  local a, b = 1, 0
  local s = head .. '\n' .. text
  for i = 1, #s do
    local c = s:byte(i)
    a = (a * 31 + c) % 65521
    b = (b * 37 + c + a) % 65519
  end
  return string.format('%04x%04x', a, b)
end

-- days since 1970-01-01 to year, month, day (H. Hinnant's civil_from_days)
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

-- "Sunday, 7 December 2025 12:33:20" (local time) for UTC seconds; '' when unknown
function X.stamp(at, offset_min)
  at = math.tointeger(tonumber(at) or 0) or 0
  if at <= 0 then return '' end
  local s = at + (math.tointeger(tonumber(offset_min) or 0) or 0) * 60
  local days, r = s // 86400, s % 86400
  local y, m, d = civil(days)
  return string.format('%s, %d %s %d %02d:%02d:%02d', DAYS[(days + 4) % 7 + 1], d, MONTHS[m], y, r // 3600, r % 3600 // 60, r % 60)
end

function X.entry(title, text, when)
  return title .. '\n- Your Highlight in the book | Added on ' .. when .. '\n\n' .. text .. '\n==========\n'
end

-- the clock's offset and "now" (UTC seconds) for records without a time
local function clock()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if not ok or type(t) ~= 'table' then return 0, 0 end
  return tonumber(t.offset_minutes) or 0, tonumber(t.epoch_sec) or 0
end

-- export what came in; ack: acknowledge the records (the app; a lock screen cannot). Returns the
-- number of passages written to MyClippings.txt
function X.run(ack)
  local box = ctx.inbox
  if not box then return 0 end
  local okp, pub = pcall(function() return ctx.files and ctx.files.folder and ctx.files:folder('Public') end)
  if not okp or not pub then return 0 end
  local done = math.tointeger(tonumber(sread('exp_seq.txt') or '') or 0) or 0
  local ids, seen = {}, {}
  for id in (sread('exported.txt') or ''):gmatch('%x+') do ids[#ids + 1] = id; seen[id] = true end
  local off, now = clock()
  local n, last, failed = 0, done, false
  for _round = 1, ack and 20 or 1 do
    local okl, list = pcall(function() return box:list(50) end)
    if not okl or type(list) ~= 'table' or #list == 0 then break end
    for _k, r in ipairs(list) do
      pcall(function() ctx.budget:extend() end)
      local seq = math.tointeger(tonumber(r.seq) or 0) or 0
      if seq > last then
        if r.kind == 'text' and type(r.text) == 'string' and trim(r.text) ~= '' then
          local title = trim((tostring(r.book_title or ''):gsub('%c', ' ')))
          if title == '' then title = 'Book' end
          local text = trim((r.text:gsub('\r', ''):gsub('\n=+\n', '\n')))
          local id = X.id(title, text)
          if not seen[id] then
            local at = (tonumber(r.at) or 0) > 0 and r.at or now
            local okw, size = pcall(function() return pub:append(NAME, X.entry(title, text, X.stamp(at, off))) end)
            if not okw or size == nil then failed = true; break end
            seen[id] = true
            ids[#ids + 1] = id
            n = n + 1
          end
        end
        last = seq
      end
    end
    if last > done then
      swrite('exp_seq.txt', tostring(last))
      local from = math.max(1, #ids - KEEP_IDS + 1)
      swrite('exported.txt', table.concat(ids, '\n', from, #ids))
      done = last
    end
    if ack and last > 0 then pcall(function() box:ack(last) end) end
    if failed or #list < 50 then break end
  end
  return n
end

return X
