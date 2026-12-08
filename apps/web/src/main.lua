-- Web Browser for XTOS Licorice, API 2.33 (uses tools/gamekit, src/engines.lua with one module per search
-- engine, src/store.lua for the files). A text web browser:
--
-- Home: the search box (a query, or an address that opens straight away), the past searches whose
-- results are kept (they open again with no request), Bookmarks / History / Saved / Settings.
-- Results: the engine's list; a long press shows a result's whole title and text; Next past the end
-- asks for more; Again asks the engine anew. Settings: the rss-opds Worker (pages are read through
-- its /api/read), the search engine and its own key and options, how many searches to keep, text
-- size, pictures, the screen.
--
-- One request at a time (a queue); leaving a screen drops what it still waited for.

local Eng = require('engines')
local St = require('store')
local W, H = kit.W, kit.H      -- the screen now (sync_screen); the rest follow it
local K = { BTN_Y = 704, BTN_H = 64, LIST_TOP = 112, ROW_H = 112, ROWS = 5, HOME_ROW = 58, QR_PX = 200,
            GUIDE = 'https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/worker/?for=web',
            UA = 'XteinkLicoriceWeb/1.0 (https://github.com/omer-faruq/touch-licorice-apps)',
            KEEP = { 5, 10, 20, 30 } }
-- where an engine's key comes from, shown on its page
local HINT = {
  langsearch = 'Free: a key from langsearch.com (no card).',
  marginalia = 'Works without a key (a shared one, often busy). Your own free key: email contact@marginalia-search.com.',
  brave = 'A key from api-dashboard.search.brave.com ($5 of searches a month).',
  tavily = 'A key from app.tavily.com (1,000 searches a month free).',
  exa = 'A key from dashboard.exa.ai.',
  keenable = 'Works without a key (limits per IP address). Your own key: keenable.ai (100,000 searches a month free). '
    .. 'Keenable logs the queries, with or without a key.',
}

local cfg = { host = '', token = '', auth = '', size = 'medium', images = 'on', screen = 'portrait' }
local sc = St.parse_search(nil)  -- search.txt: engine, keep, each engine's options
local screen = 'home'            -- home | results | page | list | settings | engine | textsize
local RS = nil                   -- the result list shown: { query, engine, day, page, has_more, items, top, file }
local PV = nil                   -- the preview box over the results: { item, qr }
local idx = {}                   -- saved.txt: the kept result lists, newest first
local status, ERR = nil, nil
local P = {}                     -- the page viewer (open_page and friends, below)

