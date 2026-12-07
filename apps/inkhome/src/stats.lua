-- Reading Home's stats page (a tap on This week): a week day by day with the books read each day,
-- a month as daily bars, a year as monthly bars; the period's total, days read, average, best day
-- and most read books; all-time totals at the bottom. Read from ctx.reader (days, book_days,
-- summary, all_books) only when the page opens or the period changes.
--
-- E (from main.lua): hit(x, y, w, h, fn), fit(s, fname, maxw), goal() (daily minutes),
-- day() (the local day number, nil without a clock), close() (back to the home screen).

local S = {}
local E
local W, H = kit.W, kit.H
local st = { mode = 'week', offset = 0 }
local data = nil

local DAYS = { 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun' }
local MON = { 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' }
local MONTHS = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
                 'October', 'November', 'December' }

local function F(n) return kit.font(n) end
local function try(fn) local ok, r = pcall(fn); if ok then return r end end

------------------------------------------------------------------ dates (H. Hinnant's algorithms)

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
local function from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = (y >= 0 and y or y - 399) // 400
  local yoe = y - era * 400
  local doy = (153 * (m > 2 and m - 3 or m + 9) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end
local function ymd(day) local y, m, d = civil(day); return string.format('%04d-%02d-%02d', y, m, d) end
local function day_of(s)
  local y, m, d = tostring(s or ''):match('^(%d+)-(%d+)-(%d+)')
  if y then return from_civil(tonumber(y), tonumber(m), tonumber(d)) end
end
local function weekday(day) return (day + 3) % 7 + 1 end            -- 1 = Monday
local function month_len(y, m) return from_civil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - from_civil(y, m, 1) end

local function fmt(mins)
  mins = math.floor(mins)
  if mins < 60 then return mins .. ' min' end
  if mins % 60 == 0 or mins >= 6000 then return (mins // 60) .. ' h' end
  return (mins // 60) .. ' h ' .. (mins % 60) .. ' min'
end

------------------------------------------------------------------ the period and its data

local function period()
  local today = E.day() or 0
  if st.mode == 'week' then
    local a = today - (weekday(today) - 1) + 7 * st.offset
    local _, ma, da = civil(a)
    local y2, mb, db = civil(a + 6)
    local label = ma == mb and (da .. ' - ' .. db .. ' ' .. MON[mb] .. ' ' .. y2) or (da .. ' ' .. MON[ma] .. ' - ' .. db .. ' ' .. MON[mb] .. ' ' .. y2)
    return a, a + 6, label
  elseif st.mode == 'month' then
    local y, m = civil(today)
    local k = y * 12 + (m - 1) + st.offset
    y, m = k // 12, k % 12 + 1
    local a = from_civil(y, m, 1)
    return a, a + month_len(y, m) - 1, MONTHS[m] .. ' ' .. y, y
  end
  local y = civil(today) + st.offset
  return from_civil(y, 1, 1), from_civil(y, 12, 31), tostring(y), y
end

local function load()
  pcall(function() ctx.budget:extend() end)
  local a, b, label, y = period()
  local today = E.day() or b
  local last = math.min(b, today)                     -- nothing from the future
  local d = { a = a, b = b, label = label, year = y, mins = {}, books = {}, titles = {}, top = {} }
  if last >= a then
    for _, r in ipairs(try(function() return ctx.reader:days(ymd(a), ymd(last)) end) or {}) do
      local n = day_of(r.date)
      if n then d.mins[n] = (tonumber(r.sec) or 0) / 60 end
    end
    local per = {}
    for _, r in ipairs(try(function() return ctx.reader:book_days(ymd(a), ymd(last)) end) or {}) do
      local n = day_of(r.date)
      if n then
        d.titles[n] = d.titles[n] or {}
        table.insert(d.titles[n], r.title)
        local key = r.id or r.title
        per[key] = per[key] or { title = r.title, mins = 0 }
        per[key].mins = per[key].mins + (tonumber(r.sec) or 0) / 60
      end
    end
    for _, v in pairs(per) do d.top[#d.top + 1] = v end
    table.sort(d.top, function(p, q) return p.mins > q.mins end)
  end
  d.total, d.read_days, d.days, d.best, d.best_day = 0, 0, last - a + 1, 0, nil
  for n = a, last do
    local m = d.mins[n] or 0
    d.total = d.total + m
    if m >= 1 then d.read_days = d.read_days + 1 end
    if m > d.best then d.best, d.best_day = m, n end
  end
  if st.mode == 'year' then
    d.finished = 0
    for _, bk in ipairs(try(function() return ctx.reader:all_books() end) or {}) do
      if bk.finished and tostring(bk.last_date or ''):sub(1, 4) == tostring(y) then d.finished = d.finished + 1 end
    end
  end
  d.sum = try(function() return ctx.reader:summary() end)
  data = d
end

function S.open(env) E = env; st.mode, st.offset = 'week', 0; load() end

------------------------------------------------------------------ drawing

local function bar(gg, x, y, w, h, frac)
  local fw = math.floor(w * math.max(0, math.min(1, frac)))
  if fw > 0 then gg:rect(x, y, fw, h, { fill = true }) end
end

local function draw_week(gg, y)
  local d = data
  local top = math.max(E.goal(), 1)
  for n = d.a, d.b do top = math.max(top, d.mins[n] or 0) end
  for n = d.a, d.b do
    local _, _, dd = civil(n)
    local m = d.mins[n] or 0
    gg:text(16, y, DAYS[weekday(n)] .. ' ' .. dd, { font = F('small') })
    bar(gg, 92, y + 4, 250, 14, m / top)
    local t = m >= 1 and fmt(m) or '-'
    gg:text(W - 16 - kit.width(F('small'), t), y, t, { font = F('small') })
    if d.titles[n] then gg:text(92, y + 22, E.fit(table.concat(d.titles[n], ', '), 'small', W - 108), { font = F('small') }) end
    y = y + 52
  end
  return y
end

-- bars across the width; labels(i) the text under bar i, or nil
local function draw_bars(gg, y, vals, goal, labels)
  local n = #vals
  local top = math.max(goal or 1, 1)
  for _, v in ipairs(vals) do top = math.max(top, v) end
  local bh, cw = 130, (W - 32) / n
  if goal then
    local gy = y + bh - math.floor(bh * goal / top)
    for x = 16, W - 20, 8 do gg:line(x, gy, x + 3, gy) end
  end
  for i, v in ipairs(vals) do
    local x = 16 + math.floor((i - 1) * cw)
    local h = math.floor(bh * v / top)
    if h > 0 then gg:rect(x + 1, y + bh - h, math.max(1, math.floor(cw) - 2), h, { fill = true }) end
    local l = labels(i)
    if l then gg:text(x + (math.floor(cw) - kit.width(F('small'), l)) // 2, y + bh + 4, l, { font = F('small') }) end
  end
  gg:line(16, y + bh, W - 16, y + bh)
  return y + bh + 30
end

local function summary_lines()
  local d = data
  local t = { 'Total ' .. fmt(d.total) .. '  ·  ' .. d.read_days .. ' of ' .. d.days .. ' days' }
  if d.read_days > 0 then t[#t + 1] = 'Avg ' .. fmt(d.total / d.read_days) .. ' a reading day' end
  if st.mode == 'year' then
    local best, bm = 0, nil
    for m = 1, 12 do
      local a = from_civil(d.year, m, 1)
      local s = 0
      for n = a, a + month_len(d.year, m) - 1 do s = s + (d.mins[n] or 0) end
      if s > best then best, bm = s, m end
    end
    if bm then t[#t + 1] = 'Best: ' .. MONTHS[bm] .. ', ' .. fmt(best) end
    t[#t + 1] = (d.finished or 0) .. ' finished in ' .. d.year
  elseif d.best_day then
    local _, bm, bd = civil(d.best_day)
    t[#t + 1] = 'Best: ' .. (st.mode == 'week' and (DAYS[weekday(d.best_day)] .. ' ' .. bd) or (bd .. ' ' .. MON[bm])) .. ', ' .. fmt(d.best)
  end
  local k = st.mode == 'week' and 1 or 3
  for i = 1, math.min(k, #d.top) do
    t[#t + 1] = (i == 1 and 'Most read: ' or '   ') .. d.top[i].title .. ' ' .. fmt(d.top[i].mins)
  end
  return t
end

local function alltime_lines()
  local s = data.sum
  if type(s) ~= 'table' then return {} end
  local t = { 'All time ' .. fmt((tonumber(s.total_sec) or 0) / 60) .. '  ·  ' .. (tonumber(s.days_read) or 0) .. ' days read' }
  t[#t + 1] = 'Streak ' .. (tonumber(s.streak_days) or 0) .. ' days (best ' .. (tonumber(s.best_streak_days) or 0) .. ')'
  local l = (tonumber(s.books_finished) or 0) .. ' finished of ' .. (tonumber(s.books_read) or 0) .. ' books'
  local fd = day_of(s.first_date)
  if fd then local y, m, d = civil(fd); l = l .. '  ·  since ' .. d .. ' ' .. MON[m] .. ' ' .. y end
  t[#t + 1] = l
  return t
end

function S.draw(gg)
  local function button(x, y, w, h, label, fn, thick)
    kit.button(gg, x, y, w, h, label, { font = 'small', line_width = thick and 3 or 1 })
    E.hit(x, y, w, h, fn)
  end
  button(8, 8, 100, 40, 'Back', E.close)
  gg:text(124, 14, 'Reading stats', { font = F('large') })
  local tw = (W - 32) // 3
  for i, m in ipairs({ { 'week', 'Week' }, { 'month', 'Month' }, { 'year', 'Year' } }) do
    button(16 + (i - 1) * tw, 58, tw - 8, 40, m[2], function() st.mode, st.offset = m[1], 0; load() end, st.mode == m[1])
  end
  if not data then return end
  button(16, 106, 64, 40, '<', function() st.offset = st.offset - 1; load() end)
  if st.offset < 0 then button(W - 80, 106, 64, 40, '>', function() st.offset = st.offset + 1; load() end) end
  gg:text((W - kit.width(F('medium'), data.label)) // 2, 114, data.label, { font = F('medium') })
  gg:line(0, 154, W, 154)
  local y = 164
  if st.mode == 'week' then
    y = draw_week(gg, y)
  elseif st.mode == 'month' then
    local vals = {}
    for n = data.a, data.b do vals[#vals + 1] = data.mins[n] or 0 end
    y = draw_bars(gg, y, vals, E.goal(), function(i) return (i == 1 or i % 5 == 0) and tostring(i) or nil end)
  else
    local vals = {}
    for m = 1, 12 do
      local a = from_civil(data.year, m, 1)
      local s = 0
      for n = a, a + month_len(data.year, m) - 1 do s = s + (data.mins[n] or 0) end
      vals[m] = s
    end
    y = draw_bars(gg, y, vals, nil, function(i) return MONTHS[i]:sub(1, 1) end)
  end
  gg:line(0, y, W, y)
  y = y + 8
  for _, l in ipairs(summary_lines()) do gg:text(16, y, E.fit(l, 'small', W - 32), { font = F('small') }); y = y + 24 end
  local lines = alltime_lines()
  local ay = math.max(y + 8, H - 12 - 24 * #lines)
  gg:line(0, ay - 8, W, ay - 8)
  for _, l in ipairs(lines) do
    if ay < H - 20 then gg:text(16, ay, E.fit(l, 'small', W - 32), { font = F('small') }) end
    ay = ay + 24
  end
end

-- the page keys: the period before / after
function S.step(dir)
  if dir < 0 or st.offset < 0 then st.offset = st.offset + dir; load() end
end

return S
