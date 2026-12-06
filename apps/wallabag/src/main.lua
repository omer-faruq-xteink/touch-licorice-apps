-- wallabag for XTOS Licorice, API 2.18. Talks to a wallabag server's API v2 directly over HTTPS
-- (ctx.net): the user's own server or a hosted one. Signs in with OAuth (the API client's id and
-- secret, made in wallabag's "API clients management", plus the username and password once;
-- then refresh tokens), turns the saved article HTML into styled text on the device and keeps an
-- offline cache in ctx.storage. Built from the Instapaper app: same list, preview and article
-- screens, Archive and Star; the reading position is kept on the reader (wallabag has none).
--
-- Screens: menu (Unread / Starred / Archive / Tags / Settings), list (paged, long-press for a
-- preview), article (paged, ends with the source QR code, Archive and Star), tags, settings.
-- Every ctx.* function is a method on this API: colon calls everywhere.

-- Portrait (480 x 800) or landscape (800 x 480), chosen in Settings (the manifest asks for API 2.18):
-- the layout follows ctx.screen's size, a list page holds the rows that fit (12 or 6) and asks
-- for that many, the menu and Settings take two columns, and after turning, the article and the
-- preview are laid out again at the same place.
local A = require('ai')          -- the optional AI questions (tools/gamekit/ai.lua)
local UI                         -- their screens (tools/gamekit/aiui.lua), made before on_draw
local W, H, TOP = 480, 800, 56
local QR_PX = 200             -- the source QR code at the end of an article, at most this wide
local LIST_N = 12             -- list rows a page: the rows that fit (sync_screen)
local LIST_MAX_ITEMS = 240    -- list rows kept in memory as pages are appended
local TEXT_MAX = 40000         -- article text kept (characters), cut at a word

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
local WIFI_KEEP_MS = 5 * 60 * 1000
local wifi_kept_at = nil
local function keep_wifi(force)
  local t = now_ms()
  if not force and t and wifi_kept_at and t - wifi_kept_at < 30000 then return end
  wifi_kept_at = t
  pcall(function() ctx.net:keep_wifi(WIFI_KEEP_MS) end)
end

