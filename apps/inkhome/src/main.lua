-- Reading Home for XTOS Licorice (API 2.34, manifest "home": true; uses tools/gamekit): a home
-- screen about reading. The book being read (cover, progress, one tap to go on), today's reading
-- against a daily goal with the streak, the next recent books, a highlight of the day from
-- Public/MyClippings.txt, up to four pinned apps, and the system pages (shelf, files, apps,
-- settings, the function list).
--
-- As the home screen it opens very often (boot, waking, back from every page) and its session ends
-- whenever it leaves: on_load reads only small things (the reader's lists, settings.txt; the
-- clippings file once a day, its pick kept in hl.txt), and each section is drawn on its own so one
-- failing never costs the frame (two crashes before the first frame make the host switch the home
-- page back). Runtime images: at most 8 a session (the current cover, 3 recent covers, 4 icons).

local ST = require('stats')            -- the stats page (src/stats.lua)
local W, H = kit.W, kit.H
local GOALS = { 15, 30, 45, 60, 90 }
local YEAR_GOALS = { 6, 12, 24, 36, 52, 100 }
-- the sections between the top and the bar, in the order the user sets (Options > Sections)
local ORDER = { 'book', 'today', 'fromapps', 'week', 'recent', 'hl', 'apps' }
local NAMES = { book = 'Continue reading', today = 'Today', fromapps = 'From your apps', week = 'This week', recent = 'Recent books',
                hl = 'Highlight', apps = 'Pinned apps' }
local MAX_PINS, RECENT = 4, 3
local BAR_H = 56

local cfg = { goal = 30, year_goal = 24, pins = {}, names = {}, hide = {}, order = {} }
local screen = 'home'                 -- home | options | pick | stats
local book, recent, sum, hl, apps = nil, {}, nil, nil, {}
local fromapps = {}                    -- 'From your apps': { id, text } (apps_today.txt between sessions)
local recap_line = nil                 -- 'Since last time: ...' (recap.txt), for today's book
local week, year = nil, nil            -- the last 7 days { { date, sec } }; { y, done, doy } this year
local img = { cur = nil, recent = {}, apps = {} }
local hits = {}                       -- the tappable places of the frame drawn: { x, y, w, h, fn }
local pick_page = 1
local picks = nil                     -- the app list while picking (read once)
local dirty = false                   -- pins or sections changed: reload when back on the home screen
local status, ERR = '', nil

------------------------------------------------------------------ helpers

local function F(n) return kit.font(n) end

