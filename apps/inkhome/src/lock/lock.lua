-- Reading Home's sleep screen (bundled with tools/gamekit as `kit` and src/fromapps.lua as `FA`
-- into lockscreen.lua): drawn when the reader sleeps and once an hour while it sleeps (manifest
-- interval_sec). Nothing on it can be tapped. What it shows is the user's choice (Options > Sleep
-- screen, the "sleep=" line of settings.txt): the date; the book being read with a large or small
-- cover (or none), its title, progress and the time left; today's reading against the goal; the
-- day's highlight (hl.txt, picked by the app); From your apps, worked out here for the hour; and
-- always the user's own text in a frame at the bottom ("If found, please call ..."). A lock
-- session has 15 s (2 s on older firmware), no timers and no extending: one cover, small files.

local W, H = 480, 800
local snap = nil

local function F(n) return kit.font(n) end
local function try(fn) local ok, r = pcall(fn); if ok then return r end end
local function read(n) return try(function() return ctx.storage:read(n) end) end

local DAYS = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }
local MONTHS = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
                 'October', 'November', 'December' }

-- days since 1970-01-01 to "YYYY-MM-DD" (H. Hinnant's civil_from_days)
local function ymd(z)
  z = z + 719468
  local era = (z >= 0 and z or z - 146096) // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return string.format('%04d-%02d-%02d', yoe + era * 400 + (m <= 2 and 1 or 0), m, d)
end

-- the user's choices; the defaults as in the app
local function choices(line)
  local c = { date = true, cover = 'large', book = true, today = true, hl = true, apps = false }
  for k, v in (line or ''):gmatch('(%a+):(%w+)') do
    if k == 'cover' then c.cover = (v == 'small' or v == 'off') and v or 'large'
    elseif c[k] ~= nil then c[k] = v == '1' end
  end
  return c
end

function on_load(c)
  pcall(function()
    local cfg = kit.kv(read('settings.txt') or '')
    snap = { goal = tonumber(cfg.goal) or 30, text = read('sleeptext.txt') or '', show = choices(cfg.sleep) }
    local show = snap.show
    snap.now = try(function() return ctx.clock:now() end)
    if show.book or show.cover ~= 'off' then snap.book = try(function() return ctx.reader:current() end) end
    if show.today then snap.sum = try(function() return ctx.reader:summary() end) end
    if show.hl then
      local _, title, text = (read('hl.txt') or ''):match('^(%-?%d+)\t([^\t]*)\t(.*)$')
      if text and text ~= '' then snap.hl = { title = title, text = text } end
    end
    if snap.book and show.cover ~= 'off' then snap.cover = try(function() return ctx.reader:cover(snap.book.id) end) end
    if show.apps then
      local n = snap.now
      local pub = try(function() return ctx.files:folder('Public') end)
      if pub and type(n) == 'table' and n.valid and n.local_sec then
        local day = n.local_sec // 86400
        snap.apps = FA.lines(pub, ymd(day), ymd(day + 1), string.format('%02d:%02d', n.hour or 0, n.minute or 0))
      end
    end
  end)
end

local function center(gg, y, s, fname)
  local f = F(fname)
  gg:text((W - kit.width(f, s)) // 2, y, s, { font = f })
end
local function fit(s, fname, maxw)
  local f = F(fname)
  if kit.width(f, s) <= maxw then return s end
  while #s > 1 and kit.width(f, s .. '...') > maxw do s = kit.drop_last(s) end
  return s .. '...'
end

-- the user's text in a frame at the bottom; its top, or H when there is none
local function draw_text(gg)
  local t = (snap.text or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if t == '' then return H end
  local lines = kit.wrap(t, 'medium', W - 72)
  local lh = kit.line_h('medium') + 4
  local h = #lines * lh + 24
  local y = H - 16 - h
  gg:rect(16, y, W - 32, h, { line_width = 3 })
  for i, l in ipairs(lines) do center(gg, y + 12 + (i - 1) * lh, l, 'medium') end
  return y
end

local function draw_book(gg, y, bottom)
  local b, show = snap.book, snap.show
  if show.cover ~= 'off' then
    local cw, ch = 220, 330
    if show.cover == 'small' or bottom < 640 then cw, ch = 140, 210 end    -- small, or a long text
    local m = snap.cover
    if m then
      local iw, ih = tonumber(m.width) or cw, tonumber(m.height) or ch
      local s = math.min(cw / iw, ch / ih)
      local dw, dh = math.floor(iw * s), math.floor(ih * s)
      local gray = try(function() return ctx.screen.gray_still end) == 4
      gg:image(m, (W - dw) // 2, y + (ch - dh) // 2, { w = dw, h = dh, gray = gray or nil })
    else
      gg:rect((W - cw) // 2, y, cw, ch, { line_width = 3 })
      local lines = kit.wrap(b.title or '', 'large', cw - 24)
      for i = 1, math.min(4, #lines) do center(gg, y + 40 + (i - 1) * 36, lines[i], 'large') end
    end
    y = y + ch + 14
  end
  if show.book then
    center(gg, y, fit(b.title or '', 'large', W - 40), 'large'); y = y + kit.line_h('large') + 4
    if (b.author or '') ~= '' then center(gg, y, fit(b.author, 'small', W - 40), 'small'); y = y + 26 end
    local pct = tonumber(b.percent) or 0
    local bw = 260
    local bx = (W - bw - 60) // 2
    gg:rect(bx, y + 4, bw, 16, { line_width = 2 })
    local fw = math.floor((bw - 4) * pct / 100)
    if fw > 0 then gg:rect(bx + 2, y + 6, fw, 12, { fill = true }) end
    gg:text(bx + bw + 12, y, pct .. '%', { font = F('small') })
    y = y + 28
    local spent = tonumber(b.read_sec) or 0
    if pct >= 1 and pct < 100 and spent > 0 then
      local mins = (spent * (100 - pct) // pct) // 60
      local left = mins >= 60 and ((mins // 60) .. ' h ' .. (mins % 60) .. ' min') or (math.max(1, mins) .. ' min')
      center(gg, y, 'about ' .. left .. ' left' .. (pct < 5 and ' (rough)' or ''), 'small'); y = y + 26
    end
  end
  return y
end

function on_draw(c, gg)
  if not gg then return end
  pcall(function()
    gg:clear(0)
    if not snap then return end
    local show = snap.show
    local bottom = draw_text(gg) - 12
    local n = snap.now
    local y = 18
    if show.date and type(n) == 'table' and n.valid then
      center(gg, y, (DAYS[(n.weekday or 0) + 1] or '') .. ', ' .. (n.day or '') .. ' ' .. (MONTHS[n.month or 1] or ''), 'small')
    end
    y = 52
    if snap.book then y = draw_book(gg, y, bottom) end
    local s = snap.sum
    if type(s) == 'table' and y + 30 < bottom then
      y = y + 10
      gg:line(40, y, W - 40, y)
      local t = 'Today ' .. math.floor((tonumber(s.today_sec) or 0) / 60) .. ' / ' .. snap.goal .. ' min'
      if (tonumber(s.streak_days) or 0) > 0 then t = t .. '  ·  ' .. s.streak_days .. '-day streak' end
      center(gg, y + 10, t, 'small')
      y = y + 40
    end
    if snap.apps and #snap.apps > 0 and y + 30 < bottom then
      gg:line(40, y, W - 40, y)
      y = y + 10
      for _, a in ipairs(snap.apps) do
        if y + 24 > bottom then break end
        center(gg, y, fit(a.text, 'small', W - 64), 'small'); y = y + 24
      end
      y = y + 8
    end
    if snap.hl and y + 60 < bottom then
      local lines = kit.wrap('"' .. snap.hl.text .. '"', 'small', W - 64)
      local room = (bottom - y - 28) // (kit.line_h('small') + 2)
      for i = 1, math.min(room, #lines) do
        local l = lines[i]
        if i == room and #lines > room then l = fit(l, 'small', W - 80) end
        center(gg, y, l, 'small'); y = y + kit.line_h('small') + 2
      end
      center(gg, y + 2, fit('- ' .. (snap.hl.title or ''), 'small', W - 64), 'small')
    end
  end)
end