-- Network queue. The host appears to carry one request at a time: a second one started while
-- another is in flight never got an answer (the feeds list stayed on "loading"). So requests
-- run one after the other, images included. A request with no answer within its timeout is
-- cancelled and reported as failed, and the next one starts.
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
  if not ok then net_finish(job, nil, tostring(err):sub(1, 60)); return end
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
local cfg = { host = '', client_id = '', client_secret = '', username = '', password = '', size = 'default', images = false, screen = 'portrait' }
for k, v in pairs(A.DEFAULTS) do cfg[k] = v end   -- AI: aion, aiprov, aiurl, aikey, aimodel, ailang, aiextra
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
local load_page_images, release_images, draw_image_line   -- defined in the images section
local FULL = {}               -- a picture on the whole screen: view, open, close, is_open, draw (images section)
local settings_list, setting_rect, sync_screen   -- defined with Settings / before on_input
local draw_source_line                                    -- the source QR block, images section
local function cpre() return '' end           -- (the Instapaper app's per-account cache prefix: one account here)

-- list screen
local list = { kind = 'unread', id = nil, title = '', page = 1, items = {}, has_more = false, cached = false }
-- long-press preview over the list: { item, lines, box = {x, y, w, h}, open = {..}, close = {..} }
local preview = nil
local suppress_up = false     -- the release that ends a long press must not also act as a tap
local preview_can             -- defined with the preview navigation; draw_preview needs it
local article_back            -- Back from an article: to its preview if it was opened there
-- feeds screen
local feeds = { items = {}, top = 1 }
-- article screen
local HL, HLX = nil, {}       -- highlights: the module and this app's side (defined below)
local art = { id = nil, title = '', feed = '', date = '', lines = {}, starts = { 1 }, page = 1, pages = 1, cached = false }
local measure_cache = {}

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
local function note(s) status = tostring(s or '') end

local function refresh() pcall(function() ctx:invalidate() end) end

-- A side button arrives as more than one key event on API 2.9 (press and release, or a repeat),
-- which turned one press into two pages. Ignore release events and the same key again within
-- KEY_GAP_MS, whatever the host calls its fields.
local KEY_GAP_MS = 250
local last_key, last_key_ms = nil, nil
local function key_accepted(ev)
  local ph = ev.phase or ev.action or ev.state
  if ph == 'up' or ph == 'release' or ph == 'released' or ev.pressed == false or ev.down == false then return false end
  local now = tonumber(ev.time_ms)
  if not now then
    local ok, m = pcall(function() return ctx.clock:millis() end)
    now = ok and tonumber(m) or nil
  end
  if now and last_key == ev.key and last_key_ms and now - last_key_ms >= 0 and now - last_key_ms < KEY_GAP_MS then return false end
  last_key, last_key_ms = ev.key, now
  return true
end

------------------------------------------------------------------ config

local function cache_read_raw(name)
  local ok, s = pcall(function() return ctx.storage:read(name) end)
  return (ok and type(s) == 'string') and s or nil
end

local function load_cfg()
  local s = cache_read_raw('config.txt')
  for k, v in (s or ''):gmatch('([%w_]+)=([^\n]*)') do
    if k == 'images' then cfg.images, cfg.imgtap = (v == '1' or v == 'tap'), v == 'tap'
    elseif k == 'size' then cfg.size = (SIZES[v] or size_px(v)) and v or 'default'
    elseif k == 'screen' then cfg.screen = v:match('^landscape') and 'landscape' or 'portrait'
    elseif cfg[k] ~= nil then cfg[k] = (v:gsub('%s+$', '')) end   -- a config.txt written on Windows ends lines in CR
  end
end

local function save_cfg()
  local t = {}
  for _, k in ipairs({ 'host', 'client_id', 'client_secret', 'username', 'password', 'size' }) do t[#t + 1] = k .. '=' .. cfg[k] end
  t[#t + 1] = 'images=' .. (cfg.images and (cfg.imgtap and 'tap' or '1') or '0')
  t[#t + 1] = 'screen=' .. cfg.screen
  pcall(function() ctx.storage:write('config.txt', table.concat(t, '\n') .. A.cfg_lines(cfg)) end)
end

-- the server's address: "app.wallabag.it", "https://wb.example.org/", "http://192.168.1.5:8080"
local function base_url()
  local host = cfg.host:gsub('^%s+', ''):gsub('%s+$', ''):gsub('/+$', '')
  if host == '' then return nil end
  if not host:match('^https?://') then host = 'https://' .. host end
  return host
end
local function configured()
  return base_url() ~= nil and cfg.client_id ~= '' and cfg.client_secret ~= '' and cfg.username ~= ''
end

------------------------------------------------------------------ network

-- seconds since 1970, for the token's expiry (ctx.clock:now().epoch_sec)
local function epoch_now()
  for _, f in ipairs({
    function() local t = ctx.clock:now(); return type(t) == 'table' and (t.epoch_sec or t.epoch or t.unix) or nil end,
  }) do
    local ok, v = pcall(f)
    if ok and tonumber(v) and tonumber(v) > 1000000000 then return math.floor(tonumber(v)) end
  end
  return nil
end

local function url_encode(t)
  return (tostring(t):gsub('[^%w%-%._~]', function(c) return string.format('%%%02X', c:byte()) end))
end
local function form(t)
  local out = {}
  for _, kv in ipairs(t) do out[#out + 1] = kv[1] .. '=' .. url_encode(kv[2]) end
  return table.concat(out, '&')
end

-- OAuth: an access token lives an hour, a refresh token two weeks; both are kept in token.txt.
-- Without a usable refresh token the password signs in again (when it is saved).
local tok = { access = '', refresh = '', expires = 0 }
local function load_tokens()
  local s = cache_read_raw('token.txt') or ''
  tok.access = s:match('access=([^\n]*)') or ''
  tok.refresh = s:match('refresh=([^\n]*)') or ''
  tok.expires = tonumber(s:match('expires=(%d+)')) or 0
end
local function save_tokens()
  pcall(function() ctx.storage:write('token.txt', 'access=' .. tok.access .. '\nrefresh=' .. tok.refresh .. '\nexpires=' .. tok.expires) end)
end
local function forget_tokens() tok.access, tok.refresh, tok.expires = '', '', 0; save_tokens() end

-- wallabag errors: {"error": "invalid_grant", "error_description": ".."} or {"code": 401, "message": ".."}
local function api_error(st, body)
  local okj, d = pcall(function() return ctx.json:decode(body) end)
  local msg = okj and type(d) == 'table' and (d.error_description or d.message or d.error) or nil
  if st == 401 or st == 403 or st == 400 then return 'sign-in refused' .. (msg and (': ' .. tostring(msg)) or (' (' .. st .. ')')) end
  return 'HTTP ' .. tostring(st) .. (msg and (' ' .. tostring(msg)) or (' ' .. short(body or '', 40)))
end

local function status_of(resp) return type(resp) == 'table' and (tonumber(resp.status) or tonumber(resp.code)) or nil end

-- ask the token endpoint (grant: 'password' or 'refresh_token'); on_done(ok, err)
local function token_request(grant, on_done)
  local fields = { { 'grant_type', grant }, { 'client_id', cfg.client_id }, { 'client_secret', cfg.client_secret } }
  if grant == 'password' then
    fields[#fields + 1] = { 'username', cfg.username }
    fields[#fields + 1] = { 'password', cfg.password }
  else
    fields[#fields + 1] = { 'refresh_token', tok.refresh }
  end
  local body = form(fields)
  local opts = { url = base_url() .. '/oauth/v2/token', method = 'POST', body = body,
                 headers = { ['Content-Type'] = 'application/x-www-form-urlencoded', ['Accept'] = 'application/json',
                             ['Content-Length'] = tostring(#body) } }
  net_submit(opts, 'signing in', 30000, function(resp, err)
    if err then on_done(false, err); return end
    local st = status_of(resp)
    local raw = type(resp) == 'table' and resp.body or nil
    local okj, d = pcall(function() return ctx.json:decode(raw) end)
    if (st and st >= 400) or not okj or type(d) ~= 'table' or type(d.access_token) ~= 'string' then
      on_done(false, (st and st >= 400) and api_error(st, raw) or ('bad answer: ' .. short(raw or '', 40)))
      return
    end
    tok.access = d.access_token
    tok.refresh = type(d.refresh_token) == 'string' and d.refresh_token or tok.refresh
    tok.expires = (epoch_now() or 0) + (tonumber(d.expires_in) or 3600)
    save_tokens()
    on_done(true)
  end)
end

-- a usable access token, then go(); else fail(err). Refresh first, the password after that.
local function with_token(go, fail)
  if not configured() then fail('sign in: see Settings'); return end
  local now = epoch_now()
  if tok.access ~= '' and (not now or now < tok.expires - 60) then go(); return end
  local function by_password()
    if cfg.password == '' then fail('sign in again: enter the password in Settings'); return end
    token_request('password', function(ok, err) if ok then go() else fail(err) end end)
  end
  if tok.refresh ~= '' then
    token_request('refresh_token', function(ok) if ok then go() else tok.refresh = ''; by_password() end end)
  else
    by_password()
  end
end

-- the bytes of an article image, straight from the resizer URL (no wallabag credentials go
-- with it); on_done(body) or on_done(nil, err)
local function fetch_image(url, on_done, accept)
  local headers = { ['Accept'] = accept or 'image/jpeg', ['User-Agent'] = 'Mozilla/5.0 (Xteink wallabag mini app)' }
  net_submit({ url = url, method = 'GET', headers = headers }, loading or 'loading image', 30000, function(resp, err)
    if err then on_done(nil, err); return end
    local st = status_of(resp)
    local body = type(resp) == 'table' and resp.body or nil
    if type(body) ~= 'string' or (st and st >= 400) then on_done(nil, 'HTTP ' .. tostring(st)); return end
    on_done(body)
  end, true)
end

-- an API call; method defaults to GET, form_body (a urlencoded string) goes with PATCH / POST.
-- raw: hand back the body as it is (no JSON); extra: more headers. on_done(data, err, body)
local function request(path, on_done, label, method, form_body, raw, extra)
  keep_wifi()
  method = method or 'GET'
  local function call(retried)
    local headers = { ['Accept'] = raw and '*/*' or 'application/json', ['Authorization'] = 'Bearer ' .. tok.access }
    for k, v in pairs(extra or {}) do headers[k] = v end
    local o = { url = base_url() .. path, method = method, headers = headers }
    if method ~= 'GET' then
      headers['Content-Type'] = 'application/x-www-form-urlencoded'
      o.body = form_body or ''
      headers['Content-Length'] = tostring(#o.body)
    end
    local timeout = path:find('/entries/%d') and 60000 or 30000
    net_submit(o, label or ('loading ' .. short(path:gsub('%?.*$', ''), 30)), timeout, function(resp, err)
      if err then on_done(nil, err); return end
      if type(resp) ~= 'table' then on_done(nil, 'no response'); return end
      local st = status_of(resp)
      local body = resp.body
      if st == 401 and not retried then                 -- the token ran out early: sign in once more
        tok.access = ''
        with_token(function() call(true) end, function(e) on_done(nil, e) end)
        return
      end
      if resp.error and not body then on_done(nil, tostring(resp.error)); return end
      if st and st >= 400 then on_done(nil, api_error(st, body)); return end
      if type(body) ~= 'string' then on_done(nil, 'empty body'); return end
      if raw then on_done(body, nil, body); return end
      if method ~= 'GET' and body == '' then on_done({}, nil, ''); return end
      local okj, data = pcall(function() return ctx.json:decode(body) end)
      if not okj or type(data) ~= 'table' then
        on_done(nil, #body >= 131072 and 'too long for the reader' or ('bad json: ' .. short(body, 40)), body)
        return
      end
      on_done(data, nil, body)
    end)
  end
  with_token(function() call(false) end, function(e) note(short(e, 52)); on_done(nil, e) end)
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
local function is_copy(n) return n:match('^a%d+i?%.txt$') or n:match('^x%d+_a%d+i?%.txt$') end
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
-- names: the copies to remove (an archived article's, with and without images)
local function cache_drop(names)
  local gone, out = {}, {}
  for _, n in ipairs(names) do gone[n] = true; cache_remove(n) end
  for _, n in ipairs(copies()) do if not gone[n] then out[#out + 1] = n end end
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
  local key = tostring(fk or '') .. '' .. s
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
local function wrap_para(out, para, fname, width, indent, base, dk)
  local font = font_of(fname)
  local okl, lh = pcall(function() return font.line_height end)
  lh = (okl and tonumber(lh)) or (type(fname) == 'number' and fname * 5 // 4) or (fname == 'large' and 30 or fname == 'small' and 20 or 24)
  local function push(s, wo) out[#out + 1] = { s = s, f = fname, h = lh, x = indent, wo = wo, dk = wo and dk or nil } end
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
    elseif line == '' then line, lw, wo = word, ww, base and { off } or nil
    elseif lw + space_w + ww <= width then
      line, lw = line .. ' ' .. word, lw + space_w + ww
      if wo then wo[#wo + 1] = off end
    else push(line, wo); line, lw, wo = word, ww, base and { off } or nil end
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
  local text = data.text or ''
  local dk = 'w' .. tostring(art.id)
  local info = {}
  for k, im in ipairs(type(data.images) == 'table' and data.images or {}) do
    if type(im) == 'table' then info[tonumber(im.n) or k] = im end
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
        if line:sub(1, 2) == '# ' then wrap_para(out, line:sub(3), S.head, W - 24, 0, b + 2, dk)
        elseif line:sub(1, 2) == '> ' then wrap_para(out, line:sub(3), S.body, W - 48, 24, b + 2, dk)
        elseif line:sub(1, 4) == '• ' then wrap_para(out, line, S.body, W - 40, 16, b, dk)  -- the bullet is 3 UTF-8 bytes
        elseif line ~= '' then wrap_para(out, line, S.body, W - 24, 0, b, dk) end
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
    out[#out + 1] = { s = '', f = 'small', h = 30 + QR_PX + 12 + #addr * 22, x = 0, source = url, addr = addr }
  end
  -- Archive and Star under it
  out[#out + 1] = { s = '', f = 'small', h = 76, x = 0, actions = true }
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
    HL.doc(dk, { text = text, title = data.title or art.title, kind = 'article',
      site = data.feed or data.site_name or data.domain_name or art.feed,
      pct = function(o) return #text > 0 and math.floor((o - 1) * 100 / #text) or 0 end })
  end
end

------------------------------------------------------------------ wallabag data

local function str(v) if type(v) == 'string' and v ~= '' then return v end return nil end
local function int_id(v)
  local n = tonumber(v)
  if not n then return nil end
  return string.format('%d', math.floor(n))
end
local function host_of(url)
  local h = tostring(url or ''):match('^%a+://([^/:?#]+)') or ''
  return (h:gsub('^www%.', ''))
end
-- "2026-10-27T10:00:00+0000" -> "2026-10-27"
local function day_of(t) return tostring(t or ''):match('^(%d%d%d%d%-%d%d%-%d%d)') or '' end
local function yes(v) return v == true or v == 1 or v == '1' end

-- Reading position: wallabag keeps none, so the page reached in each article is kept on the
-- reader (pos.txt, "id fraction" lines, the POS_KEEP most recent) and the article opens there.
local POS_KEEP = 200
local positions, pos_order = {}, {}
local function load_positions()
  positions, pos_order = {}, {}
  for id, f in (cache_read_raw('pos.txt') or ''):gmatch('(%d+) ([%d%.]+)') do
    if not positions[id] then pos_order[#pos_order + 1] = id end
    positions[id] = tonumber(f)
  end
end
local function save_position(id, f)
  for i = #pos_order, 1, -1 do if pos_order[i] == id then table.remove(pos_order, i) end end
  pos_order[#pos_order + 1] = id
  positions[id] = f
  while #pos_order > POS_KEEP do positions[table.remove(pos_order, 1)] = nil end
  local lines = {}
  for _, k in ipairs(pos_order) do lines[#lines + 1] = k .. ' ' .. string.format('%.4f', positions[k]) end
  pcall(function() ctx.storage:write('pos.txt', table.concat(lines, '\n')) end)
end

-- GET /api/entries: unread is "not archived", starred, archive, or one tag (by its label).
-- detail=metadata leaves the article text out; a server that ignores it (older than 2.4) sends
-- every text, and twelve of them pass the reader's 128 KB, so such a list is asked 3 at a time.
-- Otherwise a page is the rows that fit (LIST_N follows the screen: 12, or 6 in landscape).
local three_at_a_time = false
local function per_page() return three_at_a_time and math.min(3, LIST_N) or LIST_N end
local function list_path(page)
  local q = '/api/entries.json?sort=created&order=desc&detail=metadata&perPage=' .. per_page() .. '&page=' .. page
  if list.id then return q .. '&tags=' .. url_encode(list.id) end
  if list.kind == 'starred' then return q .. '&starred=1' end
  if list.kind == 'archive' then return q .. '&archive=1' end
  return q .. '&archive=0'
end

-- the list row's second line: site, date saved, reading time, position and a star
local function row_meta(it)
  local pct = math.floor((it.progress or 0) * 100 + 0.5)
  return it.day .. ((it.minutes or 0) > 0 and ('  ' .. it.minutes .. ' min') or '') ..
    (pct > 0 and ('  ' .. pct .. '%') or '') .. (it.liked and '  *' or '')
end

local function tag_names(e)
  local out = {}
  for _, t in ipairs(type(e.tags) == 'table' and e.tags or {}) do
    if type(t) == 'table' and str(t.label) then out[#out + 1] = t.label end
  end
  return table.concat(out, ', ')
end

-- GET /api/entries -> the list shape the screens use; has_more from page / pages
local function to_list(d, page)
  local items = {}
  local emb = type(d) == 'table' and type(d._embedded) == 'table' and d._embedded.items or nil
  for _, e in ipairs(type(emb) == 'table' and emb or {}) do
    local id = type(e) == 'table' and int_id(e.id)
    if id then
      local url = str(e.url) or str(e.given_url)
      local it = {
        id = id, url = url, title = str(e.title) or url or '(untitled)', host = str(e.domain_name) or host_of(url),
        day = day_of(e.created_at), minutes = tonumber(e.reading_time), liked = yes(e.is_starred),
        archived = yes(e.is_archived), tags = tag_names(e), progress = positions[id] or 0, read = true,
      }
      local about = {}
      if (it.minutes or 0) > 0 then about[#about + 1] = it.minutes .. ' min read' end
      if it.tags ~= '' then about[#about + 1] = 'Tags: ' .. it.tags end
      it.excerpt = table.concat(about, '  ·  ')
      it.feed, it.date = it.host, row_meta(it)
      items[#items + 1] = it
    end
  end
  local pg, pages = type(d) == 'table' and tonumber(d.page) or page, type(d) == 'table' and tonumber(d.pages) or nil
  return { items = items, has_more = pages and (pg or page) < pages or (#items >= per_page()) }
end

-- GET /api/tags -> { {id = label, name = label} ... }, by name
local function to_tags(d)
  local out = {}
  for _, t in ipairs(type(d) == 'table' and d or {}) do
    if type(t) == 'table' and str(t.label) then out[#out + 1] = { id = t.label, name = t.label } end
  end
  table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
  return out
end

-- HTML -> text with the markers the layout styles: paragraphs split by a blank line, "# "
-- headings, "> " quotes, "• " list items. Source line breaks are spaces, as in a browser.
local DROP = { script = true, style = true, svg = true, iframe = true, noscript = true, template = true, head = true }
local BLOCK_END = { p = true, div = true, li = true, blockquote = true, pre = true, tr = true, figure = true,
  figcaption = true, dd = true, dt = true, section = true, article = true, header = true, footer = true,
  table = true, ul = true, ol = true, h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true }
local NAMED = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'", nbsp = ' ', ensp = ' ', emsp = ' ',
  thinsp = ' ', mdash = '\226\128\148', ndash = '\226\128\147', hellip = '\226\128\166',
  lsquo = '\226\128\152', rsquo = '\226\128\153', ldquo = '\226\128\156', rdquo = '\226\128\157',
  laquo = '\194\171', raquo = '\194\187', copy = '\194\169', reg = '\194\174', trade = '\226\132\162',
  middot = '\194\183', bull = '\226\128\162', euro = '\226\130\172', pound = '\194\163', deg = '\194\176',
  times = '\195\151', shy = '', zwj = '', zwnj = '' }

local function decode_entities(t)
  return (t:gsub('&(#?[%w]+);', function(b)
    if b:sub(1, 1) == '#' then
      local hex = b:sub(2, 2) == 'x' or b:sub(2, 2) == 'X'
      local code = hex and tonumber(b:sub(3), 16) or tonumber(b:sub(2))
      if not code or code <= 0 or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return '' end
      if code < 0x20 and code ~= 9 and code ~= 10 and code ~= 13 then return '' end
      if code == 0xA0 then return ' ' end
      local ok, ch = pcall(utf8.char, code)
      return ok and ch or ''
    end
    return NAMED[b] or NAMED[b:lower()]
  end))
end

-- Pictures: the article's <img> become "[[img:N]]" paragraphs and entries {w, h, src} in imgs,
-- src being a greyscale JPEG from the free images.weserv.nl resizer (the device fetches it; RSS
-- does the same). With width and height in the HTML the picture keeps that shape, fitted to the
-- screen (at most IMG_W x IMG_H, never enlarged); without them it fits a 456 x 342 box. Icons
-- and tracking pixels (both sides at most TINY_IMG) are left out.
local IMG_W, IMG_H, TINY_IMG, MAX_IMAGES = 456, 640, 80, 12

local function attr(tag, name)
  local v = tag:match('[%s]' .. name .. '%s*=%s*"([^"]*)"') or tag:match('[%s]' .. name .. "%s*=%s*'([^']*)'")
    or tag:match('[%s]' .. name .. '%s*=%s*([^%s>"\']+)')
  return v and decode_entities(v) or nil
end

local function absolute(src, base)
  src = (src or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if src == '' or src:match('^data:') then return nil end
  if src:match('^https?://') then return src end
  if src:sub(1, 2) == '//' then return 'https:' .. src end
  local origin = tostring(base or ''):match('^(https?://[^/]+)')
  if not origin then return nil end
  if src:sub(1, 1) == '/' then return origin .. src end
  local dir = tostring(base):match('^(https?://.*/)') or (origin .. '/')
  return dir .. src
end

local function picture(tag, base)
  -- lazy-loading pages keep the real address in data-src and a placeholder in src
  local src = attr(tag, 'data%-src') or attr(tag, 'data%-original') or attr(tag, 'data%-lazy%-src')
  local plain = attr(tag, 'src')
  if not src and plain and not plain:match('^data:') then src = plain end
  if not src then
    local set = attr(tag, 'srcset') or attr(tag, 'data%-srcset')
    src = set and set:match('^%s*([^%s,]+)')
  end
  src = absolute(src, base)
  if not src then return nil end
  local w = tonumber((attr(tag, 'width') or ''):match('^%s*(%d+)%s*$'))
  local h = tonumber((attr(tag, 'height') or ''):match('^%s*(%d+)%s*$'))
  if (w and w <= 2) or (h and h <= 2) then return nil end                -- tracking pixels
  if w and h and w <= TINY_IMG and h <= TINY_IMG then return nil end     -- icons, emoji
  if w and h then
    if w > IMG_W then h = math.floor(h * IMG_W / w + 0.5); w = IMG_W end
    if h > IMG_H then w = math.floor(w * IMG_H / h + 0.5); h = IMG_H end
    w, h = math.max(w, 16), math.max(h, 16)
  else
    w, h = IMG_W, 342
  end
  return { w = w, h = h, src = 'https://images.weserv.nl/?url=' .. url_encode(src) .. '&w=' .. w .. '&h=' .. h
    .. '&fit=contain&cbg=white&output=jpg&q=70&filt=greyscale' }
end

local function html_to_text(html, max, imgs, base)
  pcall(function() ctx.budget:extend() end)   -- a long article takes more than a callback's 1000 ms
  local src = tostring(html or ''):gsub('<!%-%-.-%-%->', ' ')
  local out, i, n, skip = {}, 1, #src, nil
  while i <= n do
    local a = src:find('<', i, true)
    if not a then
      if not skip then out[#out + 1] = (src:sub(i):gsub('[\r\n\t]', ' ')) end
      break
    end
    if not skip and a > i then out[#out + 1] = (src:sub(i, a - 1):gsub('[\r\n\t]', ' ')) end
    local b = src:find('>', a, true)
    if not b then break end
    local tag = src:sub(a + 1, b - 1)
    local close, name = tag:match('^(/?)%s*([%a][%w]*)')
    name = name and name:lower()
    if skip then
      if close == '/' and name == skip then skip = nil end
    elseif name then
      if close == '' and DROP[name] and not tag:match('/%s*$') then skip = name
      elseif name == 'br' then out[#out + 1] = '\n'
      elseif close == '' and name:match('^h[1-6]$') then out[#out + 1] = '\n\n# '
      elseif close == '' and name == 'blockquote' then out[#out + 1] = '\n\n> '
      elseif close == '' and name == 'hr' then out[#out + 1] = '\n\n* * *\n\n'
      elseif close == '' and name == 'li' then out[#out + 1] = '\n\226\128\162 '
      elseif close == '' and (name == 'p' or name == 'div') then out[#out + 1] = '\n\n'
      elseif close == '' and name == 'img' and imgs and #imgs < MAX_IMAGES then
        local pic = picture(' ' .. tag:sub(4), base)
        if pic then imgs[#imgs + 1] = pic; out[#out + 1] = '\n\n[[img:' .. #imgs .. ']]\n\n' end
      elseif close == '/' and BLOCK_END[name] then out[#out + 1] = '\n\n' end
    end
    i = b + 1
  end
  local t = decode_entities(table.concat(out))
  t = t:gsub('\194\160', ' '):gsub('[ \t\f\v]+', ' '):gsub(' *\n *', '\n')
  -- markers left without text (an empty heading or list item) go
  for _ = 1, 2 do t = t:gsub('\n# *\n', '\n'):gsub('\n> *\n', '\n'):gsub('\n\226\128\162 *\n', '\n') end
  t = t:gsub('\n\n\n+', '\n\n'):gsub('^%s+', ''):gsub('%s+$', '')
  max = max or TEXT_MAX
  if #t > max then
    local cut = t:sub(1, max)
    local sp = cut:match('^.*() ')
    if sp and sp > max * 0.8 then cut = cut:sub(1, sp - 1) end
    -- never end inside a UTF-8 character
    cut = cut:gsub('[\192-\255][\128-\191]*$', '')
    t = cut .. '\226\128\166'
  end
  return t
end

-- GET /api/entries/<id> -> the article shape the layout uses
local function to_article(d, item)
  local url = (item and item.url) or str(d.url) or ''
  local host = (item and item.host) or str(d.domain_name) or host_of(url)
  local authors = type(d.published_by) == 'table' and table.concat(d.published_by, ', ') or ''
  local imgs = cfg.images and {} or nil
  return {
    title = (item and item.title) or str(d.title) or '',
    feed = host .. (authors ~= '' and ('  ' .. authors) or ''),
    date = (item and item.day) or day_of(d.created_at),
    url = url,
    text = html_to_text(d.content or '', TEXT_MAX, imgs, url),
    images = imgs,
  }
end

-- GET /api/entries/<id>/export.txt (the title, then the text) -> the same shape, without pictures
local function to_article_txt(body, item)
  local t = tostring(body or ''):gsub('\r\n?', '\n')
  if item and item.title and t:sub(1, #item.title) == item.title then t = t:sub(#item.title + 1) end
  t = t:gsub('^%s+', '')
  if not t:find('\n\n', 1, true) then t = t:gsub('\n+', '\n\n') end         -- one paragraph a line
  if #t > TEXT_MAX then t = t:sub(1, TEXT_MAX):gsub('[\192-\255][\128-\191]*$', '') .. '\226\128\166' end
  return { title = item and item.title or '', feed = item and item.host or '', date = item and item.day or '',
           url = item and item.url or '', text = t, images = {} }
end

-- the converted article as a small text file: header lines, then the text
local function art_encode(a)
  local function one(v) return (tostring(v or ''):gsub('[\n\t]', ' ')) end
  local pics = {}
  for _, im in ipairs(a.images or {}) do pics[#pics + 1] = im.w .. ' ' .. im.h .. ' ' .. one(im.src) end
  return 'IPA2\n' .. one(a.title) .. '\n' .. one(a.feed) .. '\n' .. one(a.date) .. '\n' .. one(a.url) .. '\n'
    .. table.concat(pics, '\t') .. '\n' .. (a.text or '')
end
local function art_decode(raw)
  if type(raw) ~= 'string' then return nil end
  if raw:sub(1, 5) == 'IPA1\n' then
    local title, feed, date, url, text = raw:match('^IPA1\n([^\n]*)\n([^\n]*)\n([^\n]*)\n([^\n]*)\n(.*)$')
    if title then return { title = title, feed = feed, date = date, url = url, text = text } end
    return nil
  end
  if raw:sub(1, 5) ~= 'IPA2\n' then return nil end
  local title, feed, date, url, pics, text = raw:match('^IPA2\n([^\n]*)\n([^\n]*)\n([^\n]*)\n([^\n]*)\n([^\n]*)\n(.*)$')
  if not title then return nil end
  local images = {}
  for entry in pics:gmatch('[^\t]+') do
    local w, h, src = entry:match('^(%d+) (%d+) (.+)$')
    if w then images[#images + 1] = { w = tonumber(w), h = tonumber(h), src = src } end
  end
  return { title = title, feed = feed, date = date, url = url, text = text, images = images }
end

------------------------------------------------------------------ offline articles
-- Articles kept for reading without Wi-Fi (tools/gamekit/offline.lua: the store, the Download
-- newest N and Delete boxes, Archive / Star waiting for the network); OFF is this app's side.
local OFF = {}
-- in the offline articles (and an article or the AI questions opened from them) Wi-Fi is not
-- kept up: the keep is let go once, unless a request is under way (a request keeps it itself)
function OFF.offline_mode()
  return list.kind == 'offline' and (screen == 'list' or screen == 'article' or screen == 'chat'
    or screen == 'aimenu' or screen == 'aiask')
end
function OFF.wifi()
  if not OFF.offline_mode() then if OFF.awake then keep_wifi() end; return end
  if wifi_kept_at ~= false and not net_active and #net_queue == 0 then
    wifi_kept_at = false                             -- the next keep_wifi() calls the host again
    pcall(function() ctx.net:keep_wifi(1) end)
  end
end
local function patch_fields(act)
  if act == 'archive' then return 'archive=1', 'archiving', function(d) return yes(d.is_archived) end end
  local want = act == 'star'
  return 'starred=' .. (want and '1' or '0'), want and 'starring' or 'removing the star', function(d) return yes(d.is_starred) == want end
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

local OF = require('offline').new({
  read = cache_read, write = cache_write, remove = cache_remove, pre = cpre,
  encode = art_encode, decode = art_decode, row_meta = row_meta,
  copy = function(item) return art_decode(cache_read('a' .. item.id .. (cfg.images and 'i' or '') .. '.txt')) end,
  fetch = function(item, done)
    request('/api/entries/' .. item.id .. '.json', function(data, err, body)
      if data then done(to_article(data, item)); return end
      if not (body and #body >= 131072) then done(nil, err); return end
      -- the reader cuts answers at 128 KB: a long article comes as plain text instead
      request('/api/entries/' .. item.id .. '/export.txt', function(text, err2)
        if text then done(to_article_txt(text, item)) else done(nil, err2) end
      end, 'saving offline', nil, nil, true)
    end, 'saving offline')
  end,
  list = function(kind, id, n, done)
    local q = '/api/entries.json?sort=created&order=desc&detail=metadata&perPage=' .. n .. '&page=1'
    if id then q = q .. '&tags=' .. url_encode(id) elseif kind == 'starred' then q = q .. '&starred=1' else q = q .. '&archive=0' end
    request(q, function(data, err) if data then done(to_list(data, 1).items) else done(nil, err) end end, 'asking for the list')
  end,
  send = function(act, id, done)                -- archive, star, unstar
    local fields, label, took = patch_fields(act)
    request('/api/entries/' .. id .. '.json', function(data, err)
      if data and took(data) then done(nil) else done(err or 'the server did not take the change') end
    end, label, 'PATCH', fields)
  end,
  extra_out = function(it) return tostring(it.minutes or '') .. '|' .. tostring(it.tags or '') end,
  extra_in = function(it, s)
    local m, t = s:match('^(%d*)|(.*)$')
    it.minutes, it.tags = tonumber(m), t or ''
  end,
  note = note, refresh = refresh, short = short, wide = wide, fit = fit, dims = function() return W, H end,
})

------------------------------------------------------------------ loaders

-- The list keeps every page fetched so far in list.items and shows LIST_N rows from list.top.
-- Next (button, side key or swipe) on the last screen fetches the following page while the
-- Worker says there is more, and appends it; the new rows start on the next screen.

local function list_cache_name(page)
  return cpre() .. 'l_' .. list.kind .. '_' .. (list.id or '0') .. '_' .. page .. '.txt'
end


local function open_list(kind, id, title)
  list.kind, list.id, list.title, list.page = kind, id, title or kind, 0
  list.items, list.has_more, list.cached, list.top = {}, false, false, 1
  preview = nil
  screen = 'list'
end

local function apply_page(page, data, append)
  local items = data.items or {}
  if append then
    local seen = {}
    for _, it in ipairs(list.items) do seen[tostring(it.id)] = true end
    for _, it in ipairs(items) do
      if not seen[tostring(it.id)] then list.items[#list.items + 1] = it end
    end
  else
    list.items, list.top = items, 1
  end
  local changed = false                                     -- kept articles changed elsewhere meanwhile
  for _, it in ipairs(items) do changed = OF.update(it.id, it.progress, it.liked, true) or changed end
  if changed then OF.write() end
  -- keep the heap in check on very long sessions: drop the oldest rows, keep the view in place
  local extra = #list.items - LIST_MAX_ITEMS
  if extra > 0 then
    for _ = 1, extra do table.remove(list.items, 1) end
    list.top = math.max(1, list.top - extra)
  end
  list.page = page
  list.has_more = data.has_more and true or false
end

-- after(ok) runs once the page is in list.items (from the network or the offline cache)
local function fetch_page(page, append, after, retried)
  local path = list_path(page)
  if not append then list.err = nil end
  request(path, function(data, err, raw)
    local ok = false
    if not data and err == 'too long for the reader' and not three_at_a_time and LIST_N > 3 then
      three_at_a_time = true                    -- the server sends the texts too: fewer at a time
      fetch_page(1, false, after, retried)
      return
    end
    if not data and not retried then          -- a hiccup (Wi-Fi waking up, a slow server): once more
      fetch_page(page, append, after, true)
      return
    end
    if data then
      apply_page(page, to_list(data, page), append)
      list.cached = false
      note('')
      if raw then cache_write(list_cache_name(page), raw) end
      ok = true
    else
      local raw = cache_read(list_cache_name(page))
      local okj, data2 = pcall(function() return ctx.json:decode(raw) end)
      if raw and okj and type(data2) == 'table' then
        apply_page(page, to_list(data2, page), append)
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

-- the Offline articles list: from the index on the card, never from the network
function OFF.show_offline()
  list.items, list.has_more, list.cached, list.err = OF.rows(), false, false, nil
  if list.top > #list.items then list.top = 1 end
end
function OFF.open_offline()
  open_list('offline', nil, 'Offline articles')
  OFF.show_offline()
end

local function fetch_list()                                      -- first page, or Reload
  if list.kind == 'offline' then OFF.show_offline(); return end
  fetch_page(1, false)
end
local function load_more(after)
  if list.has_more and not busy() then fetch_page(list.page + 1, true, after); return true end
  return false
end

-- an article opens on the page last reached in it
local function resume_page()
  local p = positions[art.id] or (art.item and art.item.progress) or 0
  if p > 0 and art.pages > 1 then art.page = math.max(1, math.min(art.pages, math.floor(p * art.pages) + 1)) end
  art.start_page = art.page
end

-- the position reached in the open article, or nil when there is nothing new
local function reached()
  local it = art.item
  if not it or not art.id or not art.start_page or art.page == art.start_page then return nil end
  local p = art.page >= art.pages and 1 or (art.page - 1) / art.pages
  it.progress = p
  it.date = row_meta(it)
  return p
end

local function send_progress()
  local p = reached()
  if p then save_position(art.id, p); OF.update(art.id, p); art.start_page = art.page end
end
local keep_progress = function() if screen == 'article' then send_progress() end end

local function open_article(item)
  art.id, art.title, art.feed, art.date = tostring(item.id), item.title or '', item.feed or '', item.date or ''
  art.lines, art.starts, art.page, art.pages, art.cached = {}, { 1 }, 1, 1, false
  art.from_preview = nil
  art.item, art.start_page = item, nil
  screen = 'article'
  release_images()
  local kept = OF.article(art.id)
  if kept then layout_article(kept); resume_page(); art.cached = true; note('offline'); load_page_images(); return end
  local cname = 'a' .. art.id .. (cfg.images and 'i' or '') .. '.txt'
  local cached = art_decode(cache_read(cname))
  if cached then layout_article(cached); resume_page(); art.cached = true; note('cached'); cache_touch(cname); load_page_images(); return end
  local id = art.id
  local function show(a, how)
    layout_article(a); resume_page(); note(how or '')
    cache_write(cname, art_encode(a))
    cache_touch(cname)
    load_page_images()
  end
  request('/api/entries/' .. id .. '.json', function(data, err, body)
    if art.id ~= id then return end               -- another article by now
    if data then show(to_article(data, item)); return end
    if not (body and #body >= 131072) then note(short(err, 44)); return end
    -- the reader cuts answers at 128 KB: a long article comes as plain text instead
    request('/api/entries/' .. id .. '/export.txt', function(text, err2)
      if art.id ~= id then return end
      if text then show(to_article_txt(text, item), 'long article: text only') else note(short(err2, 44)) end
    end, 'loading text', nil, nil, true)
  end, 'loading article')
end

-- Archive (moves the bookmark out of Unread) and Star, from the preview or the article's end
local function remove_from_list(id)
  for i, x in ipairs(list.items) do
    if tostring(x.id) == id then table.remove(list.items, i); break end
  end
  if list.top > #list.items and list.top > 1 then list.top = math.max(1, list.top - LIST_N) end
end

-- Change an entry: PATCH /api/entries/<id> (API 2.18 sends PATCH; before it the app sent a POST
-- with _method=PATCH, which only servers with Symfony's method override took). The entry the
-- server sends back says whether it took the change. done(ok, err)
local function patch_entry(id, fields, label, changed, done)
  request('/api/entries/' .. id .. '.json', function(data, err)
    if data and changed(data) then done(true); return end
    done(false, err or 'the server did not take the change')
  end, label, 'PATCH', fields)
end

-- Archive or Star / unstar; without network it waits in actions.txt and is done here at once
local function bookmark_action(act, item)
  if not item then return end
  local id = tostring(item.id)
  if act == 'archive' then
    local function done()
      cache_drop({ 'a' .. id .. '.txt', 'a' .. id .. 'i.txt' })
      OF.remove(id)
      if list.kind ~= 'archive' then remove_from_list(id) end
    end
    patch_entry(id, 'archive=1', 'archiving', function(d) return yes(d.is_archived) end, function(ok, err)
      if not ok and err and OF.net_error(err) then OF.queue('archive', id); done(); note('archive waits for Wi-Fi'); return end
      if not ok then note('archive: ' .. short(err, 44)); return end
      note('archived: ' .. short(item.title or '', 30))
      done()
    end)
  elseif act == 'star' then
    local want = not item.liked
    local function done()
      item.liked = want
      item.date = row_meta(item)
      OF.update(id, nil, want)
      if not want and list.kind == 'starred' and not list.id then remove_from_list(id) end
    end
    patch_entry(id, 'starred=' .. (want and '1' or '0'), want and 'starring' or 'removing the star',
      function(d) return yes(d.is_starred) == want end, function(ok, err)
        if not ok and err and OF.net_error(err) then OF.queue(want and 'star' or 'unstar', id); done(); note('star waits for Wi-Fi'); return end
        if not ok then note('star: ' .. short(err, 46)); return end
        done()
        note(want and 'starred' or 'star removed')
      end)
  end
end

local function fetch_feeds(retried)
  screen = 'feeds'
  feeds.items, feeds.top, feeds.err = {}, 1, nil
  request('/api/tags.json', function(data, err, raw)
    if not data and not retried then fetch_feeds(true); return end   -- once more before giving up
    if data then feeds.items = to_tags(data); note(''); if raw then cache_write('tags.txt', raw) end
    else
      local raw2 = cache_read('tags.txt')
      local okj, d2 = pcall(function() return ctx.json:decode(raw2) end)
      if raw2 and okj and type(d2) == 'table' then feeds.items = to_tags(d2); note('offline: ' .. short(err, 30))
      else note(short(err, 44)); feeds.err = err end
    end
  end, 'loading tags')
end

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
      local size = QR_PX
      if w > 0 then size = w * math.max(1, math.floor(QR_PX / w)) end
      gg:image(source_qr.img, math.floor((W - size) / 2), y + 30, { w = size, h = size })
    end)
    drawn = ok
    if not ok then source_qr.failed = true end
  end
  local ay = drawn and (y + 30 + QR_PX + 8) or (y + 30)
  for _, a in ipairs(ln.addr or {}) do gg:text(12, ay, a, { font = F and F.small }); ay = ay + 22 end
end

local function decode(n, bytes)
  if type(bytes) ~= 'string' or bytes:sub(1, 2) ~= '\255\216' then img_mem[n] = { failed = true }; return end
  -- image_decode is an optional capability: without it the picture stays a box
  local ok, img = false, nil
  if ctx.capabilities and ctx.capabilities.image_decode then
    ok, img = pcall(function() return ctx.image:decode(bytes) end)
  end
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
function FULL.tap_mode() return cfg.images and (cfg.imgtap or OFF.offline_mode()) end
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

------------------------------------------------------------------ start

-- at start (and after Settings): sign in or check the token and fetch the tag list, a small
-- request that also brings Wi-Fi up for whatever is opened next and keeps Tags ready offline
local function warm_up(label)
  if not configured() then return end
  request('/api/tags.json', function(data, err, raw)
    if data and raw then cache_write('tags.txt', raw); note('') end
  end, label)
end

------------------------------------------------------------------ drawing

local MENU = { { 'Unread', 'unread' }, { 'Starred', 'starred' }, { 'Archive', 'archive' }, { 'Tags', 'feeds' },
               { 'Offline articles', 'offline' }, { 'Settings', 'settings' } }
local SETTINGS = { { 'host', 'Server (app.wallabag.it or your own)' }, { 'client_id', 'Client ID' },
                   { 'client_secret', 'Client secret' }, { 'username', 'Username' }, { 'password', 'Password' },
                   { 'size', 'Text size' }, { 'images', 'Images in articles' },
                   { 'cache', 'Recently opened copies (the latest ' .. CACHE_KEEP .. ' stay)' } }
local SET_Y, SET_H = TOP + 14, 74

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
  t[#t + 1] = { 'ai', 'AI' }
  for _, v in ipairs(SETTINGS) do if v[1] == 'cache' then t[#t + 1] = v end end
  return t
end
-- Settings' cells: in portrait a short one shares its row with the next short one; in landscape
-- every cell is a half (two columns). setting_rows() gives { x, row, w } per setting and the rows used
local HALF = { username = true, password = true, size = true, images = true, screen = true, ai = true }
local function setting_rows()
  local out, row, col = {}, 0, 0
  local cw = (W - 48) // 2
  for i, s in ipairs(settings_list()) do
    if cols() > 1 or HALF[s[1]] then
      if col == 2 then row, col = row + 1, 0 end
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
setting_rect = function(i)
  local r = setting_rows()[i]
  return r[1], SET_Y + r[2] * SET_H, r[3], SET_H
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

local function draw_menu(gg)
  local F = ctx.fonts
  gg:text(16, 20, 'wallabag', { font = F and F.large })
  local who = configured() and short(cfg.username .. ' at ' .. host_of(base_url()), wide(46)) or 'not signed in: open Settings'
  gg:text(16, 54, who, { font = F and F.small })
  for i, m in ipairs(MENU) do
    local x, y, w, h = menu_rect(i)
    gg:rect(x, y, w, h)
    gg:text(x + 20, y + 16, m[2] == 'offline' and ('Offline articles (' .. OF.count() .. ')') or m[1], { font = F and F.medium })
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
  for _, btn in ipairs({ preview.off, preview.prev, preview.open, preview.close, preview.next }) do
    local shown = (btn ~= preview.prev or preview_can(-1)) and (btn ~= preview.next or preview_can(1))
    if shown then
    gg:rect(btn.x, btn.y, btn.w, btn.h)
    local f = F and F.medium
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
  gg:text(8, TOP + 2, fit(list.title .. range .. (list.cached and '  (offline)' or ''), F and F.small, W - 16), { font = F and F.small })
  local y = TOP + 26
  if #list.items == 0 and not busy() then draw_empty(gg, y, list.err, 'nothing here') end
  for i = list.top, math.min(#list.items, list.top + LIST_N - 1) do
    local it = list.items[i]
    gg:text(16, y, fit(it.title or '', F and F.medium, W - 32), { font = F and F.medium })
    gg:text(16, y + 26, fit((it.feed or '') .. '  ' .. (it.date or ''), F and F.small, W - 32), { font = F and F.small })
    gg:line(16, y + 54, W - 16, y + 54)
    y = y + 58
  end
  draw_status(gg)
end

local function draw_feeds(gg)
  local F = ctx.fonts
  bar(gg, { 'Back', 'Prev', 'Next', 'Reload' })
  local y = TOP + 26
  for i = feeds.top, math.min(#feeds.items, feeds.top + LIST_N - 1) do
    local it = feeds.items[i]
    gg:text(16, y, fit((it.name or '?') .. ((it.unread or 0) > 0 and ('  (' .. it.unread .. ')') or ''), F and F.medium, W - 32), { font = F and F.medium })
    gg:line(16, y + 54, W - 16, y + 54)
    y = y + 58
  end
  if #feeds.items == 0 and not busy() then draw_empty(gg, y, feeds.err, 'no tags') end
  draw_status(gg)
end

local function draw_actions(gg, y)
  local F = ctx.fonts
  local it = art.item
  local labels = {}
  if not (list.kind == 'archive' and not list.id) then labels[#labels + 1] = { 'Archive', 'archive' } end
  labels[#labels + 1] = { (it and it.liked) and 'Starred' or 'Star', 'star' }
  local bw = math.floor((W - 24 - 16) / 2)
  art.btns = {}
  for k, l in ipairs(labels) do
    local b = { x = 12 + (k - 1) * (bw + 16), y = y + 14, w = bw, h = 52, act = l[2] }
    gg:rect(b.x, b.y, b.w, b.h)
    gg:text(b.x + 20, b.y + 14, l[1], { font = F and F.medium })
    art.btns[#art.btns + 1] = b
  end
end

local function draw_article(gg)
  local F = ctx.fonts
  art.btns = nil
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
    elseif ln.actions then draw_actions(gg, y)
    elseif ln.s ~= '' then
      gg:text(12 + ln.x, y, ln.s, { font = font_of(ln.f) })
      if ln.wo then HLX.mark(gg, ln, y) end
    end
    y = y + ln.h
  end
  if #art.lines == 0 and not busy() then gg:text(16, TOP + 30, short(art.title, wide(42)), { font = F and F.medium }) end
  HLX.overlay(gg)
  draw_status(gg)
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

local function draw_settings(gg)
  local F = ctx.fonts
  bar(gg, { 'Back' })
  local list_ = settings_list()
  for i, s in ipairs(list_) do
    local x, y, w = setting_rect(i)
    gg:text(x, y, fit(s[2], F and F.small, w), { font = F and F.small })
    gg:rect(x, y + 22, w, 44)
    local v = cfg[s[1]]
    if s[1] == 'images' then v = not cfg.images and 'off' or cfg.imgtap and 'on tap' or 'automatic' end
    if s[1] == 'size' then v = size_px(cfg.size) and (cfg.size .. ' px') or cfg.size end
    if s[1] == 'screen' then v = cfg.screen end
    if s[1] == 'ai' then v = UI.value() end
    if s[1] == 'cache' then v = clear_armed and ('Tap again to delete ' .. #copies()) or (#copies() .. '   (tap to delete)') end
    if s[1] == 'password' and v ~= '' then v = string.rep('*', math.min(#v, 12)) end
    if s[1] == 'client_secret' and #v > 10 then v = v:sub(1, 4) .. '...' .. v:sub(-4) end
    gg:text(x + 12, y + 32, fit(v ~= '' and v or '(empty)', F and F.medium, w - 24), { font = F and F.medium })
  end
  if cols() > 1 then draw_status(gg); return end     -- landscape: no room for the note
  local _, rows = setting_rows()
  local y = SET_Y + rows * SET_H
  local sp = ctx.files and type(ctx.files.path) == 'string' and ctx.files.path:match('^/?AppFiles/([^/]+)$'); local sdir = sp and ('XTApps/' .. sp .. '/files') or 'XTApps/wallabag/files'   -- a store copy: u-xxxxxxxx
  for _, l in ipairs({ 'In wallabag on the web: API clients management,', 'Create a new client; copy its ID and secret. Or',
                       'put host=, client_id=, client_secret=, username=,', 'password= lines in ' .. sdir .. '/config.txt.' }) do
    gg:text(16, y, l, { font = F and F.small }); y = y + 22
  end
  draw_status(gg)
end

local function draw_impl(gg)
  sync_screen()
  gg:clear(0)
  if OF.active() then OF.draw(gg); draw_status(gg); return end   -- the box alone, like the preview
  if screen == 'menu' then draw_menu(gg)
  elseif screen == 'list' then draw_list(gg)
  elseif screen == 'feeds' then draw_feeds(gg)
  elseif screen == 'article' then if FULL.is_open() then FULL.draw(gg) else draw_article(gg) end
  elseif screen == 'settings' then draw_settings(gg)
  elseif screen == 'textsize' then TSZ.draw(gg)
  elseif UI.handles(screen) then UI.draw(gg) end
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
    return { id = art.id, title = d.title or art.title, feed = d.feed or d.site_name or d.domain_name, date = d.date, url = d.url, text = d.text }
  end,
  reset = function() measure_cache = {} end, folder = 'AppFiles/wallabag', what = 'an article',
})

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
  if s[1] == 'ai' then UI.open_settings(); return end
  if s[1] == 'cache' then
    if #copies() == 0 then clear_armed = false; note('nothing saved offline'); return end
    if not clear_armed then clear_armed = true; return end
    cache_clear(); clear_armed = false; note('offline copies deleted')
    return
  end
  clear_armed = false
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
      if type(v) == 'string' then
        cfg[s[1]] = v:gsub('^%s+', ''):gsub('%s+$', '')
        save_cfg()
        OFF.typed = true
        forget_tokens()                          -- sign in again with what was typed
      end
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
  local t = feeds.top + delta * LIST_N
  if t >= 1 and t <= #feeds.items then feeds.top = t end
end

local function tap(x, y)
  if screen == 'menu' then
    for i, m in ipairs(MENU) do
      local mx, my, mw, mh = menu_rect(i)
      if x >= mx and x < mx + mw and y >= my and y < my + mh then
        if m[2] ~= 'offline' and m[2] ~= 'settings' then OFF.wake() end
        if m[2] == 'settings' then screen = 'settings'
        elseif m[2] == 'feeds' then fetch_feeds()
        elseif m[2] == 'offline' then OFF.open_offline()
        else open_list(m[2], nil, m[1]); fetch_list() end
        return
      end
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
  elseif screen == 'settings' then
    if y < 46 then screen = 'menu'; clear_armed = false; OFF.from_settings(); return end
    for i = 1, #settings_list() do
      local sx, sy, sw = setting_rect(i)
      if x >= sx and x < sx + sw and y >= sy + 22 and y < sy + 66 then edit_setting(i); return end
    end
  elseif screen == 'list' then
    if y < 46 then
      local b = bar_hit(x, 4)
      if b == 1 then screen = 'menu' elseif b == 2 then page_list(-1) elseif b == 3 then page_list(1) elseif b == 4 then net_unstick(); fetch_list() end
      return
    end
    local r = math.floor((y - (TOP + 26)) / 58) + 1
    local i = list.top + r - 1
    if y >= TOP + 26 and r >= 1 and r <= LIST_N and i <= #list.items then open_article(list.items[i]) end
  elseif screen == 'feeds' then
    if y < 46 then
      local b = bar_hit(x, 4)
      if b == 1 then screen = 'menu' elseif b == 2 then page_feeds(-1) elseif b == 3 then page_feeds(1) elseif b == 4 then net_unstick(); fetch_feeds() end
      return
    end
    local i = math.floor((y - (TOP + 26)) / 58) + feeds.top
    local it = feeds.items[i]
    if it and y >= TOP + 26 then open_list('feed', tostring(it.id), it.name); fetch_list() end
  elseif UI.handles(screen) then UI.tap(x, y)
  elseif screen == 'article' then
    if y < 46 then
      local b = bar_hit(x, UI.on() and 5 or 4)
      if b == 1 then article_back() elseif b == 2 then page_article(-1) elseif b == 3 then page_article(1)
      elseif b == 4 and UI.on() then UI.open() end
      return
    end
    for _, b in ipairs(art.btns or {}) do
      if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
        local it = art.item
        if b.act == 'archive' then
          bookmark_action('archive', it)
          art.page = art.start_page or art.page   -- finished: no progress to send
          article_back()
        else
          bookmark_action('star', it)
        end
        return
      end
    end
    if FULL.tap(x, y) then return end              -- Images: on tap
    if x < W / 3 then page_article(-1) else page_article(1) end
  end
end

------------------------------------------------------------------ long-press preview

local function row_item(y)
  local r = math.floor((y - (TOP + 26)) / 58) + 1
  local i = list.top + r - 1
  if y >= TOP + 26 and r >= 1 and r <= LIST_N and i <= #list.items then return list.items[i] end
  return nil
end

-- full title, site and date, and the saved description in a box over the list, with Prev /
-- Open / Archive / Next. A tap outside the box or Back closes it. The box always has the same
-- size, from near the top to 64 px above the bottom (room to tap outside it); the list's bar and
-- header are hidden meanwhile, and a longer description is cut with an ellipsis.
local PREVIEW_Y, PREVIEW_BOTTOM = 16, H - 64   -- fixed box: the list's bar and header are hidden

local function open_preview(item)
  measure_cache = {}
  local x, y, w = 16, PREVIEW_Y, W - 32
  local inner = w - 32
  local lines = {}
  local S = st()
  wrap_para(lines, item.title or '', S.title, inner, 0)
  local meta = ((item.feed or '') ~= '' and (item.feed .. '  ') or '') .. (item.date or '') .. (item.read and '' or '  · unread')
  if meta ~= '' then wrap_para(lines, meta, S.meta, inner, 0) end
  lines[#lines + 1] = { s = '', f = 'small', h = 10, x = 0 }
  local ex = item.excerpt or ''
  if ex ~= '' then wrap_para(lines, ex, S.body, inner, 0) else wrap_para(lines, '(no description saved)', 'small', inner, 0) end
  local btn_h, pad = 44, 16
  -- one size for every article: as tall as the screen allows, with room below it to tap outside
  local h = PREVIEW_BOTTOM - y
  local max_content = h - pad - pad - btn_h - pad - btn_h - pad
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
  preview = {
    item = item, lines = kept, box = { x = x, y = y, w = w, h = h },
    prev = btn(1, 'Prev'), open = btn(2, 'Open'), close = btn(3, 'Archive'), next = btn(4, 'Next'),
    off = { x = x + pad, y = by - pad - btn_h, w = 2 * bw + pad, h = btn_h, label = OF.has(item.id) and 'Remove offline' or 'Offline' },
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

-- an article opened from the preview goes back to that preview (now marked read); one opened
-- straight from the list goes back to the list
article_back = function()
  HL.cancel()
  send_progress()
  screen = 'list'
  local it = art.from_preview
  art.from_preview = nil
  if it and index_of(it) then open_preview(it) end
end

local function preview_tap(x, y)
  if inside(preview.prev, x, y) then preview_step(-1)
  elseif inside(preview.next, x, y) then preview_step(1)
  elseif inside(preview.open, x, y) then
    local it = preview.item
    close_preview()
    open_article(it)
    art.from_preview = it
  elseif inside(preview.off, x, y) then
    local it = preview.item
    if OF.has(it.id) then
      OF.remove(it.id)
      note('removed from offline')
      if list.kind == 'offline' then
        local i = index_of(it)
        local nxt = i and (list.items[i + 1] or list.items[i - 1])
        remove_from_list(tostring(it.id))
        if nxt and nxt ~= it then open_preview(nxt) else preview = nil end
      else
        open_preview(it)
      end
    else
      note('saving offline...')
      OF.keep(it, function(ok, err)
        note(ok and 'saved offline' or ('offline: ' .. short(err, 36)))
        if preview and preview.item == it then open_preview(it) end
      end)
    end
  elseif inside(preview.close, x, y) then
    -- Archive: the bookmark leaves Unread; the preview moves on to the next one
    local it = preview.item
    local i = index_of(it)
    local nxt = i and (list.items[i + 1] or list.items[i - 1])
    bookmark_action('archive', it)               -- leaves the list once wallabag confirms
    if nxt and nxt ~= it then open_preview(nxt) else preview = nil end
  elseif not inside(preview.box, x, y) then
    close_preview()
  end
end

-- the screen's size, read at every callback: after the app turns (Settings), the list keeps the
-- rows that fit (and asks for that many), the article is laid out again at the same share of
-- its pages, the preview box again for its article
sync_screen = function()
  local okw, w = pcall(function() return tonumber(ctx.screen.width) end)
  local okh, h = pcall(function() return tonumber(ctx.screen.height) end)
  w, h = okw and w or 480, okh and h or 800
  if w == W and h == H then return end
  W, H = w, h
  LIST_N = math.max(3, math.floor((H - TOP - 26 - 22) / 58))
  PREVIEW_BOTTOM = H - 64
  list.top = window_of(list.top or 1)
  feeds.top = window_of(feeds.top or 1)
  if FULL.is_open() then FULL.close() end
  if art.data and #art.lines > 0 then
    local share = (art.page - 1) / math.max(1, art.pages)
    release_images()
    layout_article(art.data)
    art.page = math.min(art.pages, math.floor(share * art.pages + 0.5) + 1)
    art.start_page = art.start_page and art.page
    load_page_images()
  end
  if preview then open_preview(preview.item) end
  UI.relayout()
end

function on_input(c, ev)
  ERR = nil   -- a new interaction clears the last error; a new one sets it again
  if type(ev) == 'table' and ev.type == 'key' and ev.key == 'back' and screen == 'menu' and not preview and not OF.active() then
    return false
  end
  OFF.wifi()   -- still in use: Wi-Fi stays up (at most one call per 30 s); not in the offline articles
  local ok, e = pcall(function()
    sync_screen()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      if ((screen == 'article' and not FULL.is_open()) or screen == 'chat') and HLX.pointer(ev) then return end
      -- a long press (the host reports a "hold" phase and / or a "long" gesture) opens the preview
      if ev.gesture == 'long' or ev.phase == 'hold' then
        local px, py = ev.x or 0, ev.y or 0
        if OF.active() then
          -- nothing: the box stays as it is
        elseif screen == 'menu' then
          for i, m in ipairs(MENU) do
            local mx, my, mw, mh = menu_rect(i)
            if px >= mx and px < mx + mw and py >= my and py < my + mh then
              if m[2] == 'unread' or m[2] == 'starred' then OF.download_choice(m[2], nil, m[1])
              elseif m[2] == 'offline' then OF.delete_choice() end
            end
          end
        elseif screen == 'feeds' then
          local it = py >= TOP + 26 and feeds.items[math.floor((py - (TOP + 26)) / 58) + feeds.top]
          if it and it.id ~= nil then OF.download_choice('tag', tostring(it.id), it.name) end
        elseif screen == 'list' and not preview then
          local it = row_item(ev.y or 0)
          if it then open_preview(it) end
        elseif screen == 'article' and not FULL.is_open() and not suppress_up then
          FULL.open(ev.x or 0, ev.y or 0)
        end
        suppress_up = (ev.phase ~= 'up')
        return
      end
      if ev.phase ~= 'up' then return end
      if suppress_up then suppress_up = false; return end
      if FULL.is_open() then FULL.view:pointer(ev); return end   -- a picture on the whole screen: zoom, move
      if OF.active() then
        if not tostring(ev.gesture or ''):match('^swipe') then OF.tap(ev.x or 0, ev.y or 0) end
        return
      end
      if preview then
        local pg = ev.gesture
        if pg == 'swipe_left' or pg == 'swipe_up' then preview_step(1)
        elseif pg == 'swipe_right' or pg == 'swipe_down' then preview_step(-1)
        else preview_tap(ev.x or 0, ev.y or 0) end
        return
      end
      local g = ev.gesture
      if g == 'swipe_left' or g == 'swipe_up' then
        if screen == 'article' then page_article(1) elseif screen == 'chat' then UI.page(1) elseif screen == 'list' then page_list(1) elseif screen == 'feeds' then page_feeds(1) end
      elseif g == 'swipe_right' or g == 'swipe_down' then
        if screen == 'article' then page_article(-1) elseif screen == 'chat' then UI.page(-1) elseif screen == 'list' then page_list(-1) elseif screen == 'feeds' then page_feeds(-1) end
      else
        tap(ev.x or 0, ev.y or 0)
      end
    elseif ev.type == 'key' and key_accepted(ev) then
      local k = ev.key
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
      if FULL.is_open() then
        -- Back: from a zoomed part to the whole picture, from there to the article
        if not FULL.view:key(k) and k == 'back' then FULL.close() end
        return
      end
      if OF.active() then
        if k == 'back' then OF.back() end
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
        elseif UI.handles(screen) then UI.back()
        elseif screen == 'settings' then screen = 'menu'; clear_armed = false; OFF.from_settings()
        elseif screen == 'textsize' then screen = 'settings'
        elseif screen ~= 'menu' then screen = 'menu' end
      elseif k == 'right' or k == 'down' then
        if screen == 'article' then page_article(1) elseif screen == 'chat' then UI.page(1) elseif screen == 'list' then page_list(1) elseif screen == 'feeds' then page_feeds(1) end
      elseif k == 'left' or k == 'up' then
        if screen == 'article' then page_article(-1) elseif screen == 'chat' then UI.page(-1) elseif screen == 'list' then page_list(-1) elseif screen == 'feeds' then page_feeds(-1) end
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
  if job.user or OF.active() or not OFF.offline_mode() or screen == 'offline' then return false end
  OFF.deferred = true
  return true
end
net_queue.online = function()
  if not OFF.deferred or OFF.offline_mode() then return end
  OFF.deferred = nil
  OF.send_queued()
  HL.send_pending()
end

-- Wi-Fi only once it is wanted: the app starts without it, so reading the offline articles never
-- brings it up; a tap on a menu row other than Offline and Settings does (as the start did before:
-- warm_up, and what waited goes once it answers)
function OFF.wake()
  if OFF.awake then return end
  OFF.awake = true
  keep_wifi(true)
  warm_up('connecting Wi-Fi...')
end

-- Back from Settings: a connection setting typed in this time (a token, the server, a password) is
-- checked at once (Wi-Fi comes up); else nothing until a menu row wants the network
function OFF.from_settings()
  if not OFF.typed then if OFF.awake then warm_up('signing in') end; return end
  OFF.typed = nil
  if OFF.awake then warm_up('signing in') else OFF.wake() end
end

-- Coming back where it was left: the lock screen, the Home key or power-off end the session, and
-- the host opens the app again as a new one (contract section 15, "Power key"). on_leave keeps a
-- snapshot in resume.txt: the screen, the list with its rows and position, the tags, and the
-- article with its text and page. on_load puts it back without asking the network. Screens over
-- those (Settings, Text size) come back as the one below them; a preview comes
-- back as its list on the preview's screen. Left more than an hour ago: it opens on the menu as
-- before. Without a valid clock on either side the time away is unknown, and it comes back.
OFF.RESUME, OFF.RESUME_SEC = 'resume.txt', 3600
function OFF.epoch()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if ok and type(t) == 'table' and t.valid ~= false then return tonumber(t.epoch_sec) end
  return nil
end
function OFF.snapshot()
  local s = screen
  local ai = UI.snapshot(screen)                     -- the AI question screens, with the conversation
  if s == 'settings' or s == 'textsize' or s == 'aiset' or s == 'aiprov' or s == 'aibtns' then s = 'menu'
  elseif UI.handles(s) then s = 'article' end            -- the AI questions: the article, then UI.restore
  if s ~= 'menu' and s ~= 'feeds' and s ~= 'list' and s ~= 'article' then s = 'menu' end
  if s == 'article' and not (art.data and #art.lines > 0) then s = 'list' end   -- still loading: its list
  local d = { v = 1, t = OFF.epoch(), screen = s, three = three_at_a_time or nil }
  if s == 'list' or s == 'article' then
    local top = list.top
    if preview then top = window_of(index_of(preview.item) or top) end
    d.list = { kind = list.kind, id = list.id, title = list.title, page = list.page, has_more = list.has_more,
               cached = list.cached, top = top }
    if list.kind ~= 'offline' then d.list.items = list.items end   -- the offline rows come from the card
  end
  if s == 'feeds' then d.feeds = { top = feeds.top, items = feeds.items } end
  if s == 'article' then
    d.art = { data = art.data, id = art.id, feed = art.feed, date = art.date, cached = art.cached,
              page = art.page, pages = art.pages, start = art.start_page, item = art.item, at = art.item and index_of(art.item) or nil,
              from = art.from_preview and true or nil }
    d.ai = ai
  end
  local function enc() local ok, j = pcall(function() return ctx.json:encode(d) end); return ok and type(j) == 'string' and j or nil end
  local j = enc()
  if not j and d.list then d.list.items = nil; j = enc() end   -- too big: the list is asked again
  if not j and d.ai then d.ai = nil; j = enc() end             -- then without the AI conversation
  if j then cache_write(OFF.RESUME, j) else cache_remove(OFF.RESUME) end
end

function OFF.resume()
  local raw = cache_read(OFF.RESUME)
  if not raw or not configured() then return end
  local okj, d = pcall(function() return ctx.json:decode(raw) end)
  if not okj or type(d) ~= 'table' or d.v ~= 1 or type(d.screen) ~= 'string' then return end
  local now, t = OFF.epoch(), tonumber(d.t)
  if now and t and (now - t > OFF.RESUME_SEC or now < t) then return end
  local function int(v, dflt) v = tonumber(v); return v and math.floor(v) or dflt end
  local function rows(r)                               -- saved rows, or nil when damaged
    if type(r) ~= 'table' then return nil end
    for _, it in ipairs(r) do if type(it) ~= 'table' or it.id == nil then return nil end end
    return r
  end
  pcall(function() ctx.budget:extend() end)
  sync_screen()
  local s, l, a = d.screen, d.list, d.art
  if s == 'feeds' then
    local f = type(d.feeds) == 'table' and rows(d.feeds.items)
    if f and #f > 0 then feeds.items, feeds.top, feeds.err, screen = f, window_of(int(d.feeds.top, 1)), nil, 'feeds'
    else fetch_feeds() end
    return
  end
  if (s ~= 'list' and s ~= 'article') or type(l) ~= 'table' then return end
  local items = rows(l.items)
  if l.items ~= nil and not items then return end
  if s == 'article' and (type(a) ~= 'table' or type(a.data) ~= 'table' or type(a.data.text or '') ~= 'string') then return end
  three_at_a_time = d.three == true                    -- the page size the rows were asked with
  open_list(type(l.kind) == 'string' and l.kind or 'unread', l.id and tostring(l.id) or nil, l.title)
  list.page, list.has_more, list.cached = int(l.page, 1), l.has_more == true, l.cached == true
  list.top = window_of(math.max(1, int(l.top, 1)))
  if list.kind == 'offline' then OFF.show_offline()
  elseif items and #items > 0 then list.items = items
  else list.top = 1; fetch_list() end
  if list.top > #list.items then list.top = window_of(math.max(1, #list.items)) end
  if s ~= 'article' then return end
  local item = list.items[int(a.at, 0)]
  if not (item and tostring(item.id) == tostring(a.id)) then item = rows({ a.item }) and a.item or nil end
  art.id, art.title, art.feed, art.date = tostring(a.id or ''), a.data.title or '', a.feed or '', a.date or ''
  art.item, art.cached, art.from_preview = item, a.cached == true, a.from and item or nil
  screen = 'article'
  release_images()
  layout_article(a.data)
  local p, n = int(a.page, 1), int(a.pages, 1)
  if n ~= art.pages then p = math.floor((p - 1) / math.max(1, n) * art.pages + 0.5) + 1 end   -- laid out at another size
  art.page = math.max(1, math.min(art.pages, p))
  -- the page it was opened on, so Back still keeps the position reached (kept already at on_leave
  -- when it was left from the article itself)
  art.start_page = (n == art.pages and tonumber(a.start)) and int(a.start) or art.page
  load_page_images()
  if type(d.ai) == 'table' then UI.restore(d.ai) end      -- the AI screen it was left on
end

function on_load(c)
  load_cfg()
  A.normalize(cfg)                 -- aion: a boolean
  UI.import()
  if cfg.screen == 'landscape' then apply_orientation() end   -- the first frame is already turned
  load_tokens()
  load_positions()
  -- no Wi-Fi at start (OFF.wake): what waited goes once the network answers (net_queue.online)
  OFF.deferred = true
  if not configured() then screen = 'settings'; return end
  local ok, e = pcall(OFF.resume)
  if not ok then screen, preview = 'menu', nil; ERR = tostring(e) end
end

function on_leave()
  pcall(keep_progress)
  pcall(OFF.snapshot)
  -- release: a very short keep lets Wi-Fi go down soon after the app is left
  pcall(function() ctx.net:keep_wifi(1) end)
end