local function wide(n) return math.max(8, n * W // 480) end
local function fit(s, fname, maxw)
  s = tostring(s)
  local f = kit.font(fname)
  if kit.width(f, s) <= maxw then return s end
  while s ~= '' and kit.width(f, s .. '~') > maxw do s = kit.drop_last(s) end
  return s .. '~'
end
local function today()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if ok and type(t) == 'table' and tonumber(t.year) then
    return string.format('%04d-%02d-%02d', math.floor(t.year), math.floor(t.month or 1), math.floor(t.day or 1))
  end
  return ''
end
local function remove_file(n) pcall(function() ctx.storage:remove(n) end) end
local function trim(s) return (tostring(s or ''):gsub('^[ \t\r\n]+', ''):gsub('[ \t\r\n]+$', '')) end

------------------------------------------------------------------ settings

local PX = { min = 16, max = 40, step = 2, small = 18, medium = 22, large = 28 }
local function size_px(v)
  local n = tonumber(type(v) == 'string' and v:match('^%d+$') or nil)
  return n and n >= PX.min and n <= PX.max and n or nil
end
local function load_cfg()
  local t = kit.kv(kit.read('settings.txt'))
  for k in pairs(cfg) do if t[k] then cfg[k] = t[k] end end
  if not (({ small = true, medium = true, large = true })[cfg.size] or size_px(cfg.size)) then cfg.size = 'medium' end
  if cfg.images ~= 'off' and cfg.images ~= 'tap' then cfg.images = 'on' end
  if cfg.screen ~= 'landscape' then cfg.screen = 'portrait' end
  if P.after_load_cfg then P.after_load_cfg(t) end
end
local function save_cfg()
  local s = 'host=' .. cfg.host .. '\ntoken=' .. cfg.token .. '\nauth=' .. cfg.auth .. '\nsize=' .. cfg.size .. '\nimages=' .. cfg.images .. '\nscreen=' .. cfg.screen
  if P.cfg_lines then s = s .. P.cfg_lines() end
  kit.write('settings.txt', s)
end
local function worker_url(path)
  local host = cfg.host:gsub('^https?://', ''):gsub('/+$', '')
  if host == '' then return nil end
  return 'https://' .. host .. (cfg.token ~= '' and ('/k/' .. cfg.token) or '') .. path
end

local function load_search() sc = St.parse_search(kit.read('search.txt')) end
local function save_search() kit.write('search.txt', St.search_text(sc)) end
local function engine() return Eng.get(sc.engine) or Eng.get(St.ENGINE) end
-- the engine's options: its defaults with search.txt's values over them
local function engine_cfg(E)
  local c = {}
  for k, v in pairs(E.defaults) do c[k] = v end
  for k, v in pairs(sc[E.id] or {}) do c[k] = v end
  return c
end
local function set_option(E, k, v)
  sc[E.id] = sc[E.id] or {}
  sc[E.id][k] = v
  save_search()
end

------------------------------------------------------------------ network: a queue, one at a time

local queue, inflight = {}, nil
local function keep_wifi() pcall(function() ctx.net:keep_wifi(5 * 60 * 1000) end) end

-- job.whole: on_done(resp) as it came (status, body); else JSON decoded, on_done(data, err, code)
local function finish(job, resp)
  if job.whole then job.on_done(resp); return end
  if type(resp) ~= 'table' or type(resp.body) ~= 'string' then
    job.on_done(nil, type(resp) == 'table' and resp.error and tostring(resp.error) or 'no answer'); return
  end
  local code = tonumber(resp.status) or tonumber(resp.code)
  if job.raw then
    if code and code >= 400 then job.on_done(nil, 'HTTP ' .. code, code) else job.on_done(resp.body) end
    return
  end
  local okj, data = pcall(function() return ctx.json:decode(resp.body) end)
  if not okj then data = nil end
  if code and code >= 400 then
    job.on_done(nil, (type(data) == 'table' and type(data.error) == 'string') and data.error or ('HTTP ' .. code), code); return
  end
  if data == nil then job.on_done(nil, 'not JSON'); return end
  job.on_done(data, nil, code, resp.body)
end

local pump
pump = function()
  if inflight and kit.now_ms() and inflight.since and kit.now_ms() - inflight.since > inflight.timeout + 10000 then
    local job = inflight                                   -- never answered: it fails, so nothing waits for it
    inflight = nil
    if job.handle then pcall(function() job.handle:cancel() end) end
    if not job.dropped then
      local okh, e = pcall(finish, job, { error = 'no answer within ' .. (job.timeout // 1000) .. ' s' })
      if not okh then status = 'Error: ' .. tostring(e) end
    end
  end
  if queue.waiting then return end
  if inflight or #queue == 0 then return end
  local job = table.remove(queue, 1)
  inflight, job.since = job, kit.now_ms()
  keep_wifi()
  local ok, err = pcall(function()
    job.handle, job.why = ctx.net:request({ url = job.url, method = job.method or 'GET', headers = job.headers, body = job.body, timeout_ms = job.timeout }, function(c, resp)
      if inflight ~= job then return end
      inflight = nil
      if not job.dropped then
        local okh, e = pcall(finish, job, resp)
        if not okh then status = 'Error: ' .. tostring(e) end
      end
      pump()
      kit.refresh()
    end)
  end)
  if ok and not job.handle then
    if queue.refused(job) then return end
    ok, err = false, job.why or 'no request'
  end
  if not ok then
    inflight = nil
    pcall(job.on_done, nil, 'could not ask: ' .. tostring(err))
    pump()
  end
end

-- One request at a time, and a cancelled one holds the host's slot for a second or two (contract
-- section 14): a request started then is "busy". It waits first in the queue and is asked again
-- every 600 ms, up to 15 times; false: it fails as any other refusal.
queue.refused = function(job)
  if job.why ~= 'busy' or (job.tries or 0) >= 15 then return false end
  local okt, t = pcall(function()
    return ctx:after(600, function()
      queue.waiting = nil
      pump()
      kit.refresh()
    end)
  end)
  if not (okt and t) then return false end
  job.tries = (job.tries or 0) + 1
  inflight = nil
  table.insert(queue, 1, job)
  queue.waiting = true
  return true
end

local function get(url, label, on_done, headers, timeout, raw)
  queue[#queue + 1] = { url = url, label = label, on_done = on_done, timeout = timeout or 30000, raw = raw,
                        headers = headers or { ['User-Agent'] = K.UA, ['Accept'] = 'application/json' } }
  local job = queue[#queue]
  pump()
  return job
end
-- a request as an engine (or the AI) builds it; on_done(resp) gets the answer as it came
local function send(opts, label, on_done, timeout)
  queue[#queue + 1] = { url = opts.url, method = opts.method or 'GET', body = opts.body, headers = opts.headers, label = label,
                        on_done = on_done, timeout = timeout or 30000, whole = true }
  local job = queue[#queue]
  pump()
  return job
end
local function drop_all()
  for _k, j in ipairs(queue) do j.dropped = true end
  queue = { refused = queue.refused, waiting = queue.waiting }   -- a busy host still waits
  if inflight then inflight.dropped = true end
end
local function busy_label() return inflight and not inflight.dropped and inflight.label or nil end

------------------------------------------------------------------ searches and their kept results

local function load_index() idx = St.parse_index(kit.read('saved.txt')) end

-- the list shown goes on top of the kept ones (its file, saved.txt); lists past Keep go
local function keep_results()
  if not RS then return end
  local file, dropped
  idx, file, dropped = St.keep_result(idx, RS, sc.keep)
  RS.file = file
  kit.write(file, St.result_text(RS))
  kit.write('saved.txt', St.index_text(idx))
  for _k, f in ipairs(dropped) do remove_file(f) end
  local hist = St.parse_list(kit.read('searches.txt'))
  hist = St.push(hist, { url = RS.query, title = RS.engine, day = RS.day }, St.SEARCHES,
                 function(a, b) return a.url == b.url and a.title == b.title end)
  kit.write('searches.txt', St.list_text(hist))
end

-- ask the engine for page `page` of rs (1: a new list); the answer replaces or extends rs.items
-- where Back from the engine page goes (it opens from Settings, Home's engine label, or a search
-- that needs a key)
local eng_from = 'settings'
local function open_engine(from_screen)
  eng_from = from_screen or screen
  screen = 'engine'
end

-- a request for rs still running (a dropped one, after leaving the screen, is not)
local function loading(rs) return rs.loading and rs.job ~= nil and not rs.job.dropped end

-- ask the engine for page `page` of rs (1: a new list); the answer replaces or extends rs.items.
-- An engine that needs a key and has none: its page, with a note, and nothing sent.
local function ask_engine(rs, page)
  local E = Eng.get(rs.engine)
  if not E then status = 'Unknown engine: ' .. tostring(rs.engine); return end
  local c = engine_cfg(E)
  if c.key == '' and not E.no_key then
    sc.engine = E.id                               -- its page shows that engine (not saved)
    open_engine(screen)
    status = E.label .. ' needs an API key: tap API key below.'
    return false
  end
  rs.loading = true
  rs.job = send(E.request(c, rs.query, page), 'Searching ' .. E.label .. '...', function(resp)
    rs.loading, rs.job = false, nil
    if RS ~= rs then return end
    local code = type(resp) == 'table' and (tonumber(resp.status) or tonumber(resp.code)) or 0
    local body = type(resp) == 'table' and resp.body or nil
    if code >= 400 or type(body) ~= 'string' then status = E.parse_error(code, body, c); return end
    local okj, data = pcall(function() return ctx.json:decode(body) end)
    if not okj or type(data) ~= 'table' then status = E.label .. ': not JSON'; return end
    pcall(function() ctx.budget:extend() end)
    local items, more, perr = E.parse(data, page)
    if perr then status = perr; return end
    if page == 1 then rs.items = {} end
    for _k, it in ipairs(items) do rs.items[#rs.items + 1] = it end
    rs.page, rs.has_more = page, more and #items > 0
    rs.day = today()
    if rs.want and rs.want <= #rs.items then rs.top, rs.want = rs.want, nil end
    if #rs.items == 0 then status = 'Nothing found.' end
    keep_results()
  end)
  return true
end

-- engine_id: the engine to ask (a past search's own); the chosen one otherwise. RS.from: where
-- Back from the results goes (home, or the History list)
local function search(query, engine_id)
  query = trim(query)
  if query == '' then return end
  local E = (engine_id and Eng.get(engine_id)) or engine()
  local from = screen == 'list' and 'list' or 'home'
  local saved_engine = sc.engine
  drop_all()
  PV, status = nil, nil
  local rs = { query = query, engine = E.id, day = today(), page = 0, has_more = false, items = {}, top = 1, from = from }
  local prev_rs, prev_screen = RS, screen
  RS, screen = rs, 'results'
  if not ask_engine(rs, 1) then
    RS = prev_rs
    if screen == 'results' then screen = prev_screen end
    if engine_id then sc.engine = saved_engine end
    eng_from = prev_screen
  end
end

local function search_again()
  if not RS then return end
  drop_all()
  RS.top, RS.want, status, PV = 1, nil, nil, nil
  ask_engine(RS, 1)
end

local function open_saved(e)
  local r = St.parse_result(kit.read(e.file))
  if not r then search(e.query, e.engine); if screen == 'results' then status = 'That list was gone: searched again.' end; return end
  local from = screen == 'list' and 'list' or 'home'
  drop_all()
  RS, PV, status = r, nil, nil
  RS.top, RS.file, RS.from = 1, e.file, from
  screen = 'results'
end

local function results_page(delta)
  if not RS then return end
  if delta > 0 then
    if RS.top + K.ROWS <= #RS.items then RS.top = RS.top + K.ROWS
    elseif RS.has_more and not loading(RS) then RS.want = RS.top + K.ROWS; ask_engine(RS, RS.page + 1) end
  else
    RS.top = math.max(1, RS.top - K.ROWS)
  end
end

local function add_bookmark(url, title)
  local b = St.parse_list(kit.read('bookmarks.txt'))
  b = St.push(b, { url = url, title = title, day = today() }, 500)
  kit.write('bookmarks.txt', St.list_text(b))
  status = 'Bookmarked'
end

------------------------------------------------------------------ drawing

local function wrap(s, fname, w) return kit.wrap(s, fname, w) end

local function draw_home(gg)
  gg:text(16, 12, 'Web Browser', { font = kit.font('large') })
  local E = engine()
  gg:text(W - 16, 18, E.label, { font = kit.font('small'), align = 'right' })
  gg:rect(16, 56, W - 32, 52, { line_width = 2 })
  gg:text(28, 70, 'Search or type an address', { font = kit.font('medium') })
  if #idx == 0 then
    local y = 140
    for _k, l in ipairs(wrap('Your searches and their results are kept here: tap one to see its results again without searching.',
        'small', W - 32)) do gg:text(16, y, l, { font = kit.font('small') }); y = y + 22 end
    return
  end
  gg:text(16, 122, 'Past searches', { font = kit.font('small') })
  for k, e in ipairs(idx) do
    local y = 148 + (k - 1) * K.HOME_ROW
    if y + K.HOME_ROW > K.BTN_Y - 8 then break end
    gg:text(16, y + 4, fit(e.query, 'medium', W - 32), { font = kit.font('medium') })
    local E2 = Eng.get(e.engine)
    gg:text(16, y + 30, fit((E2 and E2.label or e.engine) .. ' · ' .. e.day, 'small', W - 32), { font = kit.font('small') })
    gg:line(16, y + K.HOME_ROW - 2, W - 16, y + K.HOME_ROW - 2)
  end
end
local function home_rows() return math.max(0, (K.BTN_Y - 8 - 148) // K.HOME_ROW) end

local function row_y(k) return K.LIST_TOP + (k - 1) * K.ROW_H end
local function draw_results(gg)
  local E = Eng.get(RS.engine)
  gg:text(16, 12, fit('"' .. RS.query .. '"', 'large', W - 32), { font = kit.font('large') })
  gg:text(16, 52, fit((E and E.label or RS.engine) .. (RS.day ~= '' and (' · ' .. RS.day) or '') .. ' · ' .. #RS.items .. ' results', 'small', W - 32),
          { font = kit.font('small') })
  if E and E.credit then gg:text(16, 76, fit(E.credit, 'small', W - 32), { font = kit.font('small') }) end
  for k = 0, K.ROWS - 1 do
    local it = RS.items[RS.top + k]
    if not it then break end
    local y = row_y(k + 1)
    gg:text(16, y + 4, fit(it.title, 'medium', W - 32), { font = kit.font('medium') })
    gg:text(16, y + 32, fit(it.site .. (it.date ~= '' and (' · ' .. it.date) or ''), 'small', W - 32), { font = kit.font('small') })
    local sn = wrap(it.snippet, 'small', W - 32)
    for j = 1, math.min(2, #sn) do
      local l = sn[j]
      if j == 2 and #sn > 2 then l = fit(l .. ' ~', 'small', W - 32) end
      gg:text(16, y + 32 + j * 22, l, { font = kit.font('small') })
    end
    gg:line(16, y + K.ROW_H - 4, W - 16, y + K.ROW_H - 4)
  end
  if #RS.items == 0 and not busy_label() and not status then
    gg:text(16, 200, RS.loading and 'Searching...' or 'Nothing here yet: Again.', { font = kit.font('medium') })
  end
  if #RS.items > 0 then
    local pages = math.max(1, (#RS.items + K.ROWS - 1) // K.ROWS)
    local pg = (RS.top - 1) // K.ROWS + 1
    gg:text(W - 120, K.BTN_Y - 26, pg .. ' / ' .. pages .. (RS.has_more and '+' or ''), { font = kit.font('small') })
  end
end

-- the preview box: the whole title, site and date, the longest text the engine gave; Open /
-- Bookmark / QR code / Close at the bottom (QR code shows the address's code in the box)
local function pv_box() return 16, 40, W - 32, K.BTN_Y - 56 end
local function pv_buttons()
  local x, y, w, h = pv_box()
  -- two rows: Open and Links (wide), then Bookmark, QR code and Close
  local t = {}
  local function row(labels, ry)
    local bw = (w - 24 - (#labels - 1) * 8) // #labels
    for i, label in ipairs(labels) do t[#t + 1] = { x = x + 12 + (i - 1) * (bw + 8), y = ry, w = bw, h = 52, b = label } end
  end
  row({ 'Open', 'Links' }, y + h - 124)
  row({ 'Bookmark', 'QR code', 'Close' }, y + h - 64)
  return t
end
local qr = nil                   -- { url, img } | { url, failed = true }
local function qr_image(url)
  if not qr or qr.url ~= url then
    if qr and qr.img then pcall(function() qr.img:release() end) end
    local ok, img = pcall(function() return ctx.qr:encode(url) end)
    qr = (ok and img) and { url = url, img = img } or { url = url, failed = true }
  end
  return qr.img
end
local function draw_qr_at(gg, url, y)
  local img = qr_image(url)
  if not img then gg:text(16, y + 20, fit('No QR code for this address.', 'small', W - 32), { font = kit.font('small') }); return end
  pcall(function()
    local w = tonumber(img.width) or 0
    local size = w > 0 and w * math.max(1, K.QR_PX // w) or K.QR_PX
    gg:image(img, (W - size) // 2, y + 20, { w = size, h = size })
  end)
end
local function draw_preview(gg)
  local x, y, w, h = pv_box()
  gg:rect(x - 4, y - 4, w + 8, h + 8, { fill = true, color = 0 })   -- 0 is white here (gg:clear(0)), 15 black
  gg:rect(x, y, w, h, { line_width = 3 })
  local it, ly = PV.item, y + 12
  local bottom = y + h - 136                       -- above the two rows of buttons
  for _k, l in ipairs(wrap(it.title, 'medium', w - 24)) do
    if ly + 28 > bottom then break end
    gg:text(x + 12, ly, l, { font = kit.font('medium') }); ly = ly + 28
  end
  gg:text(x + 12, ly + 2, fit(it.site .. (it.date ~= '' and (' · ' .. it.date) or ''), 'small', w - 24), { font = kit.font('small') })
  ly = ly + 34
  if PV.qr then
    draw_qr_at(gg, it.url, ly)
    gg:text(x + 12, ly + K.QR_PX + 40, fit(it.url, 'small', w - 24), { font = kit.font('small') })
  else
    local lines = wrap(it.detail ~= '' and it.detail or it.snippet, 'small', w - 24)
    for j, l in ipairs(lines) do
      if ly + 22 > bottom then break end
      local nxt = ly + 44 > bottom and j < #lines
      gg:text(x + 12, ly, nxt and fit(l .. ' ~', 'small', w - 24) or l, { font = kit.font('small') }); ly = ly + 22
    end
  end
  for _k, b in ipairs(pv_buttons()) do kit.button(gg, b.x, b.y, b.w, b.h, b.b, { font = 'small' }) end
end

-- Settings
local SETTINGS = { { 'host', 'Worker host (reads the pages), e.g. rss-opds.you.workers.dev', 'Worker host' },
                   { 'token', 'Path token (after /k/), or empty', 'Token (after /k/)' },
                   { 'auth', 'user:password for Basic auth, or empty', 'Login (user:password)' },
                   { 'engine', 'Search engine' }, { 'keep', 'Keep searches' }, { 'size', 'Text size' }, { 'images', 'Pictures' } }
local function can_rotate()
  local ok, f = pcall(function() return ctx.screen and ctx.screen.set_orientation end)
  return ok and type(f) == 'function'
end
local function apply_orientation()
  if can_rotate() then pcall(function() ctx.screen:set_orientation(cfg.screen) end) end
end
local function settings_list()
  local t = {}
  for k, v in ipairs(SETTINGS) do t[k] = v end
  if can_rotate() then t[#t + 1] = { 'screen', 'Screen' } end
  if P.settings_extra then P.settings_extra(t) end
  return t
end
local function cols() return W > H and 3 or 1 end
local HALF = { keep = true, size = true, images = true, screen = true, ai = true }
local function grid_rows(items, half)
  local out, row, col = {}, 0, 0
  local n = cols() > 1 and 3 or 2
  local cw = (W - 32 - (n - 1) * 16) // n
  for i, s in ipairs(items) do
    if cols() > 1 or (half and half[s[1]]) then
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
local function setting_rect(i, top)
  local r = grid_rows(settings_list(), HALF)[i]
  return r[1], (top or 64) + r[2] * 80, r[3], 80
end

local function setting_value(k)
  local v = cfg[k] or ''
  if k == 'token' and v ~= '' then v = string.rep('*', math.min(#v, 12)) end
  if k == 'auth' and v ~= '' then v = (v:match('^[^:]*') or '') .. ':***' end
  if k == 'engine' then v = engine().label end
  if k == 'keep' then v = tostring(sc.keep) end
  if k == 'size' and size_px(v) then v = v .. ' px' end
  if k == 'images' then v = v == 'tap' and 'on tap' or v == 'on' and 'automatic' or 'off' end
  if P.setting_value then v = P.setting_value(k, v) end
  return v
end

local function draw_cells(gg, list, rect, value)
  for k, s in ipairs(list) do
    local x, y, w = rect(k)
    local v = value(s)
    gg:text(x, y + 6, fit((cols() > 1 and s[3]) or s[2], 'small', w), { font = kit.font('small') })
    gg:text(x, y + 32, v ~= '' and fit(v, 'medium', w) or '(empty)', { font = kit.font('medium') })
    gg:line(x, y + 72, x + w, y + 72)
  end
end

-- the note under Settings and the engine page: what fits, then "(tap to read all)" when cut; a tap
-- on it shows the whole note in a box (NOTE.cur: where it is and what it says)
local NOTE = {}
local function draw_note(gg, y, title, text)
  NOTE.cur = nil
  local lines = {}
  for para in (text .. '\n'):gmatch('([^\n]*)\n') do
    for _k, l in ipairs(wrap(para, 'small', W - 32)) do lines[#lines + 1] = l end
  end
  local room = (K.BTN_Y - 6 - y) // 22
  if room < 1 then return end
  local cut = #lines > room
  local n = cut and room - 1 or #lines
  for i = 1, n do gg:text(16, y + (i - 1) * 22, lines[i], { font = kit.font('small') }) end
  if cut then gg:text(16, y + n * 22, '... (tap to read all)', { font = kit.font('small') }) end
  NOTE.cur = { y0 = y, y1 = y + (cut and n + 1 or n) * 22, title = title, text = text }
end
local function note_tap(x, y)
  local nt = NOTE.cur
  if not (nt and y >= nt.y0 - 4 and y < nt.y1 + 4) then return false end
  local paras = {}
  for para in (nt.text .. '\n'):gmatch('([^\n]*)\n') do if para ~= '' then paras[#paras + 1] = para end end
  kit.show({ title = nt.title, lines = paras, rows = { { { 'Close', function() kit.close() end } } }, cancel = function() kit.close() end })
  return true
end

local function settings_note()
  return 'Pages open as text, with their links and pictures, through your rss-opds Worker: the one RSS and Hacker News use, '
    .. 'with the same host and token. Update it for the "Links on this page" list. Without a Worker a page shows its address '
    .. 'as a QR code to open on your phone.\n'
    .. 'Searches go straight to the engine you choose under Search engine, with your own key: LangSearch gives a free key, '
    .. 'Marginalia works without one. Each engine keeps its own key and options.\n'
    .. 'Long keys are easier over USB: write them into search.txt in ' .. kit.storage_dir('XTApps/web/files')
    .. ', one per line, like langsearch.key=... The Worker settings are in settings.txt there.'
end

local function draw_settings(gg)
  gg:text(16, 12, 'Settings', { font = kit.font('large') })
  local list = settings_list()
  draw_cells(gg, list, function(k) return setting_rect(k) end, function(s) return setting_value(s[1]) end)
  NOTE.cur = nil
  if cols() > 1 then return end
  local _, rows = grid_rows(list, HALF)
  draw_note(gg, 64 + rows * 80 + 8, 'About these settings', settings_note())
end

-- the engine page: the engines as buttons, then the chosen one's key and options
local function eng_buttons()
  local n = W > H and 5 or 3
  local bw = (W - 32 - (n - 1) * 8) // n
  local t = {}
  for i, eid in ipairs(Eng.ids) do
    t[i] = { x = 16 + ((i - 1) % n) * (bw + 8), y = 56 + ((i - 1) // n) * 60, w = bw, h = 52, id = eid }
  end
  return t, 56 + ((#Eng.ids + n - 1) // n) * 60 + 8
end
local function option_value(E, o)
  local v = engine_cfg(E)[o[1]] or ''
  if o[1] == 'key' then return v == '' and (E.no_key or '(none)') or (v:sub(1, 4) .. string.rep('*', math.min(8, math.max(0, #v - 4)))) end
  if o.names and o.names[v] then return o.names[v] end
  return v
end
local function option_rect(i)
  local _, top = eng_buttons()
  local r = grid_rows(engine().options, { search_depth = true, topic = true, time_range = true, type = true, category = true, dc = true, nsfw = true,
                                          safesearch = true, freshness = true, mode = true })[i]
  return r[1], top + r[2] * 80, r[3], 80
end
local function draw_engine(gg)
  gg:text(16, 12, 'Search engine', { font = kit.font('large') })
  local bs = eng_buttons()
  for _k, b in ipairs(bs) do
    local E = Eng.get(b.id)
    kit.button(gg, b.x, b.y, b.w, b.h, E.label, { font = 'small', line_width = b.id == engine().id and 5 or 1 })
  end
  local E = engine()
  draw_cells(gg, E.options, option_rect, function(o) return option_value(E, o) end)
  NOTE.cur = nil
  if cols() > 1 then return end
  local _x, y = option_rect(#E.options)
  y = y + 88
  local note = (HINT[E.id] or '') .. '\nThe key and options can also go in search.txt in ' .. kit.storage_dir('XTApps/web/files')
    .. ' over USB, one per line, like ' .. E.id .. '.key=...'
  draw_note(gg, y, E.label, note)
end

-- the Text size page (as Hacker News)
local TSZ = { body = 'Pages are set at this size. Tap the right of a page for the next one, the left third for the one before.' }
function TSZ.buttons()
  local t, bw = {}, (W - 32 - 2 * 12) // 3
  for i, name in ipairs({ 'small', 'medium', 'large' }) do
    t[#t + 1] = { x = 16 + (i - 1) * (bw + 12), y = 88, w = bw, h = 52, label = name:sub(1, 1):upper() .. name:sub(2), size = name }
  end
  t[#t + 1] = { x = 16, y = 180, w = 120, h = 52, label = 'Smaller', step = -1 }
  t[#t + 1] = { x = W - 136, y = 180, w = 120, h = 52, label = 'Larger', step = 1 }
  return t
end
function TSZ.draw(gg)
  pcall(function() ctx.budget:extend() end)
  local sm = kit.font('small')
  gg:text(16, 16, 'Text size', { font = kit.font('large') })
  gg:text(16, 64, 'System font (the fastest)', { font = sm })
  gg:text(16, 156, "Any size, in the reader's .ttf font", { font = sm })
  local px = size_px(cfg.size)
  for _k, b in ipairs(TSZ.buttons()) do
    kit.button(gg, b.x, b.y, b.w, b.h, b.label, { font = 'medium' })
    if b.size == cfg.size then gg:rect(b.x + 3, b.y + 3, b.w - 6, b.h - 6) end
  end
  if px then gg:rect(152, 180, W - 304, 52) end
  gg:text(W // 2, 206, px and (px .. ' px') or 'not used', { font = kit.font('medium'), align = 'center', valign = 'middle' })
  local y = 260
  local f = px or cfg.size
  for _k, l in ipairs(wrap(TSZ.body, f, W - 32)) do
    if y + kit.line_h(f) > K.BTN_Y - 8 then break end
    gg:text(16, y, l, { font = kit.font(f) }); y = y + kit.line_h(f) + 2
  end
end
function TSZ.tap(x, y)
  for _k, b in ipairs(TSZ.buttons()) do
    if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
      if b.size then cfg.size = b.size
      else
        local n = size_px(cfg.size) or PX[cfg.size] or PX.medium
        cfg.size = tostring(math.max(PX.min, math.min(PX.max, n + b.step * PX.step)))
      end
      save_cfg()
      if P.relayout then P.relayout() end
      return
    end
  end
end

local function buttons()
  if screen == 'home' then return { 'Bookmarks', 'History', 'Saved', 'Settings' } end
  if screen == 'results' then return { 'Back', 'Prev', 'Next', 'Again' } end
  if P.buttons then local b, w = P.buttons(); if b then return b, w end end
  return { 'Back' }
end
local function button_rects()
  local bs, widths = buttons()
  local out, x = {}, 12
  local n = #bs
  if not widths and n > 0 then
    -- widths after the labels (Bookmarks wider, Saved narrower), so each label can show whole
    local room, wt, sum = W - 24 - (n - 1) * 8, {}, 0
    for k, label in ipairs(bs) do wt[k] = kit.width(kit.font('medium'), label) + 24; sum = sum + wt[k] end
    widths = {}
    local used = 0
    for k = 1, n do
      widths[k] = k == n and (room - used) or math.floor(room * wt[k] / sum)
      used = used + widths[k]
    end
  end
  for k, label in ipairs(bs) do
    local bw = widths and widths[k] or math.floor((W - 24 - (n - 1) * 8) / n)
    out[k] = { x = x, y = K.BTN_Y, w = bw, h = K.BTN_H, b = label }
    x = x + bw + 8
  end
  return out
end

local function sync_screen()
  local okw, w = pcall(function() return tonumber(ctx.screen.width) end)
  local okh, h = pcall(function() return tonumber(ctx.screen.height) end)
  w, h = okw and w or 480, okh and h or 800
  if w == W and h == H then return end
  W, H = w, h
  K.BTN_Y = H - 96
  K.ROWS = math.max(2, (K.BTN_Y - 8 - K.LIST_TOP) // K.ROW_H)
  if P.relayout then P.relayout() end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    sync_screen()
    gg:clear(0)
    if kit.modal() then kit.draw_modal(gg); return end
    if P.draw_full and P.draw_full(gg) then return end
    if screen == 'home' then draw_home(gg)
    elseif screen == 'results' then if not PV then draw_results(gg) end   -- the preview box over a white screen
    elseif screen == 'settings' then draw_settings(gg)
    elseif screen == 'engine' then draw_engine(gg)
    elseif screen == 'textsize' then TSZ.draw(gg)
    elseif P.draw then P.draw(gg) end
    if screen == 'results' and PV then draw_preview(gg); return end    -- the box alone: no bar, no results under it
    local line = busy_label() or status or ERR
    if line then gg:text(12, K.BTN_Y + K.BTN_H + 6, fit(line, 'small', W - 24), { font = kit.font('small') }) end
    for _k, r in ipairs(button_rects()) do   -- a label too wide for the medium font takes the small one, whole
      kit.button(gg, r.x, r.y, r.w, r.h, r.b, { font = kit.width(kit.font('medium'), r.b) <= r.w - 10 and 'medium' or 'small' })
    end
    if P.overlay then P.overlay(gg) end
  end)
  if not ok then pcall(function() gg:text(8, H - 60, kit.short('draw ERR ' .. tostring(e), wide(46))) end) end
end

------------------------------------------------------------------ input

local function ask(title, value, fn)
  ctx.input:text({ title = title, text = value or '', max_bytes = 256 }, function(c, s)
    local ok, e = pcall(fn, s)
    if not ok then ERR = tostring(e) end
    kit.refresh()
  end)
end

-- the search box: the docked keyboard over Home; Enter searches, or opens an address
local SB = {}
function SB.open()
  local kh = 0
  pcall(function() kh = tonumber(ctx.input.keyboard_h) or 0 end)
  local ok, ed, err = pcall(function()
    return ctx.input:edit({ rect = { x = 20, y = 60, w = W - 40, h = 44 }, text = '', multiline = false, max_chars = 400,
      enter = 'search', placeholder = 'Search or type an address',
      on_end = function(_, v, how)
        SB.ed = nil
        if how == 'enter' and type(v) == 'string' and trim(v) ~= '' then
          local okq, e = pcall(function()
            local url = St.is_address(v)
            if url then P.open_page(url, url, 'home') else search(v) end
          end)
          if not okq then ERR = tostring(e) end
        end
        kit.refresh()
      end })
  end)
  if not ok or not ed then status = 'The keyboard could not be opened (' .. tostring(ok and err or ed) .. ')'; return end
  SB.ed = ed
end

local function home_entry(y)
  if y < 148 then return nil end
  local k = (y - 148) // K.HOME_ROW + 1
  return k <= home_rows() and idx[k] or nil
end

local function forget_saved(e)
  local keep = {}
  for _k, x in ipairs(idx) do if x ~= e then keep[#keep + 1] = x end end
  idx = keep
  kit.write('saved.txt', St.index_text(idx))
  remove_file(e.file)
end

local function back()
  if P.back and P.back() then return end
  if screen == 'results' then
    if PV then PV = nil; return end
    drop_all(); screen = 'home'                      -- the History list's own Back handles RS.from == 'list'
  elseif screen == 'engine' then
    screen = eng_from
    if screen == 'results' and not RS then screen = 'home' end
    if screen ~= 'settings' then load_search() end   -- a past search's engine shown there is not kept
  elseif screen == 'textsize' then screen = 'settings'
  elseif screen == 'settings' then screen = 'home'
  else screen = 'home' end
  status = nil
end

local function set_keep()
  local cur, nxt = sc.keep, K.KEEP[1]
  for i, n in ipairs(K.KEEP) do if n == cur then nxt = K.KEEP[i % #K.KEEP + 1] end end
  sc.keep = nxt
  save_search()
  local dropped
  idx, dropped = St.trim_index(idx, sc.keep)
  kit.write('saved.txt', St.index_text(idx))
  for _k, f in ipairs(dropped) do remove_file(f) end
end

local function tap(x, y, long)
  if kit.tap_modal(x, y) then return end
  if screen == 'results' and PV then
    for _k, b in ipairs(pv_buttons()) do
      if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
        local it = PV.item
        if b.b == 'Open' then PV = nil; P.open_page(it.url, it.title, 'results')
        elseif b.b == 'Links' then PV = nil; P.open_page(it.url, it.title, 'results', 'links')   -- the page's links only
        elseif b.b == 'Bookmark' then add_bookmark(it.url, it.title)
        elseif b.b == 'QR code' then PV.qr = not PV.qr
        else PV = nil end
        return
      end
    end
    return
  end
  for _k, r in ipairs(button_rects()) do
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
      local b = r.b
      status = nil
      if b == 'Back' then back()
      elseif b == 'Settings' then load_search(); screen = 'settings'
      elseif b == 'Prev' and screen == 'results' then results_page(-1)
      elseif b == 'Next' and screen == 'results' then results_page(1)
      elseif b == 'Again' then search_again()
      elseif P.button then P.button(b) end
      return
    end
  end
  if screen == 'home' then
    if y >= 56 and y < 108 then
      if x > W - 140 and y < 56 then return end
      SB.open()
      return
    end
    if y < 48 and x > W - 160 then load_search(); open_engine('home'); return end
    local e = home_entry(y)
    if e and long then
      kit.show({ title = e.query, rows = { { { 'Delete', function() kit.close(); forget_saved(e) end },
                                              { 'Cancel', function() kit.close() end } } }, cancel = function() kit.close() end })
    elseif e then open_saved(e) end
  elseif screen == 'results' then
    if y < K.LIST_TOP or y >= K.LIST_TOP + K.ROWS * K.ROW_H then return end
    local it = RS.items[RS.top + (y - K.LIST_TOP) // K.ROW_H]
    if not it then return end
    if long then PV = { item = it } else P.open_page(it.url, it.title, 'results') end
  elseif screen == 'settings' then
    if note_tap(x, y) then return end
    for k, s in ipairs(settings_list()) do
      local sx, sy, sw, sh = setting_rect(k)
      if x >= sx and x < sx + sw and y >= sy and y < sy + sh then
        if s[1] == 'engine' then load_search(); open_engine('settings')
        elseif s[1] == 'keep' then set_keep()
        elseif s[1] == 'size' then screen = 'textsize'
        elseif s[1] == 'images' then cfg.images = cfg.images == 'off' and 'tap' or cfg.images == 'tap' and 'on' or 'off'; save_cfg()
        elseif s[1] == 'screen' then cfg.screen = cfg.screen == 'landscape' and 'portrait' or 'landscape'; save_cfg(); apply_orientation()
        elseif P.setting_tap and P.setting_tap(s[1]) then
        else ask(s[2], cfg[s[1]], function(v) if type(v) == 'string' then cfg[s[1]] = trim(v); save_cfg() end end) end
        return
      end
    end
  elseif screen == 'engine' then
    if note_tap(x, y) then return end
    for _k, b in ipairs((eng_buttons())) do
      if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then sc.engine = b.id; save_search(); status = nil; return end
    end
    local E = engine()
    for i, o in ipairs(E.options) do
      local ox, oy, ow, oh = option_rect(i)
      if x >= ox and x < ox + ow and y >= oy and y < oy + oh then
        if o.choices then
          local cur, nxt = engine_cfg(E)[o[1]], o.choices[1]
          for j, v in ipairs(o.choices) do if v == cur then nxt = o.choices[j % #o.choices + 1] end end
          set_option(E, o[1], nxt)
        else
          ask(E.label .. ': ' .. o[2], engine_cfg(E)[o[1]], function(v)
            if type(v) == 'string' then set_option(E, o[1], trim(v)); status = nil end
          end)
        end
        return
      end
    end
  elseif screen == 'textsize' then
    TSZ.tap(x, y)
  elseif P.tap then
    P.tap(x, y, long)
  end
end

local long_done, suppress_up = false, false
function on_input(c, ev)
  ERR = nil
  local left = false
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    sync_screen()
    pump()
    if ev.type == 'pointer' then
      local x, y = ev.x or 0, ev.y or 0
      if P.pointer_first and P.pointer_first(ev) then return end
      if ev.phase == 'down' then long_done = false end
      if (ev.gesture == 'long' or ev.phase == 'hold') and not kit.modal() then
        if P.long and not long_done and P.long(x, y) then long_done = true
        elseif not long_done then tap(x, y, true) end
        long_done, suppress_up = true, ev.phase ~= 'up'
        if ev.phase == 'up' then long_done = false end
        return
      end
      if ev.phase ~= 'up' then return end
      long_done = false
      if suppress_up then suppress_up = false; return end
      if P.pointer_up and P.pointer_up(ev) then return end
      if kit.modal() then tap(x, y, false); return end
      local delta = ev.gesture == 'swipe_up' and 1 or ev.gesture == 'swipe_down' and -1 or nil
      if delta and screen == 'results' and not PV then results_page(delta); return end
      if delta and P.page and P.page(delta) then return end
      tap(x, y, false)
    elseif ev.type == 'key' and ev.key == 'back' then
      if ev.phase ~= 'up' and ev.phase ~= nil then return end   -- Back acts on its release
      if P.back_key and P.back_key() then return end
      if kit.modal() then
        if kit.modal().cancel then kit.modal().cancel() end
      elseif SB.ed then pcall(function() SB.ed:close() end); SB.ed = nil
      elseif screen == 'home' then
        left = true                                -- not handled: the host asks whether to leave
      else back() end
    elseif ev.type == 'key' and kit.key_accepted(ev) then
      if P.key and P.key(ev.key) then return end
      if not kit.modal() then
        local delta = (ev.key == 'down' or ev.key == 'right') and 1 or (ev.key == 'up' or ev.key == 'left') and -1 or nil
        if delta and screen == 'results' and not PV then results_page(delta)
        elseif delta and P.page then P.page(delta) end
      end
    end
  end)
  if not ok then ERR = tostring(e) end
  if P.after_input then P.after_input() end
  kit.refresh()
  return not left
end

------------------------------------------------------------------ the page viewer
-- A page as text through the Worker's /api/read (links=1: "[URL]" marks; pictures by Settings),
-- laid out in lines and paged as Hacker News lays out a story. A link's box opens the linked page
-- here; Back returns through them (5 deep), then to where the page was opened from.

local PG = nil                   -- the open page: { row = {title, url, id}, from, page, lines, pages, article, images, links, reading, article_err, want }
local LX = { stack = {} }        -- links (tools/gamekit/links.lua): mod, box, stack of pages for Back
local HL, HLX = nil, {}          -- highlights (tools/gamekit/highlights.lua) and this app's side of them
local DOC = { TOP = 14 }
local function doc_bottom() return K.BTN_Y - 30 end
local function body_font() return size_px(cfg.size) or cfg.size end
local function big_font(plus) local n = size_px(cfg.size); return n and (n + plus) or 'large' end

-- lines of one paragraph with the 1-based byte offset of each word; base: the paragraph's offset
-- in its document (nil: no offsets); lmarks: the link marks (links.lua prepare)
function HLX.wrap(s, fname, w, base, lmarks)
  local f, out = kit.font(fname), {}
  local line, wo, lk = '', base and {} or nil, nil
  local function mark(word, off, a)
    local l = lmarks and off and word:sub(1, 5) == '[URL]' and LX.mod.word(lmarks, off)
    if l then lk = lk or {}; lk[#lk + 1] = { a = a, link = l } end
  end
  for at, word in s:gmatch('()([^ \t]+)') do
    local off = base and (base + at - 1)
    local cand = line == '' and word or (line .. ' ' .. word)
    if kit.width(f, cand) <= w then
      mark(word, off, line == '' and 1 or #line + 2)
      line = cand
      if wo then wo[#wo + 1] = off end
    else
      if line ~= '' then out[#out + 1] = { line, wo, lk }; lk = nil end
      line, wo = word, base and { off } or nil
      if kit.width(f, word) <= w then mark(word, off, 1) end
      while kit.width(f, line) > w do
        local n = 0
        for at2 in line:gmatch('()[%z\1-\127\194-\244][\128-\191]*') do
          if at2 > 1 and kit.width(f, line:sub(1, at2 - 1)) > w then break end
          n = at2 - 1
        end
        n = math.max(1, n)
        out[#out + 1] = { line:sub(1, n), wo }
        if off then off = off + n end
        line, wo = line:sub(n + 1), base and { off } or nil
      end
    end
  end
  out[#out + 1] = { line, (line ~= '' and wo) or nil, lk }
  return out
end

-- the Worker's text (with [[url:N]] marks, "# " headings, "> " quotes, [[img:N]] pictures) as
-- document lines; returns the text the highlights use (marks blanked)
local function add_text(out, text, images, dk, links)
  local f = body_font()
  local shown, hl, lmarks = LX.mod.prepare(tostring(text), links)
  for pstart, para in (shown .. '\n'):gmatch('()([^\n]*)\n') do
    local imgn = tonumber(para:match('^%[%[img:(%d+)%]%]$') or '')
    if imgn then
      local im = images and images[imgn]
      local room = doc_bottom() - DOC.TOP - 12
      if im and im.h > room then
        local w = math.max(16, im.w * room // im.h)
        im = { n = im.n, w = w, h = room, src = (im.src:gsub('([?&]w=)%d+', '%1' .. w):gsub('([?&]h=)%d+', '%1' .. room)) }
      end
      if im then out[#out + 1] = { s = '', f = 'small', x = 0, h = im.h + 12, img = im } end
    elseif para:find('[^ \t]') then
      local font, x, s = f, 16, para
      if para:sub(1, 2) == '# ' then font, s = big_font(4), para:sub(3)
      elseif para:sub(1, 1) == '>' then x = 40; s = para:gsub('^>[ \t]*', '') end
      local base = dk and (pstart + #para - #s) or nil
      for _k, l in ipairs(HLX.wrap(s, font, W - 16 - x, base, lmarks)) do
        out[#out + 1] = { s = l[1], f = font, x = x, h = kit.line_h(font) + 2, wo = l[2], dk = l[2] and dk or nil, lk = l[3] }
      end
      out[#out + 1] = { s = '', f = 'small', x = 0, h = 8 }
    end
  end
  return hl
end
local function add_lines(out, s, font, x)
  for _k, l in ipairs(kit.wrap(s, font, W - 16 - (x or 16))) do out[#out + 1] = { s = l, f = font, x = x or 16, h = kit.line_h(font) + 4 } end
end
-- an address: one long word, so cut where the screen ends (kit.wrap breaks only at spaces)
local function add_url(out, s)
  for _k, l in ipairs(HLX.wrap(s, 'small', W - 32)) do out[#out + 1] = { s = l[1], f = 'small', x = 16, h = kit.line_h('small') + 4 } end
end
local function paginate(lines)
  local pages, y = { 1 }, 0
  for k, ln in ipairs(lines) do
    if y + ln.h > doc_bottom() - DOC.TOP and y > 0 then pages[#pages + 1] = k; y = 0 end
    y = y + ln.h
  end
  return pages
end
local function page_range(doc) return doc.pages[doc.page] or 1, (doc.pages[doc.page + 1] or (#doc.lines + 1)) - 1 end

-- pictures: greyscale JPEGs from the resizer address the Worker gave; only the page shown has them
local pics = {}                  -- src -> { img } | { failed = true } | { job } while loading
local FULL = {}                  -- a picture on the whole screen (imgview.lua)
local function release_pics(keep)
  for src, p in pairs(pics) do
    if not (keep and keep[src]) then
      if p.img then pcall(function() p.img:release() end) end
      pics[src] = nil
    end
  end
end
local load_pics
load_pics = function()
  if screen ~= 'page' or not PG or not PG.lines then release_pics(); return end
  if FULL.is_open() then return end
  local first, last = page_range(PG)
  local on_page, todo = {}, nil
  for k = first, last do
    local im = PG.lines[k].img
    if im then
      on_page[im.src] = true
      local p = pics[im.src]
      if p and p.job and p.job.dropped then pics[im.src], p = nil, nil end
      if not p and not todo and (cfg.images ~= 'tap' or (PG.want or {})[im.src]) then todo = im end
    end
  end
  release_pics(on_page)
  if not todo then return end
  if not (ctx.capabilities and ctx.capabilities.image_decode) then
    for src in pairs(on_page) do pics[src] = pics[src] or { failed = true } end
    return
  end
  for _src, p in pairs(pics) do if p.job then return end end
  local page, slot = PG, {}
  pics[todo.src] = slot
  slot.job = get(todo.src, 'Loading picture...', function(body)
    if pics[todo.src] ~= slot then return end
    slot.job = nil
    local ok, img = false, nil
    if type(body) == 'string' and body:sub(1, 2) == '\255\216' then
      ok, img = pcall(function() return ctx.image:decode(body) end)
    end
    if ok and img then slot.img = img else slot.failed = true end
    if PG == page then load_pics() end
  end, { ['Accept'] = 'image/jpeg', ['User-Agent'] = K.UA }, 30000, true)
end
local function draw_pic(gg, im, y)
  local x = math.max(0, (W - im.w) // 2)
  local p = pics[im.src]
  if p and p.img and pcall(function() gg:image(p.img, x, y + 6) end) then return end
  if p and (p.img or p.failed) then gg:text(16, y + 6, '[picture]', { font = kit.font('small') }); return end
  gg:rect(x, y + 6, im.w, im.h)
  local asked = cfg.images ~= 'tap' or (PG and PG.want or {})[im.src]
  gg:text(x + 10, y + 16, fit(asked and 'picture...' or 'Tap to load the picture', 'small', math.max(40, im.w - 20)), { font = kit.font('small') })
end
FULL.view = require('imgview').new({
  get = function(url, accept, cb)
    get(url, 'Loading picture...', function(body, err) cb(body, err) end, { ['Accept'] = accept, ['User-Agent'] = K.UA }, 30000, true)
  end,
  decode = function(bytes, mw, mh)
    if not (ctx.capabilities and ctx.capabilities.image_decode) then return nil, 'no image decoder' end
    pcall(function() ctx.budget:extend() end)
    return ctx.image:decode(bytes, { max_w = mw, max_h = mh })
  end,
  json = function(s) return ctx.json:decode(s) end,
  refresh = function() kit.refresh() end,
  fail = function(msg) status = msg; load_pics() end,
})
function FULL.is_open() return FULL.view:is_open() end
function FULL.open(x, y)
  if not (PG and PG.lines) or y >= doc_bottom() then return false end
  local ly, k, total, hit = DOC.TOP, 0, 0, nil
  local first, last = page_range(PG)
  for i = first, last do
    local ln = PG.lines[i]
    if ln.img and y >= ly and y < ly + ln.h then hit = i end
    ly = ly + ln.h
  end
  if not hit then return false end
  for i, ln in ipairs(PG.lines) do
    if ln.img then total = total + 1; if i <= hit then k = k + 1 end end
  end
  status = nil
  release_pics()
  FULL.view:open(PG.lines[hit].img.src, k, total, W, H)
  return true
end
function FULL.close() FULL.view:close(); load_pics() end

-- the page's document key for the highlights
local function page_dk(row) return 'w' .. LX.mod.hash(row.url) end

-- what a layout depends on: text size and screen size (a kept layout made otherwise is redone)
function P.lay_key() return tostring(cfg.size) .. '/' .. W .. 'x' .. H end
P.builds = 0
local function build_page()
  pcall(function() ctx.budget:extend() end)
  P.builds = P.builds + 1
  local r, out = PG.row, {}
  add_lines(out, r.title, big_font(8), 16)
  add_lines(out, Eng.U.host(r.url) ~= '' and Eng.U.host(r.url) or r.url, 'small', 16)
  out[#out + 1] = { s = '', f = 'small', x = 0, h = 14, rule = true }
  if PG.article then
    if PG.links_only and not PG.linklist then add_lines(out, 'No links found on this page; its text:', 'small', 16) end
    if PG.article:find('[^ \t\r\n]') and not (PG.links_only and PG.linklist) then   -- Links: the list instead of the text
      HLX.doc(page_dk(r), add_text(out, PG.article, PG.images, page_dk(r), PG.links), r)
    end
    if PG.linklist then
      -- a home or list page: its links, a tap opens one
      PG.ll_at = #out + 1
      add_lines(out, 'Links on this page', big_font(4), 16)
      local f = body_font()
      for _k, l in ipairs(PG.linklist) do
        out[#out + 1] = { s = fit(l.t, f, W - 32), f = f, x = 16, h = kit.line_h(f) + 2, ll = l }
        out[#out + 1] = { s = fit(Eng.U.host(l.u), 'small', W - 32), f = 'small', x = 16, h = 26, ll = l }
      end
      out[#out + 1] = { s = '', f = 'small', x = 0, h = 8 }
    end
  elseif PG.article_err then add_lines(out, 'No page text: ' .. PG.article_err .. '. Open it on your phone:', 'small', 16)
  elseif PG.reading then add_lines(out, 'Getting the page...', 'small', 16)
  elseif not worker_url('') then
    -- no Worker: why, and the setup guide (Web Browser chosen in it) as a QR code for the phone
    add_lines(out, 'To read pages as text, Web Browser needs your own Worker: a small free server that turns web '
      .. 'pages into text for the reader. Scan the code for the step-by-step setup guide, then enter the Worker '
      .. 'in Settings.', 'small', 16)
    out[#out + 1] = { s = '', f = 'small', x = 0, h = 30 + K.QR_PX + 8, qr = K.GUIDE }
    add_url(out, K.GUIDE)
    out[#out + 1] = { s = '', f = 'small', x = 0, h = 12 }
    -- the label is part of the QR block, so a page break cannot part them
    out[#out + 1] = { s = '', f = 'small', x = 0, h = 26 + 30 + K.QR_PX + 8, qr = r.url, label = 'The page itself, to open on your phone:' }
  end
  if not (out[#out] and out[#out].qr == r.url) then
    out[#out + 1] = { s = '', f = 'small', x = 0, h = 30 + K.QR_PX + 8, qr = r.url }
  end
  add_url(out, r.url)
  PG.lines = out
  PG.pages = paginate(out)
  PG.page = math.max(1, math.min(PG.page or 1, #PG.pages))
  load_pics()
end

local function push_history(row)
  local h = St.parse_list(kit.read('history.txt'))
  h = St.push(h, { url = row.url, title = row.title, day = today() }, St.PAGES)
  kit.write('history.txt', St.list_text(h))
end

-- the page's text through the Worker
local function read_page(page)
  local row = page.row
  local url = worker_url('/api/read?max=20000' .. (cfg.images ~= 'off' and '&images=1' or '') .. '&links=1&linklist=' .. (page.links_only and 'always' or '1') .. '&url=' .. Eng.U.enc(row.url))
  if not url then build_page(); return end
  page.reading = true
  local headers = { ['Accept'] = 'application/json' }
  if cfg.auth ~= '' then
    local ok, b64 = pcall(function() return ctx.base64:encode(cfg.auth) end)
    if ok and b64 then headers['Authorization'] = 'Basic ' .. b64 end
  end
  get(url, 'Getting the page...', function(d, err, code)
    page.reading = false
    local ll = d and P.link_list(d.linklist) or nil   -- a home or list page: its links (linklist=1)
    if d and type(d.text) == 'string' and (d.text:find('[^ \t\r\n]') or ll) then
      page.article, page.images, page.linklist = d.text, {}, ll
      page.links = type(d.links) == 'table' and d.links or nil
      for _k, im in ipairs(type(d.images) == 'table' and d.images or {}) do
        local n, w, h = tonumber(im.n), tonumber(im.w), tonumber(im.h)
        if n and w and h and type(im.src) == 'string' then page.images[n] = { n = n, w = w, h = h, src = im.src } end
      end
      if row.title == row.url then                 -- typed: the page's first heading names it
        local h1 = d.text:match('^# ([^\n]+)') or d.text:match('\n# ([^\n]+)')
        if h1 then row.title = trim(h1) end
      end
      push_history(row)
    else
      page.article_err = code == 501 and 'the Worker has no full-text service'
        or (code == 404 and err == 'not found') and 'the Worker is older than /api/read; update it'
        or tostring(err or 'empty')
    end
    if PG == page then build_page() end
  end, headers, 60000)
  build_page()
end

-- mode 'links': the page's links only (the preview's Links), asked with linklist=always
P.open_page = function(url, title, from, mode)
  drop_all()
  local root = nil                                   -- where Back goes once the link pages are gone
  if PG and screen == 'page' then
    root = PG.root or PG.from
    -- the 2 pages just behind keep their laid-out lines, so Back shows them at once; older ones
    -- drop them (the heap stays small) and are laid out again if Back gets that far
    PG.lay = P.lay_key()
    LX.stack[#LX.stack + 1] = PG
    if #LX.stack > 5 then table.remove(LX.stack, 1) end
    for i = 1, #LX.stack - 2 do LX.stack[i].lines, LX.stack[i].pages = nil, nil end
  else
    LX.stack = {}
  end
  PG = { row = { url = url, title = (type(title) == 'string' and title ~= '') and title or url }, from = from or screen, root = root, page = 1,
         links_only = mode == 'links' }
  screen, status, PV = 'page', nil, nil
  push_history(PG.row)
  read_page(PG)
end

local function doc_page(delta)
  if screen ~= 'page' or not PG or not PG.pages then return end
  PG.page = math.max(1, math.min(#PG.pages, PG.page + delta))
  load_pics()
end

local function draw_doc(gg, doc)
  local y = DOC.TOP
  local first, last = page_range(doc)
  for k = first, last do
    local ln = doc.lines[k]
    if ln.rule then gg:line(16, y + ln.h // 2, W - 16, y + ln.h // 2)
    elseif ln.qr then
      if ln.label then gg:text(16, y + 4, fit(ln.label, 'small', W - 32), { font = kit.font('small') }) end
      draw_qr_at(gg, ln.qr, ln.label and y + 26 or y)
    elseif ln.img then draw_pic(gg, ln.img, y)
    elseif ln.s ~= '' then
      LX.box.draw_line(gg, ln, ln.x, y)
      if ln.wo then HLX.mark(gg, ln, y) end
    end
    y = y + ln.h
  end
  if #doc.pages > 1 then gg:text(W - 90, K.BTN_Y - 26, doc.page .. ' / ' .. #doc.pages, { font = kit.font('small') }) end
end

-- highlights
HL = require('highlights').new({
  read = function(n) return kit.read(n) end, write = function(n, v) kit.write(n, v) end,
  public = function() local ok, f = pcall(function() return ctx.files:folder('Public') end); return ok and f or nil end,
  now = function() local ok, t = pcall(function() return ctx.clock:now() end); return ok and type(t) == 'table' and t or {} end,
  measure = function(f, v) return kit.width(kit.font(f), v) end,
  note = function(v) status = v end, refresh = function() kit.refresh() end,
  fit = function(v, font, w) return fit(v, 'medium', w) end, dims = function() return W, H end,
  has_next = function() return screen == 'page' and PG ~= nil and PG.pages ~= nil and PG.page < #PG.pages end,
  ai_on = function() return P.ai_on ~= nil and P.ai_on() end, ask_ai = function(p, mode) if P.ai_open then P.ai_open(p, mode) end end,
})
LX.mod = require('links')
LX.box = LX.mod.new({
  font = kit.font, small = 'small',
  measure = function(k, s) return kit.width(kit.font(k), s) end,
  line_h = function(k) return kit.line_h(k) end,
  dims = function() return W, H end,
  qr = function(u) return ctx.qr:encode(u) end,
  refresh = kit.refresh,
  links = true,                                      -- the box offers Links: the linked page's links only
})
function HLX.doc(dk, text, row)
  if not HL then return end
  local t = tostring(text or '')
  HL.doc(dk, { text = t, title = row and row.title or '', site = row and Eng.U.host(row.url) or 'Web', kind = 'article',
    pct = function(o) return #t > 0 and math.floor((o - 1) * 100 / #t) or 0 end })
end
function HLX.rows()
  local rows, y = {}, DOC.TOP
  if screen ~= 'page' or not PG or not PG.lines then return rows end
  local first, last = page_range(PG)
  for k = first, last do
    local ln = PG.lines[k]
    if ln.wo then rows[#rows + 1] = { ln = ln, x = ln.x, y = y } end
    y = y + ln.h
  end
  return rows
end
function HLX.mark(gg, ln, y)
  for _, m in ipairs(HL.marks({ ln = ln, x = ln.x, y = y })) do
    if m.sel then gg:rect(m.x1 - 3, y - 2, m.x2 - m.x1 + 6, ln.h + 2, { line_width = 2 })
    else gg:rect(m.x1, y + ln.h - 5, m.x2 - m.x1, 2, { fill = true }) end
    if m.note then gg:rect(m.x2 + 3, y + 4, 6, 6, { fill = true }) end
  end
end
function HLX.overlay(gg)
  local b = HL.banner()
  if b then
    local cut = b:find('%. ') or #b
    gg:rect(0, K.BTN_Y - 4, W, H - K.BTN_Y + 4, { fill = true, color = 0 })
    gg:line(0, K.BTN_Y - 4, W, K.BTN_Y - 4)
    gg:text(12, K.BTN_Y + 4, fit(b:sub(1, cut), 'small', W - 24), { font = kit.font('small') })
    gg:text(12, K.BTN_Y + 28, fit(b:sub(cut + 2), 'small', W - 24), { font = kit.font('small') })
  end
  if HL.box() then HL.box_draw(gg) end
  HL.note_draw(gg)
end
function HLX.pointer(ev)
  local x, y, ph = ev.x or 0, ev.y or 0, ev.phase
  if HL.editing() then return true end
  if HL.box() then
    if HLX.skip_up then if ph == 'up' then HLX.skip_up, suppress_up, long_done = nil, false, false end; return true end
    if ph == 'up' and not tostring(ev.gesture or ''):match('^swipe') then HL.box_tap(x, y) end
    return true
  end
  if HL.selecting() then
    if ph == 'move' then HL.move(x, y, HLX.rows())
    elseif ph == 'up' then
      suppress_up, long_done = false, false
      if HL.up(x, y, HLX.rows()) == 'continue' then doc_page(1); HL.next_page(HLX.rows()) end
    end
    return true
  end
  if ph == 'hold' and y < doc_bottom() then
    local r = HL.hold(x, y, HLX.rows())
    if r == 'box' then HLX.skip_up = true end
    if r then long_done, suppress_up = true, true; return true end
  end
  return false
end

-- the hooks the screens above call
function P.buttons()
  if screen ~= 'page' then return nil end
  if P.page_buttons then return P.page_buttons() end
  return { 'Back', 'Prev', 'Next' }
end
function P.button(b)
  if screen ~= 'page' then return end
  if b == 'Prev' then doc_page(-1) elseif b == 'Next' then doc_page(1)
  elseif P.page_button then P.page_button(b) end
end
-- a link's title, or its address (JSON null comes as ctx.json.null, not nil)
function P.link_title(l) return (type(l.t) == 'string' and l.t ~= '') and l.t or l.u end
-- the Worker's linklist: the entries with an address, or nil when none
function P.link_list(v)
  if type(v) ~= 'table' then return nil end
  local out = {}
  for _k, l in ipairs(v) do
    if type(l) == 'table' and type(l.u) == 'string' and l.u:match('^https?://') then out[#out + 1] = { t = P.link_title(l), u = l.u } end
  end
  return #out > 0 and out or nil
end
-- the page shown where the links list starts
function P.to_links()
  if not (PG and PG.ll_at and PG.pages) then return end
  for pg, first in ipairs(PG.pages) do if first <= PG.ll_at then PG.page = pg end end
  load_pics()
end
function P.back()
  if screen ~= 'page' then return false end
  HL.cancel()
  drop_all()                                         -- the left page's read and pictures go
  if #LX.stack > 0 then
    if P.leaving then P.leaving(PG) end
    PG = table.remove(LX.stack)
    status = nil
    if PG.reading or (not PG.article and not PG.article_err) then read_page(PG)
    elseif PG.lines and PG.pages and PG.lay == P.lay_key() then load_pics()   -- kept: shown at once
    else build_page() end
    return true
  end
  local to = PG and (PG.root or PG.from) or 'home'
  screen, status = (to ~= 'page' and to) or 'home', nil
  if screen == 'results' and not RS then screen = 'home' end
  return true
end
function P.back_key()
  if LX.box.is_open() then LX.box.key('back'); return true end
  if screen ~= 'page' then return false end
  if HL.editing() then HL.note_back(); return true end
  if HL.box() then HL.box_back(); return true end
  if HL.going() then HL.finish(); return true end
  if FULL.is_open() then if not FULL.view:key('back') then FULL.close() end; return true end
  return false
end
function P.pointer_first(ev)
  if LX.box.is_open() then
    -- the box opened by a long press: lifting that finger is not a tap on the button under it
    if ev.phase == 'up' and suppress_up then suppress_up, long_done = false, false; return true end
    local act = ev.phase == 'up' and LX.box.tap(ev.x or 0, ev.y or 0) or nil
    if act == 'open' or act == 'links' then
      local l = LX.box.link(); LX.box.close()
      P.open_page(l.u, P.link_title(l), 'page', act == 'links' and 'links' or nil)
    end
    return true
  end
  return screen == 'page' and not FULL.is_open() and not kit.modal() and HLX.pointer(ev)
end
function P.long(x, y)
  if screen ~= 'page' then return false end
  return FULL.is_open() or FULL.open(x, y)
end
function P.pointer_up(ev)
  if screen == 'page' and FULL.is_open() then FULL.view:pointer(ev); return true end
  return false
end
function P.page(delta)
  if screen ~= 'page' then return false end
  doc_page(delta)
  return true
end
function P.key(k)
  if LX.box.is_open() then return true end
  if screen ~= 'page' then return false end
  if HL.editing() or HL.box() then return true end
  if HL.going() then HL.finish() end
  if FULL.is_open() then FULL.view:key(k); return true end
  return false
end
function P.draw_full(gg)
  if screen == 'page' and FULL.is_open() then
    FULL.view:draw(gg, W, H, { small = kit.font('small'), medium = kit.font('medium') })
    return true
  end
  return false
end
function P.draw(gg) if screen == 'page' and PG and PG.lines then draw_doc(gg, PG) end end
function P.overlay(gg)
  if screen == 'page' then HLX.overlay(gg) end
  if LX.box.is_open() then LX.box.draw(gg) end
end
function P.tap(x, y, long)
  if screen ~= 'page' or not PG or not PG.lines then return end
  if y >= doc_bottom() then return end
  local link = LX.box.hit(HLX.rows(), x, y)
  if link then LX.box.open(link); return end
  local yy, ln = DOC.TOP, nil
  local first, last = page_range(PG)
  for k = first, last do
    local l = PG.lines[k]
    if y >= yy and y < yy + l.h then ln = l end
    yy = yy + l.h
  end
  -- a link row opens its box only from its text (the rest of the row turns the page as elsewhere)
  local on_text = ln and ln.ll and x >= ln.x - 8 and x <= ln.x + kit.width(kit.font(ln.f), ln.s) + 12
  if on_text then
    LX.box.open({ t = P.link_title(ln.ll), u = ln.ll.u })   -- the link box: Open / Links / QR code / Close
  elseif ln and ln.img and cfg.images == 'tap' and not pics[ln.img.src] and not (PG.want or {})[ln.img.src] then
    PG.want = PG.want or {}
    PG.want[ln.img.src] = true
    load_pics()
  else
    doc_page(x < W // 3 and -1 or 1)
  end
end
function P.relayout()
  if FULL.is_open() then FULL.close() end
  if PG and PG.pages then
    local share = (PG.page - 1) / math.max(1, #PG.pages)
    build_page()
    PG.page = math.min(#PG.pages, math.floor(share * #PG.pages + 0.5) + 1)
  end
end
function P.after_input() if screen ~= 'page' then release_pics() end end
function P.on_leave() release_pics() end

------------------------------------------------------------------ lists, saved pages, the page Menu, AI
-- (in a block of its own: the main chunk stays far from Lua's 200 locals)
do
  local A = require('ai')
  for k, v in pairs(A.DEFAULTS) do if cfg[k] == nil then cfg[k] = v end end
  P.after_load_cfg = function() A.normalize(cfg) end
  P.cfg_lines = function() return A.cfg_lines(cfg) end
  local LS = nil                 -- the list screen: { kind = bookmarks | history | searches | saved, items, top }
  local LIST = { TOP = 64, ROW = 66, NAMES = { bookmarks = 'Bookmarks', history = 'History', searches = 'Past searches', saved = 'Saved pages' } }
  local SAVED_MAX = 50           -- pages kept to read offline (512 private files in all)
  local FILES = { bookmarks = 'bookmarks.txt', history = 'history.txt', searches = 'searches.txt', saved = 'pages.txt' }

  local function list_rows() return math.max(1, (K.BTN_Y - 8 - LIST.TOP) // LIST.ROW) end
  local function read_list(kind) return St.parse_list(kit.read(FILES[kind])) end
  local function write_list(kind, items) kit.write(FILES[kind], St.list_text(items)) end
  local function in_list(kind, url)
    for _k, it in ipairs(read_list(kind)) do if it.url == url then return it end end
    return nil
  end
  local function drop_from(kind, url, title)
    local keep = {}
    for _k, it in ipairs(read_list(kind)) do
      if not (it.url == url and (title == nil or it.title == title)) then keep[#keep + 1] = it end
    end
    write_list(kind, keep)
  end
  local function saved_file(url) return 'p' .. LX.mod.hash(url) .. '.txt' end

  local function open_list(kind)
    drop_all()
    LS = { kind = kind, items = read_list(kind), top = 1 }
    screen, status = 'list', nil
  end

  -- a page kept to read without the network: the Worker's answer as JSON, its index in pages.txt
  local function save_offline()
    if not (PG and PG.article) then status = 'Nothing to keep yet: the page has no text.'; return end
    local imgs = {}
    for _n, im in pairs(PG.images or {}) do imgs[#imgs + 1] = { n = im.n, w = im.w, h = im.h, src = im.src } end
    local ok, s = pcall(function()
      return ctx.json:encode({ title = PG.row.title, url = PG.row.url, text = PG.article, links = PG.links or {}, images = imgs,
                              linklist = PG.linklist or {} })
    end)
    if not ok or type(s) ~= 'string' then status = 'Could not keep the page.'; return end
    kit.write(saved_file(PG.row.url), s)
    local items = St.push(read_list('saved'), { url = PG.row.url, title = PG.row.title, day = today(), extra = tostring(PG.page or 1) }, SAVED_MAX + 1)
    while #items > SAVED_MAX do remove_file(saved_file(items[#items].url)); items[#items] = nil end
    write_list('saved', items)
    PG.saved = true
    status = 'Kept to read offline'
  end
  local function forget_offline(url)
    drop_from('saved', url)
    remove_file(saved_file(url))
  end
  local function open_offline(it)
    local ok, d = pcall(function() return ctx.json:decode(kit.read(saved_file(it.url)) or '') end)
    if not ok or type(d) ~= 'table' or type(d.text) ~= 'string' then status = 'That copy is gone.'; forget_offline(it.url); LS.items = read_list('saved'); return end
    drop_all()
    LX.stack = {}
    PG = { row = { url = it.url, title = it.title }, from = 'list', page = tonumber(it.extra) or 1, article = d.text,
           links = type(d.links) == 'table' and #d.links > 0 and d.links or nil, images = {}, saved = true, offline = true,
           linklist = P.link_list(d.linklist) }
    for _k, im in ipairs(type(d.images) == 'table' and d.images or {}) do   -- pictures load on tap when online
      local n, w, h = tonumber(im.n), tonumber(im.w), tonumber(im.h)
      if n and w and h and type(im.src) == 'string' then PG.images[n] = { n = n, w = w, h = h, src = im.src } end
    end
    screen, status = 'page', nil
    build_page()
  end
  -- the page reached in a kept copy, written when it is left
  local function keep_progress(page)
    page = page or PG
    if not (page and page.saved) then return end
    local items = read_list('saved')
    for _k, it in ipairs(items) do if it.url == page.row.url then it.extra = tostring(page.page or 1) end end
    write_list('saved', items)
  end
  P.leaving = keep_progress                        -- a kept page left for one of its links
  local base_leave = P.on_leave
  P.on_leave = function()                          -- leaving the app on a kept page (or on a link from it)
    if screen == 'page' then
      keep_progress(PG)
      for _k, pg in ipairs(LX.stack) do keep_progress(pg) end
    end
    base_leave()
  end

  local function page_menu()
    local url, title = PG.row.url, PG.row.title
    local marked = in_list('bookmarks', url) ~= nil
    local kept = in_list('saved', url) ~= nil
    local rows = {
      { { marked and 'Remove bookmark' or 'Bookmark', function()
          kit.close()
          if marked then drop_from('bookmarks', url); status = 'Bookmark removed' else add_bookmark(url, title) end
        end } },
      { { kept and 'Delete saved copy' or 'Save offline', function()
          kit.close()
          if kept then forget_offline(url); PG.saved = false; status = 'Saved copy deleted' else save_offline() end
        end } },
      { { 'QR code', function() kit.close(); PG.page = #PG.pages end } },     -- the address's code ends the page
    }
    -- the page's links: the list on this page (home and list pages), else a new page of them
    -- (linklist=always; for a saved page the network is used only now, as for a picture)
    rows[#rows + 1] = { { 'Links on this page', function()
      kit.close()
      if PG.linklist and PG.ll_at then P.to_links() else P.open_page(url, title, 'page', 'links') end
    end } }
    if A.ready(cfg) then rows[#rows + 1] = { { 'Ask AI', function() kit.close(); P.ai_open() end } } end
    rows[#rows + 1] = { { 'Cancel', function() kit.close() end } }
    kit.show({ title = kit.short(title, 40), rows = rows, cancel = function() kit.close() end })
  end
  P.page_buttons = function() return { 'Back', 'Prev', 'Next', 'Menu' } end
  P.page_button = function(b) if b == 'Menu' then page_menu() end end

  local function draw_list(gg)
    gg:text(16, 12, LIST.NAMES[LS.kind], { font = kit.font('large') })
    if #LS.items == 0 then
      local why = { bookmarks = 'No bookmarks yet: a page\'s Menu, or a long press on a result.', history = 'No pages opened yet.',
                    searches = 'No searches yet.', saved = 'No pages kept yet: a page\'s Menu, Save offline.' }
      for k, l in ipairs(wrap(why[LS.kind], 'medium', W - 32)) do gg:text(16, 80 + (k - 1) * 30, l, { font = kit.font('medium') }) end
      return
    end
    for k = 0, list_rows() - 1 do
      local it = LS.items[LS.top + k]
      if not it then break end
      local y = LIST.TOP + k * LIST.ROW
      local sub
      if LS.kind == 'searches' then
        local E = Eng.get(it.title)
        gg:text(16, y + 6, fit(it.url, 'medium', W - 32), { font = kit.font('medium') })
        sub = (E and E.label or it.title) .. ' · ' .. it.day
      else
        gg:text(16, y + 6, fit(it.title, 'medium', W - 32), { font = kit.font('medium') })
        sub = Eng.U.host(it.url) .. ' · ' .. it.day
      end
      gg:text(16, y + 34, fit(sub, 'small', W - 32), { font = kit.font('small') })
      gg:line(16, y + LIST.ROW - 2, W - 16, y + LIST.ROW - 2)
    end
    local pages = math.max(1, (#LS.items + list_rows() - 1) // list_rows())
    if pages > 1 then gg:text(W - 90, K.BTN_Y - 26, ((LS.top - 1) // list_rows() + 1) .. ' / ' .. pages, { font = kit.font('small') }) end
  end
  local function list_page(delta)
    local n = list_rows()
    if delta > 0 then if LS.top + n <= #LS.items then LS.top = LS.top + n end
    else LS.top = math.max(1, LS.top - n) end
  end
  local function open_search(it)
    for _k, e in ipairs(idx) do
      if e.query == it.url and e.engine == it.title then open_saved(e); return end
    end
    search(it.url, Eng.get(it.title) and it.title or nil)   -- with its own engine; the chosen one stays
  end
  local function list_tap(x, y, long)
    if y < LIST.TOP or y >= LIST.TOP + list_rows() * LIST.ROW then return end
    local it = LS.items[LS.top + (y - LIST.TOP) // LIST.ROW]
    if not it then return end
    local kind = LS.kind
    if long then
      local rows = {}
      if kind == 'history' then rows[#rows + 1] = { { 'Bookmark', function() kit.close(); add_bookmark(it.url, it.title) end } } end
      rows[#rows + 1] = { { 'Delete', function()
        kit.close()
        if kind == 'saved' then forget_offline(it.url)
        else drop_from(kind, it.url, kind == 'searches' and it.title or nil) end
        LS.items = read_list(kind)
        LS.top = math.max(1, math.min(LS.top, #LS.items))
      end }, { 'Cancel', function() kit.close() end } }
      kit.show({ title = kit.short(kind == 'searches' and it.url or it.title, 40), rows = rows, cancel = function() kit.close() end })
      return
    end
    if kind == 'saved' then open_offline(it)
    elseif kind == 'searches' then open_search(it)
    else P.open_page(it.url, it.title, 'list') end
  end

  -- AI (optional; Settings → AI): questions about the page, or a highlighted passage
  local AI = { from = 'page' }
  local chat = { msgs = {}, lines = {}, pages = { 1 }, page = 1 }
  function AI.on() return A.ready(cfg) end
  function AI.dec(s) return ctx.json:decode(s) end
  function AI.J()
    local extra, err = A.extra(cfg.aiextra, AI.dec)
    if err then return nil, err end
    return { encode = function(v) return ctx.json:encode(v) end, extra = extra, null = ctx.json.null }
  end
  function AI.layout(to_last)
    local out, last_at = {}, 1
    for _k, m in ipairs(chat.msgs) do
      if m.role == 'user' then
        last_at = #out + 1
        add_lines(out, '» ' .. (m.label or m.text), 'small', 32)
        out[#out + 1] = { s = '', f = 'small', x = 0, h = 8 }
      else
        add_text(out, A.plain(m.text), nil, nil)
        out[#out + 1] = { s = '', f = 'small', x = 0, h = 14, rule = true }
      end
    end
    if chat.waiting then add_lines(out, chat.waiting, 'small', 16) end
    chat.lines, chat.pages = out, paginate(out)
    if to_last then
      chat.page = 1
      for pg, first in ipairs(chat.pages) do if first <= last_at then chat.page = pg end end
    end
    chat.page = math.max(1, math.min(chat.page, #chat.pages))
  end
  function AI.check()
    if chat.waiting and (not chat.job or chat.job.dropped) then
      chat.waiting, chat.job = nil, nil
      if #chat.msgs > 0 and chat.msgs[#chat.msgs].role == 'user' then table.remove(chat.msgs) end
    end
  end
  function AI.open(passage, mode)
    if not PG then return end
    local only = passage ~= nil and mode == 'passage'
    local cid = PG.row.url .. (passage and ('#' .. (only and 'p' or 'a') .. '#' .. passage) or '')
    if chat.id ~= cid then chat = { id = cid, passage = passage, only = only, msgs = {}, lines = {}, pages = { 1 }, page = 1 } end
    AI.check()
    if screen == 'page' then AI.from = 'page' end
    A.buttons(true)
    status = nil
    if #chat.msgs > 0 then AI.layout(false); screen = 'chat' else screen = 'aimenu' end
  end
  P.ai_on = AI.on
  P.ai_open = AI.open
  function AI.content()
    local r = PG.row
    if chat.only then return { title = r.title, url = r.url, what = 'a passage of a web page', text = chat.passage } end
    return { title = r.title, url = r.url, what = 'a web page', text = ((PG.article or ''):gsub('%[%[url:%d+%]%]', '')) }
  end
  function AI.ask(prompt, label)
    AI.check()
    if chat.waiting then status = 'Still waiting for the answer.'; return end
    local J, jerr = AI.J()
    if not J then status = jerr; return end
    local web = chat.web and A.web_ok(cfg)
    J.web = web and not A.web_first(cfg)
    local page, c = PG, chat
    local about = c.passage and #c.msgs == 0
    c.msgs[#c.msgs + 1] = { role = 'user', label = (about and 'About the passage: ' or '') .. (label or prompt) .. (web and ' (web search)' or ''),
      text = about and ('About this passage: "' .. c.passage .. '"\n\n' .. prompt) or prompt }
    screen = 'chat'
    local function fail(why)
      c.waiting, c.job = nil, nil
      if #c.msgs > 0 and c.msgs[#c.msgs].role == 'user' then table.remove(c.msgs) end
      status = 'AI: ' .. kit.short(tostring(why or 'no answer'), 70)
      if c ~= chat then return end
      if #c.msgs == 0 and screen == 'chat' then screen = 'aimenu' end
      AI.layout(false)
    end
    local function ask_now()
      if PG ~= page or c ~= chat then return end
      local opts, rerr = A.request(cfg, AI.content(), c.msgs, J)
      if not opts then fail(rerr); return end
      local name = A.prov(cfg).name
      c.waiting = 'Asking ' .. name .. (J.web and ', searching the web...' or '...')
      AI.layout(true)
      c.job = send(opts, 'Asking ' .. name .. '...', function(resp)
        c.job = nil
        local text, why = A.answer(cfg, resp, AI.dec)
        if not text then fail(why); return end
        c.waiting = nil
        c.msgs[#c.msgs + 1] = { role = 'assistant', text = text }
        status = nil
        if c == chat then AI.layout(true) end
      end, 60000)
    end
    if not (web and A.web_first(cfg)) then ask_now(); return end
    -- DeepSeek: the model writes the search query, the app searches, the results go with the question
    local art = AI.content()
    local function run(query)
      if PG ~= page or c ~= chat then return end
      local opts, serr = A.search_request(cfg, query, J.encode, prompt)
      if not opts then fail(serr); return end
      c.waiting = 'Searching the web...'
      AI.layout(true)
      c.job = send(opts, 'Searching the web...', function(resp)
        c.job = nil
        local found, why = A.search_text(resp, AI.dec)
        if not found then fail(why); return end
        c.msgs[#c.msgs].text = prompt .. '\n\n' .. found
        ask_now()
      end, 60000)
    end
    local qopts = A.query_request(cfg, art, c.msgs, J)
    if not qopts then run(A.query_text(cfg, nil, AI.dec, art, prompt)); return end
    c.waiting = 'Choosing what to search...'
    AI.layout(true)
    c.job = send(qopts, 'Choosing what to search...', function(resp)
      c.job = nil
      run(A.query_text(cfg, resp, AI.dec, art, prompt))
    end, 60000)
  end
  function AI.ask_own()
    local web = chat.web and A.web_ok(cfg)
    local kh = 0
    pcall(function() kh = tonumber(ctx.input.keyboard_h) or 0 end)
    local y = 96
    AI.asking = { title = (#chat.msgs > 0 and 'Ask more' or 'Your question') .. (web and ' (with a web search)' or ''),
                  back = screen, rect = { x = 16, y = y, w = W - 32, h = math.max(48, H - kh - y - 12) } }
    screen = 'aiask'
    local r = AI.asking.rect
    local ok, ed, err = pcall(function()
      return ctx.input:edit({ rect = { x = r.x + 4, y = r.y + 4, w = r.w - 8, h = r.h - 8 }, text = '', multiline = true,
        max_chars = 512, enter = 'done', placeholder = 'Type your question',
        on_end = function(_, v, how)
          local back_to = AI.asking and AI.asking.back or 'aimenu'
          AI.asking = nil
          screen = back_to
          if how == 'enter' and type(v) == 'string' and trim(v) ~= '' then
            local okq, e = pcall(AI.ask, trim(v))
            if not okq then ERR = tostring(e) end
          end
          kit.refresh()
        end })
    end)
    if not ok or not ed then
      screen = AI.asking.back
      AI.asking = nil
      status = 'The keyboard could not be opened (' .. tostring(ok and err or ed) .. ')'
      return
    end
    AI.asking.ed = ed
  end
  function AI.ask_close()
    local a = AI.asking
    AI.asking = nil
    if a then
      if a.ed then pcall(function() a.ed:close() end) end
      screen = a.back
    end
  end
  function AI.items() return A.items(cfg, #chat.msgs > 0, nil, false, chat.web) end
  function AI.menu_cells()
    local items, out = AI.items(), {}
    local n = W > H and 3 or 2
    local rh = W > H and 46 or 58
    local y, col, prev = W > H and 52 or 84, 0, nil
    local cw = (W - 32 - (n - 1) * 12) // n
    for _k, it in ipairs(items) do
      if it[2] == 'web' then
        if col > 0 then col, y = 0, y + rh end
        out[#out + 1] = { x = 16, y = y, w = W - 32, h = rh - 10, item = it }; y = y + rh
      else
        local group = it[2] == 'ask' and 'ask' or 'tail'
        if prev and group ~= prev and col > 0 then col, y = 0, y + rh end
        out[#out + 1] = { x = 16 + col * (cw + 12), y = y, w = cw, h = rh - 10, item = it }
        col = col + 1
        if col == n then col, y = 0, y + rh end
        prev = group
      end
    end
    return out
  end
  function AI.btn_rect(i)
    local n = W > H and 3 or 1
    local cw = (W - 32 - (n - 1) * 16) // n
    return 16 + ((i - 1) % n) * (cw + 16), 70 + ((i - 1) // n) * 70, cw, 60
  end
  function AI.edit_button(i)
    local list = {}
    for k, b in ipairs(A.buttons()) do list[k] = b end
    local cur = list[i]
    ctx.input:text({ title = cur and 'Label | question (empty: delete)' or 'New button: Label | question',
                     text = cur and (cur.label .. ' | ' .. cur.q) or '', max_bytes = 256 }, function(c, v)
      if type(v) == 'string' then
        local b = A.parse_button(v)
        if cur and not b then table.remove(list, i)
        elseif b and cur then list[i] = b
        elseif b and #list < A.BUTTONS_MAX then list[#list + 1] = b end
        if (b or cur) and not A.save_buttons(list) then status = 'could not write ' .. A.BUTTONS_FILE end
      end
      kit.refresh()
    end)
  end
  function AI.test()
    local J, jerr = AI.J()
    if not J then status = jerr; return end
    local opts, err = A.request(cfg, A.TEST_ART, A.TEST_MSGS, J)
    if not opts then status = 'AI: ' .. tostring(err); return end
    send(opts, 'Testing ' .. A.prov(cfg).name .. '...', function(resp)
      local text, why = A.answer(cfg, resp, AI.dec)
      status = text and ('Works: "' .. kit.short(text, 30) .. '"') or ('AI: ' .. kit.short(tostring(why or 'no answer'), 70))
    end, 60000)
  end
  -- ai.txt in the app's folder (USB): taken in, then deleted
  function AI.import()
    local ok, s = pcall(function()
      if not (ctx.files and ctx.files:exists('ai.txt')) then return nil end
      return ctx.files:read('ai.txt', 0, 4096)
    end)
    if not (ok and A.take(cfg, s)) then return false end
    save_cfg()
    pcall(function() ctx.files:remove('ai.txt') end)
    status = 'AI settings taken from ai.txt (file deleted)'
    return true
  end
  function AI.edit(i)
    local k = A.SET[i] and A.SET[i][1]
    if not k then return end
    if k == 'aion' then local m = A.toggle(cfg); save_cfg(); status = m; return end
    if k == 'aiprov' then screen = 'aiprov'; return end
    if k == 'aitest' then AI.test(); return end
    if k == 'aibtn' then A.buttons(true); screen = 'aibtns'; return end
    local title, start = A.field(cfg, k)
    ctx.input:text({ title = title, text = start, max_bytes = 256 }, function(c, v)
      if type(v) == 'string' then
        local stored, why = A.store(cfg, k, v, AI.dec)
        if stored then save_cfg() else status = why end
      end
      kit.refresh()
    end)
  end
  function AI.choose(id)
    local need = A.choose(cfg, id)
    save_cfg()
    screen = 'aiset'
    if need then for i, s in ipairs(A.SET) do if s[1] == 'aiurl' then AI.edit(i) end end end
  end
  function AI.rect(i)
    local r = grid_rows(A.SET, A.HALF)[i]
    return r[1], 64 + r[2] * 80, r[3], 80
  end
  function AI.prov_rect(i)
    local n = cols()
    local cw = (W - 32 - (n - 1) * 16) // n
    return 16 + ((i - 1) % n) * (cw + 16), 64 + ((i - 1) // n) * 66, cw, 56
  end
  function AI.draw_menu(gg)
    gg:text(16, 12, 'Ask ' .. A.prov(cfg).name, { font = kit.font('large') })
    local sub = chat.passage and ('About: "' .. chat.passage .. '"' .. (chat.only and '  (passage only)' or '')) or (PG and PG.row.title or '')
    if W <= H then gg:text(16, 50, fit(sub, 'small', W - 32), { font = kit.font('small') }) end
    for _k, cl in ipairs(AI.menu_cells()) do
      kit.button(gg, cl.x, cl.y, cl.w, cl.h, cl.item[1], { font = 'medium', line_width = (cl.item[2] == 'web' and chat.web) and 3 or 1 })
    end
  end
  function AI.draw_ask(gg)
    local a = AI.asking
    if not a then return end
    gg:text(16, 12, fit(a.title, 'large', W - 32), { font = kit.font('large') })
    local sub = chat.passage and ('About: "' .. chat.passage .. '"') or (PG and PG.row.title or '')
    gg:text(16, 52, fit(sub, 'small', W - 32), { font = kit.font('small') })
    gg:rect(a.rect.x, a.rect.y, a.rect.w, a.rect.h)
  end
  function AI.draw_set(gg)
    gg:text(16, 12, 'AI (optional)', { font = kit.font('large') })
    draw_cells(gg, A.SET, AI.rect, function(s) return A.value(cfg, s[1]) end)
    NOTE.cur = nil
    if cols() > 1 then return end
    local _, rows = grid_rows(A.SET, A.HALF)
    local y = 64 + rows * 80 + 8
    draw_note(gg, y, 'AI', 'Off: no AI anywhere. On: Ask AI in a page\'s Menu, and on a highlight.\nA long key is easier over USB: '
      .. 'put ai.txt in ' .. kit.files_dir('AppFiles/web') .. '/ with lines service=deepseek, key=..., model=...; '
      .. 'the app takes it in and deletes the file.')
  end
  function AI.draw_prov(gg)
    gg:text(16, 12, 'Service', { font = kit.font('large') })
    local cur = A.prov(cfg).id
    for i, Pv in ipairs(A.PROVIDERS) do
      local x, y, w, h = AI.prov_rect(i)
      kit.button(gg, x, y, w, h, Pv.label, { font = 'medium', line_width = Pv.id == cur and 5 or 1 })
    end
  end
  function AI.draw_btns(gg)
    gg:text(16, 12, 'My buttons', { font = kit.font('large') })
    local list = A.buttons()
    local n = #list + (#list < A.BUTTONS_MAX and 1 or 0)
    for i = 1, n do
      local x, y, w, h = AI.btn_rect(i)
      gg:rect(x, y, w, h)
      local b = list[i]
      if b then
        gg:text(x + 12, y + 6, fit(b.label, 'medium', w - 24), { font = kit.font('medium') })
        gg:text(x + 12, y + 34, fit(b.q, 'small', w - 24), { font = kit.font('small') })
      else
        gg:text(x + 12, y + 18, 'Add a button', { font = kit.font('medium') })
      end
    end
  end
  local function in_rect(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end
  local function ai_tap(x, y)
    if screen == 'chat' then if y < doc_bottom() then chat.page = math.max(1, math.min(#chat.pages, chat.page + (x < W // 3 and -1 or 1))) end
    elseif screen == 'aimenu' then
      for _k, cell in ipairs(AI.menu_cells()) do
        if in_rect(x, y, cell.x, cell.y, cell.w, cell.h) then
          local it = cell.item
          if it[2] == 'ask' then AI.ask(it[3], it[1])
          elseif it[2] == 'own' then AI.ask_own()
          elseif it[2] == 'web' then chat.web = not chat.web; status = chat.web and 'Web search on for the next questions' or 'Web search off'
          elseif it[2] == 'new' then
            AI.check()
            if chat.waiting then status = 'Still waiting for the answer.' else chat.msgs = {}; AI.layout(false) end
          end
          return
        end
      end
    elseif screen == 'aiset' then
      if note_tap(x, y) then return end
      for k = 1, #A.SET do local sx, sy, sw, sh = AI.rect(k); if in_rect(x, y, sx, sy, sw, sh) then AI.edit(k); return end end
    elseif screen == 'aibtns' then
      local list = A.buttons()
      for i = 1, #list + (#list < A.BUTTONS_MAX and 1 or 0) do
        local bx, by, bw, bh = AI.btn_rect(i)
        if in_rect(x, y, bx, by, bw, bh) then AI.edit_button(i); return end
      end
    elseif screen == 'aiprov' then
      for i, Pv in ipairs(A.PROVIDERS) do
        local px, py, pw, ph = AI.prov_rect(i)
        if in_rect(x, y, px, py, pw, ph) then AI.choose(Pv.id); return end
      end
    end
  end
  local AI_SCREENS = { aimenu = true, aiask = true, chat = true, aiset = true, aiprov = true, aibtns = true }

  -- Settings: the AI cell
  P.settings_extra = function(t) t[#t + 1] = { 'ai', 'AI' } end
  P.setting_value = function(k, v)
    if k == 'ai' then return AI.on() and A.prov(cfg).name or (cfg.aion and 'not set up yet' or 'off') end
    return v
  end
  P.setting_tap = function(k)
    if k == 'ai' then AI.import(); screen = 'aiset'; return true end
    return false
  end

  -- the hooks, around the page viewer's
  local base = { buttons = P.buttons, button = P.button, back = P.back, back_key = P.back_key, tap = P.tap, draw = P.draw, page = P.page }
  P.buttons = function()
    if screen == 'list' then
      if LS.kind == 'history' then return { 'Back', 'Prev', 'Next', 'Searches' } end
      if LS.kind == 'searches' then return { 'Back', 'Prev', 'Next', 'Pages' } end
      return { 'Back', 'Prev', 'Next' }
    end
    if screen == 'chat' then return A.chat_bar(cfg) end
    if screen == 'aiask' then return {} end
    if AI_SCREENS[screen] then return { 'Back' } end
    return base.buttons()
  end
  P.button = function(b)
    if b == 'Bookmarks' then open_list('bookmarks')
    elseif b == 'History' then open_list('history')
    elseif b == 'Saved' then open_list('saved')
    elseif b == 'Searches' then open_list('searches')
    elseif b == 'Pages' then open_list('history')
    elseif b == 'Prev' and screen == 'list' then list_page(-1)
    elseif b == 'Next' and screen == 'list' then list_page(1)
    elseif (b == 'Prev' or b == 'Next') and screen == 'chat' then chat.page = math.max(1, math.min(#chat.pages, chat.page + (b == 'Prev' and -1 or 1)))
    elseif b == 'AI' then AI.open()
    elseif b == 'Ask' then AI.ask_own()
    elseif b == 'More' then screen = 'aimenu'
    else base.button(b) end
  end
  P.back = function()
    if screen == 'aiask' then AI.ask_close(); return true end
    if screen == 'chat' then screen = AI.from; return true end
    if screen == 'aimenu' then screen = #chat.msgs > 0 and 'chat' or AI.from; return true end
    if screen == 'aiset' then screen = 'settings'; return true end
    if screen == 'aiprov' or screen == 'aibtns' then screen = 'aiset'; return true end
    if screen == 'list' then screen, LS = 'home', nil; return true end
    if screen == 'results' and not PV and RS and RS.from == 'list' and LS then   -- opened from History
      drop_all(); screen, status = 'list', nil
      LS.items = read_list(LS.kind)
      return true
    end
    if screen == 'page' and PG and PG.saved and #LX.stack == 0 then keep_progress() end
    local from_list = screen == 'page' and #LX.stack == 0 and PG and (PG.root or PG.from) == 'list' and LS
    local r = base.back()
    if from_list then LS.items = read_list(LS.kind); screen = 'list' end
    return r
  end
  P.tap = function(x, y, long)
    if screen == 'list' then list_tap(x, y, long)
    elseif AI_SCREENS[screen] then ai_tap(x, y)
    else base.tap(x, y, long) end
  end
  P.draw = function(gg)
    if screen == 'list' then draw_list(gg)
    elseif screen == 'chat' then if chat.lines then draw_doc(gg, chat) end
    elseif screen == 'aimenu' then AI.draw_menu(gg)
    elseif screen == 'aiask' then AI.draw_ask(gg)
    elseif screen == 'aiset' then AI.draw_set(gg)
    elseif screen == 'aiprov' then AI.draw_prov(gg)
    elseif screen == 'aibtns' then AI.draw_btns(gg)
    else base.draw(gg) end
  end
  P.page = function(delta)
    if screen == 'list' then list_page(delta); return true end
    if screen == 'chat' then chat.page = math.max(1, math.min(#chat.pages, chat.page + delta)); return true end
    return base.page(delta)
  end
  P.on_load = function() AI.import() end

  -- Coming back where it was left: the lock screen, the Home key or power-off end the session, and
  -- the host opens the app again as a new one (contract section 15, "Power key"). on_leave keeps a
  -- snapshot in resume.txt: the screen, the results with their position, the list they or the
  -- page came from, and the page with the text its layout is built from, its page and the pages
  -- Back walks through (the oldest go first when it would be too big). on_load puts it back
  -- without asking the network (a page left while it was still coming is asked again). Screens
  -- over those (Settings, the engine page, Text size, the AI, a preview or a link's box) come back
  -- as the one below them. Left more than an hour ago: Home, as before. Without a valid clock on
  -- either side the time away is unknown, and it comes back.
  P.RESUME, P.RESUME_SEC, P.RESUME_MAX = 'resume.txt', 3600, 160000
  function P.epoch()
    local ok, t = pcall(function() return ctx.clock:now() end)
    if ok and type(t) == 'table' and t.valid ~= false then return tonumber(t.epoch_sec) end
    return nil
  end
  -- the screen it comes back on: home | results | list | page
  function P.base_screen()
    local s = screen
    if s == 'engine' then s = eng_from end
    if s == 'aiset' or s == 'aiprov' or s == 'aibtns' then s = 'home'
    elseif AI_SCREENS[s] then s = 'page' end
    if (s == 'results' and RS) or (s == 'list' and LS) or (s == 'page' and PG) then return s end
    return 'home'
  end
  -- a page as kept: what its layout is built from (the layout is made again)
  function P.page_data(pg)
    local imgs = {}
    for _n, im in pairs(pg.images or {}) do imgs[#imgs + 1] = { n = im.n, w = im.w, h = im.h, src = im.src } end
    return { url = pg.row.url, title = pg.row.title, from = pg.from, root = pg.root, page = pg.page or 1,
             pages = pg.pages and #pg.pages or nil, links_only = pg.links_only or nil, article = pg.article, err = pg.article_err,
             images = imgs, links = pg.links, linklist = pg.linklist, saved = pg.saved or nil, offline = pg.offline or nil }
  end
  function P.page_size(pg)
    local n = #(pg.article or '') + 300
    for _k, l in ipairs(pg.links or {}) do
      if type(l) == 'table' then n = n + 24 + #tostring(l.u or '') + (type(l.t) == 'string' and #l.t or 0) end
    end
    for _k, l in ipairs(pg.linklist or {}) do n = n + 24 + #l.u + #l.t end
    return n
  end
  function P.snapshot()
    local s = P.base_screen()
    local d = { v = 1, t = P.epoch(), screen = s }
    local root = s == 'page' and (PG.root or PG.from) or nil
    local with_rs = RS ~= nil and (s == 'results' or root == 'results')
    if with_rs then
      d.rs = { query = RS.query, engine = RS.engine, day = RS.day, page = RS.page or 0, has_more = RS.has_more and true or false,
               items = RS.items or {}, top = RS.top or 1, file = RS.file, from = RS.from }
    end
    if LS and (s == 'list' or root == 'list' or (with_rs and RS.from == 'list')) then d.ls = { kind = LS.kind, top = LS.top } end
    if s == 'page' then
      d.pg, d.stack = P.page_data(PG), {}
      local size = P.page_size(PG)
      for i = #LX.stack, 1, -1 do                    -- the newest first, while they fit
        size = size + P.page_size(LX.stack[i])
        if size > P.RESUME_MAX then break end
        table.insert(d.stack, 1, P.page_data(LX.stack[i]))
      end
    end
    if s == 'page' then d.ai = P.ai_snap() end
    local function enc() local ok, j = pcall(function() return ctx.json:encode(d) end); return ok and type(j) == 'string' and j or nil end
    local j = enc()
    while not j and d.stack and #d.stack > 0 do table.remove(d.stack, 1); j = enc() end
    if not j and d.ai then d.ai = nil; j = enc() end                                   -- then without the AI conversation
    if not j and d.rs and d.rs.file then d.rs.items = nil; j = enc() end                  -- the kept list file has them
    if not j and d.pg then d.pg.article, d.pg.links, d.pg.linklist, d.pg.images = nil, nil, nil, {}; j = enc() end   -- asked again
    if j then kit.write(P.RESUME, j) else remove_file(P.RESUME) end
  end
  -- the AI screen it was left on, with its conversation: a question still waiting for its answer is
  -- left out (ask it again), one being typed comes back as the screen it was typed from
  function P.ai_snap()
    if screen ~= 'chat' and screen ~= 'aimenu' and screen ~= 'aiask' then return nil end
    local back = screen == 'aiask' and (AI.asking and AI.asking.back or 'aimenu') or screen
    local msgs = {}
    for i, m in ipairs(chat.msgs) do msgs[i] = { role = m.role, label = m.label, text = m.text } end
    if chat.waiting and #msgs > 0 and msgs[#msgs].role == 'user' then msgs[#msgs] = nil end
    return { screen = back == 'chat' and 'chat' or 'aimenu', id = chat.id, passage = chat.passage, only = chat.only or nil,
             msgs = msgs, page = chat.page, pages = #chat.pages, web = chat.web or nil }
  end
  -- put it back over the page just restored (the same page only)
  function P.ai_back(a)
    if type(a) ~= 'table' or not AI.on() or not PG or screen ~= 'page' then return end
    local u = PG.row.url
    if type(a.id) ~= 'string' or a.id:sub(1, #u) ~= u then return end
    local msgs = {}
    for _k, m in ipairs(type(a.msgs) == 'table' and a.msgs or {}) do
      if type(m) == 'table' and (m.role == 'user' or m.role == 'assistant') and type(m.text) == 'string' then
        msgs[#msgs + 1] = { role = m.role, label = type(m.label) == 'string' and m.label or nil, text = m.text }
      end
    end
    chat = { id = a.id, passage = type(a.passage) == 'string' and a.passage or nil, only = a.only == true, msgs = msgs,
             lines = {}, pages = { 1 }, page = 1, web = a.web == true or nil }
    AI.from = 'page'
    A.buttons(true)
    if a.screen == 'chat' and #msgs > 0 then
      AI.layout(false)
      local p, n, now = math.floor(tonumber(a.page) or 1), math.floor(tonumber(a.pages) or 1), #chat.pages
      if n ~= now then p = math.floor((p - 1) / math.max(1, n) * now + 0.5) + 1 end   -- laid out at another size
      chat.page = math.max(1, math.min(now, p))
      screen = 'chat'
    else
      screen = 'aimenu'
    end
  end
  -- where Back goes from a restored page: what was restored, else Home
  function P.place(v)
    if (v == 'results' and RS) or (v == 'list' and LS) or v == 'page' then return v end
    return 'home'
  end
  function P.page_from(e)
    if type(e) ~= 'table' or type(e.url) ~= 'string' then return nil end
    local pg = { row = { url = e.url, title = (type(e.title) == 'string' and e.title ~= '') and e.title or e.url },
                 from = P.place(e.from), root = e.root ~= nil and P.place(e.root) or nil, page = math.max(1, math.floor(tonumber(e.page) or 1)),
                 links_only = e.links_only == true or nil, article = type(e.article) == 'string' and e.article or nil,
                 article_err = type(e.err) == 'string' and e.err or nil, images = {}, linklist = P.link_list(e.linklist),
                 links = (type(e.links) == 'table' and #e.links > 0) and e.links or nil, saved = e.saved == true or nil,
                 offline = e.offline == true or nil, was = tonumber(e.pages) }
    for _k, im in ipairs(type(e.images) == 'table' and e.images or {}) do
      local n, w, h = type(im) == 'table' and tonumber(im.n), type(im) == 'table' and tonumber(im.w), type(im) == 'table' and tonumber(im.h)
      if n and w and h and type(im.src) == 'string' then pg.images[n] = { n = n, w = w, h = h, src = im.src } end
    end
    return pg
  end
  function P.result_item(it)
    if type(it) ~= 'table' or type(it.url) ~= 'string' then return nil end
    local function s(v) return type(v) == 'string' and v or '' end
    return { title = s(it.title) ~= '' and it.title or it.url, url = it.url, site = s(it.site), snippet = s(it.snippet), detail = s(it.detail), date = s(it.date) }
  end
  function P.restore(d)
    pcall(function() ctx.budget:extend() end)
    sync_screen()
    if type(d.ls) == 'table' and FILES[d.ls.kind] then
      LS = { kind = d.ls.kind, items = read_list(d.ls.kind), top = 1 }
      LS.top = math.max(1, math.min(math.floor(tonumber(d.ls.top) or 1), #LS.items))
    end
    local r = d.rs
    if type(r) == 'table' and type(r.query) == 'string' then
      local items, src = {}, r.items
      if type(src) ~= 'table' and type(r.file) == 'string' then src = (St.parse_result(kit.read(r.file)) or {}).items end
      for _k, it in ipairs(type(src) == 'table' and src or {}) do items[#items + 1] = P.result_item(it) end
      RS = { query = r.query, engine = tostring(r.engine or ''), day = type(r.day) == 'string' and r.day or '', page = tonumber(r.page) or 0,
             has_more = r.has_more == true, items = items, top = math.floor(tonumber(r.top) or 1),
             file = type(r.file) == 'string' and r.file or nil, from = (r.from == 'list' and LS) and 'list' or 'home' }
      if RS.top < 1 or RS.top > #items then RS.top = 1 end
    end
    local pg = d.screen == 'page' and P.page_from(d.pg) or nil
    if pg then
      LX.stack = {}
      for _k, e in ipairs(type(d.stack) == 'table' and d.stack or {}) do LX.stack[#LX.stack + 1] = P.page_from(e) end
      PG, screen = pg, 'page'
      if not (pg.article or pg.article_err) then read_page(pg); return end   -- left while it was coming
      build_page()
      local n = #PG.pages
      if pg.was and pg.was ~= n then PG.page = math.floor((PG.page - 1) / math.max(1, pg.was) * n + 0.5) + 1 end   -- laid out at another size
      PG.page = math.max(1, math.min(n, PG.page))
      load_pics()
      P.ai_back(d.ai)
    elseif d.screen == 'results' and RS then screen = 'results'
    elseif d.screen == 'list' and LS then screen = 'list' end
  end
  function P.resume()
    local ok, d = pcall(function() return ctx.json:decode(kit.read(P.RESUME) or '') end)
    if not ok or type(d) ~= 'table' or d.v ~= 1 or type(d.screen) ~= 'string' then return end
    local now, t = P.epoch(), tonumber(d.t)
    if now and t and (now - t > P.RESUME_SEC or now < t) then return end
    local okr, e = pcall(P.restore, d)
    if not okr then                                  -- anything wrong: Home, as a new start
      screen, RS, LS, PG, LX.stack = 'home', nil, nil, nil, {}
      error(e)
    end
  end
  if rawget(_G, '__TEST') then P.test = { AI_content = function() return AI.content() end, LS = function() return LS end, chat = function() return chat end } end
end

function on_load(c)
  local ok, e = pcall(function()
    load_cfg()
    load_search()
    load_index()
    if P.on_load then P.on_load() end
    if cfg.screen == 'landscape' then apply_orientation() end
    screen = 'home'
  end)
  if not ok then ERR = tostring(e); return end
  local okr, er = pcall(P.resume)                    -- where it was left, if it was left lately
  if not okr then screen = 'home'; ERR = tostring(er) end
end
function on_leave()
  drop_all()
  if P.on_leave then P.on_leave() end
  pcall(P.snapshot)
  if qr and qr.img then pcall(function() qr.img:release() end) end
  pcall(function() ctx.net:keep_wifi(1) end)
end

if rawget(_G, '__TEST') then
  __TEST.api = { screen = function() return screen end, sc = function() return sc end, RS = function() return RS end,
                 preview = function() return PV end, row_y = row_y, idx = function() return idx end, cfg = cfg,
                 status = function() return status end, P = P, St = St, Eng = Eng,
                 AI_content = function() return P.test.AI_content() end, busy = busy_label, reload_search = load_search,
                 link_title = function(l) return P.link_title(l) end, stack = function() return LX.stack end,
                 builds = function() return P.builds end, PG = function() return PG end }
end
