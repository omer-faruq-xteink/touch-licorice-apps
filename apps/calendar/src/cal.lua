-- Calendar pieces shared by the app (src/main.lua) and the lock screen (lockscreen.lua, which
-- carries its own copy: lock entries load alone): dates without `os`, an iCalendar (RFC 5545
-- subset) reader that keeps only what is near today, recurrence, the per-calendar cache and the
-- calendar list. A port of KOReader's calendar.koplugin (calendar_ics/recur/store).
--
-- Times are "wall seconds": local wall-clock time counted from 1970-01-01 as if it were UTC, so a
-- day is always 86400 and the date of t is t // 86400. ICS times with Z are moved by the device's
-- UTC offset; times with a TZID are taken as they are written (right when the calendar's zone is
-- the reader's). Numbers may be 32-bit on the device, so nothing goes past 2037.
--
-- calendars.txt: one calendar a line, "Name|address|on" (or just the address; "off" hides it),
--                with "|user|password" after it for a CalDAV calendar or an iCal file behind a login
--                (% and | in them written %25 and %7C).
--                The reader's own calendar is "Name|local://My calendar.ics|on": its events live in
--                that iCalendar file in AppFiles/calendar/ (C.ics_text writes it).
-- c<hash>.txt:   a calendar's cache, "#cal<TAB>updated<TAB>offset<TAB>bytes" then one event a line,
--                start, end, all-day, RRULE, EXDATEs, UID, title, place, notes (tab-separated).

local C = {}

C.MAXT = 2145916799                 -- 2037-12-31 23:59:59
local DAY = 86400
local KEEP_BACK, KEEP_AHEAD = 62 * DAY, 400 * DAY
local MAX_EVENTS = 600

C.WDAY = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }
C.WDAY_LONG = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }
C.MON = { 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' }
C.MONTH = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
            'October', 'November', 'December' }

------------------------------------------------------------------ dates

