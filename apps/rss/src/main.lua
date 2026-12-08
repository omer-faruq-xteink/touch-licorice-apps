-- RSS reader for XTOS Licorice, API 2.18. Two kinds of sources, side by side in one menu:
-- CommaFeed accounts through a commafeed-opds Worker's JSON API, and feeds the reader fetches
-- itself, kept in collections (OPML files in the app's folder on the card; library.lua, feeds.lua).
-- The Worker, when set, also gives those feeds full text (/api/read) and fetches the very large
-- ones (/api/feed). Decodes with ctx.json and keeps an offline cache in ctx.storage.
--
-- Screens: menu (sources, then Unread / Starred / All / Feeds / Tags or Add feed / Settings), list
-- (paged, tap an item), article (word-wrapped text, paged), feeds, tags, add, catalog, settings.
-- Every ctx.* function is a method on this API: colon calls everywhere.

local F = require('feeds')
local Lib = require('library')
local A = require('ai')
local SITE = 'https://omer-faruq-xteink.github.io/touch-licorice-apps/'
-- constants kept in one table (the main chunk is near Lua's 200-locals limit)
local K = { GUIDE = SITE .. 'tools/worker/?for=rss-local', CATALOG = SITE .. 'rss/catalog.json',
            QR_PX = 200,                 -- the source QR code at the end of an article, at most this wide
            LINK_DEPTH = 5,              -- pages opened from links that Back returns through
            LIST_MAX_ITEMS = 240,        -- list rows kept in memory as pages are appended
            WIFI_KEEP_MS = 5 * 60 * 1000, KEY_GAP_MS = 250 }

-- Portrait (480 x 800) or landscape (800 x 480), chosen in Settings (the manifest asks for API 2.18):
-- the layout follows ctx.screen's size, a list page holds the rows that fit (12 or 6) and asks
-- the Worker for that many, the menu and Settings take two columns, and after turning, the
-- article and the preview are laid out again at the same place.
local W, H, TOP = 480, 800, 56
local LIST_N = 12             -- list rows a page: the rows that fit (sync_screen)
local TEXT_MAX = 20000

local G, ERR = nil, nil
local screen = 'menu'
local status = ''
local loading = nil           -- text shown while a request is in flight
local function now_ms()
  local ok, t = pcall(function() return ctx.clock:millis() end)
  return ok and tonumber(t) or nil
end

-- Wi-Fi: ctx.net:keep_wifi(n) takes MILLISECONDS (probe round 11: keep_wifi(300) let Wi-Fi drop
-- within 10 s, keep_wifi(300000) kept it up). The app once passed 120 meaning seconds, so with
-- Wi-Fi off in the settings every request paid ~7 s for Wi-Fi to come up again. Now: kept up for
-- 5 minutes from the last tap or request while the app is open, released when it is left.
local wifi_kept_at = nil
local function keep_wifi(force)
  local t = now_ms()
  if not force and t and wifi_kept_at and t - wifi_kept_at < 30000 then return end
  wifi_kept_at = t
  pcall(function() ctx.net:keep_wifi(K.WIFI_KEEP_MS) end)
end

-- Network queue. The host appears to carry one request at a time: a second one started while
-- another is in flight never got an answer (the feeds list stayed on "loading"). So requests
-- run one after the other, images included. A request with no answer within its timeout is
-- cancelled and reported as failed, and the next one starts.
local function short(s, n) s = tostring(s); if #s > n then return s:sub(1, n - 1) .. '~' end return s end
-- a character limit set for the 480 px portrait width, scaled to the screen's width now
local function wide(n) return math.max(8, math.floor(n * W / 480)) end
-- s cut to fit maxw pixels in font f, whole UTF-8 characters, with "~" where it was cut
local function fit(s, f, maxw)
  s = tostring(s)
  if not f then return short(s, math.floor(maxw / 11)) end
  local function wd(t) local ok, m = pcall(function() return f:measure(t) end); return (ok and type(m) == 'number') and m or #t * 11 end
  if wd(s) <= maxw then return s end
  local n = utf8.len(s)
  if not n then return short(s, math.floor(maxw / 11)) end
  local lo, hi = 0, n - 1                         -- characters kept, found by halving
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    if wd(s:sub(1, (utf8.offset(s, mid + 1) or #s + 1) - 1) .. '~') <= maxw then lo = mid else hi = mid - 1 end
  end
  return s:sub(1, (utf8.offset(s, lo + 1) or #s + 1) - 1) .. '~'
end
local net_queue, net_active = {}, nil
local net_pump

local function net_finish(job, resp, err)
  if job.done then return end                 -- a late answer after a timeout is ignored
  job.done = true
  if net_active == job then net_active = nil end
  if not net_active and #net_queue == 0 then loading = nil end
  job.on_result(resp, err)
  if resp ~= nil and net_queue.online then net_queue.online() end   -- the network answers again
  net_pump()
  pcall(function() ctx:invalidate() end)
end

net_pump = function()
  if net_queue.waiting then return end
  if net_active or #net_queue == 0 then return end
  local job = table.remove(net_queue, 1)
  if net_queue.hold and net_queue.hold(job) then     -- the offline articles: it waits, Wi-Fi stays off
    job.done = true
    job.on_result(nil, 'offline: waits for Wi-Fi')
    return net_pump()
  end
  net_active = job
  job.since = now_ms()
  loading = job.label
  local why
  local ok, err = pcall(function()
    local h, w = ctx.net:request(job.opts, function(c, resp) net_finish(job, resp, nil) end)
    job.handle, why = h, w
  end)
  if not ok then net_finish(job, nil, short(err, 60)); return end
  if not job.handle then net_queue.refused(job, why) end
end

-- One request at a time, and a cancelled one holds the host's slot for a second or two (contract
-- section 14): a request started then is "busy". It waits first in the queue and is asked again
-- every 600 ms, up to 15 times; any other refusal fails at once.
net_queue.refused = function(job, why)
  net_active = nil
  if why == 'busy' and (job.tries or 0) < 15 then
    local okt, t = pcall(function()
      return ctx:after(600, function()
        net_queue.waiting = nil
        net_pump()
        pcall(function() ctx:invalidate() end)
      end)
    end)
    if okt and t then
      job.tries = (job.tries or 0) + 1
      table.insert(net_queue, 1, job)
      net_queue.waiting = true
      return
    end
  end
  net_finish(job, nil, tostring(why or 'could not ask'))
end

-- drop the request in flight: cancel it in the host and report it as failed
local function net_abandon(reason)
  local job = net_active
  if not job then return end
  if job.handle then pcall(function() job.handle:cancel() end) end
  net_finish(job, nil, reason)
end

-- still waiting for an answer? Also enforces the timeouts (checked on every draw and input).
local function busy()
  if net_active then
    local t = now_ms()
    if t and net_active.since and t - net_active.since > net_active.timeout then
      net_abandon('no answer within ' .. math.floor(net_active.timeout / 1000) .. ' s')
    end
  end
  return net_active ~= nil or #net_queue > 0
end

-- Reload: a request that has been waiting a while is given up at once instead of after its timeout
local function net_unstick()
  local t = now_ms()
  if net_active and (not t or not net_active.since or t - net_active.since > 3000) then
    net_abandon('given up (Reload)')
  end
end

-- user: asked for by the user (a picture, an AI question): it goes even in the offline articles
local function net_submit(opts, label, timeout, on_result, user)
  opts.timeout_ms = timeout
  net_queue[#net_queue + 1] = { opts = opts, label = label, timeout = timeout, on_result = on_result, user = user }
  net_pump()
end
local cfg = { host = '', token = '', auth = '', full = false, size = 'default', images = false, screen = 'portrait',
              aion = false, aiprov = 'claude', aiurl = '', aikey = '', aimodel = '', ailang = '', aiextra = '' }   -- AI: A.DEFAULTS
-- Text size for articles and the preview: one of the three system sizes (the fastest; they shift
-- which system font the body, the headings and the feed / date line use), or the body's size in
-- pixels (PX.min..PX.max, saved as e.g. "24"), drawn with ctx.fonts:size: the .ttf font the reader
-- uses (API 2.17), or with no .ttf on the card the nearest system font.
local SIZES = {
  small = { title = 'medium', head = 'medium', body = 'small', meta = 'small' },
  default = { title = 'large', head = 'large', body = 'medium', meta = 'small' },
  large = { title = 'large', head = 'large', body = 'large', meta = 'medium', rule = true },
}
local SIZE_ORDER = { 'small', 'default', 'large' }
-- min..max in steps; Smaller / Larger from a system size start at its px
local PX = { min = 16, max = 40, step = 2, small = 18, default = 22, large = 28 }
local function size_px(v)
  local n = tonumber(type(v) == 'string' and v:match('^%d+$') or nil)
  return n and n >= PX.min and n <= PX.max and n or nil
end
local function st()
  local n = size_px(cfg.size)
  if n then return { title = n + 8, head = n + 4, body = n, meta = math.max(PX.min - 4, n - 4) } end
  return SIZES[cfg.size] or SIZES.default
end
-- a line's font: 'small' / 'medium' / 'large' are the system fonts, a number that many pixels
local function font_of(k)
  local F = ctx.fonts
  if not F then return nil end
  if type(k) == 'number' then
    local ok, f = pcall(function() return F:size(k) end)
    if ok and f then return f end
    return F.medium
  end
  return F[k]
end
-- CommaFeed accounts the Worker serves ({ {id, label} ... }, from /api). With more than one the
-- menu starts with a folder per account and every request carries ?acct=<id>.
local accounts = {}
local acct = nil              -- the chosen account's id while several exist
local has_cf = true           -- false when /api says the Worker has no CommaFeed account (full text only)
local function multi() return #accounts > 1 end
local read_accounts, load_accounts, note_accounts   -- defined in the accounts section
-- The account list is asked (/api, a tiny answer) as soon as the app starts: that request also
-- brings Wi-Fi up (~7 s with Wi-Fi off in the settings), which the first list needs anyway, so a
-- list opened meanwhile waits only for the rest. Lists and feed answers carry the account list
-- too and keep it current; an older Worker without that is asked /api once more after Settings.
-- No timer: timeouts are checked on draw and input.
local accounts_fresh = false
-- feeds on the reader: the collections (OPML files) and where the menu is: nil (the sources, or
-- the only source), 'cf' (a CommaFeed account; acct when there are several) or 'local' (coll)
local coll_list = {}
local where, coll = nil, nil
local load_page_images, release_images, draw_image_line   -- defined in the images section
local draw_source_line                                    -- the source QR block, images section
local FULL = {}               -- a picture on the whole screen: view, open, close, is_open, draw (images section)
local settings_list, setting_rect, sync_screen   -- defined with Settings / before on_input
local function acct_label()
  for _, a in ipairs(accounts) do if a.id == acct then return a.label end end
  return ''
end
-- cache files of accounts other than the first get their own prefix, so nothing mixes
local function cpre() return (multi() and acct and acct ~= '1') and ('x' .. acct .. '_') or '' end

-- list screen
local list = { kind = 'unread', id = nil, title = '', page = 1, items = {}, has_more = false, cached = false }
-- long-press preview over the list: { item, lines, box = {x, y, w, h}, open = {..}, close = {..} }
local preview = nil
local suppress_up = false     -- the release that ends a long press must not also act as a tap
local preview_can             -- defined with the preview navigation; draw_preview needs it
local article_back            -- Back from an article: to its preview if it was opened there
-- feeds and tags screens: the same rows, one name each (a tag's opens its articles)
local feeds = { items = {}, top = 1, path = {} }   -- path: the folder open in a collection's feeds
local tags = { items = {}, top = 1 }
local function names() return screen == 'tags' and tags or feeds end
local function on_names() return screen == 'feeds' or screen == 'tags' end
local LX = { stack = {} }     -- links in articles (tools/gamekit/links.lua): mod, box, stack (Back), open
-- article screen
local OF, OFR = nil, {}       -- offline articles (tools/gamekit/offline.lua) and the RSS side of them
local HL, HLX, UI = nil, {}, nil   -- highlights (the module, this app's side) and the AI screens, made below
local art = { id = nil, title = '', feed = '', date = '', lines = {}, starts = { 1 }, page = 1, pages = 1, cached = false }
local measure_cache = {}

local function note(s) status = tostring(s or '') end
local function urlenc(s)
  return (tostring(s):gsub('[^%w%-%._~]', function(ch) return string.format('%%%02X', ch:byte()) end))
end
-- an article's tags as one line ("a, b"), from the list item. The Worker sends them as the
-- string tag_line too: the preview showed no tags while the Worker sent them as an array.
local function tag_text(item)
  if type(item.tag_line) == 'string' then return item.tag_line end
  local t = {}
  for _, name in ipairs(type(item.tags) == 'table' and item.tags or {}) do t[#t + 1] = tostring(name) end
  return table.concat(t, ', ')
end

local function refresh() pcall(function() ctx:invalidate() end) end

-- A side button arrives as more than one key event on API 2.9 (press and release, or a repeat),
-- which turned one press into two pages. Ignore release events and the same key again within
-- KEY_GAP_MS, whatever the host calls its fields.
local last_key, last_key_ms = nil, nil
local function key_accepted(ev)
  local ph = ev.phase or ev.action or ev.state
  if ph == 'up' or ph == 'release' or ph == 'released' or ev.pressed == false or ev.down == false then return false end
  local now = tonumber(ev.time_ms)
  if not now then
    local ok, m = pcall(function() return ctx.clock:millis() end)
    now = ok and tonumber(m) or nil
  end
  if now and last_key == ev.key and last_key_ms and now - last_key_ms >= 0 and now - last_key_ms < K.KEY_GAP_MS then return false end
  last_key, last_key_ms = ev.key, now
  return true
end

------------------------------------------------------------------ config

local function load_cfg()
  local ok, s = pcall(function() return ctx.storage:read('config.txt') end)
  if ok and type(s) == 'string' then
    for k, v in s:gmatch('(%w+)=([^\n]*)') do
      if k == 'full' then cfg.full = (v == '1')
      elseif k == 'images' then cfg.images, cfg.imgtap = (v == '1' or v == 'tap'), v == 'tap'
      elseif k == 'aion' then cfg.aion = (v == '1')
      elseif k == 'size' then cfg.size = (SIZES[v] or size_px(v)) and v or 'default'
      elseif k == 'screen' then cfg.screen = v:match('^landscape') and 'landscape' or 'portrait'
      else cfg[k] = v end
    end
  end
end

local function save_cfg()
  pcall(function()
    local s = 'host=' .. cfg.host .. '\ntoken=' .. cfg.token .. '\nauth=' .. cfg.auth .. '\nfull=' .. (cfg.full and '1' or '0') .. '\nsize=' .. cfg.size .. '\nimages=' .. (cfg.images and (cfg.imgtap and 'tap' or '1') or '0') .. '\nscreen=' .. cfg.screen
    -- the AI lines only once something of it is set
    ctx.storage:write('config.txt', s .. A.cfg_lines(cfg))
  end)
end

local function base_url()
  local host = cfg.host:gsub('^https?://', ''):gsub('/+$', '')
  if host == '' then return nil end
  local u = 'https://' .. host
  if cfg.token ~= '' then u = u .. '/k/' .. cfg.token end
  return u
end

------------------------------------------------------------------ network

local function request_target(path, accept)
  local base = base_url()
  if not base then return nil end
  local url = base .. path
  if multi() and acct then url = url .. (url:find('?', 1, true) and '&' or '?') .. 'acct=' .. acct end
  if cfg.full then url = url .. (url:find('?', 1, true) and '&' or '?') .. 'full=1' end
  local headers = { ['Accept'] = accept or 'application/json' }
  if cfg.auth ~= '' then
    local ok, b64 = pcall(function() return ctx.base64:encode(cfg.auth) end)
    if ok and b64 then headers['Authorization'] = 'Basic ' .. b64 end
  end
  return url, headers
end

-- the bytes of an article image, straight from the resizer URL the Worker gave (another host:
-- no Worker credentials go with it); on_done(body) or on_done(nil, err)
local function fetch_image(url, on_done, accept)
  local headers = { ['Accept'] = accept or 'image/jpeg', ['User-Agent'] = 'Mozilla/5.0 (Xteink RSS mini app)' }
  net_submit({ url = url, method = 'GET', headers = headers }, loading or 'loading image', 30000, function(resp, err)
    if err then on_done(nil, err); return end
    local st = type(resp) == 'table' and (tonumber(resp.status) or tonumber(resp.code)) or nil
    local body = type(resp) == 'table' and resp.body or nil
    if type(body) ~= 'string' or (st and st >= 400) then on_done(nil, 'HTTP ' .. tostring(st)); return end
    on_done(body)
  end, true)
end

local function request(path, on_done, label, user)
  local url, headers = request_target(path)
  if not url then note('set the host in Settings'); on_done(nil, 'no host'); return end
  keep_wifi()
  -- articles may wait for the Worker's full-text services; lists answer quickly
  local timeout = (path:find('/api/article/', 1, true) or path:find('/api/read?', 1, true)) and 60000 or 30000
  net_submit({ url = url, method = 'GET', headers = headers }, label or ('loading ' .. short(path, 30)), timeout, function(resp, err)
    if err then on_done(nil, err); return end
    if type(resp) ~= 'table' then on_done(nil, 'no response'); return end
    local st = tonumber(resp.status) or tonumber(resp.code)
    local body = resp.body
    if resp.error and not body then on_done(nil, tostring(resp.error)); return end
    if st and st >= 400 then on_done(nil, 'HTTP ' .. st .. ' ' .. short(body or '', 40)); return end
    if type(body) ~= 'string' then on_done(nil, 'empty body'); return end
    local okj, data = pcall(function() return ctx.json:decode(body) end)
    if not okj or type(data) ~= 'table' then on_done(nil, 'bad json: ' .. short(body, 40)); return end
    if data.error then on_done(nil, tostring(data.error)); return end
    note_accounts(data, body, path)
    on_done(data, nil, body)
  end, user)
  refresh()
end

local function cache_write(name, s) pcall(function() ctx.storage:write(name, s) end) end
local function cache_read(name)
  local ok, s = pcall(function() return ctx.storage:read(name) end)
  if ok and type(s) == 'string' then return s end
  return nil
end

-- Offline copies of articles: the CACHE_KEEP most recently opened stay, older ones are removed.
-- cache_idx.txt lists them, oldest first; copies made before that list existed go in front.
local CACHE_KEEP, CACHE_IDX = 100, 'cache_idx.txt'
local cache_names = nil
local clear_armed = false            -- Settings: the first tap on the offline row asks for a second
local function is_copy(n) return n:match('^a%d+i?%.txt$') or n:match('^x%d+_a%d+i?%.txt$') or n:match('^b%x+i?%.txt$') end
local function copies()
  if cache_names then return cache_names end
  cache_names = {}
  local raw = cache_read(CACHE_IDX)
  if raw then
    for n in raw:gmatch('[^\n]+') do cache_names[#cache_names + 1] = n end
  else
    local ok, t = pcall(function() return ctx.storage:list() end)
    for _, e in ipairs((ok and type(t) == 'table') and t or {}) do
      local n = type(e) == 'table' and e.name or e
      if type(n) == 'string' and is_copy(n) then cache_names[#cache_names + 1] = n end
    end
    table.sort(cache_names)
  end
  return cache_names
end
local function cache_remove(name) pcall(function() ctx.storage:remove(name) end) end
local function cache_save()
  cache_write(CACHE_IDX, table.concat(cache_names, '\n'))
end
-- name was just read or written: it moves to the end, the oldest beyond CACHE_KEEP go
local function cache_touch(name)
  local out = {}
  for _, n in ipairs(copies()) do if n ~= name then out[#out + 1] = n end end
  out[#out + 1] = name
  while #out > CACHE_KEEP do cache_remove(table.remove(out, 1)) end
  cache_names = out
  cache_save()
end
local function cache_clear()
  for _, n in ipairs(copies()) do cache_remove(n) end
  cache_names = {}
  cache_save()
end

------------------------------------------------------------------ text layout

-- fk names the font (wrap_para's font name or size): the same word is wider in a bigger font
local function measure_fk(font, s, fk)
  local key = tostring(fk or '') .. '\1' .. s
  local w = measure_cache[key]
  if w then return w end
  local ok, m = pcall(function() return font:measure(s) end)
  w = (ok and type(m) == 'number') and m or (#s * 11)
  measure_cache[key] = w
  return w
end

-- wrap one paragraph into lines no wider than width using the font's measure;
-- each line is appended to out as { s = text, f = fname, h = line height, x = indent }
-- an address (no spaces) cut into lines that fit width in the small font, preferably after
-- / . - ? & =; at most max_lines, the last one ending in "~" when the address is longer
local function wrap_address(s, width, max_lines)
  local font = ctx.fonts and ctx.fonts.small
  local function wd(t)
    local ok, m = pcall(function() return font:measure(t) end)
    return (ok and type(m) == 'number') and m or (#t * 11)
  end
  local lines = {}
  while #s > 0 and #lines < max_lines do
    if wd(s) <= width then lines[#lines + 1] = s; return lines end
    local n = 1
    while n < #s and wd(s:sub(1, n + 1)) <= width do n = n + 1 end
    if #lines == max_lines - 1 then lines[#lines + 1] = s:sub(1, math.max(1, n - 1)) .. '~'; return lines end
    local cut = n
    for i = n, math.max(1, n - 12), -1 do
      if s:sub(i, i):match('[/%.%-%?&=]') then cut = i; break end
    end
    lines[#lines + 1] = s:sub(1, cut)
    s = s:sub(cut + 1)
  end
  return lines
end

-- base (optional): the byte offset of para in the article's text; each line then carries the
-- offset of each of its words (wo) and the document (dk), for highlights (highlights.lua)
local function wrap_para(out, para, fname, width, indent, base, dk, lat)
  local font = font_of(fname)
  local okl, lh = pcall(function() return font.line_height end)
  lh = (okl and tonumber(lh)) or (type(fname) == 'number' and fname * 5 // 4) or (fname == 'large' and 30 or fname == 'small' and 20 or 24)
  local lk = nil                -- the line's link marks: { {a = byte in its text, link} }
  local function push(s, wo) out[#out + 1] = { s = s, f = fname, h = lh, x = indent, wo = wo, dk = wo and dk or nil, lk = lk }; lk = nil end
  local function mark(word, off, a)
    local l = word:sub(1, 5) == '[URL]' and LX.mod.word(lat, off)
    if l then lk = lk or {}; lk[#lk + 1] = { a = a, link = l } end
  end
  if not font then push(para); return end
  local line, lw, wo = '', 0, base and {} or nil
  local function measure(f, t) return measure_fk(f, t, fname) end
  local space_w = measure(font, ' ')
  for at, word in para:gmatch('()(%S+)') do
    local off = base and (base + at - 1)
    local ww = measure(font, word)
    if ww > width then
      -- long word: flush and split by characters
      if line ~= '' then push(line, wo); line, lw = '', 0 end
      local piece, pstart = '', off
      for ch in word:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        if measure(font, piece .. ch) > width then
          push(piece, base and { pstart } or nil)
          pstart = pstart and (pstart + #piece)
          piece = ch
        else piece = piece .. ch end
      end
      line, lw, wo = piece, measure(font, piece), base and { pstart } or nil
    elseif line == '' then line, lw, wo = word, ww, base and { off } or nil; mark(word, off, 1)
    elseif lw + space_w + ww <= width then
      mark(word, off, #line + 2)
      line, lw = line .. ' ' .. word, lw + space_w + ww
      if wo then wo[#wo + 1] = off end
    else push(line, wo); line, lw, wo = word, ww, base and { off } or nil; mark(word, off, 1) end
  end
  if line ~= '' then push(line, wo) end
end

-- paragraphs come separated by blank lines; "# " marks a heading, "> " a quote, "• " a list item
local function layout_article(data)
  pcall(function() ctx.budget:extend() end)   -- a long article takes more than a callback's 1000 ms
  art.data = data               -- kept, so turning the screen can lay it out again
  measure_cache = {}
  local out = {}
  local function gap(h) out[#out + 1] = { s = '', f = 'small', h = h, x = 0 } end
  local S = st()
  wrap_para(out, data.title or '', S.title, W - 24, 0)
  local meta = ((data.feed or '') ~= '' and (data.feed .. '  ') or '') .. (data.date or '') .. ((data.source or 'feed') ~= 'feed' and ('  [' .. data.source .. ']') or '')
  if meta ~= '' then wrap_para(out, meta, S.meta, W - 24, 0) end
  -- when the title is no bigger than the text, a rule under it keeps it apart
  if S.rule then gap(8); out[#out + 1] = { s = '', f = 'small', h = 6, x = 0, rule = true } end
  gap(14)
  local text, hltext, lmarks = LX.mod.prepare(data.text or '', data.links)
  local dk = 's' .. (art.off or (tostring(art.id):match('^l') and art.id) or ('c' .. (acct or '1') .. '_' .. tostring(art.id)))
  local info = {}
  for _, im in ipairs(type(data.images) == 'table' and data.images or {}) do
    if type(im) == 'table' and im.n then info[tonumber(im.n)] = im end
  end
  for pstart, raw_para in (text .. '\n\n'):gmatch('()(.-)\n\n') do
    local pbase = pstart + #raw_para:match('^\n*')
    local para = raw_para:gsub('^\n+', ''):gsub('\n+$', '')  -- Lua 5.5: loop variables are const
    local imgn = tonumber(para:match('^%[%[img:(%d+)%]%]$'))
    if imgn then
      local im = info[imgn]
      if im and tonumber(im.w) and tonumber(im.h) then
        local iw, ih, isrc = tonumber(im.w), tonumber(im.h), tostring(im.src or '')
        local room = H - TOP - 52            -- a picture fits on one page (in landscape: smaller)
        if ih > room then
          iw, ih = math.max(16, iw * room // ih), room
          isrc = isrc:gsub('([?&]w=)%d+', '%1' .. iw):gsub('([?&]h=)%d+', '%1' .. ih)
        end
        out[#out + 1] = { s = '', f = 'small', h = ih + 12, x = 0, img = imgn, iw = iw, ih = ih, src = isrc }
      end
    elseif para ~= '' then
      for lat, line in (para .. '\n'):gmatch('()([^\n]*)\n') do
        local b = pbase + lat - 1
        if line:sub(1, 2) == '# ' then wrap_para(out, line:sub(3), S.head, W - 24, 0, b + 2, dk, lmarks)
        elseif line:sub(1, 2) == '> ' then wrap_para(out, line:sub(3), S.body, W - 48, 24, b + 2, dk, lmarks)
        elseif line:sub(1, 4) == '• ' then wrap_para(out, line, S.body, W - 40, 16, b, dk, lmarks)  -- the bullet is 3 UTF-8 bytes
        elseif line ~= '' then wrap_para(out, line, S.body, W - 24, 0, b, dk, lmarks) end
      end
      gap(10)
    end
  end
  -- the article's link as a QR code under a rule (drawn by draw_source_line; just the address
  -- when no QR can be made)
  local url = type(data.url) == 'string' and data.url or ''
  if url:match('^https?://') then
    local addr = wrap_address(url:gsub('^https?://', ''):gsub('^www%.', ''), W - 24, 3)
    gap(6)
    out[#out + 1] = { s = '', f = 'small', h = 6, x = 0, rule = true }
    out[#out + 1] = { s = '', f = 'small', h = 30 + K.QR_PX + 12 + #addr * 22, x = 0, source = url, addr = addr }
  end
  -- paginate by height
  art.lines = out
  art.starts = { 1 }
  local avail, used = H - TOP - 40, 0
  for i, ln in ipairs(out) do
    if used + ln.h > avail and used > 0 then art.starts[#art.starts + 1] = i; used = 0 end
    used = used + ln.h
  end
  art.pages = #art.starts
  art.page = 1
  art.title = data.title or ''
  if HL then
    HL.doc(dk, { text = hltext, title = data.title or art.title, kind = 'article',
      site = data.feed or art.feed,
      pct = function(o) return #text > 0 and math.floor((o - 1) * 100 / #text) or 0 end })
  end
end

------------------------------------------------------------------ loaders

-- The list keeps every page fetched so far in list.items and shows LIST_N rows from list.top.
-- Next (button, side key or swipe) on the last screen fetches the following page while the
-- Worker says there is more, and appends it; the new rows start on the next screen.

local function list_cache_name(page)
  local n = list.n or LIST_N
  -- a tag name may hold any character: hex for anything but letters and digits
  local id = tostring(list.id or '0'):gsub('[^%w]', function(ch) return string.format('_%02x', ch:byte()) end)
  return cpre() .. 'l_' .. list.kind .. '_' .. id .. '_' .. page .. (n ~= 12 and ('n' .. n) or '') .. '.txt'
end


local function open_list(kind, id, title)
  list.kind, list.id, list.title, list.page = kind, id, title or kind, 0
  list.items, list.has_more, list.cached, list.top = {}, false, false, 1
  list['local'] = nil
  preview = nil
  screen = 'list'
end

-- Each row's tag_line, read from the answer's text rather than the decoded table: on the reader
-- the preview showed no tags while list items carried them as an array, so the decoded table
-- is not trusted with them. The Worker writes "id" first in every item and "tag_line" after it.
local function raw_tag_lines(items, raw)
  if type(raw) ~= 'string' then return end
  local found = {}
  for id, line in raw:gmatch('"id":"(%d+)",[^{}]-"tag_line":"(.-)"[,}]') do
    found[id] = line
  end
  for _, it in ipairs(items) do
    local line = found[tostring(it.id)]
    if line then it.tag_line = (line:gsub('\\(.)', '%1')) end
  end
end

local function apply_page(page, data, append, raw)
  local items = data.items or {}
  raw_tag_lines(items, raw)
  if append then
    local seen = {}
    for _, it in ipairs(list.items) do seen[tostring(it.id)] = true end
    for _, it in ipairs(items) do
      if not seen[tostring(it.id)] then list.items[#list.items + 1] = it end
    end
  else
    list.items, list.top = items, 1
  end
  -- keep the heap in check on very long sessions: drop the oldest rows, keep the view in place
  local extra = #list.items - K.LIST_MAX_ITEMS
  if extra > 0 then
    for _ = 1, extra do table.remove(list.items, 1) end
    list.top = math.max(1, list.top - extra)
  end
  list.page = page
  list.has_more = data.has_more and true or false
end

-- after(ok) runs once the page is in list.items (from the network or the offline cache)
local function fetch_page(page, append, after, retried)
  local path = '/api/list?kind=' .. list.kind .. '&page=' .. page .. '&n=' .. (list.n or LIST_N)
  if list.id then path = path .. '&id=' .. urlenc(list.id) end
  if not append then list.err = nil end
  local kind, lid = list.kind, list.id
  request(path, function(data, err, raw)
    if list.kind ~= kind or list.id ~= lid then return end   -- left for another list meanwhile
    local ok = false
    if not data and not retried then          -- a hiccup (Wi-Fi waking up, a slow server): once more
      fetch_page(page, append, after, true)
      return
    end
    if data then
      apply_page(page, data, append, raw)
      list.title = data.title or list.title
      list.cached = false
      note('')
      if raw then cache_write(list_cache_name(page), raw) end
      ok = true
    else
      local raw = cache_read(list_cache_name(page))
      local okj, data2 = pcall(function() return ctx.json:decode(raw) end)
      if raw and okj and type(data2) == 'table' then
        apply_page(page, data2, append, raw)
        list.cached = true
        note('offline: ' .. short(err, 30))
        ok = true
      else
        note(short(err, 44))
        if not append then list.err = err end
      end
    end
    if after then after(ok) end
  end)
end

------------------------------------------------------------------ sources and feeds on the reader

local function tz()
  local ok, t = pcall(function() return ctx.clock:now() end)
  return (ok and type(t) == 'table' and tonumber(t.offset_minutes)) or 0
end

local function reload_colls()
  Lib.forget()
  coll_list = Lib.collections()
  if coll then coll = Lib.collection(coll.file) end
end

-- the menu's sources: CommaFeed (one entry per account) when a Worker is set, then the collections
local function sources()
  local out = {}
  if cfg.host ~= '' and has_cf then
    if multi() then
      for _, a in ipairs(accounts) do out[#out + 1] = { kind = 'cf', id = a.id, label = a.label } end
    else
      out[#out + 1] = { kind = 'cf', label = 'CommaFeed' }
    end
  end
  for _, c in ipairs(coll_list) do out[#out + 1] = { kind = 'local', file = c.file, label = c.title } end
  return out
end

-- the collection open (its feeds screen, a feed's articles), or nil
local function cur_coll()
  if where == 'local' then return coll end
  return nil
end

local LIST_KIND = { unread = 'unread', starred = 'starred', all = 'all', feed = 'feed' }

local function show_local_rows(keep_top)
  local c = cur_coll()
  local rows = c and Lib.items(c, LIST_KIND[list.kind] or 'all', list.id) or {}
  local off = tz()
  local kept = {}
  for i, r in ipairs(rows) do
    if i > K.LIST_MAX_ITEMS then break end
    r.date = F.format_date(r.d, off)
    kept[#kept + 1] = r
  end
  list.items, list.has_more, list.cached = kept, false, false
  if not keep_top or list.top > #kept then list.top = 1 end
end

local fill_local_feeds        -- defined with the feeds screen

-- the feed whose articles are open; the list follows when it comes in
local function refresh_local(force)
  if not cur_coll() or not list.id then return end
  keep_wifi()
  Lib.refresh({ feeds = { { url = list.id } } }, force, function()
    if screen == 'list' and list['local'] and not preview then show_local_rows(true) end
    if screen == 'feeds' and feeds['local'] then fill_local_feeds() end
    refresh()
  end, function(changed, failed, n)
    if n == 0 then note('up to date')
    elseif failed > 0 then note('the feed could not be loaded')
    else note('') end
    refresh()
  end)
end

local function open_local_list(kind, id, title)
  list.kind, list.id, list.title, list.page = kind, id, title or kind, 1
  list.items, list.has_more, list.cached, list.top, list.err = {}, false, false, 1, nil
  list['local'] = true
  preview = nil
  screen = 'list'
  show_local_rows(false)
  refresh_local(false)
end

-- first page, or Reload; the page size from now on is the rows that fit
local function fetch_list() list['local'] = nil; list.n = LIST_N; fetch_page(1, false) end
local function load_more(after)
  if list.has_more and not busy() then fetch_page(list.page + 1, true, after); return true end
  return false
end

local open_local_article      -- feeds on the reader: below

local function open_article(item)
  LX.stack, LX.want = {}, nil
  art.off = nil
  if item.off then OFR.open(item); return end
  if item['local'] then open_local_article(item); return end
  art.id, art.title, art.feed, art.date = tostring(item.id), item.title or '', item.feed or '', item.date or ''
  art.lines, art.starts, art.page, art.pages, art.cached = {}, { 1 }, 1, 1, false
  art.from_preview = nil
  screen = 'article'
  release_images()
  local cname = cpre() .. 'a' .. art.id .. (cfg.images and 'i' or '') .. '.txt'
  local cached = cache_read(cname)
  if cached then
    local okj, data = pcall(function() return ctx.json:decode(cached) end)
    if okj and type(data) == 'table' then
      layout_article(data); art.cached = true; note('cached'); cache_touch(cname); load_page_images()
      -- the copy is from an earlier visit: mark it read again if it is unread now (offline: no matter)
      if not item.read then item.read = true; request('/api/mark/' .. art.id .. '?read=1', function() end, 'marking read') end
      return
    end
  end
  local id = art.id
  request('/api/article/' .. art.id .. '?max=' .. TEXT_MAX .. '&mark=1' .. (cfg.images and '&images=1' or '') .. '&links=1', function(data, err, raw)
    if art.id ~= id then return end                 -- another article was opened meanwhile
    if data then
      layout_article(data); note('')
      load_page_images()
      if raw then cache_write(cname, raw); cache_touch(cname) end
      item.read = true
    else
      note(short(err, 44))
    end
  end)
end

-- An article of a feed on the reader: its own text when the feed carries it, else the full text
-- through the Worker (when Full text is on), else the summary, saying how to get more.
open_local_article = function(item)
  LX.stack, LX.want = {}, nil
  art.id = 'l' .. F.hash(item.feed_url .. '|' .. item.id)
  art.title, art.feed, art.date = item.title or '', item.feed or '', item.date or ''
  art.lines, art.starts, art.page, art.pages, art.cached = {}, { 1 }, 1, 1, false
  art.from_preview = nil
  screen = 'article'
  release_images()
  if not item.read then Lib.mark(item, 'r', true) end
  local function show(text, imgs, source, links)
    layout_article({ title = item.title, feed = item.feed, date = item.date, url = item.url, text = text, images = imgs, source = source, links = links })
    load_page_images()
  end
  local summary = (item.excerpt and item.excerpt ~= '') and item.excerpt or '(no summary in the feed)'
  local html = item.has_text and not item.via_worker and Lib.content(item) or nil
  if html and not cfg.full then
    local imgs = cfg.images and {} or nil
    local lk = {}
    show(F.html_to_text(html, TEXT_MAX, imgs, item.url, lk), imgs, nil, lk)
    return
  end
  local worker = base_url() ~= nil
  if worker and item.url and (cfg.full or item.via_worker) then
    local path = cfg.full and ('/api/read?max=' .. TEXT_MAX .. '&url=' .. urlenc(item.url))
      or ('/api/feed?url=' .. urlenc(item.feed_url) .. '&id=' .. urlenc(item.id) .. '&max=' .. TEXT_MAX)
    if cfg.images then path = path .. '&images=1' end
    local cname = 'b' .. F.hash(path) .. (cfg.images and 'i' or '') .. '.txt'   -- as before links: old copies stay found
    path = path .. '&links=1'
    local cached = cache_read(cname)
    local okj, data = false, nil
    if cached then okj, data = pcall(function() return ctx.json:decode(cached) end) end
    if okj and type(data) == 'table' then
      data.title, data.feed, data.date, data.url = item.title, item.feed, item.date, item.url
      layout_article(data); art.cached = true; note('cached'); cache_touch(cname); load_page_images()
      return
    end
    local id = art.id
    request(path, function(d, err, raw)
      if art.id ~= id then return end
      if d and type(d.text) == 'string' and d.text ~= '' then
        d.title, d.feed, d.date, d.url = item.title, item.feed, item.date, item.url
        layout_article(d); note('')
        load_page_images()
        if raw then cache_write(cname, raw); cache_touch(cname) end
      elseif html then                                -- the feed's own text, when the service fails
        local imgs = cfg.images and {} or nil
        local lk = {}
    show(F.html_to_text(html, TEXT_MAX, imgs, item.url, lk), imgs, nil, lk)
        note('full text: ' .. short(err or 'nothing found', 30))
      else
        show(summary .. '\n\n(The full text could not be loaded: ' .. short(err or 'nothing found', 40) .. '.)')
      end
    end, cfg.full and 'loading the full text' or 'loading the article')
    return
  end
  if html then
    local imgs = cfg.images and {} or nil
    local lk = {}
    show(F.html_to_text(html, TEXT_MAX, imgs, item.url, lk), imgs, nil, lk)
    return
  end
  if cfg.full then
    show(summary .. '\n\nOnly a summary is in this feed. The whole article needs a Worker: see Settings, Full text.')
  else
    show(summary .. '\n\nOnly a summary is in this feed.' .. (worker and ' Full text in Settings fetches the whole article through your Worker.' or ''))
  end
end

------------------------------------------------------------------ offline articles
-- Articles kept on the card to read without Wi-Fi (tools/gamekit/offline.lua holds them, the
-- boxes and the queue): CommaFeed ones as c<account>_<id>, feeds on the reader as l<hash of feed
-- and item>. Each keeps where it came from (src, acct, item_id, feed_url) in the module's index.
-- in the offline articles (and an article or the AI questions opened from them) Wi-Fi is not
-- kept up: the keep is let go once, unless a request is under way (a request keeps it itself)
function OFR.offline_mode()
  return screen == 'offline' or list.kind == 'offline' and (screen == 'list' or screen == 'article' or screen == 'chat'
    or screen == 'aimenu' or screen == 'aiask')
end
function OFR.wifi()
  if not OFR.offline_mode() then if OFR.awake then keep_wifi() end; return end
  if wifi_kept_at ~= false and not net_active and #net_queue == 0 then
    wifi_kept_at = false                             -- the next keep_wifi() calls the host again
    pcall(function() ctx.net:keep_wifi(1) end)
  end
end
OFR.names = {}               -- feed address -> its name in a collection, for downloaded rows

-- a request in account a (the URL is made at once, so the current account is set back at once)
function OFR.req(a, path, cb, label)
  local saved = acct
  if multi() and a then acct = a end
  request(path, cb, label)
  acct = saved
end

function OFR.decode(raw)
  if not raw then return nil end
  local ok, d = pcall(function() return ctx.json:decode(raw) end)
  return (ok and type(d) == 'table') and d or nil
end

-- a list row as the module keeps it
function OFR.wrap(it, src, a)
  if src == 'local' then
    return { id = 'l' .. F.hash(it.feed_url .. '|' .. it.id), item_id = it.id, src = 'local', feed_url = it.feed_url,
      title = it.title, feed = it.feed, day = it.date or '', url = it.url, excerpt = it.excerpt,
      has_text = it.has_text, via_worker = it.via_worker }
  end
  return { id = 'c' .. a .. '_' .. tostring(it.id), item_id = tostring(it.id), src = 'cf', acct = a,
    title = it.title, feed = it.feed, day = it.date or '', url = it.url, excerpt = it.excerpt }
end
function OFR.of_row(it)
  if it.off then return it end
  if it['local'] then return OFR.wrap(it, 'local') end
  return OFR.wrap(it, 'cf', acct or '1')
end

-- the text open_local_article would show, as an article: the full text through the Worker when
-- that is how the article is read, else the feed's own text, else the summary; done(a) or done(nil, err)
function OFR.local_text(w, done)
  local html = w.has_text and not w.via_worker and Lib.content({ feed_url = w.feed_url, id = w.item_id }) or nil
  local function art_of(text, source, images)
    return { title = w.title, feed = w.feed, date = w.day, url = w.url, text = text, source = source, images = images }
  end
  local function from_html()                         -- the feed's own text (Images on: with its pictures' places)
    local imgs = cfg.images and {} or nil
    local lk = {}
    local a = art_of(F.html_to_text(html, TEXT_MAX, imgs, w.url, lk), nil, imgs)
    a.links = lk
    return a
  end
  local summary = ((w.excerpt or '') ~= '' and w.excerpt or '(no summary in the feed)') .. '\n\nOnly a summary is in this feed.'
  if base_url() and w.url and (cfg.full or w.via_worker) then
    local path = cfg.full and ('/api/read?max=' .. TEXT_MAX .. '&url=' .. urlenc(w.url))
      or ('/api/feed?url=' .. urlenc(w.feed_url) .. '&id=' .. urlenc(w.item_id) .. '&max=' .. TEXT_MAX)
    if cfg.images then path = path .. '&images=1' end
    path = path .. '&links=1'
    request(path, function(d, err)
      if d and type(d.text) == 'string' and d.text ~= '' then local a = art_of(d.text, d.source, cfg.images and d.images or nil); a.links = d.links; done(a)
      elseif html then done(from_html())
      elseif err and OF.net_error(err) then done(nil, err)
      else done(art_of(summary)) end
    end, 'saving offline')
    return
  end
  done(html and from_html() or art_of(summary))
end

-- the newest n of a feed on the reader, fetched first (when due); a feed that cannot be loaded
-- still gives what it had
function OFR.local_list(url, n, unread, done)
  Lib.refresh({ feeds = { { url = url } } }, false, nil, function()
    local r = Lib.feed(url)
    local out, name = {}, OFR.names[url] or r.title or url
    for _, it in ipairs(r.items) do
      if #out >= n then break end
      if not (unread and it.r) then
        out[#out + 1] = OFR.wrap({ id = it.id, feed_url = url, title = it.t, feed = name, date = F.format_date(it.d, tz()),
          url = it.l, excerpt = it.x, has_text = it.c, via_worker = it.w }, 'local')
      end
    end
    if #out == 0 and r.error then done(nil, tostring(r.error)) else done(out) end
  end)
end

-- highlights (tools/gamekit/highlights.lua): HL the module, HLX this app's side of it
HL = require('highlights').new({
  read = cache_read, write = cache_write,
  public = function() local ok, f = pcall(function() return ctx.files:folder('Public') end); return ok and f or nil end,
  now = function() local ok, t = pcall(function() return ctx.clock:now() end); return ok and type(t) == 'table' and t or {} end,
  measure = function(f, s) return measure_fk(font_of(f), s, f) end,
  note = note, refresh = refresh, fit = fit, dims = function() return W, H end,
  has_next = function() if screen == 'chat' then return UI.has_next() end; return art.page < art.pages end,
  ai_on = function() return UI.on() end, ask_ai = function(p, mode) UI.open(p, mode) end,
})

-- links in articles (tools/gamekit/links.lua): "[URL]" marks, the box, its QR code
LX.mod = require('links')
LX.box = LX.mod.new({
  font = font_of, small = 'small',
  measure = function(k, s) return measure_fk(font_of(k), s, k) end,
  line_h = function(k) local f = font_of(k); local ok, h = pcall(function() return f.line_height end); return ok and tonumber(h) or 24 end,
  dims = function() return W, H end,
  qr = function(u) return ctx.qr:encode(u) end,
  refresh = refresh,
})

OF = require('offline').new({
  read = cache_read, write = cache_write, remove = cache_remove, pre = function() return '' end,
  encode = function(a) local ok, s = pcall(function() return ctx.json:encode(a) end); return ok and s or '' end,
  decode = OFR.decode,
  row_meta = function(it)
    it.read = (it.progress or 0) >= 0.95             -- the list's "*": not read to the end yet
    local pct = math.floor((it.progress or 0) * 100 + 0.5)
    return (it.day or '') .. (pct > 0 and ('  ' .. pct .. '%') or '')
  end,
  -- with Images on, a copy keeps where its pictures are and their addresses (not the pictures:
  -- in the offline articles each loads only on a tap, when there is Wi-Fi)
  copy = function(w)                                   -- a recently opened copy
    if w.src ~= 'cf' then return nil end
    local a = OFR.decode(cache_read(((w.acct or '1') ~= '1' and ('x' .. w.acct .. '_') or '') .. 'a' .. w.item_id
      .. (cfg.images and 'i' or '') .. '.txt'))
    if a then a.accounts = nil; if not cfg.images then a.images = nil end end
    return a
  end,
  fetch = function(w, done)
    if w.src == 'local' then OFR.local_text(w, done); return end
    OFR.req(w.acct, '/api/article/' .. urlenc(w.item_id) .. '?max=' .. TEXT_MAX .. (cfg.images and '&images=1' or '') .. '&links=1', function(d, err)
      if not d then done(nil, err); return end
      d.accounts = nil
      if not cfg.images then d.images = nil end
      done(d)
    end, 'saving offline')
  end,
  list = function(kind, id, n, done)                   -- kind: 'local' (id: the feed) or 'cf|<account>|<list kind>'
    local unread = OFR.prefs().unread
    if kind == 'local' then OFR.local_list(id, n, unread, done); return end
    local a, k = kind:match('^cf|([^|]*)|(%w+)$')
    local p = '/api/list?kind=' .. k .. '&page=1&n=' .. n .. (id and ('&id=' .. urlenc(id)) or '')
    if not unread and (k == 'category' or k == 'feed') then p = p .. '&read=all' end
    OFR.req(a, p, function(d, err)
      if not d then done(nil, err); return end
      local out = {}
      for _, it in ipairs(d.items or {}) do out[#out + 1] = OFR.wrap(it, 'cf', a) end
      done(out)
    end, 'asking for the list')
  end,
  send = function(act, id, done)                       -- 'read' of a CommaFeed article
    local a, item = tostring(id):match('^c([^_]+)_(.+)$')
    if act ~= 'read' or not a then done(); return end
    OFR.req(a, '/api/mark/' .. urlenc(item) .. '?read=1', function(_, err) done(err) end, 'marking read')
  end,
  extra_out = function(it)
    local function esc(v) return (tostring(v or ''):gsub('[|%%]', function(c) return string.format('%%%02X', c:byte()) end)) end
    return table.concat({ it.src or '', esc(it.acct), esc(it.item_id), it.has_text and '1' or '', it.via_worker and '1' or '', esc(it.feed_url) }, '|')
  end,
  extra_in = function(it, s)
    local f = {}
    for v in (s .. '|'):gmatch('([^|]*)|') do f[#f + 1] = (v:gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16)) end)) end
    it.src, it.acct, it.item_id = f[1] or '', (f[2] or '') ~= '' and f[2] or nil, f[3] or it.id
    it.has_text, it.via_worker, it.feed_url = f[4] == '1', f[5] == '1', (f[6] or '') ~= '' and f[6] or nil
    it.off = true
  end,
  note = note, refresh = refresh, short = short, wide = wide, fit = fit, dims = function() return W, H end,
})

-- an offline article: from the card, where it was left; it is marked read where it came from
-- (CommaFeed: now, or when the network is back)
function OFR.open(it)
  local a = OF.article(it.id)
  if not a then note('the offline copy is missing'); return end
  art.id, art.title, art.feed, art.date = it.id, it.title or '', it.feed or '', it.day or ''
  art.lines, art.starts, art.page, art.pages, art.cached = {}, { 1 }, 1, 1, true
  art.from_preview, art.off = nil, it.id
  screen = 'article'
  release_images()
  layout_article(a)
  local p = it.progress or 0
  if p > 0 and p < OF.READ_AT then art.page = math.max(1, math.min(art.pages, math.floor(p * art.pages + 0.5))) end
  note('offline')
  if it.src == 'local' and it.feed_url then
    for _, x in ipairs(Lib.feed(it.feed_url).items) do
      if x.id == it.item_id then
        if not x.r then Lib.mark({ feed_url = it.feed_url, id = it.item_id }, 'r', true) end
        break
      end
    end
  elseif it.src == 'cf' and it.acct then
    OFR.req(it.acct, '/api/mark/' .. urlenc(it.item_id) .. '?read=1', function(_, err)
      if err and OF.net_error(err) then OF.queue('read', it.id) end
    end, 'marking read')
  end
end

-- the page reached, kept as the article's progress
function OFR.leave()
  if art.off then OF.update(art.off, art.page / math.max(1, art.pages)) end
end

-- the Offline menu's choice (offsel.txt): articles per list, only unread, the chosen feeds
function OFR.prefs()
  if not OFR.sel then
    local d = OFR.decode(cache_read('offsel.txt')) or {}
    OFR.sel = { each = d.each == 5 and 5 or d.each == 20 and 20 or 10, unread = d.unread ~= false,
                sel = type(d.sel) == 'table' and d.sel or {} }
  end
  return OFR.sel
end
function OFR.save()
  local ok, s = pcall(function() return ctx.json:encode(OFR.sel) end)
  if ok and s then cache_write('offsel.txt', s) end
end

function OFR.show_list()
  list.items = OF.rows()
  if list.top > #list.items then list.top = 1 end
end
function OFR.open_list()
  list.kind, list.id, list.title, list.page = 'offline', nil, 'Offline articles', 1
  list.has_more, list.cached, list.top, list.err = false, false, 1, nil
  list['local'] = nil
  preview = nil
  screen = 'list'
  OFR.show_list()
end

local function fetch_feeds(retried)
  feeds['local'] = nil
  screen = 'feeds'
  feeds.items, feeds.top, feeds.err = {}, 1, nil
  request('/api/feeds', function(data, err, raw)
    if not data and not retried then fetch_feeds(true); return end   -- once more before giving up
    if data then feeds.items = data.items or {}; note(''); if raw then cache_write(cpre() .. 'feeds.txt', raw) end
    else
      local raw2 = cache_read(cpre() .. 'feeds.txt')
      local okj, d2 = pcall(function() return ctx.json:decode(raw2) end)
      if raw2 and okj and type(d2) == 'table' then feeds.items = d2.items or {}; note('offline: ' .. short(err, 30))
      else note(short(err, 44)); feeds.err = err end
    end
  end)
end

-- a collection's feeds screen: Add feed, then the folders of the open folder (feeds.path) and its
-- feeds, each with its unread count (from the index: no feed's file is read here); a feed that
-- could not be loaded last time says so
local function under(f, path)
  local p = f.path or {}
  if #p < #path then return false end
  for i, n in ipairs(path) do if p[i] ~= n then return false end end
  return true
end

fill_local_feeds = function()
  local c = cur_coll()
  local path = feeds.path
  local items, folders, seen = {}, {}, {}
  if #path == 0 then items[1] = { kind = 'add', name = 'Add feed' } end
  local list_feeds = {}
  for _, f in ipairs(c and c.feeds or {}) do
    if under(f, path) then
      local p = f.path or {}
      if #p == #path then list_feeds[#list_feeds + 1] = f
      else
        local name = p[#path + 1]
        if not seen[name] then seen[name] = { kind = 'folder', folder = name, n = 0 }; folders[#folders + 1] = seen[name] end
        seen[name].n = seen[name].n + 1
      end
    end
  end
  for _, d in ipairs(folders) do
    d.name = d.folder .. '/  (' .. d.n .. (d.n == 1 and ' feed)' or ' feeds)')
    items[#items + 1] = d
  end
  for _, f in ipairs(list_feeds) do
    local info = Lib.info(f.url)
    local name = (f.title and f.title ~= '' and f.title ~= f.url) and f.title or f.url
    items[#items + 1] = { id = f.url, name = name .. (info.e and '  (!)' or ''), unread = info.u or 0, ['local'] = true }
  end
  feeds.items = items
  if feeds.top > #items then feeds.top = 1 end
end

-- keep: back from a feed's articles, to the same folder and screen of rows
local function open_local_feeds(keep)
  screen = 'feeds'
  feeds['local'] = true
  feeds.err = nil
  if not keep then feeds.items, feeds.top, feeds.path = {}, 1, {} end
  fill_local_feeds()
end

-- Back in a collection's feeds: up one folder, then to the menu
local function local_feeds_back()
  if #feeds.path > 0 then
    local name = table.remove(feeds.path)
    feeds.top = 1
    fill_local_feeds()
    for i, it in ipairs(feeds.items) do
      if it.kind == 'folder' and it.folder == name then feeds.top = math.floor((i - 1) / LIST_N) * LIST_N + 1 end
    end
  else
    screen, where, coll = 'menu', nil, nil
  end
end

-- Add feed: a list of feeds to tick (from the site, or the few below without a network), or an
-- address typed in (a site, a feed or an OPML). Feeds go into the current collection; an OPML becomes one.
local BUILTIN_CATALOG = {
  { name = 'World news', feeds = {
    { title = 'BBC News', url = 'https://feeds.bbci.co.uk/news/rss.xml' },
    { title = 'The Guardian: World', url = 'https://www.theguardian.com/world/rss' },
    { title = 'NYT: Top Stories', url = 'https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml' } } },
  { name = 'Technology', feeds = {
    { title = 'Ars Technica', url = 'https://feeds.arstechnica.com/arstechnica/index' },
    { title = 'The Verge', url = 'https://www.theverge.com/rss/index.xml' },
    { title = 'Hacker News: Front Page', url = 'https://hnrss.org/frontpage' } } },
  { name = 'Science', feeds = {
    { title = 'NASA', url = 'https://www.nasa.gov/feed/' } } },
  { name = 'Culture and comics', feeds = {
    { title = 'kottke.org', url = 'https://feeds.kottke.org/main' },
    { title = 'xkcd', url = 'https://xkcd.com/rss.xml' } } },
}
local catalog = { cats = nil, cat = nil, top = 1, loading = false }
local ADD_ROWS = { { 'Choose from a list', 'list' }, { 'Type an address', 'type' } }

local function open_add() screen = 'add' end
-- Back from Add feed: to the collection's feeds it was opened from
local function add_back()
  if cur_coll() then open_local_feeds(true) else screen = 'menu' end
end

local function catalog_rows()
  if catalog.cat then return catalog.cat.feeds or {} end
  return catalog.cats or {}
end

local function open_catalog()
  screen = 'catalog'
  catalog.cat, catalog.top = nil, 1
  if catalog.cats then return end
  catalog.cats = BUILTIN_CATALOG
  catalog.loading = true
  keep_wifi()
  net_submit({ url = K.CATALOG, method = 'GET', headers = { ['Accept'] = 'application/json' } }, 'loading the list', 30000, function(resp)
    catalog.loading = false
    local body = type(resp) == 'table' and resp.body or nil
    local okj, d = false, nil
    if type(body) == 'string' then okj, d = pcall(function() return ctx.json:decode(body) end) end
    if okj and type(d) == 'table' and type(d.categories) == 'table' and #d.categories > 0 then
      catalog.cats = d.categories
      if catalog.cat then catalog.cat = nil; catalog.top = 1 end
    end
    refresh()
  end)
end

local function after_add(msg)
  reload_colls()
  note(msg)
end

-- Add feed puts feeds into the collection it was opened from (My feeds when there is no other)
local function add_target() return cur_coll() or Lib.collection(Lib.MY) end

local function catalog_toggle(f)
  local into = add_target()
  if Lib.has_feed(f.url, into.file) then
    Lib.remove_feed(into, f.url)
    after_add('removed: ' .. short(f.title, 34))
  else
    Lib.add_feed(f.url, f.title or '', f.site, into.file)
    after_add('added: ' .. short(f.title, 36))
  end
end

local function add_by_address()
  local ok, e = pcall(function()
    ctx.input:text({ title = 'Site, feed or OPML address', text = '', max_bytes = 256 }, function(c, v)
      if type(v) ~= 'string' or not v:match('%S') then refresh(); return end
      keep_wifi()
      Lib.probe(v, function(kind, d)
        if kind == 'feed' then
          local into = add_target()
          local added = Lib.add_feed(d.url, d.title or '', nil, into.file)
          after_add(added and ('added: ' .. short(d.title ~= '' and d.title or d.url, 36)) or ('already in ' .. short(into.title, 30)))
        elseif kind == 'opml' then
          local o = F.parse_opml(d.text)
          local name = (o.title ~= '' and o.title) or 'Imported feeds'
          Lib.save_collection(Lib.file_name(name), name, o.feeds)
          after_add('new collection: ' .. short(name, 24) .. ' (' .. #o.feeds .. ' feeds)')
        else
          note(short(d or 'nothing found', 44))
        end
        refresh()
      end)
      refresh()
    end)
  end)
  if not ok then note('edit ! ' .. short(e, 30)) end
end

-- A feed's menu: long-press it in a collection's Feeds
-- (one table: the main chunk is at Lua's 200 locals); removing: the feed Remove asks about
local FM = { cur = nil, removing = nil,   -- cur: { id = url, name }
  rows = { { 'Mark all as read', 'read' }, { 'Clear cache', 'clear' }, { 'Edit name', 'name' },
           { 'Edit address', 'address' }, { 'Remove', 'remove' } } }
function FM.y(i) return TOP + 96 + (i - 1) * (W > H and 62 or 70) end      -- landscape: five rows in 480

-- the copies of a feed's articles kept from the Worker (both with and without pictures)
function FM.forget(feed_url, items)
  local gone = {}
  for _, it in ipairs(items or {}) do
    local paths = { '/api/feed?url=' .. urlenc(feed_url) .. '&id=' .. urlenc(it.id or '') .. '&max=' .. TEXT_MAX }
    if it.l then paths[#paths + 1] = '/api/read?max=' .. TEXT_MAX .. '&url=' .. urlenc(it.l) end
    for _, p in ipairs(paths) do
      gone['b' .. F.hash(p) .. '.txt'] = true
      gone['b' .. F.hash(p .. '&images=1') .. 'i.txt'] = true
    end
  end
  local keep = {}
  for _, n in ipairs(copies()) do
    if gone[n] then cache_remove(n) else keep[#keep + 1] = n end
  end
  cache_names = keep
  cache_save()
end

function FM.act(what)
  local fm, c = FM.cur, cur_coll()
  if not fm or not c then return end
  local back = function() FM.cur = nil; open_local_feeds(true) end
  if what == 'read' then
    Lib.mark_all_read(fm.id); note('marked as read: ' .. short(fm.name, 30)); back()
  elseif what == 'clear' then
    FM.forget(fm.id, Lib.clear_cache(fm.id)); note('cache cleared: ' .. short(fm.name, 30)); back()
  elseif what == 'remove' then
    FM.removing = { id = fm.id, name = fm.name }; FM.cur = nil; screen = 'confirm'
  else
    local ok, e = pcall(function()
      ctx.input:text({ title = what == 'name' and 'Feed name' or 'Feed address', text = what == 'name' and fm.name or fm.id, max_bytes = 256 },
        function(_, v)
          v = type(v) == 'string' and v:gsub('^%s+', ''):gsub('%s+$', '') or ''
          if v == '' then refresh(); return end
          if what == 'name' then
            Lib.rename_feed(c, fm.id, v); note('renamed: ' .. short(v, 36))
          else
            if not v:match('^https?://') then v = 'https://' .. v end
            if v ~= fm.id then
              local done = Lib.move_feed(c, fm.id, v)
              note(done and ('new address: ' .. short(v, 32)) or ('already in ' .. short(c.title, 30)))
            end
          end
          reload_colls(); back(); refresh()
        end)
    end)
    if not ok then note('edit ! ' .. short(e, 30)) end
  end
end

-- the tag list is asked only when Tags is opened
local function fetch_tags(retried)
  screen = 'tags'
  tags.items, tags.top, tags.err = {}, 1, nil
  request('/api/tags', function(data, err, raw)
    if not data and not retried then fetch_tags(true); return end
    if data then tags.items = data.items or {}; note(''); if raw then cache_write(cpre() .. 'tags.txt', raw) end
    else
      local raw2 = cache_read(cpre() .. 'tags.txt')
      local okj, d2 = pcall(function() return ctx.json:decode(raw2) end)
      if raw2 and okj and type(d2) == 'table' then tags.items = d2.items or {}; note('offline: ' .. short(err, 30))
      else note(short(err, 44)); tags.err = err end
    end
  end, 'loading tags')
end

------------------------------------------------------------------ AI
-- The optional AI questions: tools/gamekit/aiui.lua (screens: aiset, aiprov, aimenu, chat) over
-- tools/gamekit/ai.lua (services, requests, answers). Made below, once the drawing helpers exist
-- (declared with HL near the top: the highlights' Ask AI uses it).

------------------------------------------------------------------ images
-- Article images come from the resizer URL the Worker gives (src), as greyscale JPEGs of the
-- size it announced, at most 456 px wide, so they are drawn at their own size. Only the images of the page on screen are fetched and decoded, one
-- at a time; leaving the page or the article releases them. A failed image shows "[image]".

local img_mem = {}            -- n -> { img = decoded } | { failed = true }
local img_bytes = {}          -- n -> JPEG bytes, so paging back does not download again
local img_busy = false

local function page_lines()
  local first = art.starts and art.starts[art.page] or 1
  local last = (art.starts and art.starts[art.page + 1]) and (art.starts[art.page + 1] - 1) or #art.lines
  return first, last
end

local source_qr = nil         -- { url, img } | { url, failed = true } for the open article

release_images = function()
  for _, d in pairs(img_mem) do
    if d.img then pcall(function() d.img:release() end) end
  end
  img_mem, img_bytes, img_busy = {}, {}, false
  if source_qr and source_qr.img then pcall(function() source_qr.img:release() end) end
  source_qr = nil
end

-- "Source:" with the article's link as a QR code (the firmware's own encoder, scaled up by whole
-- steps so the modules stay sharp). Anything going wrong leaves just the address as text: the
-- article itself never depends on it.
draw_source_line = function(gg, ln, y)
  local F = ctx.fonts
  gg:text(12, y + 4, 'Source:', { font = F and F.small })
  if not source_qr or source_qr.url ~= ln.source then
    if source_qr and source_qr.img then pcall(function() source_qr.img:release() end) end
    local ok, img = pcall(function() return ctx.qr:encode(ln.source) end)
    source_qr = (ok and img) and { url = ln.source, img = img } or { url = ln.source, failed = true }
  end
  local drawn = false
  if source_qr.img then
    local ok = pcall(function()
      local w = tonumber(source_qr.img.width) or 0
      local size = K.QR_PX
      if w > 0 then size = w * math.max(1, math.floor(K.QR_PX / w)) end
      gg:image(source_qr.img, math.floor((W - size) / 2), y + 30, { w = size, h = size })
    end)
    drawn = ok
    if not ok then source_qr.failed = true end
  end
  local ay = drawn and (y + 30 + K.QR_PX + 8) or (y + 30)
  for _, a in ipairs(ln.addr or {}) do gg:text(12, ay, a, { font = F and F.small }); ay = ay + 22 end
end

local function decode(n, bytes)
  if type(bytes) ~= 'string' or bytes:sub(1, 2) ~= '\255\216' then img_mem[n] = { failed = true }; return end
  -- image_decode is an optional capability: without it the picture stays a box
  if not (ctx.capabilities and ctx.capabilities.image_decode) then img_mem[n] = { failed = true }; return end
  local ok, img = pcall(function() return ctx.image:decode(bytes) end)
  if ok and img then img_mem[n] = { img = img } else img_mem[n] = { failed = true } end
end

load_page_images = function()
  if screen ~= 'article' or FULL.is_open() then return end
  local first, last = page_lines()
  local on_page = {}
  for i = first, last do
    local ln = art.lines[i]
    if ln and ln.img then on_page[ln.img] = ln end
  end
  -- keep only this page's decoded images
  for n, d in pairs(img_mem) do
    if not on_page[n] then
      if d.img then pcall(function() d.img:release() end) end
      img_mem[n] = nil
    end
  end
  if img_busy then return end
  for i = first, last do
    local ln = art.lines[i]
    if ln and ln.img and not img_mem[ln.img] and FULL.may_load(ln.img) then
      local n, id = ln.img, art.id
      if img_bytes[n] then decode(n, img_bytes[n]); refresh(); return load_page_images() end
      img_busy = true
      fetch_image(ln.src, function(body, err)
        img_busy = false
        if art.id ~= id then return end          -- another article by now
        img_bytes[n] = body
        decode(n, body)
        refresh()
        load_page_images()
      end)
      return
    end
  end
end

draw_image_line = function(gg, ln, y)
  local F = ctx.fonts
  local x = 12 + math.max(0, math.floor((W - 24 - ln.iw) / 2))
  local d = img_mem[ln.img]
  if d and d.img then
    local ok = pcall(function() gg:image(d.img, x, y + 6) end)
    if ok then return end
    d.failed = true
  end
  if d and d.failed then
    gg:text(12, y + 6, '[image]', { font = F and F.small })
  else
    gg:rect(x, y + 6, ln.iw, ln.ih)
    gg:text(x + 10, y + 16, fit(FULL.may_load(ln.img) and 'image…' or 'Tap to load the image', F and F.small, math.max(40, ln.iw - 20)),
      { font = F and F.small })
  end
end

-- A picture on the whole screen: a long press on it in an article (tools/gamekit/imgview.lua asks
-- the resizer for a copy the size of the screen, turned when it is wide; a double tap zooms).
-- Back returns.
FULL.view = require('imgview').new({
  get = function(url, accept, cb) fetch_image(url, cb, accept) end,
  decode = function(bytes, mw, mh)
    if not (ctx.capabilities and ctx.capabilities.image_decode) then return nil, 'no image decoder' end
    pcall(function() ctx.budget:extend() end)
    return ctx.image:decode(bytes, { max_w = mw, max_h = mh })
  end,
  json = function(s) return ctx.json:decode(s) end,
  refresh = function() refresh() end,
  fail = function(msg) note(msg); load_page_images() end,
})

-- the picture line under (x, y) on the article's page, its place among the article's pictures
-- and how many there are
function FULL.image_at(x, y)
  local first, last = page_lines()
  local ly = TOP + 4
  for i = first, last do
    local ln = art.lines[i]
    if not ln then break end
    if ln.img and y >= ly and y < ly + ln.h then
      local k, total = 0, 0
      for j, l in ipairs(art.lines) do
        if l.img then total = total + 1; if j <= i then k = k + 1 end end
      end
      return ln, k, total
    end
    ly = ly + ln.h
  end
end

function FULL.is_open() return FULL.view:is_open() end

-- Settings → Images: on tap (and always in the offline articles, so no picture brings Wi-Fi up
-- unasked) a picture loads only once tapped; automatic: as each page shows
function FULL.tap_mode() return cfg.images and (cfg.imgtap or OFR.offline_mode()) end
function FULL.may_load(n)
  return not FULL.tap_mode() or img_bytes[n] ~= nil or (img_bytes.want or {})[n] == true
end
-- a tap on a picture not loaded yet (on tap): it loads; true when the tap was that
function FULL.tap(x, y)
  if not FULL.tap_mode() then return false end
  local ln = FULL.image_at(x, y)
  if not ln or img_mem[ln.img] or FULL.may_load(ln.img) then return false end
  img_bytes.want = img_bytes.want or {}
  img_bytes.want[ln.img] = true
  load_page_images()
  return true
end

function FULL.open(x, y)
  local ln, k, total = FULL.image_at(x, y)
  if not ln then return end
  note('')
  -- the page's pictures make room for the big one (their bytes stay: they come back on return)
  for n, d in pairs(img_mem) do
    if d.img then pcall(function() d.img:release() end) end
    img_mem[n] = nil
  end
  FULL.view:open(ln.src, k, total, W, H)
end

function FULL.close()
  FULL.view:close()
  load_page_images()
end

function FULL.draw(gg)
  FULL.view:draw(gg, W, H, ctx.fonts)   -- its heading says when a picture is loading
end

------------------------------------------------------------------ accounts

read_accounts = function(raw)
  if type(raw) ~= 'string' then return end
  local okj, data = pcall(function() return ctx.json:decode(raw) end)
  if not okj or type(data) ~= 'table' then return end
  local found = {}
  for _, a in ipairs(type(data.accounts) == 'table' and data.accounts or {}) do
    if type(a) == 'table' and a.id ~= nil then
      found[#found + 1] = { id = tostring(a.id), label = tostring(a.label or ('Account ' .. tostring(a.id))) }
    end
  end
  accounts = found
  if data.commafeed ~= nil then has_cf = data.commafeed ~= false end
  local known = false
  for _, a in ipairs(accounts) do if a.id == acct then known = true end end
  if not known then acct = nil end
end

-- ask the Worker which accounts it serves; an older Worker answers without a list (one account)
load_accounts = function(label)
  if cfg.host == '' then return end
  accounts_fresh = true                        -- asked; note_accounts stores the answer
  local keep = acct
  acct = nil                                   -- the account list itself is not per account
  request('/api', function(data, err, raw) end, label)
  acct = keep
end

local function accounts_sig(list)
  local t = {}
  for _, a in ipairs(type(list) == 'table' and list or {}) do
    if type(a) == 'table' then t[#t + 1] = tostring(a.id) .. '=' .. tostring(a.label) end
  end
  return table.concat(t, '|')
end

-- every Worker answer passes here: one that carries the account list keeps it current (saved
-- only when it changed); the first one without it (an older Worker) makes the app ask /api once
note_accounts = function(data, raw, path)
  if type(data.accounts) == 'table' then
    accounts_fresh = true
    local cf_changed = path == '/api' and data.commafeed ~= nil and (data.commafeed ~= false) ~= has_cf
    if cf_changed or accounts_sig(data.accounts) ~= accounts_sig(accounts) then
      read_accounts(raw)
      cache_write('accounts.txt', raw)
    end
  elseif path ~= '/api' and not accounts_fresh then
    load_accounts()
  elseif path == '/api' then
    accounts_fresh = true
    read_accounts(raw)
    cache_write('accounts.txt', raw)
  end
end

------------------------------------------------------------------ drawing

local MENU = { { 'Unread', 'unread' }, { 'Starred', 'starred' }, { 'All', 'all' }, { 'Feeds', 'feeds' }, { 'Tags', 'tags' }, { 'Settings', 'settings' } }
-- { key, label, shorter label for the three columns of landscape }
local SETTINGS = { { 'host', 'Host (e.g. rss.example.workers.dev)', 'Host (your Worker)' }, { 'token', 'Path token (after /k/), or empty', 'Token (after /k/)' },
                   { 'auth', 'user:password for Basic auth, or empty', 'Login (user:password)' }, { 'full', 'Full text' }, { 'size', 'Text size' }, { 'images', 'Images in articles' },
                   { 'ai', 'AI' }, { 'cache', 'Recently opened copies (the latest ' .. CACHE_KEEP .. ' stay)', 'Recently opened (' .. CACHE_KEEP .. ')' } }

-- the menu's and Settings' cells: one column in portrait, two in landscape
local function cols() return W > H and 2 or 1 end
local function cell(i, y0, row_h, h)
  local n = cols()
  local cw = math.floor((W - 32 - (n - 1) * 16) / n)
  local r, c = (i - 1) // n, (i - 1) % n
  return 16 + c * (cw + 16), y0 + r * row_h, cw, h
end
local function menu_rect(i) return cell(i, 100, 70, 58) end

-- landscape needs ctx.screen:set_orientation (API 2.18; Studio's preview has none): Settings offers it only then
local function can_rotate()
  local ok, f = pcall(function() return ctx.screen and ctx.screen.set_orientation end)
  return ok and type(f) == 'function'
end
local function apply_orientation()
  if can_rotate() then pcall(function() ctx.screen:set_orientation(cfg.screen) end) end
end
settings_list = function()            -- Screen goes before the offline copies
  local t = {}
  for _, v in ipairs(SETTINGS) do if v[1] ~= 'cache' then t[#t + 1] = v end end
  if can_rotate() then t[#t + 1] = { 'screen', 'Screen' } end
  for _, v in ipairs(SETTINGS) do if v[1] == 'cache' then t[#t + 1] = v end end
  return t
end
-- Settings' cells: in portrait a short one shares its row with the next short one; in landscape
-- every cell is a half (two columns). setting_rows() gives { x, row, w } per setting and the rows used
local HALF = { full = true, size = true, images = true, screen = true, ai = true }
-- in portrait the cells in half take half a row; in landscape every cell takes 1/n of a row
local function grid_rows(items, half, n)
  n = (cols() > 1 and n) or 2
  local out, row, col = {}, 0, 0
  local cw = (W - 32 - (n - 1) * 16) // n
  for i, s in ipairs(items) do
    if cols() > 1 or half[s[1]] then
      if col == n then row, col = row + 1, 0 end
      out[i] = { 16 + col * (cw + 16), row, cw }
      col = col + 1
    else
      if col > 0 then row, col = row + 1, 0 end
      out[i] = { 16, row, W - 32 }
      row = row + 1
    end
  end
  return out, row + (col > 0 and 1 or 0)
end
-- landscape: three columns, so all of Settings fits in three rows
local function setting_rows() return grid_rows(settings_list(), HALF, 3) end
setting_rect = function(i)
  local r = setting_rows()[i]
  return r[1], TOP + 20 + r[2] * 96, r[3], 96
end
-- "Enter the Worker in Settings" on the full-text page: under the QR code, or in landscape
-- under the text with the QR code beside it
local function needworker_btn()
  if W > H then return 16, TOP + 56 + 88 + 24, W - 32 - 236, 58 end
  return 16, TOP + 56 + 88 + 16 + 220 + 24, W - 32, 58
end

local function bar(gg, labels)
  local F = ctx.fonts
  local n = #labels
  local bw = math.floor((W - 8) / n) - 2
  for i, l in ipairs(labels) do
    local x = 4 + (i - 1) * (bw + 2)
    gg:rect(x, 6, bw, 36)
    gg:text(x + 8, 13, l, { font = F and F.small })
  end
  gg:line(0, TOP - 4, W, TOP - 4)
  return bw
end

local function bar_hit(x, n)
  local bw = math.floor((W - 8) / n) - 2
  local i = math.floor((x - 4) / (bw + 2)) + 1
  if i >= 1 and i <= n then return i end
  return nil
end

-- an empty list: either really empty, or it could not be loaded (then say why and what to do)
local function draw_empty(gg, y, err, empty_text)
  local F = ctx.fonts
  if not err then gg:text(16, y + 20, empty_text, { font = F and F.medium }); return end
  gg:text(16, y + 20, 'Could not load this list.', { font = F and F.medium })
  gg:text(16, y + 54, short(err, wide(46)), { font = F and F.small })
  gg:text(16, y + 80, 'Check Wi-Fi, then tap Reload.', { font = F and F.small })
end

local function draw_status(gg)
  local F = ctx.fonts
  local s = (busy() and loading) or status
  if s ~= '' then gg:text(8, H - 26, short(s, wide(52)), { font = F and F.small }) end
  if ERR then gg:text(8, H - 48, short('ERR ' .. ERR, wide(52)), { font = F and F.small }) end
end

-- nothing set up yet: no Worker and an empty My feeds alone
local function first_run()
  return cfg.host == '' and #coll_list == 1 and #Lib.collection(Lib.MY).feeds == 0
end

-- the menu's rows: the sources (CommaFeed accounts and collections), the chosen one's menu, or
-- with a single source its menu at once; with none, a way to start
-- The sources: CommaFeed (a folder per account), My feeds (always, so feeds are added inside the
-- collection they go into) and the other collections, then Settings. A collection opens on its
-- feeds; CommaFeed on its own menu.
local function menu_items()
  local settings = { 'Settings', 'settings' }
  if where == 'cf' then
    local t = {}
    for i = 1, 5 do t[#t + 1] = MENU[i] end
    t[#t + 1] = settings
    t[#t + 1] = { 'Back', 'sources' }
    return t
  end
  local items = {}
  for _, src in ipairs(sources()) do items[#items + 1] = { src.label, 'src', src } end
  if not first_run() then items[#items + 1] = { 'Offline (' .. OF.count() .. ')', 'offline' } end
  items[#items + 1] = settings
  return items
end

-- a QR code of url, its modules scaled up by whole steps (kept until the screen changes)
local qr_img = nil
local function draw_qr(gg, url, x, y, px)
  if not qr_img or qr_img.url ~= url then
    if qr_img and qr_img.img then pcall(function() qr_img.img:release() end) end
    local ok, img = pcall(function() return ctx.qr:encode(url) end)
    qr_img = { url = url, img = ok and img or nil }
  end
  if not qr_img.img then return false end
  local ok = pcall(function()
    local w = tonumber(qr_img.img.width) or 0
    local size = px
    if w > 0 then size = w * math.max(1, px // w) end
    gg:image(qr_img.img, x + (px - size) // 2, y, { w = size, h = size })
  end)
  return ok
end

local function draw_menu(gg)
  local F = ctx.fonts
  local title = (where == 'cf' and multi() and acct) and ('RSS · ' .. acct_label()) or 'RSS'
  gg:text(16, 20, title, { font = F and F.large })
  local sub = first_run() and 'No feeds yet.' or (cfg.host ~= '' and cfg.host) or ''
  gg:text(16, 54, short(sub, wide(50)), { font = F and F.small })
  local items = menu_items()
  for i, m in ipairs(items) do
    local x, y, w, h = menu_rect(i)
    gg:rect(x, y, w, h)
    gg:text(x + 20, y + 16, fit(m[1], F and F.medium, w - 40), { font = F and F.medium })
  end
  if first_run() then
    local y = 100 + ((#items + cols() - 1) // cols()) * 70 + 20
    gg:text(16, y, 'Open My feeds, then Add feed: a site, or one', { font = F and F.small })
    gg:text(16, y + 22, 'from the list. CommaFeed, or full text, needs a', { font = F and F.small })
    gg:text(16, y + 44, 'Worker of your own: scan to set one up.', { font = F and F.small })
    local px = W > H and 150 or 200                -- landscape: room above the status line
    draw_qr(gg, SITE .. 'tools/worker/', (W - px) // 2, y + 76, px)
  end
  draw_status(gg)
end

local function draw_preview(gg)
  local F = ctx.fonts
  local b = preview.box
  gg:rect(b.x, b.y, b.w, b.h)
  gg:rect(b.x + 3, b.y + 3, b.w - 6, b.h - 6)
  local y = b.y + 16
  for _, ln in ipairs(preview.lines) do
    if ln.s ~= '' then gg:text(b.x + 16 + ln.x, y, ln.s, { font = font_of(ln.f) }) end
    y = y + ln.h
  end
  local btns = {}
  for _, k in ipairs({ 'off', 'star', 'read', 'tags', 'prev', 'open', 'close', 'next' }) do
    if preview[k] then btns[#btns + 1] = preview[k] end
  end
  for _, btn in ipairs(btns) do
    local shown = (btn ~= preview.prev or preview_can(-1)) and (btn ~= preview.next or preview_can(1))
    if shown then
    gg:rect(btn.x, btn.y, btn.w, btn.h)
    local f = F and (btn.small and F.small or F.medium)
    local okm, tw = pcall(function() return f:measure(btn.label) end)
    tw = (okm and type(tw) == 'number') and tw or #btn.label * 12
    gg:text(btn.x + math.floor((btn.w - tw) / 2), btn.y + 10, btn.label, { font = f })
    end
  end
end

local function draw_list(gg)
  local F = ctx.fonts
  if preview then draw_preview(gg); draw_status(gg); return end   -- the box alone, nothing above it
  bar(gg, { 'Back', 'Prev', 'Next', 'Reload' })
  local last = math.min(#list.items, list.top + LIST_N - 1)
  local range = #list.items > 0 and ('  ' .. list.top .. '-' .. last .. ' / ' .. #list.items .. (list.has_more and '+' or '')) or ''
  local who = (multi() and acct) and (acct_label() .. ' · ') or ''
  gg:text(8, TOP + 2, fit(who .. list.title .. range .. (list.cached and '  (offline)' or ''), F and F.small, W - 16), { font = F and F.small })
  local y = TOP + 26
  if #list.items == 0 and not busy() then draw_empty(gg, y, list.err, 'nothing here') end
  for i = list.top, math.min(#list.items, list.top + LIST_N - 1) do
    local it = list.items[i]
    gg:text(16, y, fit(it.title or '', F and F.medium, W - 32), { font = F and F.medium })
    gg:text(16, y + 26, fit((it.read and '' or '* ') .. (it.feed or '') .. '  ' .. (it.date or ''), F and F.small, W - 32), { font = F and F.small })
    gg:line(16, y + 54, W - 16, y + 54)
    y = y + 58
  end
  draw_status(gg)
end

local function draw_feeds(gg)
  local F = ctx.fonts
  local feeds = names()
  local is_local = feeds['local'] and screen == 'feeds'
  bar(gg, is_local and { 'Back', 'Prev', 'Next' } or { 'Back', 'Prev', 'Next', 'Reload' })
  if is_local then
    local c = cur_coll()
    local head = (c and c.title or '') .. (#feeds.path > 0 and (' / ' .. table.concat(feeds.path, ' / ')) or '')
    if #feeds.items > LIST_N then head = head .. '  ' .. feeds.top .. '-' .. math.min(#feeds.items, feeds.top + LIST_N - 1) .. ' / ' .. #feeds.items end
    gg:text(8, TOP + 2, fit(head, F and F.small, W - 16), { font = F and F.small })
  end
  local y = TOP + 26
  for i = feeds.top, math.min(#feeds.items, feeds.top + LIST_N - 1) do
    local it = feeds.items[i]
    gg:text(16, y, fit((it.name or '?') .. ((it.unread or 0) > 0 and ('  (' .. it.unread .. ')') or ''), F and F.medium, W - 32), { font = F and F.medium })
    gg:line(16, y + 54, W - 16, y + 54)
    y = y + 58
  end
  if #feeds.items == 0 and not busy() then draw_empty(gg, y, feeds.err, screen == 'tags' and 'no tags yet' or (feeds['local'] and 'no feeds: Add feed in the menu' or 'no feeds')) end
  draw_status(gg)
end

local function draw_article(gg)
  local F = ctx.fonts
  local pg = art.page .. '/' .. art.pages
  bar(gg, UI.on() and { 'Back', 'Prev', 'Next', 'AI', pg } or { 'Back', 'Prev', 'Next', pg })
  local first = art.starts and art.starts[art.page] or 1
  local last = (art.starts and art.starts[art.page + 1]) and (art.starts[art.page + 1] - 1) or #art.lines
  local y = TOP + 4
  for i = first, last do
    local ln = art.lines[i]
    if not ln then break end
    if ln.rule then gg:line(12, y + 2, W - 12, y + 2)
    elseif ln.img then draw_image_line(gg, ln, y)
    elseif ln.source then pcall(draw_source_line, gg, ln, y)
    elseif ln.s ~= '' then
      LX.box.draw_line(gg, ln, 12 + ln.x, y)
      if ln.wo then HLX.mark(gg, ln, y) end
    end
    y = y + ln.h
  end
  if #art.lines == 0 and not busy() then gg:text(16, TOP + 30, short(art.title, wide(42)), { font = F and F.medium }) end
  HLX.overlay(gg)
  draw_status(gg)
end

local function draw_settings(gg)
  local F = ctx.fonts
  bar(gg, { 'Back' })
  local list_ = settings_list()
  for i, s in ipairs(list_) do
    local x, y, w = setting_rect(i)
    gg:text(x, y, fit((cols() > 1 and s[3]) or s[2], F and F.small, w), { font = F and F.small })
    gg:rect(x, y + 24, w, 48)
    local v = s[1] == 'full' and (cfg.full and 'on' or 'off') or cfg[s[1]]
    if s[1] == 'images' then v = not cfg.images and 'off' or cfg.imgtap and 'on tap' or 'automatic' end
    if s[1] == 'size' then v = size_px(cfg.size) and (cfg.size .. ' px') or cfg.size end
    if s[1] == 'screen' then v = cfg.screen end
    if s[1] == 'ai' then v = UI.value() end
    if s[1] == 'cache' then v = clear_armed and ('Tap again to delete ' .. #copies()) or (#copies() .. '   (tap to delete)') end
    if s[1] == 'auth' and v ~= '' then v = v:gsub(':.*$', ':****') end
    gg:text(x + 12, y + 36, fit(v ~= '' and v or '(empty)', F and F.medium, w - 24), { font = F and F.medium })
  end
  local _, rows = setting_rows()
  if cols() == 1 then gg:text(16, TOP + 20 + rows * 96, 'tap a field to edit; the host is your Worker', { font = F and F.small }) end
  draw_status(gg)
end

UI = require('aiui').new({
  cfg = cfg, save = save_cfg, note = note, refresh = refresh, keep_wifi = keep_wifi,
  submit = function(o, l, t, f) net_submit(o, l, t, f, true) end,   -- an AI question: asked for
  wrap = wrap_para, style = st, font = font_of, bar = bar, bar_hit = bar_hit, cell = cell, fit = fit, short = short,
  draw_status = draw_status, busy = busy, status = function() return status end,
  dims = function() return W, H, TOP end,
  get_screen = function() return screen end, set_screen = function(v) screen = v end,
  hl = function() return HL end, mark = function(gg, ln, y) HLX.mark(gg, ln, y) end, overlay = function(gg) HLX.overlay(gg) end,
  article = function()
    if not art.data or #art.lines == 0 then return nil end
    local d = art.data
    return { id = art.id, title = d.title or art.title, feed = d.feed, date = d.date, url = d.url,
             text = (d.text or ''):gsub('%[%[url:%d+%]%]', '') }      -- the AI gets no link markers
  end,
  reset = function() measure_cache = {} end, folder = 'AppFiles/rss', what = 'an article',
})

local function draw_rows(gg, rows, top, label_of)
  local F = ctx.fonts
  local y = TOP + 26
  for i = top, math.min(#rows, top + LIST_N - 1) do
    gg:text(16, y, fit(label_of(rows[i]), F and F.medium, W - 32), { font = F and F.medium })
    gg:line(16, y + 54, W - 16, y + 54)
    y = y + 58
  end
end

local function draw_add(gg)
  local F = ctx.fonts
  bar(gg, { 'Back' })
  gg:text(16, TOP + 10, 'Add feed', { font = F and F.large })
  for i, r in ipairs(ADD_ROWS) do
    local y = TOP + 60 + (i - 1) * 70
    gg:rect(16, y, W - 32, 58)
    gg:text(36, y + 16, r[1], { font = F and F.medium })
  end
  local path = (ctx.files and type(ctx.files.path) == 'string' and ctx.files.path ~= '') and ctx.files.path or 'AppFiles/rss'
  local y = TOP + 60 + #ADD_ROWS * 70 + 16
  for _, l in ipairs({ short('Feeds you add go into ' .. add_target().title .. '.', wide(48)), 'A site address finds its feed; an OPML address',
    'becomes a collection of its own. OPML files', 'copied into ' .. path .. '/', 'are collections too (USB mode).' }) do
    gg:text(16, y, l, { font = F and F.small }); y = y + 22
  end
  draw_status(gg)
end

local function draw_catalog(gg)
  local F = ctx.fonts
  bar(gg, { 'Back', 'Prev', 'Next' })
  gg:text(8, TOP + 2, fit(catalog.cat and (catalog.cat.name .. ': tap to add or remove') or 'Choose a topic', F and F.small, W - 16), { font = F and F.small })
  local rows = catalog_rows()
  if catalog.cat then
    draw_rows(gg, rows, catalog.top, function(f) return (Lib.has_feed(f.url, add_target().file) and '[x] ' or '[ ] ') .. (f.title or f.url) end)
  else
    draw_rows(gg, rows, catalog.top, function(cat) return (cat.name or '?') .. '  (' .. #(cat.feeds or {}) .. ')' end)
  end
  draw_status(gg)
end

function FM.draw(gg)
  local F = ctx.fonts
  bar(gg, { 'Back' })
  gg:text(16, TOP + 10, fit(FM.cur and FM.cur.name or '', F and F.large, W - 32), { font = F and F.large })
  gg:text(16, TOP + 50, fit(FM.cur and FM.cur.id or '', F and F.small, W - 32), { font = F and F.small })
  for i, r in ipairs(FM.rows) do
    local y = FM.y(i)
    gg:rect(16, y, W - 32, 58)
    gg:text(36, y + 16, r[1], { font = F and F.medium })
  end
  local y = FM.y(#FM.rows + 1)
  if y + 44 <= H then
    for _, l in ipairs({ 'Clear cache: its stored texts go and the next', 'opening fetches it whole; read marks stay.' }) do
      gg:text(16, y, l, { font = F and F.small }); y = y + 22
    end
  end
  draw_status(gg)
end

local function draw_confirm(gg)
  local F = ctx.fonts
  gg:text(16, 120, 'Remove this feed?', { font = F and F.large })
  gg:text(16, 170, short(FM.removing and FM.removing.name or '', wide(44)), { font = F and F.medium })
  gg:text(16, 206, 'Its articles go too.', { font = F and F.small })
  gg:rect(16, 260, (W - 48) // 2, 58); gg:text(40, 276, 'Remove', { font = F and F.medium })
  gg:rect(32 + (W - 48) // 2, 260, (W - 48) // 2, 58); gg:text(56 + (W - 48) // 2, 276, 'Cancel', { font = F and F.medium })
end

-- The Text size page: the three system sizes, any size in pixels (Smaller / Larger), and a
-- sample at the chosen size under them
local TSZ = {
  title = 'A sample headline', meta = 'Sample feed  2026-11-17',
  body = 'Articles and their previews are set at this size. The side keys turn the pages; a long press on a picture shows it on the whole screen.',
}
function TSZ.buttons()
  local t, bw = {}, (W - 32 - 2 * 12) // 3
  for i, name in ipairs(SIZE_ORDER) do
    t[#t + 1] = { x = 16 + (i - 1) * (bw + 12), y = TOP + 72, w = bw, h = 52, label = name:sub(1, 1):upper() .. name:sub(2), size = name }
  end
  t[#t + 1] = { x = 16, y = TOP + 164, w = 120, h = 52, label = 'Smaller', step = -1 }
  t[#t + 1] = { x = W - 136, y = TOP + 164, w = 120, h = 52, label = 'Larger', step = 1 }
  return t
end

function TSZ.draw(gg)
  pcall(function() ctx.budget:extend() end)   -- opening a .ttf at new sizes takes a while
  local F = ctx.fonts
  local sm, md = F and F.small, F and F.medium
  bar(gg, { 'Back' })
  gg:text(16, TOP + 6, 'Text size', { font = F and F.large })
  gg:text(16, TOP + 48, 'System font (the fastest)', { font = sm })
  gg:text(16, TOP + 140, 'Any size, in the reader\'s .ttf font', { font = sm })
  local px = size_px(cfg.size)
  for _, b in ipairs(TSZ.buttons()) do
    gg:rect(b.x, b.y, b.w, b.h)
    if b.size == cfg.size then gg:rect(b.x + 3, b.y + 3, b.w - 6, b.h - 6) end
    gg:text(b.x + b.w // 2, b.y + b.h // 2, b.label, { font = md, align = 'center', valign = 'middle' })
  end
  local mid = px and (px .. ' px') or 'not used'
  if px then gg:rect(152, TOP + 164, W - 304, 52) end
  gg:text(W // 2, TOP + 190, mid, { font = md, align = 'center', valign = 'middle' })
  local y = TOP + 228
  if px then
    local ok, real = pcall(function() return font_of(px).px end)
    if not (ok and real) then
      for _, l in ipairs({ 'No .ttf font: this is the system font, so only', 'three sizes look different. Put a .ttf file in', 'fonts/ on the card and pick it in Ink App settings.' }) do
        gg:text(16, y, l, { font = sm }); y = y + 22
      end
    end
  end
  -- the sample, as an article shows it
  local by = math.max(y, TOP + 228) + 8
  local bh = H - 16 - by
  if bh < 60 then return end
  gg:rect(16, by, W - 32, bh)
  local S, lines = st(), {}
  wrap_para(lines, TSZ.title, S.title, W - 64, 0)
  wrap_para(lines, TSZ.meta, S.meta, W - 64, 0)
  lines[#lines + 1] = { s = '', f = 'small', h = 10, x = 0 }
  wrap_para(lines, TSZ.body, S.body, W - 64, 0)
  local ly = by + 12
  for _, ln in ipairs(lines) do
    if ly + ln.h > by + bh - 8 then break end
    if ln.s ~= '' then gg:text(32 + ln.x, ly, ln.s, { font = font_of(ln.f) }) end
    ly = ly + ln.h
  end
end

local function draw_needworker(gg)
  local F = ctx.fonts
  bar(gg, { 'Back' })
  gg:text(16, TOP + 10, 'Full text', { font = F and F.large })
  local y = TOP + 56
  for _, l in ipairs({ 'Many feeds carry only a summary. The whole', 'article comes through a small server of your', 'own (free, about 10 minutes). Scan to set it', 'up, then enter it in Settings:' }) do
    gg:text(16, y, l, { font = F and F.small }); y = y + 22
  end
  if W > H then draw_qr(gg, K.GUIDE, W - 16 - 220, TOP + 16, 220) else draw_qr(gg, K.GUIDE, (W - 220) // 2, y + 16, 220) end
  local bx, by, bw, bh = needworker_btn()
  gg:rect(bx, by, bw, bh); gg:text(bx + 20, by + 16, 'Enter the Worker in Settings', { font = F and F.medium })
  draw_status(gg)
end

local function draw_impl(gg)
  sync_screen()
  gg:clear(0)
  if OF.active() then OF.draw(gg); draw_status(gg); return end   -- the box alone, like the preview
  if screen == 'menu' then draw_menu(gg)
  elseif screen == 'offline' then OFR.draw_menu(gg)
  elseif screen == 'offtree' then OFR.draw_tree(gg)
  elseif screen == 'list' then draw_list(gg)
  elseif on_names() then draw_feeds(gg)
  elseif screen == 'article' then
    if FULL.is_open() then FULL.draw(gg) else draw_article(gg) end
    if LX.box.is_open() then LX.box.draw(gg) end
  elseif screen == 'settings' then draw_settings(gg)
  elseif screen == 'add' then draw_add(gg)
  elseif screen == 'catalog' then draw_catalog(gg)
  elseif screen == 'confirm' then draw_confirm(gg)
  elseif screen == 'feedmenu' then FM.draw(gg)
  elseif screen == 'needworker' then draw_needworker(gg)
  elseif screen == 'textsize' then TSZ.draw(gg)
  elseif UI.handles(screen) then UI.draw(gg) end
end

function on_draw(c, gg)
  G = gg or G
  if not G then return end
  local ok, e = pcall(draw_impl, G)
  -- a drawing error is painted for this frame only; the next good frame no longer shows it
  if not ok then pcall(function() G:text(6, H - 70, short('draw ERR ' .. tostring(e), wide(46))) end) end
end

------------------------------------------------------------------ input

local function edit_setting(i)
  local s = settings_list()[i]
  if not s then return end
  if s[1] == 'cache' then
    if #copies() == 0 then clear_armed = false; note('no recently opened copies'); return end
    if not clear_armed then clear_armed = true; return end
    cache_clear(); clear_armed = false; note('recently opened copies deleted')
    return
  end
  clear_armed = false
  if s[1] == 'ai' then UI.open_settings(); return end
  if s[1] == 'full' then
    cfg.full = not cfg.full
    save_cfg()
    if cfg.full and cfg.host == '' then screen = 'needworker' end   -- how to get one
    return
  end
  if s[1] == 'images' then   -- off, on tap, automatic
    if not cfg.images then cfg.images, cfg.imgtap = true, true elseif cfg.imgtap then cfg.imgtap = false else cfg.images = false end
    save_cfg(); return
  end
  if s[1] == 'screen' then
    cfg.screen = cfg.screen == 'landscape' and 'portrait' or 'landscape'
    save_cfg()
    apply_orientation()           -- the next callback sees the new size (sync_screen)
    return
  end
  if s[1] == 'size' then screen = 'textsize'; return end
  local ok, err = pcall(function()
    ctx.input:text({ title = s[2], text = cfg[s[1]], max_bytes = 256 }, function(c, v)
      if type(v) == 'string' then cfg[s[1]] = v:gsub('^%s+', ''):gsub('%s+$', ''); save_cfg(); OFR.typed = true end
      refresh()
    end)
  end)
  if not ok then note('edit ! ' .. short(err, 30)) end
end

-- Prev / Next scroll the rows already loaded; Next past the last loaded row loads the next page.
local function page_list(delta)
  local top = list.top + delta * LIST_N
  if delta < 0 then list.top = math.max(1, top); return end
  if top <= #list.items then list.top = top
  elseif list.has_more then
    if top == #list.items + 1 then list.top = top end
    load_more()
  end
end

-- Back from a feed's or a tag's articles: to the feeds or tags they were picked from
local function list_back()
  if list.kind == 'offline' then screen = 'offline'; return end
  if list['local'] and list.kind == 'feed' then open_local_feeds(true); return end
  if list.kind == 'feed' and #feeds.items > 0 then screen = 'feeds'
  elseif list.kind == 'tag' and #tags.items > 0 then screen = 'tags'
  else screen = 'menu' end
end

local function page_article(delta)
  local p = art.page + delta
  if p >= 1 and p <= art.pages then art.page = p; load_page_images() end
end

-- the text lines on the page shown, where they are drawn (as draw_article lays them out)
function HLX.rows()
  if screen == 'chat' then return UI.rows() end   -- an AI answer
  local rows, y = {}, TOP + 4
  local first = art.starts and art.starts[art.page] or 1
  local last = (art.starts and art.starts[art.page + 1]) and (art.starts[art.page + 1] - 1) or #art.lines
  for i = first, last do
    local ln = art.lines[i]
    if not ln then break end
    if ln.wo then rows[#rows + 1] = { ln = ln, x = 12 + ln.x, y = y } end
    y = y + ln.h
  end
  return rows
end

-- a line's marks: the words being selected framed, highlighted ones underlined
function HLX.mark(gg, ln, y)
  for _, m in ipairs(HL.marks({ ln = ln, x = 12 + ln.x, y = y })) do
    if m.sel then gg:rect(m.x1 - 3, y - 2, m.x2 - m.x1 + 6, ln.h + 2, { line_width = 2 })
    else gg:rect(m.x1, y + ln.h - 3, m.x2 - m.x1, 2, { fill = true }) end
    if m.note then gg:rect(m.x2 + 3, y + 4, 6, 6, { fill = true }) end   -- it has a note
  end
end

-- over the bar while a highlight goes on to the next page; the box of a highlight
function HLX.overlay(gg)
  local b = HL.banner()
  if b then
    local F = ctx.fonts
    local cut = b:find('%. ') or #b
    gg:rect(0, 0, W, TOP - 4, { fill = true, color = 0 })
    gg:text(8, 4, fit(b:sub(1, cut), F and F.small, W - 16), { font = F and F.small })
    gg:text(8, 26, fit(b:sub(cut + 2), F and F.small, W - 16), { font = F and F.small })
    gg:line(0, TOP - 4, W, TOP - 4)
  end
  if HL.box() then HL.box_draw(gg) end
  HL.note_draw(gg)                                 -- the note screen, over everything
end

-- a long press on a word starts a highlight (on a highlight: its box), the drag extends it, the
-- lift ends it or goes on to the next page; while it goes on, a tap or drag there ends it
function HLX.after(r)
  if r == 'continue' then if screen == 'chat' then UI.page(1) else page_article(1) end; HL.next_page(HLX.rows()) end
end
function HLX.pointer(ev)
  local x, y, ph = ev.x or 0, ev.y or 0, ev.phase
  if HL.editing() then return true end             -- the keyboard's text area has the screen
  if HL.box() then
    if HLX.skip_up then if ph == 'up' then HLX.skip_up, suppress_up = nil, false end; return true end
    if ph == 'up' and not tostring(ev.gesture or ''):match('^swipe') then HL.box_tap(x, y) end
    return true
  end
  if HL.selecting() then
    if ph == 'move' then HL.move(x, y, HLX.rows())
    elseif ph == 'up' then suppress_up = false; HLX.after(HL.up(x, y, HLX.rows())) end
    return true
  end
  if ph == 'hold' then
    local r = HL.hold(x, y, HLX.rows())
    if r == 'box' then HLX.skip_up = true end
    if r then suppress_up = true; return true end
  end
  return false
end

local function page_feeds(delta)
  local feeds = names()
  local t = feeds.top + delta * LIST_N
  if t >= 1 and t <= #feeds.items then feeds.top = t end
end

local function tap(x, y)
  if screen == 'offline' then OFR.tap_menu(x, y)
  elseif screen == 'offtree' then OFR.tap_tree(x, y)
  elseif screen == 'menu' then
    for i, m in ipairs(menu_items()) do
      local mx, my, mw, mh = menu_rect(i)
      if x >= mx and x < mx + mw and y >= my and y < my + mh then
        if m[2] ~= 'offline' and m[2] ~= 'settings' then OFR.wake() end
        if m[2] == 'src' then
          if m[3].kind == 'cf' then where, acct, coll = 'cf', m[3].id, nil
          else where, acct, coll = 'local', nil, Lib.collection(m[3].file); open_local_feeds() end
        elseif m[2] == 'sources' then where, acct, coll = nil, nil, nil
        elseif m[2] == 'offline' then screen = 'offline'
        elseif m[2] == 'settings' then screen = 'settings'
        elseif m[2] == 'add' then open_add()
        elseif m[2] == 'feeds' then fetch_feeds()
        elseif m[2] == 'tags' then fetch_tags()
        else open_list(m[2], nil, m[1]); fetch_list() end
        return
      end
    end
  elseif screen == 'settings' then
    if y < 46 then screen = 'menu'; clear_armed = false; OFR.from_settings(); reload_colls(); return end
    for i = 1, #settings_list() do
      local sx, sy, sw = setting_rect(i)
      if x >= sx and x < sx + sw and y >= sy + 24 and y < sy + 72 then edit_setting(i); return end
    end
  elseif screen == 'list' then
    if y < 46 then
      local b = bar_hit(x, 4)
      if b == 1 then list_back() elseif b == 2 then page_list(-1) elseif b == 3 then page_list(1)
      elseif b == 4 then net_unstick(); if list.kind == 'offline' then OFR.show_list() elseif list['local'] then refresh_local(true) else fetch_list() end end
      return
    end
    local r = math.floor((y - (TOP + 26)) / 58) + 1
    local i = list.top + r - 1
    if y >= TOP + 26 and r >= 1 and r <= LIST_N and i <= #list.items then open_article(list.items[i]) end
  elseif on_names() then
    local is_tags = screen == 'tags'
    if y < 46 then
      local b = bar_hit(x, 4)
      local is_local = feeds['local'] and not is_tags
      if b == 1 then if is_local then local_feeds_back() else screen = 'menu' end
      elseif b == 2 then page_feeds(-1) elseif b == 3 then page_feeds(1)
      elseif b == 4 and not is_local then net_unstick(); if is_tags then fetch_tags() else fetch_feeds() end end
      return
    end
    local i = math.floor((y - (TOP + 26)) / 58) + names().top
    local it = names().items[i]
    if it and y >= TOP + 26 then
      if it.kind == 'add' then open_add(); return end
      if it.kind == 'folder' then feeds.path[#feeds.path + 1] = it.folder; feeds.top = 1; fill_local_feeds(); return end
      if it['local'] then open_local_list('feed', it.id, (it.name:gsub('  %(!%)$', ''))); return end
      if is_tags then open_list('tag', tostring(it.name), tostring(it.name)) else open_list('feed', tostring(it.id), it.name) end
      fetch_list()
    end
  elseif screen == 'article' then
    if y < 46 then
      local b = bar_hit(x, UI.on() and 5 or 4)
      if b == 1 then article_back() elseif b == 2 then page_article(-1) elseif b == 3 then page_article(1)
      elseif b == 4 and UI.on() then UI.open() end
      return
    end
    local link = LX.box.hit(HLX.rows(), x, y)
    if link then LX.box.open(link); return end
    if FULL.tap(x, y) then return end              -- Images: on tap
    if x < W / 3 then page_article(-1) else page_article(1) end
  elseif UI.handles(screen) then UI.tap(x, y)
  elseif screen == 'add' then
    if y < 46 then add_back(); return end
    for i, r in ipairs(ADD_ROWS) do
      local y0 = TOP + 60 + (i - 1) * 70
      if y >= y0 and y < y0 + 58 then
        if r[2] == 'list' then open_catalog() else add_by_address() end
        return
      end
    end
  elseif screen == 'catalog' then
    local rows = catalog_rows()
    if y < 46 then
      local b = bar_hit(x, 3)
      if b == 1 then
        if catalog.cat then catalog.cat, catalog.top = nil, 1 else screen = 'add' end
      elseif b == 2 then catalog.top = math.max(1, catalog.top - LIST_N)
      elseif b == 3 and catalog.top + LIST_N <= #rows then catalog.top = catalog.top + LIST_N end
      return
    end
    local i = math.floor((y - (TOP + 26)) / 58) + catalog.top
    local r = rows[i]
    if r and y >= TOP + 26 then
      if catalog.cat then catalog_toggle(r) else catalog.cat, catalog.top = r, 1 end
    end
  elseif screen == 'feedmenu' then
    if y < 46 then FM.cur = nil; open_local_feeds(true); return end
    for i, r in ipairs(FM.rows) do
      local y0 = FM.y(i)
      if y >= y0 and y < y0 + 58 then FM.act(r[2]); return end
    end
  elseif screen == 'confirm' then
    if y >= 260 and y < 318 then
      if x < W // 2 and FM.removing then
        local c = cur_coll()
        if c then Lib.remove_feed(c, FM.removing.id) end
        reload_colls()
        note('removed: ' .. short(FM.removing.name, 34))
      end
      FM.removing = nil
      open_local_feeds(true)
    end
  elseif screen == 'textsize' then
    if y < 46 then screen = 'settings'; return end
    for _, b in ipairs(TSZ.buttons()) do
      if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
        if b.size then cfg.size = b.size
        else
          local n = size_px(cfg.size) or PX[cfg.size] or PX.default
          cfg.size = tostring(math.max(PX.min, math.min(PX.max, n + b.step * PX.step)))
        end
        save_cfg()
        return
      end
    end
  elseif screen == 'needworker' then
    if y < 46 then screen = 'settings'; return end
    local bx, by, bw, bh = needworker_btn()
    if x >= bx and x < bx + bw and y >= by and y < by + bh then screen = 'settings'; edit_setting(1) end
  end
end

------------------------------------------------------------------ long-press preview

local function row_item(y)
  local r = math.floor((y - (TOP + 26)) / 58) + 1
  local i = list.top + r - 1
  if y >= TOP + 26 and r >= 1 and r <= LIST_N and i <= #list.items then return list.items[i] end
  return nil
end

-- full title, feed and date, and the feed's summary in a box over the list, with Prev / Open /
-- Close / Next. The box always has the same size, from near the top to 64 px above the bottom
-- (room to tap outside it); the list's bar and header are hidden meanwhile. A longer summary is
-- cut with an ellipsis.
local PREVIEW_Y, PREVIEW_BOTTOM = 16, H - 64   -- fixed box: the list's bar and header are hidden

local function open_preview(item)
  measure_cache = {}
  local x, y, w = 16, PREVIEW_Y, W - 32
  local inner = w - 32
  local lines = {}
  local S = st()
  wrap_para(lines, item.title or '', S.title, inner, 0)
  local meta = ((item.feed or '') ~= '' and (item.feed .. '  ') or '') .. (item.date or '') .. (item.read and '' or '  · unread') .. (item.starred and '  · starred' or '')
  if meta ~= '' then wrap_para(lines, meta, S.meta, inner, 0) end
  local tt = tag_text(item)
  if tt ~= '' then wrap_para(lines, 'Tags: ' .. tt, S.meta, inner, 0) end
  lines[#lines + 1] = { s = '', f = 'small', h = 10, x = 0 }
  local ex = item.excerpt or ''
  if ex ~= '' then wrap_para(lines, ex, S.body, inner, 0) else wrap_para(lines, '(no summary in the feed)', 'small', inner, 0) end
  local btn_h, pad = 44, 16
  -- one size for every article: as tall as the screen allows, with room below it to tap outside
  local h = PREVIEW_BOTTOM - y
  -- feeds on the reader have no row above (opening an article marks it read; no starred list)
  local top_row = not item['local'] and not item.off
  local max_content = h - pad - pad - btn_h - pad - (top_row and (btn_h + pad) or 0) - (btn_h + pad)
  local kept, used = {}, 0
  for _, ln in ipairs(lines) do
    if used + ln.h > max_content then
      local last = kept[#kept]
      if last and last.s ~= '' then last.s = last.s .. ' …' end
      break
    end
    kept[#kept + 1] = ln
    used = used + ln.h
  end
  local bw = math.floor((w - 5 * pad) / 4)
  local by = y + h - pad - btn_h
  local function btn(n, label) return { x = x + pad + (n - 1) * (bw + pad), y = by, w = bw, h = btn_h, label = label } end
  -- a row above: Star, Mark unread / read and Tags, in three wider buttons
  local bw3 = math.floor((w - 4 * pad) / 3)
  local function btn3(n, label) return { x = x + pad + (n - 1) * (bw3 + pad), y = by - pad - btn_h, w = bw3, h = btn_h, label = label, small = true } end
  preview = {
    item = item, lines = kept, box = { x = x, y = y, w = w, h = h },
    prev = btn(1, 'Prev'), open = btn(2, 'Open'), close = btn(3, 'Close'), next = btn(4, 'Next'),
    star = top_row and btn3(1, item.starred and 'Unstar' or 'Star') or nil,
    read = top_row and btn3(2, item.read and 'Mark unread' or 'Mark read') or nil,
    tags = top_row and btn3(3, 'Tags') or nil,
    -- the row above them: keep it for reading without Wi-Fi, or let it go
    off = { x = x + pad, y = by - pad - btn_h - (top_row and (btn_h + pad) or 0), w = w - 2 * pad, h = btn_h, small = true,
            label = OF.has(OFR.of_row(item).id) and 'Remove offline' or 'Offline' },
  }
end

local function inside(r, x, y) return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h end

local function index_of(item)
  for i, it in ipairs(list.items) do if it == item then return i end end
  return nil
end
local function window_of(i) return math.floor((i - 1) / LIST_N) * LIST_N + 1 end

-- closing leaves the list on the screen of the article last previewed
local function close_preview()
  local i = preview and index_of(preview.item)
  if i then list.top = window_of(i) end
  preview = nil
end

preview_can = function(delta)
  local i = preview and index_of(preview.item)
  if not i then return false end
  if delta < 0 then return i > 1 end
  return i < #list.items or list.has_more
end

-- Prev / Next walk the list; Next past the last loaded article loads the next page and shows
-- its first article. If the preview is closed meanwhile, the list moves to that page instead.
local function preview_step(delta)
  local i = preview and index_of(preview.item)
  if not i then return end
  local target = list.items[i + delta]
  if target then open_preview(target); return end
  if delta < 0 then return end
  local anchor = preview.item
  load_more(function(ok)
    local a = index_of(anchor)
    local nxt = ok and a and list.items[a + 1]
    if not nxt or screen ~= 'list' then return end
    if preview and preview.item == anchor then open_preview(nxt)
    elseif not preview then list.top = window_of(a + 1) end
  end)
end

-- a link of the article (the box's Open): the page through the Worker's full-text chain, shown
-- in the article screen with its own marks; the article is kept for Back (at most LINK_DEPTH)
LX.open = function(l)
  if not base_url() then note('Set a Worker in Settings to open links'); return end
  local from = art.id
  local u = l.u
  LX.want = u                 -- the Open that counts: a later one, or leaving, drops an earlier answer
  request('/api/read?max=' .. TEXT_MAX .. '&url=' .. urlenc(u) .. (cfg.images and '&images=1' or '') .. '&links=1', function(d, err)
    if LX.want ~= u or art.id ~= from or screen ~= 'article' then return end   -- left or replaced meanwhile
    LX.want = nil
    if not (d and type(d.text) == 'string' and d.text ~= '') then note(short('link: ' .. tostring(err or 'no text found'), 44)); return end
    LX.stack[#LX.stack + 1] = { data = art.data, page = art.page, id = art.id, off = art.off, feed = art.feed, date = art.date, cached = art.cached }
    if #LX.stack > K.LINK_DEPTH then table.remove(LX.stack, 1) end
    HL.cancel()
    release_images()
    art.id, art.off, art.cached = 'lu' .. F.hash(u), nil, false
    art.feed, art.date = (u:match('^%a+://([^/?#]+)') or ''):gsub('^www%.', ''), ''
    d.title = (l.t and l.t ~= '') and l.t or u
    d.feed, d.date, d.url = art.feed, '', u
    layout_article(d); note('')
    load_page_images()
  end, 'opening the link', true)
end

-- an article opened from the preview goes back to that preview (now marked read); one opened
-- straight from the list goes back to the list
article_back = function()
  HL.cancel()
  LX.want = nil
  if #LX.stack > 0 then                    -- back to the article (or page) a link was opened from
    local b = table.remove(LX.stack)
    art.id, art.off, art.feed, art.date, art.cached = b.id, b.off, b.feed, b.date, b.cached
    release_images()
    layout_article(b.data)
    art.page = math.min(b.page, art.pages)
    load_page_images()
    return
  end
  OFR.leave()
  screen = 'list'
  local it = art.from_preview
  art.from_preview = nil
  if list.kind == 'offline' then          -- the rows again, with the progress just kept
    OFR.show_list()
    for _, r in ipairs(list.items) do if it and r.id == it.id then it = r end end
  end
  if it and index_of(it) then open_preview(it) end
end

-- Star, read / unread and tags change the article in CommaFeed; the preview shows the result
local function after_change(item, ok, done_note, err)
  if ok then note(done_note) else note(short(err, 44)) end
  if preview and preview.item == item then open_preview(item) end
end

local function toggle_star(item)
  local on = not item.starred
  local feed = tostring(item.feed_id or '')
  request('/api/star/' .. urlenc(item.id) .. '?on=' .. (on and '1' or '0') .. (feed:match('^%d+$') and ('&feed=' .. feed) or ''), function(data, err)
    if data then item.starred = on end
    after_change(item, data, on and 'starred' or 'star removed', err)
  end, on and 'starring' or 'removing the star')
end

local function toggle_read(item)
  local read = not item.read
  request('/api/mark/' .. urlenc(item.id) .. '?read=' .. (read and '1' or '0'), function(data, err)
    if data then item.read = read end
    after_change(item, data, read and 'marked read' or 'marked unread', err)
  end, read and 'marking read' or 'marking unread')
end

-- the firmware keyboard edits the tags as one line, comma-separated; the line replaces them
local function edit_tags(item)
  -- saving replaces every tag, so only edit tags the list really brought (an older Worker or an
  -- offline copy of the list has no tag_line)
  if type(item.tag_line) ~= 'string' then note('Reload the list (and update the Worker) first'); return end
  local ok, e = pcall(function()
    ctx.input:text({ title = 'Tags, separated by commas', text = tag_text(item), max_bytes = 256 }, function(c, v)
      if type(v) ~= 'string' then refresh(); return end
      request('/api/tag/' .. urlenc(item.id) .. '?tags=' .. urlenc(v), function(data, err)
        if data then item.tag_line = type(data.tag_line) == 'string' and data.tag_line or v end
        if err and tostring(err):find('HTTP 501', 1, true) then err = 'Worker: tags need the CommaFeed password' end
        after_change(item, data, 'tags saved', err)
      end, 'saving tags')
    end)
  end)
  if not ok then note('edit ! ' .. short(e, 30)) end
end

local function preview_tap(x, y)
  if preview.off and inside(preview.off, x, y) then OFR.toggle(preview.item)
  elseif preview.star and inside(preview.star, x, y) then toggle_star(preview.item)
  elseif preview.read and inside(preview.read, x, y) then toggle_read(preview.item)
  elseif preview.tags and inside(preview.tags, x, y) then edit_tags(preview.item)
  elseif inside(preview.prev, x, y) then preview_step(-1)
  elseif inside(preview.next, x, y) then preview_step(1)
  elseif inside(preview.open, x, y) then
    local it = preview.item
    close_preview()
    open_article(it)
    art.from_preview = it
  elseif inside(preview.close, x, y) or not inside(preview.box, x, y) then
    close_preview()
  end
end

------------------------------------------------------------------ the Offline menu

-- the preview's Offline / Remove offline
function OFR.toggle(item)
  local w = OFR.of_row(item)
  if OF.has(w.id) then
    OF.remove(w.id)
    note('no longer offline')
    if item.off then preview = nil; OFR.show_list(); return end
    open_preview(item)
    return
  end
  note('saving offline...')
  OF.keep(w, function(ok, err)
    note(ok and 'kept offline' or short(err, 44))
    if preview and preview.item == item then open_preview(item) end
    refresh()
  end)
end

function OFR.rows_menu()
  local p = OFR.prefs()
  return { { 'Articles (' .. OF.count() .. ')', 'list' }, { 'Choose feeds (' .. #p.sel .. ' chosen)', 'tree' },
    { 'Each: ' .. p.each, 'each' }, { 'Only unread: ' .. (p.unread and 'on' or 'off'), 'unread' }, { 'Download now', 'go' } }
end
function OFR.rect(i) return cell(i, TOP + 60, 70, 58) end
function OFR.row_at(x, y)
  for i, r in ipairs(OFR.rows_menu()) do
    local rx, ry, rw, rh = OFR.rect(i)
    if x >= rx and x < rx + rw and y >= ry and y < ry + rh then return r end
  end
  return nil
end

function OFR.draw_menu(gg)
  local F = ctx.fonts
  bar(gg, { 'Back' })
  gg:text(16, TOP + 10, 'Offline', { font = F and F.large })
  for i, r in ipairs(OFR.rows_menu()) do
    local x, y, w, h = OFR.rect(i)
    gg:rect(x, y, w, h)
    gg:text(x + 20, y + 16, fit(r[1], F and F.medium, w - 40), { font = F and F.medium })
  end
  draw_status(gg)
end

function OFR.tap_menu(x, y)
  if y < 46 then screen = 'menu'; return end
  local r = OFR.row_at(x, y)
  if not r then return end
  local p = OFR.prefs()
  if r[2] == 'list' then OFR.open_list()
  elseif r[2] == 'tree' then OFR.wake(); OFR.open_tree()
  elseif r[2] == 'each' then p.each = p.each == 5 and 10 or p.each == 10 and 20 or 5; OFR.save()
  elseif r[2] == 'unread' then p.unread = not p.unread; OFR.save()
  elseif r[2] == 'go' then OFR.wake(); OFR.download() end
end

-- Choose feeds: a tree of the sources to tick. A CommaFeed account holds its whole Unread,
-- Starred, and its categories, feeds and tags (asked from the Worker when opened); a collection
-- holds itself whole, its folders (tick or open) and feeds. A row is { label, sel = what ticking
-- it chooses, open = the level it opens }.
OFR.stack, OFR.top, OFR.lists = {}, 1, {}

function OFR.key(x)
  return table.concat({ x.src or '', x.acct or '', x.kind or '', x.id or '', x.file or '',
    table.concat(x.path or {}, '/'), x.url or '' }, '\1')
end
function OFR.chosen(x)
  local k = OFR.key(x)
  for i, y in ipairs(OFR.prefs().sel) do if OFR.key(y) == k then return i end end
  return nil
end
function OFR.tick(x)
  local sel = OFR.prefs().sel
  local i = OFR.chosen(x)
  if i then table.remove(sel, i) else sel[#sel + 1] = x end
  OFR.save()
end

-- a newer Worker names the feeds of each category: chosen categories keep that list
function OFR.update_ids(a, items)
  for _, c in ipairs(items) do
    for _, x in ipairs(OFR.prefs().sel) do
      if x.src == 'cf' and (x.acct or '1') == a and x.kind == 'category' and x.id == tostring(c.id) then x.feed_ids = c.feed_ids end
    end
  end
  OFR.save()
end

function OFR.tree_rows()
  local node = OFR.stack[#OFR.stack]
  local rows = {}
  if not node then
    for _, src in ipairs(sources()) do
      if src.kind == 'cf' then rows[#rows + 1] = { label = src.label, open = { kind = 'acct', acct = src.id or '1', label = src.label } }
      else rows[#rows + 1] = { label = src.label, open = { kind = 'coll', file = src.file, path = {}, label = src.label } } end
    end
  elseif node.kind == 'acct' then
    local a = node.acct
    rows[1] = { label = 'Unread (whole account)', sel = { src = 'cf', acct = a, kind = 'unread', title = node.label .. ': Unread' } }
    rows[2] = { label = 'Starred', sel = { src = 'cf', acct = a, kind = 'starred', title = node.label .. ': Starred' } }
    for _, w in ipairs({ { 'Categories', 'categories' }, { 'Feeds', 'feeds' }, { 'Tags', 'tags' } }) do
      rows[#rows + 1] = { label = w[1], open = { kind = 'section', acct = a, what = w[2], label = w[1] } }
    end
  elseif node.kind == 'section' then
    local got = OFR.lists[node.acct .. node.what]
    for _, it in ipairs(got and got.items or {}) do
      if node.what == 'categories' then
        rows[#rows + 1] = { label = string.rep('   ', tonumber(it.depth) or 0) .. tostring(it.name or '?'),
          sel = { src = 'cf', acct = node.acct, kind = 'category', id = tostring(it.id), title = it.name, feed_ids = it.feed_ids } }
      elseif node.what == 'feeds' then
        rows[#rows + 1] = { label = tostring(it.name or '?'), sel = { src = 'cf', acct = node.acct, kind = 'feed', id = tostring(it.id), title = it.name } }
      else
        rows[#rows + 1] = { label = tostring(it.name or '?'), sel = { src = 'cf', acct = node.acct, kind = 'tag', id = tostring(it.name), title = it.name } }
      end
    end
  else
    local c = Lib.collection(node.file)
    if #node.path == 0 then rows[1] = { label = 'Whole collection', sel = { src = 'local', file = node.file, path = {}, title = node.label } } end
    local seen, feeds_here = {}, {}
    for _, f in ipairs(c and c.feeds or {}) do
      if under(f, node.path) then
        local fp = f.path or {}
        if #fp == #node.path then feeds_here[#feeds_here + 1] = f
        elseif not seen[fp[#node.path + 1]] then
          local name = fp[#node.path + 1]
          seen[name] = true
          local sub = {}
          for i, v in ipairs(node.path) do sub[i] = v end
          sub[#sub + 1] = name
          rows[#rows + 1] = { label = name .. '/', sel = { src = 'local', file = node.file, path = sub, title = name },
            open = { kind = 'coll', file = node.file, path = sub, label = name } }
        end
      end
    end
    for _, f in ipairs(feeds_here) do
      local name = (f.title and f.title ~= '' and f.title ~= f.url) and f.title or f.url
      rows[#rows + 1] = { label = name, sel = { src = 'local', file = node.file, url = f.url, title = name } }
    end
  end
  return rows
end

function OFR.label(r)
  return (r.sel and (OFR.chosen(r.sel) and '[x] ' or '[ ] ') or '') .. r.label .. (r.open and '  >' or '')
end

function OFR.load_section(node)
  local key = node.acct .. node.what
  local path = node.what == 'categories' and '/api/categories' or node.what == 'feeds' and '/api/feeds' or '/api/tags'
  OFR.lists[key] = OFR.lists[key] or {}
  OFR.req(node.acct, path, function(d, err)
    if d then
      OFR.lists[key] = { items = d.items or {} }
      if node.what == 'categories' then OFR.update_ids(node.acct, d.items or {}) end
    else
      OFR.lists[key].err = err
      note(short(err, 44))
    end
    refresh()
  end, 'loading ' .. node.what)
end

function OFR.open_tree() OFR.stack, OFR.top = {}, 1; screen = 'offtree' end
function OFR.push(node)
  OFR.stack[#OFR.stack + 1] = node
  OFR.top = 1
  if node.kind == 'section' then OFR.load_section(node) end
end
function OFR.tree_back()
  if #OFR.stack == 0 then screen = 'offline'; return end
  table.remove(OFR.stack)
  OFR.top = 1
end
function OFR.page(delta)
  local t = OFR.top + delta * LIST_N
  if t >= 1 and t <= #OFR.tree_rows() then OFR.top = t end
end

function OFR.draw_tree(gg)
  local F = ctx.fonts
  bar(gg, { 'Back', 'Prev', 'Next' })
  local names = { 'Choose feeds' }
  for _, n in ipairs(OFR.stack) do names[#names + 1] = n.label end
  gg:text(8, TOP + 2, fit(table.concat(names, ' / ') .. '  (tick to choose)', F and F.small, W - 16), { font = F and F.small })
  local rows = OFR.tree_rows()
  draw_rows(gg, rows, OFR.top, OFR.label)
  local node = OFR.stack[#OFR.stack]
  local got = node and node.kind == 'section' and OFR.lists[node.acct .. node.what]
  if #rows == 0 and not busy() then draw_empty(gg, TOP + 26, got and got.err, 'nothing here') end
  draw_status(gg)
end

-- the tick box (left) ticks; the rest of a row that opens opens it
function OFR.tap_tree(x, y)
  if y < 46 then
    local b = bar_hit(x, 3)
    if b == 1 then OFR.tree_back() elseif b == 2 then OFR.page(-1) elseif b == 3 then OFR.page(1) end
    return
  end
  local rows = OFR.tree_rows()
  local k = math.floor((y - (TOP + 26)) / 58) + 1
  local r = y >= TOP + 26 and k <= LIST_N and rows[OFR.top + k - 1]
  if not r then return end
  if r.sel and (not r.open or x < 90) then OFR.tick(r.sel) elseif r.open then OFR.push(r.open) end
end

-- the lists to download from: a CommaFeed choice is one list (a category from a newer Worker:
-- each of its feeds), a collection or folder each of its feeds now; gone ones are skipped
function OFR.jobs()
  local jobs, seen, no_worker = {}, {}, 0
  local function add(kind, id)
    local k = kind .. '\1' .. (id or '')
    if not seen[k] then seen[k] = true; jobs[#jobs + 1] = { kind = kind, id = id } end
  end
  for _, x in ipairs(OFR.prefs().sel) do
    if x.src == 'cf' then
      local pre = 'cf|' .. (x.acct or '1') .. '|'
      if not base_url() then no_worker = no_worker + 1
      elseif x.kind == 'category' and type(x.feed_ids) == 'table' and #x.feed_ids > 0 then
        for _, fid in ipairs(x.feed_ids) do add(pre .. 'feed', tostring(fid)) end
      else add(pre .. x.kind, x.id) end
    else
      local c = x.file and Lib.collection(x.file)
      for _, f in ipairs(c and c.feeds or {}) do
        if (x.url and f.url == x.url) or (not x.url and under(f, x.path or {})) then
          if f.title and f.title ~= '' and f.title ~= f.url then OFR.names[f.url] = f.title end
          add('local', f.url)
        end
      end
    end
  end
  return jobs, no_worker
end

function OFR.download()
  local jobs, no_worker = OFR.jobs()
  if #jobs == 0 then
    note(#OFR.prefs().sel == 0 and 'choose feeds first' or no_worker > 0 and 'set the Worker host in Settings' or 'nothing to download')
    return
  end
  keep_wifi(true)
  OF.download_many('chosen feeds', jobs, OFR.prefs().each)
end

-- the screen's size, read at every callback: after the app turns (Settings), the lists show the
-- rows that fit (a list fetched from now on asks for that many), the article is laid out again
-- at the same share of its pages, the preview box again for its article
sync_screen = function()
  local okw, w = pcall(function() return tonumber(ctx.screen.width) end)
  local okh, h = pcall(function() return tonumber(ctx.screen.height) end)
  w, h = okw and w or 480, okh and h or 800
  if w == W and h == H then return end
  W, H = w, h
  LIST_N = math.max(3, math.floor((H - TOP - 26 - 22) / 58))
  PREVIEW_BOTTOM = H - 64
  list.top = window_of(list.top or 1)
  feeds.top, tags.top, catalog.top = window_of(feeds.top or 1), window_of(tags.top or 1), window_of(catalog.top or 1)
  if FULL.is_open() then FULL.close() end
  if art.data and #art.lines > 0 then
    local share = (art.page - 1) / math.max(1, art.pages)
    release_images()
    layout_article(art.data)
    art.page = math.min(art.pages, math.floor(share * art.pages + 0.5) + 1)
    load_page_images()
  end
  if preview then open_preview(preview.item) end
  UI.relayout()
end

function on_input(c, ev)
  ERR = nil   -- a new interaction clears the last error; a new one sets it again
  -- Back on the first menu: not handled, so the host asks whether to leave the app. Only the
  -- answer to the up event counts, and the down event has already acted (a box closed, a screen
  -- left), so the up event answers for the screen the press began on.
  if type(ev) == 'table' and ev.type == 'key' and ev.key == 'back' then
    local ph = ev.phase or ev.action or ev.state
    local outer = screen == 'menu' and not where and not preview and not OF.active()
    if ph == 'up' or ph == 'release' or ph == 'released' or ev.pressed == false or ev.down == false then
      local began = OFR.back_outer
      OFR.back_outer = nil
      if began == nil then began = outer end
      return not began
    end
    OFR.back_outer = outer
    if outer then return false end
  end
  OFR.wifi()   -- still in use: Wi-Fi stays up (at most one call per 30 s); not in the offline articles
  local ok, e = pcall(function()
    sync_screen()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      if screen == 'article' and LX.box.is_open() then        -- the link box takes every touch
        if ev.phase == 'up' and LX.box.tap(ev.x or 0, ev.y or 0) == 'open' then
          local l = LX.box.link(); LX.box.close(); LX.open(l)
        end
        return
      end
      if ((screen == 'article' and not FULL.is_open()) or screen == 'chat') and HLX.pointer(ev) then return end
      -- a long press (the host reports a "hold" phase and / or a "long" gesture) opens the preview
      if ev.gesture == 'long' or ev.phase == 'hold' then
        if OF.active() then
        elseif screen == 'menu' and not suppress_up then
          for i, m in ipairs(menu_items()) do
            local mx, my, mw, mh = menu_rect(i)
            if m[2] == 'offline' and (ev.x or 0) >= mx and (ev.x or 0) < mx + mw and (ev.y or 0) >= my and (ev.y or 0) < my + mh then OF.delete_choice() end
          end
        elseif screen == 'offline' and not suppress_up then
          local r = OFR.row_at(ev.x or 0, ev.y or 0)
          if r and r[2] == 'list' then OF.delete_choice() end
        elseif screen == 'list' and not preview then
          local it = row_item(ev.y or 0)
          if it then open_preview(it) end
        elseif screen == 'feeds' and feeds['local'] and (ev.y or 0) >= TOP + 26 and not suppress_up then
          local it = feeds.items[math.floor(((ev.y or 0) - (TOP + 26)) / 58) + feeds.top]
          if it and it['local'] then FM.cur = { id = it.id, name = (it.name:gsub('  %(!%)$', '')) }; screen = 'feedmenu' end
        elseif screen == 'article' and not FULL.is_open() and not suppress_up then
          FULL.open(ev.x or 0, ev.y or 0)
        end
        suppress_up = (ev.phase ~= 'up')
        return
      end
      if ev.phase ~= 'up' then return end
      if suppress_up then suppress_up = false; return end
      if OF.active() then
        if not tostring(ev.gesture or ''):match('^swipe') then OF.tap(ev.x or 0, ev.y or 0) end
        return
      end
      if FULL.is_open() then FULL.view:pointer(ev); return end   -- a picture on the whole screen: zoom, move
      if preview then
        local pg = ev.gesture
        if pg == 'swipe_left' or pg == 'swipe_up' then preview_step(1)
        elseif pg == 'swipe_right' or pg == 'swipe_down' then preview_step(-1)
        else preview_tap(ev.x or 0, ev.y or 0) end
        return
      end
      local g = ev.gesture
      if g == 'swipe_left' or g == 'swipe_up' then
        if screen == 'article' then page_article(1) elseif screen == 'chat' then UI.page(1) elseif screen == 'list' then page_list(1) elseif on_names() then page_feeds(1) elseif screen == 'offtree' then OFR.page(1) end
      elseif g == 'swipe_right' or g == 'swipe_down' then
        if screen == 'article' then page_article(-1) elseif screen == 'chat' then UI.page(-1) elseif screen == 'list' then page_list(-1) elseif on_names() then page_feeds(-1) elseif screen == 'offtree' then OFR.page(-1) end
      else
        tap(ev.x or 0, ev.y or 0)
      end
    elseif ev.type == 'key' and key_accepted(ev) then
      local k = ev.key
      if screen == 'article' and LX.box.is_open() then LX.box.key(k); return end
      if (screen == 'article' or screen == 'chat') and HL.editing() then
        if k == 'back' then HL.note_back() end
        return
      end
      if (screen == 'article' or screen == 'chat') and HL.box() then
        if k == 'back' then HL.box_back() end
        return
      end
      if (screen == 'article' or screen == 'chat') and HL.going() then   -- a key ends it at the end of the page before
        HL.finish()
        if k == 'back' then return end
      end
      if OF.active() then
        if k == 'back' then OF.back() end
        return
      end
      if FULL.is_open() then
        -- Back: from a zoomed part to the whole picture, from there to the article
        if not FULL.view:key(k) and k == 'back' then FULL.close() end
        return
      end
      if preview then
        if k == 'back' then close_preview()
        elseif k == 'right' or k == 'down' then preview_step(1)
        elseif k == 'left' or k == 'up' then preview_step(-1) end
        return
      end
      if k == 'back' then
        if screen == 'article' then article_back()
        elseif screen == 'settings' then screen = 'menu'; clear_armed = false; OFR.from_settings()
        elseif screen == 'list' then list_back()
        elseif screen == 'catalog' then if catalog.cat then catalog.cat, catalog.top = nil, 1 else screen = 'add' end
        elseif screen == 'confirm' then FM.removing = nil; open_local_feeds(true)
        elseif screen == 'feedmenu' then FM.cur = nil; open_local_feeds(true)
        elseif screen == 'feeds' and feeds['local'] then local_feeds_back()
        elseif screen == 'needworker' then screen = 'settings'
        elseif screen == 'textsize' then screen = 'settings'
        elseif screen == 'offline' then screen = 'menu'
        elseif screen == 'offtree' then OFR.tree_back()
        elseif UI.handles(screen) then UI.back()
        elseif screen == 'add' then add_back()
        elseif screen ~= 'menu' then screen = 'menu'
        elseif where then where, acct, coll = nil, nil, nil end
      elseif k == 'right' or k == 'down' then
        if screen == 'article' then page_article(1) elseif screen == 'chat' then UI.page(1) elseif screen == 'list' then page_list(1) elseif on_names() then page_feeds(1) elseif screen == 'offtree' then OFR.page(1) end
      elseif k == 'left' or k == 'up' then
        if screen == 'article' then page_article(-1) elseif screen == 'chat' then UI.page(-1) elseif screen == 'list' then page_list(-1) elseif on_names() then page_feeds(-1) elseif screen == 'offtree' then OFR.page(-1) end
      end
    end
  end)
  if not ok then ERR = tostring(e) end
  refresh()
  return true
end

-- In the offline articles no request brings Wi-Fi up except the ones asked for (a picture, an AI
-- question, a download): the others fail at once as "waits for Wi-Fi" and wait in their queues
-- (Archive, Star, read, reading progress, highlights), sent once the network answers again
net_queue.hold = function(job)
  if job.user or OF.active() or not OFR.offline_mode() or screen == 'offline' then return false end
  OFR.deferred = true
  return true
end
net_queue.online = function()
  if not OFR.deferred or OFR.offline_mode() then return end
  OFR.deferred = nil
  OF.send_queued()
  HL.send_pending()
end

-- Wi-Fi only once it is wanted: the app starts without it, so reading the offline articles never
-- brings it up; a tap on a menu row other than Offline and Settings does (as the start did before:
-- load_accounts, and what waited goes once it answers), and in Offline Choose feeds or Download now
function OFR.wake()
  if OFR.awake then return end
  OFR.awake = true
  keep_wifi(true)
  load_accounts('connecting Wi-Fi...')
end

-- Back from Settings: a connection setting typed in this time (a token, the server, a password) is
-- checked at once (Wi-Fi comes up); else nothing until a menu row wants the network
function OFR.from_settings()
  if not OFR.typed then if OFR.awake then load_accounts() end; return end
  OFR.typed = nil
  if OFR.awake then load_accounts() else OFR.wake() end
end

-- Coming back where it was left: the lock screen, the Home key or power-off end the session, and
-- the host opens the app again as a new one (contract section 15, "Power key"). on_leave keeps a
-- snapshot in resume.txt: the screen, the source, the list with its rows and position, the feeds
-- or tags it was opened from, and the article with its text and page. on_load puts it back
-- without asking the network. Screens over those (Settings, Add feed) come back
-- as the one below them; a link's page comes back without the pages Back went through.
-- Left more than an hour ago: it opens on the menu as before. Without a valid clock on either side
-- the time away is unknown, and it comes back.
OFR.RESUME, OFR.RESUME_SEC = 'resume.txt', 3600
function OFR.epoch()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if ok and type(t) == 'table' and t.valid ~= false then return tonumber(t.epoch_sec) end
  return nil
end
function OFR.snapshot()
  local s = screen
  local ai = UI.snapshot(screen)                     -- the AI question screens, with the conversation
  if s == 'offtree' then s = 'offline'
  elseif s == 'confirm' then s = 'feeds'
  elseif UI.handles(s) then s = (ai and art.data) and 'article' or 'menu' end   -- AI settings: the menu
  if s ~= 'menu' and s ~= 'feeds' and s ~= 'tags' and s ~= 'list' and s ~= 'article' and s ~= 'offline' then s = 'menu' end
  if s == 'article' and not art.data then s = 'list' end
  local d = { v = 1, t = OFR.epoch(), screen = s, where = where, acct = acct, coll = coll and coll.file or nil }
  local inlist = s == 'list' or s == 'article'
  if inlist then
    local top = list.top
    if preview then top = window_of(index_of(preview.item) or top) end
    d.list = { kind = list.kind, id = list.id, title = list.title, page = list.page, has_more = list.has_more,
               cached = list.cached, top = top, n = list.n, ['local'] = list['local'] }
    if not list['local'] and list.kind ~= 'offline' then d.list.items = list.items end
  end
  if s == 'feeds' or (inlist and list.kind == 'feed') then
    d.feeds = { ['local'] = feeds['local'], top = feeds.top, path = feeds.path, items = not feeds['local'] and feeds.items or nil }
  end
  if s == 'tags' or (inlist and list.kind == 'tag') then d.tags = { top = tags.top, items = tags.items } end
  if s == 'article' then
    d.art = { data = art.data, id = art.id, feed = art.feed, date = art.date, off = art.off, cached = art.cached,
              page = art.page, pages = art.pages, from = art.from_preview and index_of(art.from_preview) or nil }
    d.ai = ai
  end
  local function enc() local ok, j = pcall(function() return ctx.json:encode(d) end); return ok and type(j) == 'string' and j or nil end
  local j = enc()
  if not j and d.list then d.list.items = nil; j = enc() end   -- too big: the list is asked again
  if not j and d.ai then d.ai = nil; j = enc() end             -- then without the AI conversation
  if j then cache_write(OFR.RESUME, j) else cache_remove(OFR.RESUME) end
end

function OFR.resume()
  local d = OFR.decode(cache_read(OFR.RESUME))
  if not d or d.v ~= 1 or type(d.screen) ~= 'string' then return end
  local now, t = OFR.epoch(), tonumber(d.t)
  if now and t and (now - t > OFR.RESUME_SEC or now < t) then return end
  pcall(function() ctx.budget:extend() end)
  if d.where == 'local' then
    coll = d.coll and Lib.collection(d.coll) or nil
    if not coll then return end                       -- the collection is gone: the menu
    where = 'local'
  elseif d.where == 'cf' then
    if cfg.host == '' then return end
    where, acct = 'cf', d.acct
  end
  local s = d.screen
  if type(d.feeds) == 'table' then
    feeds.top, feeds.path = tonumber(d.feeds.top) or 1, type(d.feeds.path) == 'table' and d.feeds.path or {}
    if d.feeds['local'] then feeds['local'] = true; fill_local_feeds() else feeds.items = d.feeds.items or {} end
  end
  if type(d.tags) == 'table' then tags.items, tags.top = d.tags.items or {}, tonumber(d.tags.top) or 1 end
  if s == 'menu' or s == 'offline' then screen = s; return end
  if s == 'feeds' then
    if feeds['local'] then screen = 'feeds' elseif #feeds.items > 0 then screen = 'feeds' else fetch_feeds() end
    return
  end
  if s == 'tags' then screen = #tags.items > 0 and 'tags' or 'menu'; return end
  local l = d.list
  if type(l) ~= 'table' then return end
  list.kind, list.id, list.title, list.page = l.kind or 'unread', l.id, l.title or '', tonumber(l.page) or 1
  list.has_more, list.cached, list.n, list.err = l.has_more and true or false, l.cached and true or false, tonumber(l.n), nil
  list['local'] = l['local'] and true or nil
  list.top = tonumber(l.top) or 1
  preview = nil
  screen = 'list'
  if list.kind == 'offline' then OFR.show_list()
  elseif list['local'] then show_local_rows(true)
  elseif type(l.items) == 'table' and #l.items > 0 then list.items = l.items
  else list.items, list.top = {}, 1; fetch_list() end
  if list.top > #list.items then list.top = window_of(math.max(1, #list.items)) end
  local a = d.art
  if s ~= 'article' or type(a) ~= 'table' or type(a.data) ~= 'table' then return end
  art.id, art.title, art.feed, art.date = a.id, a.data.title or '', a.feed or '', a.date or ''
  art.off, art.cached, art.from_preview = a.off, a.cached and true or false, list.items[tonumber(a.from) or 0]
  LX.stack, LX.want = {}, nil
  screen = 'article'
  release_images()
  layout_article(a.data)
  local p, n = tonumber(a.page) or 1, tonumber(a.pages) or 1
  if n ~= art.pages then p = math.floor((p - 1) / math.max(1, n) * art.pages + 0.5) + 1 end   -- laid out at another size
  art.page = math.max(1, math.min(art.pages, p))
  load_page_images()
  if type(d.ai) == 'table' then UI.restore(d.ai) end      -- the AI screen it was left on
end

function on_load(c)
  load_cfg()
  A.normalize(cfg)                 -- aion: a boolean
  UI.import()
  if cfg.screen == 'landscape' then apply_orientation() end   -- the first frame is already turned
  read_accounts(cache_read('accounts.txt'))   -- the saved list draws the folders at once
  Lib.init({ submit = net_submit, worker = function(path, cb, label) request(path, cb, label) end,
             has_worker = function() return base_url() ~= nil end })
  reload_colls()
  -- no Wi-Fi at start (OFR.wake): what waited goes once the network answers (net_queue.online);
  -- without a saved account list the menu has no rows to tap yet, so it is asked at once
  OFR.deferred = true
  if cfg.host ~= '' and not cache_read('accounts.txt') then OFR.wake() end
  local ok, e = pcall(OFR.resume)
  if not ok then screen, where, acct, coll = 'menu', nil, nil, nil; ERR = tostring(e) end
end

function on_leave()
  if screen == 'article' then OFR.leave() end
  pcall(OFR.snapshot)
  -- release: a very short keep lets Wi-Fi go down soon after the app is left
  pcall(function() ctx.net:keep_wifi(1) end)
  if qr_img and qr_img.img then pcall(function() qr_img.img:release() end) end
end
