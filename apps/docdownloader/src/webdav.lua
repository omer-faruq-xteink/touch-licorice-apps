-- WebDAV folders (Koofr, Nextcloud, ownCloud, NAS boxes): PROPFIND with Depth 1 lists a folder with
-- sizes; the answer is saved to an app file and read in 64 KB pieces (big folders pass the
-- 131072-byte limit). The login travels as HTTP Basic and only to the link's own host. A Nextcloud
-- or ownCloud share link (https://server/s/<token>) becomes https://server/public.php/webdav/ with the
-- token as user and an empty password.
local store = require('store')
local W = {}

local TMP = 'davlist.tmp'
local CHUNK = 65536
local BODY = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop>'
  .. '<d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>'

local function pct(s)
  return (tostring(s):gsub('[^A-Za-z0-9%-%._~/]', function(c) return string.format('%%%02X', c:byte()) end))
end
local function unpct(s) return (tostring(s):gsub('%%(%x%x)', function(x) return string.char(tonumber(x, 16)) end)) end
local ENT = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'" }
local function unxml(s)
  return (s:gsub('&(#?)(%w+);', function(h, v)
    if h == '#' then
      local n = v:sub(1, 1) == 'x' and tonumber(v:sub(2), 16) or tonumber(v)
      return n and utf8.char(n) or ''
    end
    return ENT[v] or ('&' .. v .. ';')
  end))
end

function W.host(url) return (tostring(url or ''):match('^%a[%w+.-]*://([^/?#]+)') or ''):lower() end

-- { base = folder address ending in /, user, password } of an entry { url, user, password }
function W.parse_link(e)
  local url = tostring(e.url or '')
  local root, token = url:match('^(https?://[^/]+.-)/index%.php/s/([%w_%-]+)')
  if not root then root, token = url:match('^(https?://[^/]+.-)/s/([%w_%-]+)/?$') end
  if root and token then
    return { base = root .. '/public.php/webdav/', user = token, password = e.password or '' }
  end
  if url:sub(-1) ~= '/' then url = url .. '/' end
  return { base = url, user = e.user, password = e.password }
end

-- the Authorization value, or nil without a login
function W.auth(ctx, info)
  if not info.user or info.user == '' then return nil end
  return 'Basic ' .. ctx.base64:encode(info.user .. ':' .. (info.password or ''))
end

-- the address of a stored path ("/Folder/Book.epub") under the link
function W.file_url(base, path)
  return base .. pct(tostring(path):gsub('^/', ''))
end

local function status_err(res)
  if not res.ok then return res.err or 'no_network' end
  local st = res.status or 0
  if st == 401 or st == 403 then return 'wrong_login' end
  if st == 404 or st == 410 then return 'link_gone' end
  if st == 405 or st == 501 then return 'not_webdav' end
  if st == 429 then return 'rate_limited' end
  if st < 200 or st >= 300 then return 'http_' .. st end
  return nil
end
W.status_err = status_err

local function propfind(ctx, url, auth, depth, save, cb)
  local headers = { Depth = depth, ['Content-Type'] = 'application/xml; charset=utf-8' }
  if auth then headers.Authorization = auth end
  local opts = { url = url, method = 'PROPFIND', headers = headers, body = BODY, timeout_ms = 30000 }
  if save then opts.save = { to = 'files', name = TMP } end
  return ctx.net:request(opts, cb)
end

-- cb(true) when the folder answers with this login, cb(false, err) otherwise (Add link)
function W.check(ctx, url, cb, e)
  local info = W.parse_link(e or { url = url })
  local job, err = propfind(ctx, info.base, W.auth(ctx, info), '0', false, function(_, res)
    local x = status_err(res)
    if not x and res.status ~= 207 then x = 'not_webdav' end
    cb(x == nil, x)
  end)
  if not job then cb(false, err) end
end

-- lists the whole link into the stored list under `key`; e = { url, user, password }
function W.crawl(ctx, link, key, on_progress, on_done, e)
  local h = { dead = false }
  local info = W.parse_link(e or { url = link })
  local auth = W.auth(ctx, info)
  local base_path = unpct(info.base:match('^%a[%w+.-]*://[^/]+(.*)$') or '/')
  local files = 0
  local stack = { '' }
  store.begin(ctx, key)
  local function finish(ok, err)
    if h.dead then return end
    h.dead = true
    ctx.files:remove(TMP)
    if ok then
      local n, x = store.commit(ctx, key)
      if not n then return on_done(false, x or 'io_error', nil, 0) end
      return on_done(true, nil, n, 0)
    end
    store.abort(ctx, key)
    on_done(false, err, nil, 0)
  end
  local step
  -- one <response> of the saved answer
  local function entry(dir, seg)
    local href = seg:match('<href>%s*(.-)%s*</href>')
    if not href then return true end
    href = unpct(unxml(href)):gsub('^%a[%w+.-]*://[^/]+', '')
    if href:sub(1, #base_path) ~= base_path then return true end
    local rel = href:sub(#base_path + 1)
    local coll = seg:find('<collection', 1, true) ~= nil
    if rel == '' or rel == '/' then return true end              -- the link's folder itself
    if coll and rel:sub(-1) ~= '/' then rel = rel .. '/' end
    if rel == dir then return true end                           -- the folder being read
    if coll then stack[#stack + 1] = rel; return true end
    local size = tonumber(seg:match('<getcontentlength>%s*(%d+)')) or 0
    local ok, x = store.add(ctx, key, '/' .. rel, size, nil)
    if not ok then return finish(false, x) end
    files = files + 1
    return true
  end
  local function read_answer(dir, off, rest)
    if h.dead then return end
    if ctx.budget then ctx.budget:extend() end
    local s = ctx.files:read(TMP, off, CHUNK)
    if not s then return finish(false, 'io_error') end
    local last = #s < CHUNK
    -- tags without their namespace prefix (d:, D:, lp1: ...)
    local buf = (rest .. s):gsub('<(/?)[%w_%-]+:', '<%1')
    local pos = 1
    while true do
      local a = buf:find('<response[%s>]', pos)
      if not a then break end
      local _, b = buf:find('</response>', a, true)
      if not b then break end
      if not entry(dir, buf:sub(a, b)) then return end
      pos = b + 1
    end
    if not last then
      return ctx:after(1, function() read_answer(dir, off + #s, buf:sub(pos)) end)
    end
    on_progress(files)
    ctx.files:remove(TMP)
    ctx:after(1, function() step() end)
  end
  step = function()
    if h.dead then return end
    if #stack == 0 then return finish(true) end
    local dir = table.remove(stack)
    store.dir(ctx, key, dir == '' and '/' or ('/' .. dir:gsub('/$', '')))
    local job, err = propfind(ctx, info.base .. pct(dir), auth, '1', true, function(_, res)
      h.job = nil
      if h.dead then return end
      local x = status_err(res)
      if x then return finish(false, x) end
      if res.status ~= 207 then return finish(false, 'not_webdav') end
      if not res.saved then return finish(false, res.err == 'limit_exceeded' and 'too_big' or (res.err or 'io_error')) end
      read_answer(dir, 0, '')
    end)
    if not job then
      if err == 'busy' then return ctx:after(300, function() step() end) end
      return finish(false, err)
    end
    h.job = job
  end
  function h:cancel()
    if self.job then self.job:cancel() end
    self.job = nil
    if not self.dead then self.dead = true; store.abort(ctx, key); ctx.files:remove(TMP) end
  end
  step()
  return h
end

return W