-- timing (the reader closed a frame that ran past its 1.5 s): each part of a frame or of a load is
-- timed, and one that took more than SLOW_MS in all leaves its parts in perf.txt (the app's folder
-- on the card) to read afterwards
local SLOW_MS = 400
local perf = nil
local function ms() return kit.now_ms() or 0 end
local function perf_start(what) perf = { what = what, t0 = ms(), parts = {} } end
local function perf_mark(name, t) if perf then perf.parts[#perf.parts + 1] = name .. ' ' .. (ms() - t) end end
local function perf_end()
  if not perf then return end
  local total = ms() - perf.t0
  if total > SLOW_MS then
    local when = ''
    pcall(function() local n = ctx.clock:now(); when = string.format('%02d:%02d', n.hour or 0, n.minute or 0) end)
    -- added to the end, the last 40 lines kept
    local text = (kit.read('perf.txt') or '') .. perf.what .. ' at ' .. when .. ': total ' .. total .. ' ms\n' .. table.concat(perf.parts, '\n') .. '\n'
    local lines = {}
    for l in text:gmatch('[^\n]+') do lines[#lines + 1] = l end
    kit.write('perf.txt', table.concat(lines, '\n', math.max(1, #lines - 39)) .. '\n')
  end
  perf = nil
end
local function timed(name, fn, ...) local t = ms(); local r = { pcall(fn, ...) }; perf_mark(name, t); return table.unpack(r) end
local function short(s, n) return kit.short(tostring(s or ''), n) end
local function fit(s, fname, maxw)
  s = tostring(s or '')
  local f = F(fname)
  if kit.width(f, s) <= maxw then return s end
  while #s > 1 and kit.width(f, s .. '~') > maxw do s = kit.drop_last(s) end
  return s .. '~'
end
local function try(fn, ...) local ok, a, b = pcall(fn, ...); if ok then return a, b end end
local function hit(x, y, w, h, fn) hits[#hits + 1] = { x, y, w, h, fn } end
local function open(what, o) local ok, e = pcall(function() return ctx.system:open(what, o) end); if not ok then status = short(e, 40) end end
local home_now, batt = nil, nil          -- read once per opening
local function is_home()
  if home_now == nil then home_now = try(function() return ctx.system:is_home() end) == true end
  return home_now
end

-- pins as "id:Name" (the name kept, so the home screen needs no app list to show it)
local function pins_out()
  local t = {}
  for _, id in ipairs(cfg.pins) do t[#t + 1] = id .. ':' .. tostring(cfg.names[id] or id):gsub('[,:\n]', ' ') end
  return t
end
local function save_cfg()
  local hide = {}
  for k in pairs(cfg.hide) do hide[#hide + 1] = k end
  table.sort(hide)
  kit.write('settings.txt', 'goal=' .. cfg.goal .. '\nyear=' .. cfg.year_goal .. '\npins=' .. table.concat(pins_out(), ',') .. '\nhide=' .. table.concat(hide, ',') .. '\norder=' .. table.concat(cfg.order, ','))
end
local function load_cfg()
  local t = kit.kv(kit.read('settings.txt') or '')
  cfg.goal = tonumber(t.goal) or 30
  cfg.year_goal = tonumber(t.year) or 24
  cfg.pins, cfg.hide = {}, {}
  cfg.names = {}
  for item in (t.pins or ''):gmatch('[^,]+') do
    local id, name = item:match('^([^:]+):?(.*)$')
    if id and #cfg.pins < MAX_PINS then
      cfg.pins[#cfg.pins + 1] = id; cfg.names[id] = name ~= '' and name or id
      if name == '' then cfg.unnamed = true end      -- settings of 1.0 kept the ids only
    end
  end
  for k in (t.hide or ''):gmatch('[^,]+') do cfg.hide[k] = true end
  -- the order: known names as saved, then any missing in their default place
  cfg.order = {}
  local seen = {}
  for k in (t.order or ''):gmatch('[^,]+') do if NAMES[k] and not seen[k] then seen[k] = true; cfg.order[#cfg.order + 1] = k end end
  for i, k in ipairs(ORDER) do
    if not seen[k] then
      local at = #cfg.order + 1
      for j, o in ipairs(cfg.order) do if o == ORDER[i - 1] then at = j + 1 end end
      table.insert(cfg.order, at, k)
      seen[k] = true
    end
  end
end
local function shown(k) return not cfg.hide[k] end

local function local_day()
  local t = try(function() return ctx.clock:now() end)
  if type(t) == 'table' and t.valid and t.local_sec then return t.local_sec // 86400 end
  return nil
end

------------------------------------------------------------------ dates

-- days since 1970-01-01 to year, month, day (H. Hinnant's civil_from_days; 32-bit safe)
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
local function ymd(day) local y, m, d = civil(day); return string.format('%04d-%02d-%02d', y, m, d), y, m, d end

-- the last 7 days' reading, and the books finished this year (their last reading day in it)
local function load_stats()
  local day = local_day()
  if not day then return end
  local from, to = ymd(day - 6), ymd(day)
  week = try(function() return ctx.reader:days(from, to) end)
  local _, y, m, d = ymd(day)
  local doy = 0
  for mm = 1, m - 1 do doy = doy + ({ 31, (y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)) and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 })[mm] end
  -- all_books() reads every book's record: once a day, kept in year.txt
  local cd, cn = (kit.read('year.txt') or ''):match('^(%-?%d+)\t(%d+)')
  local done = tonumber(cd) == day and tonumber(cn) or nil
  if not done then
    done = 0
    for _, b in ipairs(try(function() return ctx.reader:all_books() end) or {}) do
      if b.finished and tostring(b.last_date or ''):sub(1, 4) == tostring(y) then done = done + 1 end
    end
    kit.write('year.txt', day .. '\t' .. done)
  end
  year = { y = y, done = done, doy = doy + d }
end

------------------------------------------------------------------ from your apps

-- Our apps write Public/Reading Home/<app>.txt (tools/gamekit/today.lua) when their data changes:
-- "app", "id" and "updated" lines, then a schedule this works out for today, so the counts move on
-- without the apps being opened: "due <date> <n>" (Anki, Highlight Review: by today), "task <date>
-- <text>" (Tasks: today, late; "-" undated), "event <date> <HH:MM|all-day> <text>" (Calendar: the
-- next one today, else tomorrow's first).
local FROM = { 'anki', 'tasks', 'calendar', 'hlreview' }

local function from_apps()
  local out = {}
  local pub = try(function() return ctx.files:folder('Public') end)
  local day = local_day()
  if not pub or not day then return out end
  local today, tomorrow = ymd(day), ymd(day + 1)
  local n = try(function() return ctx.clock:now() end) or {}
  local hm = string.format('%02d:%02d', n.hour or 0, n.minute or 0)
  for _, f in ipairs(FROM) do
    local text = try(function() return pub:read('Reading Home/' .. f .. '.txt', 0, 16384) end)
    if type(text) == 'string' then
      local info, rows = {}, {}
      for line in text:gmatch('[^\n]+') do
        local k, a, b = line:match('^(%a+)\t([^\t]*)\t?(.*)$')
        if k == 'app' or k == 'id' or k == 'updated' or k == 'new' then info[k] = a
        elseif k then rows[#rows + 1] = { k, a, b } end
      end
      local line
      if f == 'anki' or f == 'hlreview' then
        local c = 0
        for _, r in ipairs(rows) do if r[1] == 'due' and r[2] <= today then c = c + (tonumber(r[3]) or 0) end end
        if c > 0 then
          line = f == 'anki' and ('Anki: ' .. c .. (c == 1 and ' card due' or ' cards due')) or ('Highlight Review: ' .. c .. ' to review')
        end
      elseif f == 'tasks' then
        local td, late = 0, 0
        for _, r in ipairs(rows) do
          if r[1] == 'task' and r[2] ~= '-' then
            if r[2] == today then td = td + 1 elseif r[2] < today then late = late + 1 end
          end
        end
        local parts = {}
        if td > 0 then parts[#parts + 1] = td .. ' for today' end
        if late > 0 then parts[#parts + 1] = late .. ' late' end
        if #parts > 0 then line = 'Tasks: ' .. table.concat(parts, ', ') end
      elseif f == 'calendar' then
        local now_ev, tom_ev
        for _, r in ipairs(rows) do
          if r[1] == 'event' then
            local d, tm = r[2]:match('^(%S+) (%S+)$')
            local ev = { tm = tm, text = r[3], key = tm == 'all-day' and '00:00' or tm }
            if d == today and (tm == 'all-day' or (tm or '') >= hm) then
              if not now_ev or ev.key < now_ev.key then now_ev = ev end
            elseif d == tomorrow then
              if not tom_ev or ev.key < tom_ev.key then tom_ev = ev end
            end
          end
        end
        if now_ev then line = 'Calendar: ' .. (now_ev.tm == 'all-day' and 'today, ' or (now_ev.tm .. ' ')) .. now_ev.text
        elseif tom_ev then line = 'Calendar: tomorrow' .. (tom_ev.tm == 'all-day' and ', ' or (' ' .. tom_ev.tm .. ' ')) .. tom_ev.text end
      end
      if line then out[#out + 1] = { id = info.id ~= '' and info.id or f, text = line } end
    end
  end
  return out
end

local function fromapps_text(list)
  local t = {}
  for _, a in ipairs(list) do t[#t + 1] = a.id .. '\t' .. a.text end
  return table.concat(t, '\n')
end
local function load_fromapps_cache()
  fromapps = {}
  for line in (kit.read('apps_today.txt') or ''):gmatch('[^\n]+') do
    local id, text = line:match('^([^\t]*)\t(.*)$')
    if id then fromapps[#fromapps + 1] = { id = id, text = text } end
  end
end
-- after the first frame: the files read again, kept when they say something new
local function refresh_fromapps()
  local fresh = from_apps()
  local txt = fromapps_text(fresh)
  if txt ~= fromapps_text(fromapps) then fromapps = fresh; kit.write('apps_today.txt', txt) end
end

------------------------------------------------------------------ since last time

-- last.txt keeps the book, its page and percent, the day and today's minutes as last seen; a load
-- that finds more read keeps "Since last time: +24 min, 31 pages" in recap.txt for that book and day
local function update_recap()
  local day = local_day() or 0
  local today_min = sum and math.floor((tonumber(sum.today_sec) or 0) / 60) or 0
  local prev = kit.read('last.txt') or ''
  if book then
    local pid, ppage, ppct, pday, pmin = prev:match('^([^\t]*)\t(%-?%d+)\t(%d+)\t(%-?%d+)\t(%d+)$')
    if pid == book.id then
      local dmin = (tonumber(pday) == day) and (today_min - tonumber(pmin)) or today_min
      local page, pp = tonumber(book.page) or -1, tonumber(ppage)
      local dpages = (page >= 0 and pp >= 0) and (page - pp) or nil
      local dpct = (tonumber(book.percent) or 0) - tonumber(ppct)
      if dmin > 0 or (dpages and dpages > 0) or dpct > 0 then
        local parts = {}
        if dmin > 0 then parts[#parts + 1] = '+' .. dmin .. ' min' end
        if dpages and dpages > 0 then parts[#parts + 1] = dpages .. (dpages == 1 and ' page' or ' pages')
        elseif dpct > 0 then parts[#parts + 1] = '+' .. dpct .. '%' end
        kit.write('recap.txt', day .. '\t' .. book.id .. '\tSince last time: ' .. table.concat(parts, ', '))
      end
    end
    local cur = table.concat({ book.id, tonumber(book.page) or -1, tonumber(book.percent) or 0, day, today_min }, '\t')
    if cur ~= prev then kit.write('last.txt', cur) end
  end
  local rd, rid, rtext = (kit.read('recap.txt') or ''):match('^(%-?%d+)\t([^\t]*)\t(.*)$')
  recap_line = (book and tonumber(rd) == day and rid == book.id) and rtext or nil
end

------------------------------------------------------------------ the highlight of the day

-- Public/MyClippings.txt can be large: a day picks a place in it (the same all day) and one
-- whole highlight after that place is read from 16 KB there; kept in hl.txt with the day.
local SEP = '==========\n'
-- Highlight Review's id of a highlight (its clip.lua C.id): the head line and the text as in the
-- file, two 16-bit sums (32-bit safe); passed when it is opened, so it shows that highlight
local function clip_id(head, text)
  local a, b = 1, 0
  local s = head .. '\n' .. text
  for i = 1, #s do
    local c = s:byte(i)
    a = (a * 31 + c) % 65521
    b = (b * 37 + c + a) % 65519
  end
  return string.format('%04x%04x', a, b)
end

local function parse_one(s)
  local head, meta, body = s:gsub('\r', ''):match('^\n*([^\n]*)\n([^\n]*)\n\n?(.-)\n*$')
  if not (meta and meta:match('^%- Your Highlight')) then return nil end
  local id = clip_id(head, body)
  body = body:gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
  if body == '' then return nil end
  return { title = head, text = body, id = id }
end
local function pick_highlight(day, n)
  local pub = try(function() return ctx.files:folder('Public') end)
  if not pub then return nil end
  local size = try(function() return pub:size('MyClippings.txt') end)
  size = tonumber(size)
  if not size or size < 20 then return nil end
  local function from(off)
    local s = try(function() return pub:read('MyClippings.txt', off, 16384) end)
    if type(s) ~= 'string' then return nil end
    local pos = 1
    if off > 0 then local _, e = s:find(SEP, 1, true); if not e then return nil end; pos = e + 1 end
    while true do
      local a, e = s:find(SEP, pos, true)
      if not a then return nil end
      local h = parse_one(s:sub(pos, a - 1))
      if h then return h end
      pos = e + 1
    end
  end
  local off = ((day or 0) * 7919 + (n or 0) * 104729) % size
  return from(off) or from(0)
end
-- a new one each day, and each time the reader wakes or starts (the home screen opened by the
-- host with reason wake / boot); back from an app or a page keeps the one shown
local function load_highlight()
  local day = local_day() or 0
  local L = ctx.launch
  local woke = type(L) == 'table' and L.source == 'home' and (L.reason == 'wake' or L.reason == 'boot')
  local n = tonumber(kit.read('hl_n.txt') or '') or 0
  if woke then n = n + 1; kit.write('hl_n.txt', tostring(n)) end
  local d, title, text = (kit.read('hl.txt') or ''):match('^(%-?%d+)\t([^\t]*)\t(.*)$')
  if tonumber(d) == day and not woke then
    hl = text ~= '' and { title = title, text = text, id = kit.read('hl_id.txt') } or nil
    return
  end
  hl = pick_highlight(day, n)
  kit.write('hl.txt', day .. '\t' .. (hl and (hl.title:gsub('\t', ' ') .. '\t' .. hl.text:gsub('[\t\n]', ' ')) or '\t'))
  kit.write('hl_id.txt', hl and hl.id or '')
end

------------------------------------------------------------------ loading

-- our apps' icons ship in this package (data/icons.txt, made by bundle.py: "id \t name \t base64
-- PNG"): decoded here in a few ms, while the host's ctx.apps:icon took about 230 ms an icon. A store
-- copy ("u-...") is found by its name.
local icon_rows = nil
local function packaged_icon(a)
  if icon_rows == nil then
    icon_rows = {}
    local text = try(function() return ctx.package:read('icons.txt') end)
    for line in (type(text) == 'string' and text or ''):gmatch('[^\n]+') do
      local id, name, b = line:match('^([^\t]*)\t([^\t]*)\t(.*)$')
      if id then icon_rows[id] = b; icon_rows['n:' .. name] = b end
    end
  end
  local b = icon_rows[a.id] or icon_rows['n:' .. tostring(a.name or '')]
  if not b then return nil end
  local png = try(function() return ctx.base64:decode(b) end)
  return png and try(function() return ctx.image:decode(png) end) or nil
end

-- each picture timed on its own (perf.txt): which covers or icons are slow
local function load_cover()
  if book then timed('cover ' .. short(book.title, 16), function() img.cur = try(function() return ctx.reader:cover(book.id) end) end) end
end
local function load_rest()
  img.recent = {}
  if shown('recent') then
    for i, b in ipairs(recent) do
      -- the shelf's cover (about 640 ms on the reader); the book's own cover at 80 px took 2-2.6 s
      timed('cover ' .. short(b.title, 16), function() img.recent[i] = try(function() return ctx.reader:cover(b.id) end) or false end)
    end
  end
  img.apps = {}
  if shown('apps') then
    for i, a in ipairs(apps) do
      timed('icon ' .. short(a.name, 16), function() img.apps[i] = packaged_icon(a) or try(function() return ctx.apps:icon(a.id) end) or false end)
    end
  end
end
local function release_all()
  local function rel(m) if m then pcall(function() m:release() end) end end
  rel(img.cur)
  for _, m in pairs(img.recent) do rel(m) end
  for _, m in pairs(img.apps) do rel(m) end
  img = { cur = nil, recent = {}, apps = {} }
end

local function load_apps()
  apps = {}
  for _, id in ipairs(cfg.pins) do apps[#apps + 1] = { id = id, name = cfg.names[id] or id } end
end

local function load_all()
  local own = perf == nil
  if own then perf_start('load') end
  timed('books', function()
    book = try(function() return ctx.reader:current() end)
    recent = {}
    for _, b in ipairs(try(function() return ctx.reader:books() end) or {}) do
      if (not book or b.id ~= book.id) and #recent < RECENT then recent[#recent + 1] = b end
    end
  end)
  timed('summary', function() sum = try(function() return ctx.reader:summary() end) end)
  if shown('today') or shown('week') then timed('stats', load_stats) end
  timed('recap', update_recap)
  if shown('fromapps') then timed('fromapps cache', load_fromapps_cache) end
  if shown('hl') then timed('highlight', load_highlight) end
  timed('apps', load_apps)
  if own then perf_end() end
  -- the covers and icons are the slow part (about 1.4 s on the reader): after the first frame, in
  -- a timer callback of their own (its time extended); a host without timers loads them now
  local function pictures()
    pcall(function() ctx.budget:extend() end)
    perf_start('pictures 1')
    if cfg.unnamed then                            -- names for pins kept without them, once
      timed('names', function()
        for _, a in ipairs(try(function() return ctx.apps:list() end) or {}) do if cfg.names[a.id] then cfg.names[a.id] = a.name or a.id end end
        cfg.unnamed = nil; save_cfg(); load_apps()
      end)
    end
    load_cover()
    if shown('fromapps') then timed('fromapps', refresh_fromapps) end
    perf_end()
    kit.refresh()
    -- then the recent covers and the icons, in one more callback (the book's cover shows first)
    local function rest()
      pcall(function() ctx.budget:extend() end)
      perf_start('pictures 2')
      load_rest()
      perf_end()
      kit.refresh()
    end
    local ok2, t2 = pcall(function() return ctx:after(1, rest) end)
    if not (ok2 and t2) then rest() end
  end
  local ok, t = pcall(function() return ctx:after(1, pictures) end)
  if not (ok and t) then pictures() end
end

------------------------------------------------------------------ drawing the home screen

local DAYS = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }
local MONTHS = { 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' }

-- img inside the box, its shape kept; a frame with a letter when there is none
local function picture(gg, m, x, y, w, h, letter)
  if m then
    local iw, ih = tonumber(m.width) or w, tonumber(m.height) or h
    local s = math.min(w / iw, h / ih)
    local dw, dh = math.max(1, math.floor(iw * s)), math.max(1, math.floor(ih * s))
    gg:image(m, x + (w - dw) // 2, y + (h - dh) // 2, { w = dw, h = dh })
  else
    gg:rect(x, y, w, h, { line_width = 2 })
    local l = tostring(letter or '?'):match('[%z\1-\127\194-\244][\128-\191]*') or '?'
    local f = F('large')
    gg:text(x + (w - kit.width(f, l)) // 2, y + (h - kit.line_h('large')) // 2, l, { font = f })
  end
end

-- a light dotted fill where the host has patterns (a midtone without a gray frame), else nothing
local function dots(gg, x, y, w, h, density)
  if w > 0 and h > 0 and gg.pattern then pcall(function() gg:pattern(x, y, w, h, { kind = 'dot', density = density or 20 }) end) end
end
local function bar(gg, x, y, w, h, frac)
  gg:rect(x, y, w, h, { line_width = 1, radius = h // 2 })
  dots(gg, x + 2, y + 2, w - 4, h - 4, 15)
  local fw = math.floor((w - 4) * math.max(0, math.min(1, frac)))
  if fw > 0 then gg:rect(x + 2, y + 2, fw, h - 4, { fill = true, radius = (h - 4) // 2 }) end
end

local function draw_header(gg, y)
  local t = try(function() return ctx.clock:now() end)
  local time, date = '', ''
  if type(t) == 'table' and t.valid then
    time = string.format('%02d:%02d', t.hour or 0, t.minute or 0)
    date = (DAYS[(t.weekday or 0) + 1] or '') .. ' ' .. (t.day or '') .. ' ' .. (MONTHS[t.month or 1] or '')
  end
  if batt == nil then batt = try(function() return ctx.device:battery() end) or false end
  local b = batt
  local pct = type(b) == 'table' and tonumber(b.percent) and b.percent >= 0 and (b.percent .. '%' .. (b.charging and '+' or '')) or ''
  gg:text(16, y + 4, time, { font = F('large') })
  gg:text(16 + kit.width(F('large'), time) + 14, y + 12, date .. (pct ~= '' and ('  ·  ' .. pct) or ''), { font = F('small') })
  kit.button(gg, W - 128, y + 4, 116, 40, 'Options', { font = 'small', line_width = 1 })
  hit(W - 128, y + 4, 116, 40, function() screen = 'options' end)
  y = y + 52
  if not is_home() then
    kit.button(gg, 16, y, W - 32, 40, 'Set as home screen', { font = 'medium' })
    hit(16, y, W - 32, 40, function()
      local ok, e = pcall(function() return ctx.system:set_home(function(c, done) if done then home_now = true end; kit.refresh() end) end)
      if not ok then status = short(e, 40) end
    end)
    y = y + 48
  end
  return y
end

local WEEKDAYS = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }

-- the minutes left at the pace so far, or nil
local function minutes_left()
  local pct, spent = tonumber(book.percent) or 0, tonumber(book.read_sec) or 0
  if pct >= 1 and pct < 100 and spent > 0 then return (spent * (100 - pct) // pct) // 60 end
end
-- "done by Thursday" / "done in about 10 days" at this week's daily average
local function forecast(left)
  if type(week) ~= 'table' or #week == 0 or not left then return nil end
  local total = 0
  for _, d in ipairs(week) do total = total + (tonumber(d.sec) or 0) // 60 end
  local avg = total // #week
  if avg < 1 then return nil end
  local days = (left + avg - 1) // avg
  local today = local_day()
  if days <= 1 then return 'done by tomorrow' end
  if days <= 6 and today then return 'done by ' .. WEEKDAYS[(today + days + 4) % 7 + 1] end
  return 'done in about ' .. days .. ' days'
end

local function draw_book(gg, y)
  y = y + 6
  if not book then
    gg:text(16, y + 20, 'Open a book from the shelf.', { font = F('medium') })
    return y + 72
  end
  local cw, ch = 110, 165
  local card_h = ch + 24
  gg:rect(8, y, W - 16, card_h, { line_width = 2, radius = 12 })
  local cy = y + 12
  if img.cur then
    local m = img.cur
    local iw, ih = tonumber(m.width) or cw, tonumber(m.height) or ch
    local sc = math.min(cw / iw, ch / ih)
    local dw, dh = math.max(1, math.floor(iw * sc)), math.max(1, math.floor(ih * sc))
    gg:image(m, 20 + (cw - dw) // 2, cy + (ch - dh) // 2, { w = dw, h = dh, radius = 6 })
  else
    picture(gg, nil, 20, cy, cw, ch, book.title)
  end
  local x = 20 + cw + 16
  local tw = W - x - 20
  gg:text(x, cy, 'Continue reading', { font = F('small') })
  local ty = cy + 22
  local lines = kit.wrap(book.title or '', 'medium', tw - 2)
  for i = 1, math.min(2, #lines) do
    local l = (i == 2 and #lines > 2) and fit(lines[i] .. '...', 'medium', tw - 2) or lines[i]
    gg:text(x, ty, l, { font = F('medium'), bold = true }); ty = ty + kit.line_h('medium') + 2
  end
  -- the author when the title takes one line (two lines reach the progress bar)
  if #lines == 1 and (book.author or '') ~= '' then gg:text(x, ty + 2, fit(book.author, 'small', tw), { font = F('small') }) end
  local pct = tonumber(book.percent) or 0
  local by = cy + ch - 84
  bar(gg, x, by + 4, tw - 64, 14, pct / 100)
  local ps = pct .. '%'
  gg:text(x + tw - kit.width(F('medium'), ps), by, ps, { font = F('medium'), bold = true })
  if book.page and book.total_pages then gg:text(x, cy + ch - 62, 'page ' .. book.page .. ' / ' .. book.total_pages, { font = F('small') }) end
  local left = minutes_left()
  if left then
    local ls = left >= 60 and ((left // 60) .. ' h ' .. (left % 60) .. ' min') or (math.max(1, left) .. ' min')
    gg:text(x, cy + ch - 40, fit('about ' .. ls .. ' left' .. (pct < 5 and ' (rough)' or ''), 'small', tw), { font = F('small') })
    local fc = forecast(left)
    if fc then gg:text(x, cy + ch - 18, fit(fc, 'small', tw), { font = F('small') }) end
  end
  local id = book.id
  hit(8, y, W - 16, card_h, function() open('book', { id = id }) end)
  y = y + card_h + 6
  if recap_line then
    gg:text(16, y, fit(recap_line, 'small', W - 32), { font = F('small') })
    y = y + 26
  end
  return y
end

local function draw_today(gg, y)
  if not sum then return y end
  gg:line(0, y, W, y)
  y = y + 10
  local mins = math.floor((tonumber(sum.today_sec) or 0) / 60)
  gg:text(16, y, 'Today ' .. mins .. ' / ' .. cfg.goal .. ' min', { font = F('medium'), bold = true })
  -- the goal as a ring: a dotted circle, the part done drawn thick from the top, clockwise
  local cx, cyy, r = W - 52, y + 34, 30
  local frac = math.max(0, math.min(1, mins / cfg.goal))
  gg:circle(cx, cyy, r, { line_width = 1 })
  if frac >= 1 then gg:circle(cx, cyy, r, { line_width = 7 })
  elseif frac > 0 then gg:arc(cx, cyy, r, -90, -90 + math.max(4, math.floor(360 * frac)), { line_width = 7 }) end
  local pc = math.floor(frac * 100) .. '%'
  gg:text(cx - kit.width(F('small'), pc) // 2, cyy - kit.line_h('small') // 2, pc, { font = F('small') })
  local t = {}
  if (tonumber(sum.streak_days) or 0) > 0 then t[#t + 1] = sum.streak_days .. '-day streak' end
  t[#t + 1] = (tonumber(sum.books_finished) or 0) .. ' books finished'
  gg:text(16, y + 34, table.concat(t, '  ·  '), { font = F('small') })
  if year then
    local expect = cfg.year_goal * year.doy // 366
    local pace = year.done >= cfg.year_goal and 'goal reached' or year.done >= expect and 'on pace'
      or ((expect - year.done) .. ' behind pace')
    gg:text(16, y + 56, year.y .. ': ' .. year.done .. ' / ' .. cfg.year_goal .. ' books  ·  ' .. pace, { font = F('small') })
    return y + 82
  end
  return y + 66
end

-- the last 7 days as bars, the daily goal as a dotted line, the week's total
local LETTERS = { 'S', 'M', 'T', 'W', 'T', 'F', 'S' }
local open_stats
local function draw_fromapps(gg, y)
  if #fromapps == 0 then return y end
  gg:line(0, y, W, y)
  y = y + 8
  for _, a in ipairs(fromapps) do
    gg:text(16, y, fit(a.text, 'medium', W - 32), { font = F('medium') })
    local id = a.id
    hit(0, y - 3, W, 30, function() open('app', { id = id }) end)
    y = y + 30
  end
  return y + 4
end

local function draw_week(gg, y)
  if type(week) ~= 'table' or #week == 0 then return y end
  gg:line(0, y, W, y)
  local top0 = y
  y = y + 8
  local total, top = 0, cfg.goal
  for _, d in ipairs(week) do
    local m = (tonumber(d.sec) or 0) // 60
    total = total + m
    if m > top then top = m end
  end
  gg:text(16, y, 'This week  ' .. (total // 60) .. ' h ' .. (total % 60) .. ' min', { font = F('small') })
  local bh, by = 32, y + 24
  local n = #week
  local cw = (W - 32) // n
  local gy = by + bh - (bh * cfg.goal) // top
  for x = 16, W - 20, 8 do gg:line(x, gy, x + 3, gy) end
  local day = local_day()
  for i, d in ipairs(week) do
    local m = (tonumber(d.sec) or 0) // 60
    local h = (bh * m) // top
    local x = 16 + (i - 1) * cw + 6
    if h > 0 then
      if m >= cfg.goal or not gg.pattern then gg:rect(x, by + bh - h, cw - 12, h, { fill = true })
      else gg:rect(x, by + bh - h, cw - 12, h, { line_width = 1 }); dots(gg, x + 1, by + bh - h + 1, cw - 14, h - 2, 45) end
    end
    gg:line(x - 2, by + bh, x + cw - 10, by + bh)
    local wd = day and (day - (n - i) + 4) % 7 or (i - 1)
    local l = LETTERS[wd + 1]
    gg:text(x + (cw - 12 - kit.width(F('small'), l)) // 2, by + bh + 4, l, { font = F('small') })
  end
  hit(0, top0 + 2, W, by + bh + 24 - top0, open_stats)        -- a tap: the stats page
  return by + bh + 26
end

local function draw_recent(gg, y)
  if #recent == 0 then return y end
  gg:line(0, y, W, y)
  y = y + 10
  local cw, ch = 72, 108
  local gap = (W - 32 - RECENT * cw) // (RECENT - 1)
  for i, b in ipairs(recent) do
    local x = 16 + (i - 1) * (cw + gap)
    picture(gg, img.recent[i] or nil, x, y, cw, ch, b.title)
    gg:text(x, y + ch + 2, fit(b.title, 'small', cw + gap - 8), { font = F('small') })
    local id = b.id
    hit(x, y, cw + gap - 8, ch + 28, function() open('book', { id = id }) end)
  end
  return y + ch + 28
end

-- Highlight Review (sideloaded "hlreview", or a store copy "u-..." found by its name), opened from
-- the highlight; the list is read only on the tap
local function open_review()
  for _, a in ipairs(try(function() return ctx.apps:list() end) or {}) do
    if (a.id == 'hlreview' or a.name == 'Highlight Review') and not a.outdated then
      -- with the highlight shown: Highlight Review opens on its page (1.1.0 on; older ones ignore it)
      local o = { id = a.id }
      if hl and (hl.id or '') ~= '' then o.open = { page = 'highlight', id = hl.id } end
      open('app', o)
      return
    end
  end
  status = 'Highlight Review is not installed'
end

local function draw_hl(gg, y, ymax)
  if not hl then return y end
  gg:line(0, y, W, y)
  local top = y
  y = y + 10
  local lines = kit.wrap('"' .. hl.text .. '"', 'small', W - 32)
  local room = math.max(1, (ymax - y - 26) // (kit.line_h('small') + 2))
  for i = 1, math.min(room, #lines) do
    local l = lines[i]
    if i == room and #lines > room then l = fit(l .. ' ...', 'small', W - 32) end
    gg:text(16, y, l, { font = F('small') }); y = y + kit.line_h('small') + 2
  end
  gg:text(16, y + 2, fit('- ' .. hl.title, 'small', W - 32), { font = F('small') })
  hit(0, top + 2, W, y + 30 - top, open_review)
  return y + 34
end

local function draw_apps(gg, y)
  if #apps == 0 then return y end
  gg:line(0, y, W, y)
  y = y + 8
  local tw = (W - 32) // MAX_PINS
  for i, a in ipairs(apps) do
    local x = 16 + (i - 1) * tw
    picture(gg, img.apps[i] or nil, x + (tw - 48) // 2, y, 48, 48, a.name)
    local name = fit(a.name, 'small', tw - 6)
    gg:text(x + (tw - kit.width(F('small'), name)) // 2, y + 52, name, { font = F('small') })
    local id = a.id
    hit(x, y, tw, 78, function() open('app', { id = id }) end)
  end
  return y + 84
end

local SYS = { { 'Shelf', 'shelf' }, { 'Files', 'files' }, { 'Apps', 'apps' }, { 'Settings', 'settings' }, { 'More', 'menu' } }
local function draw_bar(gg)
  local y = H - BAR_H
  gg:line(0, y - 4, W, y - 4)
  local bw = (W - 8) // #SYS
  for i, s in ipairs(SYS) do
    local x = 4 + (i - 1) * bw
    local f = F('small')
    gg:text(x + (bw - kit.width(f, s[1])) // 2, y + (BAR_H - kit.line_h('small')) // 2, s[1], { font = f })
    if i > 1 then gg:line(x, y + 14, x, y + BAR_H - 14) end
    local what = s[2]
    hit(x, y, bw, BAR_H, function() open(what) end)
  end
end

open_stats = function()
  ST.open({ hit = hit, fit = fit, goal = function() return cfg.goal end, day = local_day,
            close = function() screen = 'home' end })
  screen = 'stats'
end

-- each section's height as its draw function makes it (0: nothing to show); the highlight's is its
-- least (one line), it takes what is left over
local function height(k)
  if k == 'book' then return book and (6 + 189 + 6 + (recap_line and 26 or 0)) or 78
  elseif k == 'today' then return sum and (year and 92 or 76) or 0
  elseif k == 'week' then return (type(week) == 'table' and #week > 0) and 90 or 0
  elseif k == 'recent' then return #recent > 0 and 146 or 0
  elseif k == 'fromapps' then return #fromapps > 0 and (12 + 30 * #fromapps) or 0
  elseif k == 'hl' then return hl and 70 or 0
  elseif k == 'apps' then return #apps > 0 and 92 or 0 end
  return 0
end
local DRAW = { book = draw_book, today = draw_today, fromapps = draw_fromapps, week = draw_week, recent = draw_recent, hl = draw_hl, apps = draw_apps }

local function draw_home(gg)
  local y = 8
  local bottom = H - BAR_H - 8
  local function section(name, fn, ...) local ok, ny = timed(name, fn, gg, y, ...); if ok and ny then y = ny end end
  section('header', draw_header)
  -- the sections in the user's order; one that does not fit in what is left is skipped, the
  -- lowest first. The highlight fills the room left over (at least a line), wherever it stands.
  local list, used = {}, 0
  for _, k in ipairs(cfg.order) do
    local h = (k ~= 'hl' and shown(k)) and height(k) or 0
    if h > 0 and y + used + h <= bottom then list[#list + 1] = k; used = used + h end
  end
  local extra = bottom - y - used
  local with_hl = shown('hl') and height('hl') > 0 and extra >= height('hl')
  for _, k in ipairs(cfg.order) do
    local keep = false
    for _, l in ipairs(list) do if l == k then keep = true end end
    if k == 'hl' and with_hl then section('highlight', draw_hl, y + extra)
    elseif keep then section(k, DRAW[k]) end
  end
  timed('bar', draw_bar, gg)
end

------------------------------------------------------------------ options and the app list

local function option_rows()
  local t = { { is_home() and 'Clear home screen' or 'Set as home screen', function()
                if is_home() then pcall(function() ctx.system:clear_home() end); home_now = false
                else pcall(function() ctx.system:set_home(function(c, done) if done then home_now = true end; kit.refresh() end) end) end
              end },
              { 'Daily goal: ' .. cfg.goal .. ' min', function()
                local k = 1
                for i, v in ipairs(GOALS) do if v == cfg.goal then k = i end end
                cfg.goal = GOALS[k % #GOALS + 1]; save_cfg()
              end },
              { 'Yearly goal: ' .. cfg.year_goal .. ' books', function()
                local k = 1
                for i, v in ipairs(YEAR_GOALS) do if v == cfg.year_goal then k = i end end
                cfg.year_goal = YEAR_GOALS[k % #YEAR_GOALS + 1]; save_cfg()
              end },
              { 'Pinned apps (' .. #cfg.pins .. ')', function() screen, pick_page, picks = 'pick', 1, nil end },
              { 'Sections', function() screen = 'sections' end },
              -- the sleep screen (lockscreen.lua): on / off (the host asks), and its own text
              { 'Sleep screen: ' .. (try(function() return ctx.lockscreen:is_default() end) and 'on' or 'off'), function()
                if try(function() return ctx.lockscreen:is_default() end) then pcall(function() ctx.lockscreen:clear_default() end)
                else pcall(function() ctx.lockscreen:set_default() end) end
              end },
              { 'Sleep screen text', function()
                pcall(function()
                  ctx.input:text({ title = 'Text on the sleep screen (e.g. If found, please call ...)', text = kit.read('sleeptext.txt') or '',
                                   max_bytes = 200 }, function(c, v)
                    if type(v) == 'string' then kit.write('sleeptext.txt', (v:gsub('^%s+', ''):gsub('%s+$', ''))) end
                    kit.refresh()
                  end)
                end)
              end } }
  return t
end

-- leaving a page: options and the app list go back one step; the home screen is loaded again
-- once, only when something on it changed (covers and icons are slow to read)
local function go_back()
  if screen == 'stats' then screen = 'home'
  elseif screen == 'sections' then screen = 'options'
  elseif screen == 'pick' then screen, picks = 'options', nil
  elseif screen == 'options' then
    screen = 'home'
    if dirty then dirty = false; release_all(); load_all() end
  else return false end
  return true
end

local function draw_top(gg, title)
  kit.button(gg, 8, 8, 100, 40, 'Back', { font = 'small', line_width = 1 })
  hit(8, 8, 100, 40, go_back)
  gg:text(124, 14, title, { font = F('large') })
  gg:line(0, 56, W, 56)
end

local function draw_options(gg)
  draw_top(gg, 'Options')
  for i, r in ipairs(option_rows()) do
    local y = 66 + (i - 1) * 64
    kit.button(gg, 16, y, W - 32, 54, r[1], { font = 'medium', line_width = i == 1 and 3 or 2 })
    hit(16, y, W - 32, 54, r[2])
  end
  local y = 66 + #option_rows() * 64 + 6
  for _, l in ipairs({ 'Back on the home screen opens the function list;', 'a long press of Back goes to the bookshelf.' }) do
    gg:text(16, y, l, { font = F('small') }); y = y + 24
  end
end

-- Options > Sections: each section on / off, Up and Down; Reset to default
local function move(i, d)
  local j = i + d
  if j < 1 or j > #cfg.order then return end
  cfg.order[i], cfg.order[j] = cfg.order[j], cfg.order[i]
  save_cfg()
end
local function draw_sections(gg)
  draw_top(gg, 'Sections')
  for i, k in ipairs(cfg.order) do
    local y = 66 + (i - 1) * 80
    local on = shown(k)
    kit.button(gg, 16, y, 236, 60, NAMES[k] .. ': ' .. (on and 'on' or 'off'), { font = 'small', line_width = on and 2 or 1 })
    hit(16, y, 236, 60, function() cfg.hide[k] = (not cfg.hide[k]) or nil; save_cfg(); dirty = true end)
    kit.button(gg, 264, y, 96, 60, 'Up', { font = 'small', line_width = 1 })
    hit(264, y, 96, 60, function() move(i, -1) end)
    kit.button(gg, 372, y, 96, 60, 'Down', { font = 'small', line_width = 1 })
    hit(372, y, 96, 60, function() move(i, 1) end)
  end
  local y = 66 + #cfg.order * 80 + 8
  kit.button(gg, 16, y, W - 32, 56, 'Reset to default', { font = 'medium', line_width = 1 })
  hit(16, y, W - 32, 56, function()
    cfg.order = {}
    for _, k in ipairs(ORDER) do cfg.order[#cfg.order + 1] = k end
    save_cfg()
  end)
  gg:text(16, y + 70, 'Top to bottom on the home screen; one that does not', { font = F('small') })
  gg:text(16, y + 94, 'fit is left out, the lowest first. The highlight', { font = F('small') })
  gg:text(16, y + 118, 'takes the room that is left.', { font = F('small') })
end

local function pick_list()
  local out = {}
  for _, a in ipairs(try(function() return ctx.apps:list() end) or {}) do
    if not a.outdated and not a.home then out[#out + 1] = a end
  end
  return out
end
local function pinned(id) for i, p in ipairs(cfg.pins) do if p == id then return i end end end

local PER = 9
local function draw_pick(gg)
  draw_top(gg, 'Pinned apps')
  picks = picks or pick_list()
  local list = picks
  local pages = math.max(1, (#list + PER - 1) // PER)
  pick_page = math.max(1, math.min(pick_page, pages))
  local first = (pick_page - 1) * PER + 1
  for i = first, math.min(#list, first + PER - 1) do
    local a = list[i]
    local y = 68 + (i - first) * 66
    local label = (pinned(a.id) and '[x] ' or '') .. (a.name or a.id)
    kit.button(gg, 16, y, W - 32, 56, label, { font = 'medium', line_width = pinned(a.id) and 3 or 1 })
    local id, name = a.id, a.name or a.id
    hit(16, y, W - 32, 56, function()
      local k = pinned(id)
      if k then table.remove(cfg.pins, k)
      elseif #cfg.pins < MAX_PINS then cfg.pins[#cfg.pins + 1] = id; cfg.names[id] = name
      else status = 'four at most: unpin one first' end
      save_cfg(); dirty = true
    end)
  end
  local y = H - 70
  gg:text(16, y - 26, 'Up to ' .. MAX_PINS .. ', in the order picked.' .. (pages > 1 and ('  ' .. pick_page .. '/' .. pages) or ''), { font = F('small') })
  if pages > 1 then
    kit.button(gg, 16, y, 100, 56, '<', { font = 'medium' }); hit(16, y, 100, 56, function() pick_page = pick_page - 1 end)
    kit.button(gg, W - 116, y, 100, 56, '>', { font = 'medium' }); hit(W - 116, y, 100, 56, function() pick_page = pick_page + 1 end)
  end
end

function on_draw(c, gg)
  if not gg then return end
  hits = {}
  pcall(function() ctx.budget:extend() end)
  perf_start('frame (' .. screen .. ')')
  local ok, e = pcall(function()
    gg:clear(0)
    if screen == 'options' then timed('options', draw_options, gg)
    elseif screen == 'pick' then timed('pick', draw_pick, gg)
    elseif screen == 'stats' then timed('stats', ST.draw, gg)
    elseif screen == 'sections' then timed('sections', draw_sections, gg)
    else draw_home(gg) end
    local line = ERR or status
    if line and line ~= '' then gg:text(16, H - BAR_H - 30, short(line, 46), { font = F('small') }) end
  end)
  if not ok then pcall(function() gg:text(8, H - 90, short('draw ERR ' .. tostring(e), 46)) end) end
  perf_end()
end

------------------------------------------------------------------ input

function on_input(c, ev)
  ERR = nil
  pcall(function() ctx.budget:extend() end)      -- Back from Options reloads the home screen
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' and ev.phase == 'up' and (ev.gesture == nil or ev.gesture == 'tap') then
      status = ''
      local x, y = ev.x or 0, ev.y or 0
      for i = #hits, 1, -1 do
        local h = hits[i]
        if x >= h[1] and x < h[1] + h[3] and y >= h[2] and y < h[2] + h[4] then h[5](); return end
      end
    elseif ev.type == 'pointer' and ev.phase == 'up' and screen == 'stats' and (ev.gesture == 'swipe_left' or ev.gesture == 'swipe_right') then
      ST.step(ev.gesture == 'swipe_left' and 1 or -1)
    elseif ev.type == 'key' and screen == 'stats' and ev.key ~= 'back' and kit.key_accepted(ev) then
      if ev.key == 'left' or ev.key == 'up' then ST.step(-1) elseif ev.key == 'right' or ev.key == 'down' then ST.step(1) end
    elseif ev.type == 'pointer' and ev.phase == 'up' and screen == 'pick' and (ev.gesture == 'swipe_left' or ev.gesture == 'swipe_right') then
      pick_page = pick_page + (ev.gesture == 'swipe_left' and 1 or -1)
    elseif ev.type == 'key' and ev.key == 'back' then
      if ev.phase ~= nil and ev.phase ~= 'up' then return end
      handled = go_back()
    end
  end)
  if not ok then ERR = tostring(e) end
  kit.refresh()
  return handled
end

function on_load(c)
  local ok, e = pcall(function()
    load_cfg()
    load_all()
  end)
  if not ok then ERR = tostring(e) end
end

if rawget(_G, '__TEST') then
  __TEST.api = { screen = function() return screen end, cfg = cfg, hl = function() return hl end,
                 order_text = function() return 'order=' .. table.concat(cfg.order, ',') end }
end