-- days since 1970-01-01 (H. Hinnant's civil algorithms; // floors, as they need)
function C.days(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end
function C.civil(z)
  z = z + 719468
  local era = z // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end
function C.month_len(y, m)
  if m == 12 then return 31 end
  return C.days(y, m + 1, 1) - C.days(y, m, 1)
end
function C.ts(y, m, d, h, mi, s)
  if y > 2037 then return C.MAXT end
  return C.days(y, m, d) * DAY + (h or 0) * 3600 + (mi or 0) * 60 + (s or 0)
end
function C.wday(day) return (day + 4) % 7 end            -- 0 = Sunday

-- the clock: UTC seconds and the UTC offset (from the wall hour the device reports)
function C.clock()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if not ok or type(t) ~= 'table' or not tonumber(t.epoch_sec) then return 0, 0 end
  local e = math.floor(tonumber(t.epoch_sec))
  local h = tonumber(t.hour)
  if not h then
    local l = tonumber(t.local_sec)                -- the local time as seconds since 1970
    if l and math.abs(l - e) <= 14 * 3600 then return e, ((math.floor(l) - e + 450) // 900) * 900 end
    return e, 0
  end
  local off = math.floor(h) * 3600 + math.floor(tonumber(t.minute) or 0) * 60 + math.floor(tonumber(t.second) or 0) - e % DAY
  if off > 14 * 3600 then off = off - DAY elseif off < -12 * 3600 then off = off + DAY end
  return e, ((off + 450) // 900) * 900
end

function C.hm(t)
  local s = t % DAY
  return string.format('%02d:%02d', s // 3600, s % 3600 // 60)
end
-- "Tue 27 Oct" / "Tuesday 27 October 2026"
function C.date(day, long)
  local y, m, d = C.civil(day)
  if long then return C.WDAY_LONG[C.wday(day) + 1] .. ' ' .. d .. ' ' .. C.MONTH[m] .. ' ' .. y end
  return C.WDAY[C.wday(day) + 1] .. ' ' .. d .. ' ' .. C.MON[m]
end
-- when an event happens, in words
function C.when(it)
  local d0 = it.s // DAY
  if it.ad then
    local last = (it.e - 1) // DAY
    if last <= d0 then return C.date(d0) .. ', all day' end
    return C.date(d0) .. ' - ' .. C.date(last) .. ', all day'
  end
  local d1 = it.e // DAY
  if it.e == it.s then return C.date(d0) .. ', ' .. C.hm(it.s) end
  if d1 == d0 or (d1 == d0 + 1 and it.e % DAY == 0) then return C.date(d0) .. ', ' .. C.hm(it.s) .. ' - ' .. C.hm(it.e) end
  return C.date(d0) .. ' ' .. C.hm(it.s) .. ' - ' .. C.date(d1) .. ' ' .. C.hm(it.e)
end

------------------------------------------------------------------ text

function C.width(f, s)
  local ok, w = pcall(function() return f:measure(s) end)
  return (ok and type(w) == 'number') and w or #s * 10
end
local function drop_last(s) return (s:gsub('[%z\1-\127\192-\255][\128-\191]*$', '')) end
-- s cut with an ellipsis to fit maxw
function C.fit(f, s, maxw)
  s = tostring(s or '')
  if C.width(f, s) <= maxw then return s end
  local t = s:sub(1, math.max(1, maxw // 4))
  while #t > 0 and not utf8.len(t) do t = t:sub(1, -2) end      -- not inside a letter
  while #t > 0 and C.width(f, t .. '…') > maxw do t = drop_last(t) end
  return t .. '…'
end
-- word wrap (ASCII spaces only); a word wider than the line is broken
function C.wrap(f, s, maxw)
  local out = {}
  for para in (tostring(s or '') .. '\n'):gmatch('([^\n]*)\n') do
    local line = ''
    for word in para:gmatch('[^ \t]+') do
      local cand = line == '' and word or (line .. ' ' .. word)
      if C.width(f, cand) <= maxw then
        line = cand
      else
        if line ~= '' then out[#out + 1] = line end
        local w = word
        while C.width(f, w) > maxw do
          local cut = w
          while #cut > 1 and C.width(f, cut) > maxw do cut = drop_last(cut) end
          out[#out + 1] = cut
          w = w:sub(#cut + 1)
        end
        line = w
      end
    end
    out[#out + 1] = line
  end
  return out
end
local function cut(s, n)
  if #s <= n then return s end
  return drop_last(s:sub(1, n)) .. '…'
end

------------------------------------------------------------------ the calendar list

-- a short name for a cache file: two Adler-style sums (stays far below 2^31)
function C.hash(s)
  local a, b = 1, 0
  for k = 1, #s do a = (a + s:byte(k)) % 65521; b = (b + a) % 65521 end
  return string.format('%04x%04x', b, a)
end
function C.cache_name(url) return 'c' .. C.hash(url) .. '.txt' end

-- may a calendar's login go to `url`: the same host, or the same site (iCloud answers from
-- pNN-caldav.icloud.com for caldav.icloud.com); never to another site
local function host(u) return ((u or ''):match('^%a+://([^/:?#]+)') or ''):lower() end
local function site(h)
  local a, b, c3 = h:match('([^.]*)%.?([^.]+)%.([^.]+)$')
  if not b then return h end
  if #c3 == 2 and #b <= 3 and a ~= '' then return a .. '.' .. b .. '.' .. c3 end   -- example.co.uk
  return b .. '.' .. c3
end
function C.same_site(a, b)
  local x, y = host(a), host(b)
  return x ~= '' and (x == y or site(x) == site(y))
end

function C.fix_url(u)
  u = u:gsub('^[ \t]+', ''):gsub('[ \t\r]+$', '')
  return (u:gsub('^webcals?://', 'https://'))
end

------------------------------------------------------------------ fetching

local UA = 'XteinkLicoriceCalendar/1.0 (https://github.com/omer-faruq/touch-licorice-apps)'

-- the request for a calendar. gz asks for the file compressed: Google's iCal file holds a
-- calendar's whole history, and the reader takes in only 128 KB of an answer (gzip makes it
-- about a quarter).
-- c (optional): the calendar, whose login (HTTP Basic) goes along to its own site
function C.request(url, gz, c, method, body, depth)
  local headers = { ['User-Agent'] = UA, ['Accept'] = 'text/calendar, */*' }
  if gz then headers['Accept-Encoding'] = 'gzip' end
  if c and c.user and C.same_site(c.url, url) then
    headers.Authorization = 'Basic ' .. ctx.base64:encode(c.user .. ':' .. (c.password or ''))
  end
  if body then headers['Content-Type'] = 'application/xml; charset=utf-8' end
  if depth then headers.Depth = depth end
  return { url = url, method = method or 'GET', timeout_ms = 45000, headers = headers, body = body }
end

-- where an answer redirects to (a 3xx with a Location: iCloud's published calendars and other
-- hosts send one, and the host does not follow it), made absolute; nil for any other answer
function C.redirect(resp, url)
  local code = type(resp) == 'table' and (tonumber(resp.status) or tonumber(resp.code))
  if not code or code < 300 or code > 399 or code == 304 then return nil end
  local loc = type(resp.headers) == 'table' and resp.headers.location
  if type(loc) ~= 'string' or not loc:match('%S') then return nil end
  loc = C.fix_url(loc)
  if loc:match('^https?://') then return loc end
  if loc:sub(1, 2) == '//' then return (url:match('^(https?:)') or 'https:') .. loc end
  if loc:sub(1, 1) == '/' then return (url:match('^(https?://[^/]+)') or '') .. loc end
  return (url:gsub('[^/]*$', '')) .. loc
end

-- fetch a calendar, following up to three redirects; fn(resp) gets the last answer (an empty one
-- when a redirect could not be asked). Returns what ctx.net:request returns for the first ask.
-- lock: cut (the store's check refuses ctx.net in a lock script: bundle.py makes this a store cut
-- in lockscreen.lua only)
function C.fetch(url, gz, fn, hops, c)
  hops = hops or 0
  return ctx.net:request(C.request(url, gz, c), function(cc, resp)
    local to = hops < 3 and C.redirect(resp, url)
    if to then
      local ok, job = pcall(C.fetch, to, gz, fn, hops + 1, c)
      if ok and job then return end
      resp = {}
    end
    fn(resp)
  end)
end

-- a calendar with a login: a CalDAV REPORT for the events of the window the app keeps (62 days back,
-- 400 ahead; 130 when that answer is more than the reader takes in), handed on as one iCal text.
-- A server that refuses the REPORT (an iCal file behind a login) is read with GET.
local AHEAD = { 400, 130 }
function C.fetch_cal(c, gz, fn, try)
  if not c.user then return C.fetch(c.url, gz, fn) end
  try = try or 1
  local e, off = C.clock()
  local today = (e + off) // DAY
  return ctx.net:request(C.request(c.url, gz, c, 'REPORT', C.report_body(today - KEEP_BACK // DAY, today + AHEAD[try]), '1'), function(cc, resp)
    local code = type(resp) == 'table' and tonumber(resp.status) or 0
    if code == 207 then
      local body = resp.body or ''
      if body:sub(1, 2) == '\31\139' then body = C.gunzip(body, false, 'multistatus') or '' end
      local cut = resp.err == 'limit_exceeded' or (tonumber(resp.bytes) or 0) > #(resp.body or '') or not body:find('multistatus>%s*$')
      resp = nil
      if cut then
        if AHEAD[try + 1] and pcall(C.fetch_cal, c, gz, fn, try + 1) then return end
        fn({ status = 200, body = '', why = 'too big for the reader, even for ' .. AHEAD[try] .. ' days ahead' })
        return
      end
      fn({ status = 200, body = C.multistatus_ics(body) })
    elseif code == 401 or code == 403 or code == 0 then fn(resp)
    else
      local ok = pcall(C.fetch, c.url, gz, fn, 0, c)
      if not ok then fn({}) end
    end
  end)
end
-- lock: end

------------------------------------------------------------------ CalDAV answers

-- the contents of every element with this local name (any prefix: d:, D:, none); with `first` only
-- the first one, or nil. A self-closing element gives "".
function C.xml_all(xml, name, first)
  local out, pos = {}, 1
  local pat = '<([%w%-%.]*:?)' .. name .. '([^>]*)>'
  while true do
    local s, e, pre, rest = xml:find(pat, pos)
    if not s then break end
    local ch = rest:sub(1, 1)
    pos = e + 1
    if ch == '' or ch == '/' or ch:match('%s') then
      if rest:sub(-1) == '/' then out[#out + 1] = ''
      else
        local cs, ce = xml:find('</' .. pre:gsub('%p', '%%%0') .. name .. '%s*>', pos)
        if not cs then break end
        out[#out + 1] = xml:sub(pos, cs - 1)
        pos = ce + 1
      end
      if first then return out[1] end
    end
  end
  if first then return nil end
  return out
end

local XML_ENT = { lt = '<', gt = '>', amp = '&', quot = '"', apos = "'" }
local function xml_char(n) if n and n > 0 and n < 0x110000 then return utf8.char(n) end return '' end
-- an element's text: CDATA as it is, entities read
function C.xml_text(s)
  local cdata = s:match('^%s*<!%[CDATA%[(.*)%]%]>%s*$')
  if cdata then return cdata end
  return (s:gsub('&(#?[xX]?)(%w+);', function(h, v)
    if h == '' then return XML_ENT[v] or ('&' .. v .. ';') end
    return xml_char(tonumber(v, (h == '#x' or h == '#X') and 16 or 10))
  end))
end

local function ics_day(day) local y, m, d = C.civil(day); return string.format('%04d%02d%02dT000000Z', y, m, d) end
function C.report_body(from, to)
  return '<?xml version="1.0" encoding="utf-8"?><c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">' ..
    '<d:prop><c:calendar-data/></d:prop><c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">' ..
    '<c:time-range start="' .. ics_day(from) .. '" end="' .. ics_day(to) .. '"/></c:comp-filter></c:comp-filter></c:filter></c:calendar-query>'
end

-- a REPORT's answer -> one iCal text with the time zones and events of every calendar object in it
function C.multistatus_ics(xml)
  local out = { 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n' }
  for _k, d in ipairs(C.xml_all(xml, 'calendar%-data')) do
    local t = C.xml_text(d)
    local s = t:find('BEGIN:VCALENDAR', 1, true)
    if s then
      local b = t:find('\n', s, true)
      local e = t:find('END:VCALENDAR', b or s, true)
      if b then out[#out + 1] = t:sub(b + 1, (e or #t + 1) - 1) end
      if out[#out]:sub(-1) ~= '\n' then out[#out] = out[#out] .. '\r\n' end
    end
  end
  out[#out + 1] = 'END:VCALENDAR\r\n'
  return table.concat(out)
end

-- where a sync is, in sync_step.txt: when the reader closes the app mid-way (a callback that runs
-- too long is closed without a Lua error), the next start knows the step
function C.step(s) pcall(function() ctx.storage:write('sync_step.txt', s) end) end
-- give memory back now (the host has no collectgarbage; ctx.gc:collect() is the API's call)
function C.free() pcall(function() ctx.gc:collect() end) end

-- gzip -> text with the firmware's zlib (API 2.1: decompress, format auto or gzip)
function C.gunzip(b, log, mark)
  mark = mark or 'BEGIN:VCALENDAR'
  local z = ctx.zlib
  if not z then return nil end
  local tries = {
    function() return z:decompress(b) end,
    function() return z:decompress(b, { format = 'gzip' }) end,
  }
  for k, f in ipairs(tries) do
    if log then C.step('unpack ' .. k .. ', ' .. (#b // 1024) .. ' KB packed') end
    local ok, out = pcall(f)
    if ok and type(out) == 'string' and out:find(mark, 1, true) then return out end
  end
  return nil
end

-- does the firmware's zlib unpack gzip at all (a tiny calendar, packed)
local SAMPLE = '\31\139\8\0\0\0\0\0\2\10\115\114\117\247\244\179\10\115\118\244\113\245\115\113\12\226\229\2\82\200\92\0\242\161\89\152\32\0\0\0'
local gz_ok = nil
function C.gunzip_works()
  if gz_ok == nil then gz_ok = C.gunzip(SAMPLE) ~= nil end
  return gz_ok
end

-- the answer -> the calendar text, or nil, why and what went wrong ('gzip': it came compressed
-- and could not be unpacked; 'cut': it ended early). A cut-off file is never used: events would
-- be missing at random, as Google sends them in a different order each time.
function C.answer(resp, log)
  if type(resp) ~= 'table' or type(resp.body) ~= 'string' then return nil, 'no answer' end
  local body = resp.body
  resp.body = nil                                -- one copy less while it is unpacked and read
  if resp.why then return nil, resp.why end
  local code = tonumber(resp.status) or tonumber(resp.code)
  if code == 401 then return nil, 'wrong user name or password (HTTP 401)' end
  if code and code >= 400 then return nil, 'HTTP ' .. code end
  if code and code >= 300 then return nil, 'HTTP ' .. code .. ': moved too many times' end
  local packed = 0
  if body:sub(1, 2) == '\31\139' then
    packed = #body
    C.free()
    local text = C.gunzip(body, log)
    if not text then
      if C.gunzip_works() then                   -- it unpacks, so this answer ended early
        return nil, 'cut off after ' .. (#body // 1024) .. ' KB packed: too big for the reader', 'cut'
      end
      return nil, 'could not unpack', 'gzip'
    end
    body, text = text, nil
    C.free()
  end
  if not body:find('BEGIN:VCALENDAR', 1, true) then return nil, 'not an iCal address' end
  if not body:find('END:VCALENDAR', 1, true) then
    return nil, 'cut off after ' .. ((packed > 0 and packed or #body) // 1024) .. ' KB: too big for the reader', 'cut'
  end
  return body, nil, nil, packed
end

local function unpct(s) return (s:gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16)) end)) end
local function pct(s) return (s:gsub('[%%|\r\n]', function(ch) return string.format('%%%02X', ch:byte()) end)) end
function C.parse_list(text)
  local out = {}
  for ln in (text or ''):gmatch('[^\n]+') do
    local l = ln:gsub('\r', ''):gsub('^[ \t]+', '')
    if l ~= '' and l:sub(1, 1) ~= '#' then
      local parts = {}
      for p in (l .. '|'):gmatch('([^|]*)|') do parts[#parts + 1] = p end
      local name, url, on, user, pw
      if parts[1]:match('^%a+://') then url, on = parts[1], parts[2]
      else name, url, on, user, pw = parts[1], parts[2], parts[3], parts[4], parts[5] end
      if url and url:match('^%a+://') then
        url = C.fix_url(url)
        if not name or not name:match('%S') then name = url:match('^https?://([^/]+)') or 'Calendar' end
        local c = { name = (name:gsub('^[ \t]+', ''):gsub('[ \t]+$', '')), url = url,
                    on = not (on and on:lower():match('^%s*off')) }
        if user and user ~= '' then c.user, c.password = unpct(user), unpct(pw or '') end
        out[#out + 1] = c
      end
    end
  end
  return out
end
function C.list_text(list)
  local out = { '# Calendar: one calendar a line, Name|address|on (or off). The address is the',
                '# calendar\'s secret iCal address (Google: Settings > the calendar > Integrate calendar).',
                '# A CalDAV calendar has |user|password after it (% and | written %25 and %7C).' }
  for _k, c in ipairs(list) do
    out[#out + 1] = c.name:gsub('|', '/') .. '|' .. c.url .. '|' .. (c.on and 'on' or 'off') ..
      (c.user and ('|' .. pct(c.user) .. '|' .. pct(c.password or '')) or '')
  end
  return table.concat(out, '\n') .. '\n'
end

------------------------------------------------------------------ reading iCalendar

-- "20261027" (all day), "20261027T090000" (wall), "20261027T060000Z" (UTC, moved by off)
function C.parse_dt(v, off)
  local y, m, d, rest = v:match('^(%d%d%d%d)(%d%d)(%d%d)(.*)$')
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  local H, M, S, z = rest:match('^T(%d%d)(%d%d)(%d%d)(Z?)')
  if not H then return C.ts(y, m, d), true end
  local t = C.ts(y, m, d, tonumber(H), tonumber(M), tonumber(S))
  if z == 'Z' and t < C.MAXT then t = t + (off or 0) end
  return t, false
end
-- "PT1H30M", "P2D", "-P1W" -> seconds
function C.parse_dur(v)
  local sign, body = v:match('^([+%-]?)P(.*)$')
  if not body then return nil end
  local dp, tp = body:match('^([^T]*)T?(.*)$')
  local s = 0
  local w = dp:match('(%d+)W'); if w then s = s + tonumber(w) * 7 * DAY end
  local d = dp:match('(%d+)D'); if d then s = s + tonumber(d) * DAY end
  local h = tp:match('(%d+)H'); if h then s = s + tonumber(h) * 3600 end
  local mi = tp:match('(%d+)M'); if mi then s = s + tonumber(mi) * 60 end
  local se = tp:match('(%d+)S'); if se then s = s + tonumber(se) end
  return sign == '-' and -s or s
end

local ENT = { nbsp = ' ', lt = '<', gt = '>', quot = '"', amp = '&', apos = "'", ['#39'] = "'" }
local function text_value(v, max)
  v = v:gsub('\\([nN,;\\])', function(c) if c == 'n' or c == 'N' then return '\n' end return c end)
  if v:find('<', 1, true) then              -- Google sends some notes as HTML
    v = v:gsub('<[Bb][Rr][^>]*>', '\n'):gsub('</?[Pp][^>]*>', '\n'):gsub('</?[Ll][Ii][^>]*>', '\n'):gsub('<[^>]*>', '')
    v = v:gsub('&(#?%w+);', function(e) return ENT[e] end)
  end
  v = v:gsub('\r', ''):gsub('[ \t]+\n', '\n'):gsub('\n\n\n+', '\n\n'):gsub('^[ \t\n]+', ''):gsub('[ \t\n]+$', '')
  return cut(v, max)
end

-- the property name, its parameters and the value (a ':' inside a quoted parameter is skipped)
local function split_prop(l)
  local name, rest = l:match('^([%w%-]+)(.*)$')
  if not name then return nil end
  local c = rest:find(':', 1, true)
  if not c then return nil end
  local q = rest:find('"', 1, true)
  if q and q < c then
    local inq = false
    c = nil
    for k = 1, #rest do
      local ch = rest:byte(k)
      if ch == 34 then inq = not inq elseif ch == 58 and not inq then c = k; break end
    end
    if not c then return nil end
  end
  return name:upper(), rest:sub(1, c - 1), rest:sub(c + 1)
end

local WD = { SU = 0, MO = 1, TU = 2, WE = 3, TH = 4, FR = 5, SA = 6 }
-- an RRULE's parts; `till` is its UNTIL in wall seconds
function C.rule(rr, off)
  local r = { freq = 'DAILY', interval = 1 }
  for k, v in rr:gmatch('([^=;]+)=([^;]*)') do
    local key = k:upper()
    if key == 'FREQ' then r.freq = v:upper()
    elseif key == 'INTERVAL' then r.interval = math.max(1, tonumber(v) or 1)
    elseif key == 'COUNT' then r.count = tonumber(v)
    elseif key == 'UNTIL' then
      local t, ad = C.parse_dt(v, off)
      if t then r.till = ad and t + DAY - 1 or t end
    elseif key == 'BYDAY' then
      r.byday = {}
      for part in v:gmatch('[^,]+') do
        local n, wd = part:upper():match('^([+%-]?%d*)(%a%a)$')
        if wd and WD[wd] then r.byday[#r.byday + 1] = { n = tonumber(n), wd = WD[wd] } end
      end
    elseif key == 'BYMONTHDAY' then
      r.bymd = {}
      for part in v:gmatch('[^,]+') do if tonumber(part) then r.bymd[#r.bymd + 1] = tonumber(part) end end
    elseif key == 'BYMONTH' then
      r.bymonth = {}
      for part in v:gmatch('[^,]+') do if tonumber(part) then r.bymonth[tonumber(part)] = true end end
    end
  end
  return r
end

-- the properties read, and how much of a long one is kept (raw, before cleaning)
local WANT = { SUMMARY = true, DTSTART = true, DTEND = true, DURATION = true, LOCATION = true, DESCRIPTION = true,
               UID = true, RRULE = true, ['RECURRENCE-ID'] = true, STATUS = true, EXDATE = true }
local TEXT_MAX = { DESCRIPTION = 1600, SUMMARY = 500, LOCATION = 400 }

-- iCalendar text -> events near `today` (a day number): those within two months back and
-- 400 days ahead, and every repeating one that has not ended. Notes are cut to keep memory low.
-- With `all` (the reader's own calendar, written back after every change) every event is kept,
-- with longer texts.
-- C.parser reads it in pieces: p.step(bytes) reads about that many and is true when done, then
-- p.events (p.pos of p.size tells how far it is). The host closes an app whose callback runs too
-- long ("callback exceeded its time budget"), and reading 200 KB at once did on the device.
function C.parser(body, off, today, all)
  local w0, w1 = today * DAY - KEEP_BACK, today * DAY + KEEP_AHEAD
  local SUM_MAX, LOC_MAX, DESC_MAX = all and 300 or 120, all and 300 or 100, all and 1500 or 400
  local events, moved = {}, {}
  local cur, depth = nil, 0

  local function finish(ev)
    if not ev.s then return end
    if not ev.e then ev.e = ev.dur and ev.s + ev.dur or (ev.ad and ev.s + DAY or ev.s) end
    if ev.e < ev.s then ev.e = ev.s end
    if ev.rid then
      ev.rr = nil                               -- one changed (or cancelled) instance of a series
      if ev.uid then
        local l = moved[ev.uid] or {}
        l[#l + 1] = ev.rid
        moved[ev.uid] = l
      end
    end
    if ev.cancel then return end
    if not all then
      if ev.rr then
        local r = C.rule(ev.rr, off)
        if r.till and r.till < w0 then return end
      elseif ev.e < w0 or ev.s > w1 then
        return
      end
    end
    if ev.desc then ev.desc = text_value(ev.desc, DESC_MAX) end    -- only for the events kept
    events[#events + 1] = ev
  end

  local function prop(l)
    local name, params, v = split_prop(l)
    if not name then return end
    if name == 'BEGIN' then
      if v == 'VEVENT' then cur, depth = { ex = {}, sum = '' }, 0 elseif cur then depth = depth + 1 end
    elseif name == 'END' then
      if v == 'VEVENT' then
        if cur then finish(cur) end
        cur = nil
      elseif cur and depth > 0 then depth = depth - 1 end
    elseif cur and depth == 0 then           -- an alarm's own SUMMARY must not replace the title
      if name == 'SUMMARY' then cur.sum = text_value(v, SUM_MAX)
      elseif name == 'DTSTART' then cur.s, cur.ad = C.parse_dt(v, off)
      elseif name == 'DTEND' then cur.e = C.parse_dt(v, off)
      elseif name == 'DURATION' then cur.dur = C.parse_dur(v)
      elseif name == 'LOCATION' then cur.loc = text_value(v, LOC_MAX)
      elseif name == 'DESCRIPTION' then cur.desc = v                 -- cleaned in finish, if kept
      elseif name == 'UID' then cur.uid = v:sub(1, 80)
      elseif name == 'RRULE' then cur.rr = v
      elseif name == 'RECURRENCE-ID' then cur.rid = C.parse_dt(v, off)
      elseif name == 'STATUS' then cur.cancel = v:upper() == 'CANCELLED'
      elseif name == 'EXDATE' then
        for part in v:gmatch('[^,]+') do
          local t = C.parse_dt(part, off)
          if t then cur.ex[#cur.ex + 1] = t end
        end
      end
    end
  end

  -- Unfold as we go (a line starting with a space or tab continues the one before), copying out
  -- only the properties used: the reader has about 1 MB for everything, the unpacked calendar
  -- takes a fifth of it, and the garbage of copying every line ran it out on the device.
  -- A property's pieces are joined once, and only up to what is kept of it.
  local pos, n = 1, #body
  local parts, plen, pmax = nil, 0, 0
  local count = 0
  local p = { pos = 1, size = n }
  function p.step(budget)
    if p.events then return true end
    local stop = math.min(n + 1, pos + budget)
    while pos <= n and pos < stop do
      local e = body:find('\n', pos, true) or n + 1
      local last = e - 1
      if last >= pos and body:byte(last) == 13 then last = last - 1 end
      local c1 = body:byte(pos)
      if c1 == 32 or c1 == 9 then
        if parts and plen < pmax and last > pos then
          local piece = body:sub(pos + 1, math.min(last, pos + pmax - plen))
          parts[#parts + 1] = piece
          plen = plen + #piece
        end
      else
        if parts then prop(#parts == 1 and parts[1] or table.concat(parts)); parts = nil end
        local name = body:match('^[%w%-]+', pos)
        if name then
          name = name:upper()
          -- outside an event and inside its alarms only BEGIN and END matter
          if name == 'BEGIN' or name == 'END' or (cur and depth == 0 and WANT[name]) then
            pmax = TEXT_MAX[name] or 3000
            parts = { body:sub(pos, math.min(last, pos + pmax - 1)) }
            plen = #parts[1]
          end
        end
        count = count + 1
        if count % 400 == 0 then C.free() end
      end
      pos = e + 1
    end
    p.pos = pos
    if pos <= n then return false end
    if parts then prop(#parts == 1 and parts[1] or table.concat(parts)); parts = nil end

    for _k, ev in ipairs(events) do
      local m = ev.rr and ev.uid and moved[ev.uid]
      if m then for _j, t in ipairs(m) do ev.ex[#ev.ex + 1] = t end end
    end
    -- far too many: keep the repeating ones and those nearest today
    if #events > MAX_EVENTS and not all then
      local now = today * DAY
      table.sort(events, function(a, b)
        local da = a.rr and -1 or math.abs(a.s - now)
        local db = b.rr and -1 or math.abs(b.s - now)
        return da < db
      end)
      for k = #events, MAX_EVENTS + 1, -1 do events[k] = nil end
    end
    p.events, body = events, nil
    return true
  end
  return p
end

-- a big calendar made small for the lock screen, which has one callback to read it in: only the
-- events that can matter from day `from` on (days since 1970): those that repeat or move an instance
-- (RRULE, RECURRENCE-ID), and the others whose end (or start) is on or after it. Finding the events
-- uses the host's string search, so a 200 KB file takes little time; the reading that follows sees
-- a few KB. -> the text (header, time zones, the events kept), the events in it, the events kept
function C.trim_ics(body, from)
  local y, m, d = C.civil(from)
  local since = string.format('%04d%02d%02d', y, m, d)
  local first = body:find('BEGIN:VEVENT', 1, true)
  if not first then return body, 0, 0 end
  local out, n_in, n_keep, pos = { body:sub(1, first - 1) }, 0, 0, first
  while true do
    local s = body:find('BEGIN:VEVENT', pos, true)
    if not s then break end
    local e = body:find('END:VEVENT', s, true)
    if not e then break end
    e = e + 9
    local block = body:sub(s, e)
    n_in = n_in + 1
    local keep = block:find('RRULE', 1, true) or block:find('RECURRENCE-ID', 1, true)
    if not keep then
      local date = block:match('\nDTEND[^:\r\n]*:(%d%d%d%d%d%d%d%d)') or block:match('\nDTSTART[^:\r\n]*:(%d%d%d%d%d%d%d%d)')
      keep = not date or date >= since
    end
    if keep then
      out[#out + 1] = block
      out[#out + 1] = '\r\n'
      n_keep = n_keep + 1
    end
    pos = e + 1
  end
  out[#out + 1] = 'END:VCALENDAR\r\n'
  return table.concat(out), n_in, n_keep
end

function C.parse_ics(body, off, today, all)
  local p = C.parser(body, off, today, all)
  while not p.step(1000000000) do end
  return p.events
end

------------------------------------------------------------------ the cache

local ESC = { ['\\'] = '\\\\', ['\t'] = '\\t', ['\n'] = '\\n' }
local UNESC = { t = '\t', n = '\n', ['\\'] = '\\' }
local function esc(s) return (tostring(s or ''):gsub('[\\\t\n]', ESC)) end
local function unesc(s) return (s:gsub('\\(.)', UNESC)) end
local function fields(l)
  local out, pos = {}, 1
  while true do
    local i = l:find('\t', pos, true)
    if not i then out[#out + 1] = l:sub(pos); return out end
    out[#out + 1] = l:sub(pos, i - 1)
    pos = i + 1
  end
end

function C.cache_text(events, updated, off, bytes, packed)
  local out = { '#cal\t' .. updated .. '\t' .. off .. '\t' .. (bytes or 0) .. '\t' .. (packed or 0) }
  for _k, ev in ipairs(events) do
    out[#out + 1] = table.concat({ ev.s, ev.e, ev.ad and 1 or 0, esc(ev.rr), table.concat(ev.ex or {}, ','),
                                   esc(ev.uid), esc(ev.sum), esc(ev.loc), esc(ev.desc) }, '\t')
  end
  return table.concat(out, '\n')
end
-- -> events, updated (UTC seconds), bytes, packed bytes (0: not gzip); nil when there is no cache
function C.load_cache(text)
  if not text or text:sub(1, 4) ~= '#cal' then return nil end
  local events, updated, bytes, packed = {}, 0, 0, 0
  for l in text:gmatch('[^\n]+') do
    local f = fields(l)
    if f[1] == '#cal' then
      updated, bytes, packed = tonumber(f[2]) or 0, tonumber(f[4]) or 0, tonumber(f[5]) or 0
    elseif #f >= 9 and tonumber(f[1]) then
      local ex = {}
      for t in f[5]:gmatch('[^,]+') do ex[#ex + 1] = tonumber(t) end
      local d = unesc(f[9])
      events[#events + 1] = { s = tonumber(f[1]), e = tonumber(f[2]), ad = f[3] == '1', rr = f[4] ~= '' and unesc(f[4]) or nil,
                              ex = ex, uid = f[6] ~= '' and unesc(f[6]) or nil, sum = unesc(f[7]),
                              loc = f[8] ~= '' and unesc(f[8]) or nil, desc = d ~= '' and d or nil }
    end
  end
  return events, updated, bytes, packed
end

------------------------------------------------------------------ writing iCalendar

function C.is_local(url) return url and url:match('^local://') ~= nil end
function C.local_file(url) return url:match('^local://(.+)$') end

local function two(n) return string.format('%02d', n) end
local function ics_date(day)
  local y, m, d = C.civil(day)
  return string.format('%04d', y) .. two(m) .. two(d)
end
local function ics_time(t) return ics_date(t // DAY) .. 'T' .. two(t % DAY // 3600) .. two(t % 3600 // 60) .. two(t % 60) end
local ICS_ESC = { ['\\'] = '\\\\', [';'] = '\\;', [','] = '\\,', ['\n'] = '\\n' }
local function ics_esc(s) return (tostring(s):gsub('[\\;,\n]', ICS_ESC)) end
-- lines longer than 75 bytes go on in lines that start with a space, never inside a character
local function fold(l, out)
  local limit = 75
  while #l > limit do
    local cut_at = limit
    while cut_at > 1 and l:byte(cut_at + 1) and l:byte(cut_at + 1) >= 128 and l:byte(cut_at + 1) < 192 do cut_at = cut_at - 1 end
    out[#out + 1] = l:sub(1, cut_at)
    l = ' ' .. l:sub(cut_at + 1)
  end
  out[#out + 1] = l
end

-- events (wall seconds, as read) -> an iCalendar file; times are written as floating local times,
-- which every calendar program shows at the same wall-clock time
function C.ics_text(events, utc_now)
  local out = {}
  fold('BEGIN:VCALENDAR', out)
  fold('VERSION:2.0', out)
  fold('PRODID:-//touch-licorice-apps//Calendar//EN', out)
  fold('CALSCALE:GREGORIAN', out)
  local stamp = ics_time(utc_now or 0) .. 'Z'
  local seen = {}
  for k, ev in ipairs(events) do
    local uid = ev.uid or ('ev' .. k .. '-' .. (utc_now or 0) .. '@xteink')
    if seen[uid] then uid = uid .. '-' .. k end      -- a moved instance read as an event of its own
    seen[uid] = true
    fold('BEGIN:VEVENT', out)
    fold('UID:' .. uid, out)
    fold('DTSTAMP:' .. stamp, out)
    if ev.ad then
      fold('DTSTART;VALUE=DATE:' .. ics_date(ev.s // DAY), out)
      fold('DTEND;VALUE=DATE:' .. ics_date(math.max(ev.e, ev.s + DAY) // DAY), out)
    else
      fold('DTSTART:' .. ics_time(ev.s), out)
      if ev.e > ev.s then fold('DTEND:' .. ics_time(ev.e), out) end
    end
    if ev.rr then fold('RRULE:' .. ev.rr, out) end
    if ev.ex and #ev.ex > 0 then
      local t = {}
      for _j, x in ipairs(ev.ex) do t[#t + 1] = ev.ad and ics_date(x // DAY) or ics_time(x) end
      fold('EXDATE' .. (ev.ad and ';VALUE=DATE:' or ':') .. table.concat(t, ','), out)
    end
    fold('SUMMARY:' .. ics_esc(ev.sum or ''), out)
    if ev.loc and ev.loc ~= '' then fold('LOCATION:' .. ics_esc(ev.loc), out) end
    if ev.desc and ev.desc ~= '' then fold('DESCRIPTION:' .. ics_esc(ev.desc), out) end
    fold('END:VEVENT', out)
  end
  fold('END:VCALENDAR', out)
  return table.concat(out, '\r\n') .. '\r\n'
end

------------------------------------------------------------------ recurrence

local MAX_PERIODS = 3000

local function overlaps(s, e, w0, w1) return s < w1 and (e > w0 or (e == s and s >= w0)) end
local function instance(ev, s, e, cal)
  return { s = s, e = e, ad = ev.ad, sum = ev.sum, loc = ev.loc, desc = ev.desc, uid = ev.uid, cal = cal, ev = ev }
end

-- the days of a month that a MONTHLY/YEARLY rule picks
local function month_days(r, y, m, d0)
  local len = C.month_len(y, m)
  local first = C.days(y, m, 1)
  local out = {}
  if r.bymd then
    for _k, md in ipairs(r.bymd) do
      local d = md > 0 and md or len + md + 1
      if d >= 1 and d <= len then out[#out + 1] = first + d - 1 end
    end
  elseif r.byday then
    for _k, b in ipairs(r.byday) do
      local f = first + (b.wd - C.wday(first)) % 7            -- the first such weekday
      if b.n and b.n > 0 then
        local d = f + (b.n - 1) * 7
        if d < first + len then out[#out + 1] = d end
      elseif b.n and b.n < 0 then
        local last = f + ((first + len - 1 - f) // 7) * 7
        local d = last + (b.n + 1) * 7
        if d >= first then out[#out + 1] = d end
      else
        local d = f
        while d < first + len do out[#out + 1] = d; d = d + 7 end
      end
    end
  elseif d0 <= len then
    out[1] = first + d0 - 1
  end
  table.sort(out)
  return out
end

-- every instance of `ev` that overlaps [w0, w1), appended to out
function C.expand(ev, w0, w1, out, cal, off)
  if not ev.rr then
    if overlaps(ev.s, ev.e, w0, w1) then out[#out + 1] = instance(ev, ev.s, ev.e, cal) end
    return
  end
  local r = ev.rule
  if not r then r = C.rule(ev.rr, off); ev.rule = r end
  local ex = ev.exset
  if not ex then
    ex = {}
    for _k, t in ipairs(ev.ex or {}) do ex[t] = true end
    ev.exset = ex
  end
  local dur = ev.e - ev.s
  local sd, tod = ev.s // DAY, ev.s % DAY
  local y0, m0, d0 = C.civil(sd)
  local count, done = 0, false
  local wd0 = w0 // DAY

  local function take(day)
    local t = day * DAY + tod
    if t < ev.s then return end
    if (r.till and t > r.till) or t >= w1 or t > C.MAXT - dur then done = true; return end
    count = count + 1
    if not ex[t] and overlaps(t, t + dur, w0, w1) then out[#out + 1] = instance(ev, t, t + dur, cal) end
    if r.count and count >= r.count then done = true end
  end
  local function month_ok(day)
    if not r.bymonth then return true end
    local _y, m = C.civil(day)
    return r.bymonth[m] == true
  end
  local function wday_ok(day)
    if not r.byday then return true end
    local w = C.wday(day)
    for _k, b in ipairs(r.byday) do if b.wd == w then return true end end
    return false
  end

  if r.freq == 'DAILY' then
    local step, p = r.interval, sd
    if not r.count and p < wd0 - 1 then p = p + ((wd0 - 1 - p) // step) * step end
    for _i = 1, MAX_PERIODS * 4 do
      if p * DAY + tod >= w1 then break end
      if month_ok(p) and wday_ok(p) then take(p) end
      if done then break end
      p = p + step
    end
  elseif r.freq == 'WEEKLY' then
    local step = 7 * r.interval
    local ws = sd - (C.wday(sd) + 6) % 7                       -- the Monday of the first week
    local offs = {}
    if r.byday then
      for _k, b in ipairs(r.byday) do offs[#offs + 1] = (b.wd + 6) % 7 end
      table.sort(offs)
    else
      offs[1] = (C.wday(sd) + 6) % 7
    end
    if not r.count and ws < wd0 - 7 then ws = ws + ((wd0 - 7 - ws) // step) * step end
    for _i = 1, MAX_PERIODS do
      if ws * DAY >= w1 then break end
      for _k, o in ipairs(offs) do
        if month_ok(ws + o) then take(ws + o) end
        if done then break end
      end
      if done then break end
      ws = ws + step
    end
  elseif r.freq == 'MONTHLY' or r.freq == 'YEARLY' then
    local yearly = r.freq == 'YEARLY'
    local mi = y0 * 12 + (m0 - 1)                               -- months counted from year 0
    local step = yearly and 12 * r.interval or r.interval
    if not r.count then
      local wy, wm = C.civil(wd0)
      local target = wy * 12 + wm - 1 - 12
      if mi < target then mi = mi + ((target - mi) // step) * step end
    end
    for _i = 1, MAX_PERIODS do
      local y, m = mi // 12, mi % 12 + 1
      if C.days(y, m, 1) * DAY >= w1 or y > 2037 then break end
      if yearly then
        local months = {}
        if r.bymonth then for k = 1, 12 do if r.bymonth[k] then months[#months + 1] = k end end else months[1] = m0 end
        for _k, mm in ipairs(months) do
          for _j, d in ipairs(month_days(r, y, mm, d0)) do take(d); if done then break end end
          if done then break end
        end
      elseif month_ok(C.days(y, m, 1)) then
        for _j, d in ipairs(month_days(r, y, m, d0)) do take(d); if done then break end end
      end
      if done then break end
      mi = mi + step
    end
  else
    if overlaps(ev.s, ev.e, w0, w1) then out[#out + 1] = instance(ev, ev.s, ev.e, cal) end
  end
end

-- the instances of every calendar shown in [w0, w1), sorted (all-day first on a day), one per
-- UID and start (an event shared between two calendars shows once)
function C.between(cals, w0, w1, off)
  local out, seen, list = {}, {}, {}
  for _k, cal in ipairs(cals) do
    if cal.on and cal.events then
      for _j, ev in ipairs(cal.events) do C.expand(ev, w0, w1, list, cal, off) end
    end
  end
  for _k, it in ipairs(list) do
    local key = it.uid and (it.uid .. '@' .. it.s)
    if not key or not seen[key] then
      if key then seen[key] = true end
      out[#out + 1] = it
    end
  end
  table.sort(out, function(a, b)
    local da, db = a.s // DAY, b.s // DAY
    if da ~= db then return da < db end
    if a.ad ~= b.ad then return a.ad == true end
    if a.s ~= b.s then return a.s < b.s end
    return (a.sum or '') < (b.sum or '')
  end)
  return out
end

-- does an instance show on `day`
function C.on_day(it, day)
  local d0, d1 = day * DAY, (day + 1) * DAY
  return it.s < d1 and (it.e > d0 or (it.e == it.s and it.s >= d0))
end
-- instances by day: { [day] = { it, ... } } for days in [first, first + n)
function C.by_day(insts, first, n)
  local t = {}
  for _k, it in ipairs(insts) do
    local a = math.max(first, it.s // DAY)
    local b = math.min(first + n - 1, (it.e > it.s and (it.e - 1) or it.e) // DAY)
    for d = a, b do
      local l = t[d]
      if not l then l = {}; t[d] = l end
      l[#l + 1] = it
    end
  end
  return t
end

return C
