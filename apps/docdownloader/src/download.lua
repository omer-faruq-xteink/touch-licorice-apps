-- Downloads, one after another. A file is fetched into the app folder (part.tmp, at most 8 MB per
-- request) and then copied into the chosen public folder in 256 KB steps. A bigger file comes in
-- 8 MB parts (Range requests); finished parts are recorded in parts-<hash>.txt, so tapping the file
-- again after leaving continues with the next part. The host does not follow redirects: Location
-- is followed here, at most 5 times.
local yandex = require('yandex')
local gdrive = require('gdrive')
local webdav = require('webdav')
local store = require('store')
local D = {}

local PART = 8388608
local READ = 65536
local READS = 4                -- reads per copy step: 4 x 64 KB = 262144, the largest write
local HOPS = 5
local TMP = 'part.tmp'

local queue, states = {}, {}
local running = nil
local gen = 0
local on_change = function() end

function D.on_change(fn) on_change = fn end

-- done of size in percent without multiplying bytes by 100 (integers are 32-bit on the reader)
function D.percent(done, size)
  if not size or size <= 0 then return 0 end
  return math.min(100, (done // 1024) * 100 // math.max(1, size // 1024))
end

-- the app folder holds at most 512 files; near that, a failed save says so
local function app_folder_full(ctx)
  local l = ctx.files:list()
  return not l or #l >= 500
end
function D.state(path) return states[path] end
function D.busy() return running ~= nil or #queue > 0 end

-- a name the card accepts: no control characters or / \ : * ? " < > | ~, no leading dot, no trailing
-- dot or space, not a reserved device name, at most `max` bytes (cut on a character boundary)
function D.safe_name(name, max)
  max = max or 120
  local s = tostring(name or ''):gsub('[%z\1-\31\127\\/:%*%?"<>|~]', '_')
  s = s:gsub('^[%. ]+', ''):gsub('[%. ]+$', '')
  local stem = (s:match('^([^.]*)') or ''):upper()
  if stem == 'CON' or stem == 'PRN' or stem == 'AUX' or stem == 'NUL' or stem:match('^COM%d$') or stem:match('^LPT%d$') then
    s = '_' .. s
  end
  if #s > max then
    local ext = s:match('(%.[^.]+)$') or ''
    if #ext > 10 then ext = '' end
    local cut = max - #ext
    while cut > 0 and (s:byte(cut + 1) or 0) >= 0x80 and (s:byte(cut + 1) or 0) < 0xC0 do cut = cut - 1 end
    s = s:sub(1, cut):gsub('[%. ]+$', '') .. ext
  end
  if s == '' then s = 'file' end
  return s
end

-- the path inside the chosen folder: "<title>/<name>" (or "<name>"), with " (2)", " (3)" on a clash
function D.target(settings, title, name, exists)
  local dir = settings.subfolder and D.safe_name(title, 60) or nil
  local file = D.safe_name(name, 120)
  local function at(f) return dir and (dir .. '/' .. f) or f end
  local p = at(file)
  if not exists(p) then return p end
  local stem, ext = file:match('^(.*)(%.[^.]+)$')
  if not stem or stem == '' then stem, ext = file, '' end
  for i = 2, 999 do
    p = at(stem .. ' (' .. i .. ')' .. ext)
    if not exists(p) then return p end
  end
  return p
end

local function http_err(res)
  local st = res.status or 0
  if st == 401 then return 'wrong_login' end
  if st == 404 or st == 403 or st == 410 then return 'link_gone' end
  if st == 429 then return 'rate_limited' end
  return 'http_' .. st
end

local run_next

local function start(ctx, job)
  local my = gen
  local st = states[job.path]
  local folder = ctx.files:folder(job.settings.folder)
  local size = math.tointeger(job.size) or 0
  local probing = size == 0          -- size not in the list (Google Drive): learned from the first part
  local open_ended = false           -- no Content-Range either (the reader keeps 4096 bytes of headers):
                                     -- parts until a short one, or 416 past the end
  local last_part = false
  local big = size > PART
  local parts = big and ((size + PART - 1) // PART) or 1
  local pf = 'parts-' .. store.key(job.key .. job.path) .. '.txt'
  local target, nxt = nil, 0
  local exists = function(p) return folder:exists(p) end

  if big or probing then
    local s = ctx.files:read(pf)
    local t, n, was = (s or ''):match('^(.-)\n(%d+)\n(%d+)\n')
    n, was = tonumber(n), tonumber(was)
    if probing and was and was > PART then
      size, probing, big = was, false, true
      parts = (size + PART - 1) // PART
    end
    -- continue only the same file (same size on the server) whose finished parts are all there
    if t and n and n > 0 and was == size and folder:exists(t) and folder:size(t) == n * PART then
      target, nxt = t, n
    elseif probing then
      if t and folder:exists(t) then folder:remove(t) end
      target = D.target(job.settings, job.title, job.name, exists)
    else
      if t and folder:exists(t) then folder:remove(t) end
      target = D.target(job.settings, job.title, job.name, exists)
      ctx.files:write(pf, target .. '\n0\n' .. size .. '\n')
    end
  else
    target = D.target(job.settings, job.title, job.name, exists)
  end
  job.target, job.nxt, job.folder = target, nxt, folder
  -- WebDAV: the login goes only to the link's own host (not to a redirect elsewhere)
  local dav, auth, auth_host = nil, nil, nil
  if job.service == 'webdav' then
    dav = webdav.parse_link({ url = job.link, user = job.user, password = job.password })
    auth, auth_host = webdav.auth(ctx, dav), webdav.host(dav.base)
  end

  local function alive() return my == gen end
  local function finish(err)
    if not alive() then return end
    ctx.files:remove(TMP)
    if err then
      st.status, st.err = 'error', err
      if nxt == 0 then
        folder:remove(target)
        if big then ctx.files:remove(pf) end
      end
    else
      st.status, st.pct, st.saved_path = 'done', 100, job.settings.folder .. '/' .. target
      if big then ctx.files:remove(pf) end
    end
    running = nil
    on_change()
    ctx:after(1, function() run_next(ctx) end)
  end

  local fetch
  local function copy(off)
    if not alive() then return end
    if ctx.budget then ctx.budget:extend() end
    local buf, ended = {}, false
    for _ = 1, READS do
      local s = ctx.files:read(TMP, off, READ)
      if not s then return finish('io_error') end
      buf[#buf + 1] = s
      off = off + #s
      if #s < READ then ended = true; break end
    end
    local data = table.concat(buf)
    if #data > 0 then
      local ok, err
      if nxt == 0 and off == #data then ok, err = folder:write(target, data)
      else ok, err = folder:append(target, data) end
      if not ok then return finish(err == 'io_error' and 'card_full' or (err or 'io_error')) end
    end
    st.pct = math.min(99, D.percent(nxt * PART + off, size))
    st.bytes = nxt * PART + off
    on_change()
    if not ended then
      return ctx:after(1, function() copy(off) end)
    end
    ctx.files:remove(TMP)
    nxt = nxt + 1
    job.nxt = nxt
    if open_ended then
      if last_part then return finish(nil) end
      ctx.files:write(pf, target .. '\n' .. nxt .. '\n0\n')
      return ctx:after(1, function() fetch() end)
    end
    if big then ctx.files:write(pf, target .. '\n' .. nxt .. '\n' .. size .. '\n') end
    if nxt < parts then return ctx:after(1, function() fetch() end) end
    finish(nil)
  end

  local function get(url, hops)
    local opts = { url = url, save = { to = 'files', name = TMP }, timeout_ms = 60000 }
    local want = size                      -- the bytes this request must bring
    if big or probing or open_ended then
      local a = nxt * PART
      local b = (probing or open_ended) and (a + PART - 1) or (math.min(a + PART, size) - 1)
      opts.headers = { Range = 'bytes=' .. a .. '-' .. b }
      want = b - a + 1
    end
    if auth and webdav.host(url) == auth_host then
      opts.headers = opts.headers or {}
      opts.headers.Authorization = auth
    end
    if #url > yandex.MAX_URL then return finish('path_too_long') end
    local job2, err = ctx.net:request(opts, function(_, res)
      job.net = nil
      if not alive() then return end
      local s = res.status or 0
      if s >= 300 and s < 400 then
        local loc = res.headers and res.headers.location
        if not loc or loc == '' then return finish('bad_redirect') end
        if hops >= HOPS then return finish('too_many_redirects') end
        return get(loc, hops + 1)
      end
      if not res.ok then return finish(res.err or 'no_network') end
      -- past the end of a file of unknown size that ended exactly on a part: done
      if s == 416 and (open_ended or probing) and nxt > 0 then ctx.files:remove(TMP); return finish(nil) end
      if s < 200 or s >= 300 then return finish(http_err(res)) end
      local ct = tostring(res.headers and res.headers['content-type'] or '')
      if job.service == 'gdrive' and ct:find('text/html', 1, true) then return finish('drive_scan_page') end
      local ca, cb, total = gdrive.content_range(res.headers and res.headers['content-range'])
      if probing or open_ended then
        if s == 206 and total then
          -- the size, from Content-Range
          size, probing, open_ended = total, false, false
          big = size > PART
          parts = big and ((size + PART - 1) // PART) or 1
          st.size = size
          if big then ctx.files:write(pf, target .. '\n' .. nxt .. '\n' .. size .. '\n') end
          want = (ca and cb) and (cb - ca + 1) or size
        elseif s == 206 then
          -- a part, size unknown: a part shorter than 8 MB is the last one
          probing, open_ended = false, true
          local got = res.saved and ctx.files:size(TMP) or 0
          last_part = got < PART
          want = got
        else
          -- the whole file in a 200 (the server ignored Range)
          if res.saved then size = ctx.files:size(TMP) or res.bytes or 0 else size = res.bytes or 0 end
          probing, open_ended, big, parts = false, false, false, 1
          st.size = size
          want = size
        end
      elseif big and s ~= 206 then return finish('no_range') end
      if ca and cb and s == 206 and not open_ended then want = cb - ca + 1 end
      if not res.saved then
        if res.err == 'limit_exceeded' then return finish(app_folder_full(ctx) and 'app_folder_full' or 'too_big') end
        return finish(res.err == 'io_error' and 'card_full' or (res.err or 'io_error'))
      end
      -- a part (or file) of another length: the file changed on the server since the listing
      if want > 0 and ctx.files:size(TMP) ~= want then return finish('changed') end
      ctx:after(1, function() copy(0) end)
    end)
    if not job2 then
      if err == 'busy' then return ctx:after(300, function() if alive() then get(url, hops) end end) end
      return finish(err or 'io_error')
    end
    job.net = job2
  end

  fetch = function()
    if not alive() then return end
    if job.service == 'gdrive' then return get(gdrive.download_url(job.id), 0) end
    if job.service == 'webdav' then return get(webdav.file_url(dav.base, job.path), 0) end
    local durl = yandex.download_url(job.link, job.path)
    if #durl > yandex.MAX_URL then return finish('path_too_long') end
    local job2, err = ctx.net:request({ url = durl, timeout_ms = 30000 }, function(_, res)
      job.net = nil
      if not alive() then return end
      local j, e = yandex.answer(ctx, res)
      if not j then return finish(e) end
      if type(j.href) ~= 'string' then return finish('bad_answer') end
      get(j.href, 0)
    end)
    if not job2 then
      if err == 'busy' then return ctx:after(300, fetch) end
      return finish(err or 'io_error')
    end
    job.net = job2
  end

  st.status, st.pct, st.err = 'running', D.percent(nxt * PART, size), nil
  on_change()
  fetch()
end

run_next = function(ctx)
  if running or #queue == 0 then return end
  running = table.remove(queue, 1)
  start(ctx, running)
end

-- job = { key, link, title, path, name, size }; settings = { folder, subfolder }
function D.enqueue(ctx, job, settings)
  local j = { key = job.key, link = job.link, title = job.title, path = job.path, name = job.name,
    size = job.size, service = job.service or 'yandex', id = job.id, user = job.user, password = job.password, settings = { folder = settings.folder, subfolder = settings.subfolder } }
  states[j.path] = { status = 'queued', pct = 0 }
  queue[#queue + 1] = j
  on_change()
  run_next(ctx)
end

-- stops everything (leaving the app); finished parts of a big file stay for the next try
function D.cancel_all(ctx)
  gen = gen + 1
  if running then
    if running.net then running.net:cancel() end
    local st = states[running.path]
    if st then st.status, st.err = 'error', 'cancelled' end
    -- a file with no finished part leaves nothing behind (a half copy would sit under its real name)
    if running.target and (running.nxt or 0) == 0 and running.folder then running.folder:remove(running.target) end
  end
  for _, j in ipairs(queue) do states[j.path] = nil end
  queue, running = {}, nil
  ctx.files:remove(TMP)
end

return D
