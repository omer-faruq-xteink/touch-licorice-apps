-- Covers: small gray previews for the visible rows and a large one on a file's page. Yandex gives a
-- preview address per file: a folder's listing brings them for the whole folder (one request, then
-- one per cover), a search result needs a file-info request first. Small covers are cached in the
-- app folder (cov-<key>-<hash>.jpg); at most 8 decoded images exist at once on the reader.
local yandex = require('yandex')
local gdrive = require('gdrive')
local store = require('store')
local C = {}

local MAX_IMAGES = 8
local CACHE = 200               -- cover files kept in the app folder (it holds at most 512 files)
local SMALL = { max_w = 60, max_h = 84, gray = true }
local LARGE = { max_w = 300, max_h = 420, gray = true }
local PAGE = 100                -- a page with preview addresses: 200 files came to 94 KB of the 128 KB limit
local PAGES = 5                 -- folder pages read for preview addresses (500 files) before falling back to file info

local mode = 'folders'          -- off | folders | search | all
local on_change = function() end
local gen = 0
local net_job = nil
local cur = nil                 -- { link, key, dir, where, paths = {}, set = {} }
local previews = {}             -- key .. path -> address
local fetched = {}              -- key .. dir -> true when the folder's addresses were read
local none = {}                 -- key .. path -> true when there is no cover
local loaded, order = {}, {}    -- path -> image; paths, oldest first
local page = nil                -- { path, img }

-- a short trace of cover steps in debug.txt (app folder), at most about 30 KB, to see on a
-- computer what the reader got
local function log(ctx, line)
  pcall(function()
    local n = ctx.files:size('debug.txt')
    if n and n > 30000 then return end
    ctx.files:append('debug.txt', 'cover ' .. line .. '\n')
  end)
end

function C.set_mode(m) mode = m end
function C.mode() return mode end
function C.on_change(fn) on_change = fn end
function C.image(path) return loaded[path] end
function C.page_image() return page and page.img or nil end

local function alive_count()
  local n = #order
  if page and page.img then n = n + 1 end
  return n
end

local function drop(path)
  local img = loaded[path]
  if img then img:release() end
  loaded[path] = nil
  for i, p in ipairs(order) do if p == path then table.remove(order, i); break end end
end

-- frees a slot, oldest first, never a cover in `keep` (the rows on screen); false when full
local function make_room(keep)
  while alive_count() >= MAX_IMAGES do
    local victim = nil
    for _, p in ipairs(order) do
      if not (keep and keep[p]) then victim = p; break end
    end
    if not victim then return false end
    drop(victim)
  end
  return true
end

function C.release_all()
  gen = gen + 1
  if net_job then net_job:cancel(); net_job = nil end
  for _, p in ipairs(order) do if loaded[p] then loaded[p]:release() end end
  loaded, order = {}, {}
  if page and page.img then page.img:release() end
  page = nil
end

local function cache_name(key, path) return 'cov-' .. key .. '-' .. store.key(path) .. '.jpg' end

local cached = nil              -- names of cached covers, oldest first (read once from the folder)
local function remember(ctx, name)
  if not cached then
    cached = {}
    for _, f in ipairs(ctx.files:list() or {}) do
      if f.name:sub(1, 4) == 'cov-' and f.name ~= name then cached[#cached + 1] = f.name end
    end
  end
  cached[#cached + 1] = name
  while #cached > CACHE do ctx.files:remove(table.remove(cached, 1)) end
end
function C.forget_cache() cached = nil end

local function read_all(ctx, name)
  local parts, off = {}, 0
  while true do
    local s = ctx.files:read(name, off, 65536)
    if not s or s == '' then break end
    parts[#parts + 1] = s
    off = off + #s
    if #s < 65536 then break end
  end
  return table.concat(parts)
end

local function put(ctx, path, data)
  if not make_room(cur and cur.set) then return nil end
  if not ctx.image then log(ctx, 'no ctx.image'); return false end
  local img, err = ctx.image:decode(data, SMALL)
  if not img then log(ctx, 'decode failed: ' .. tostring(err) .. ', ' .. #data .. ' B, starts ' .. data:sub(1, 4):gsub('[^%w]', '.')); return false end
  loaded[path] = img
  order[#order + 1] = path
  on_change()
  return true
end

local function request(ctx, url, my, cb, retry)
  local job, err = ctx.net:request({ url = url, timeout_ms = 20000 }, function(_, res)
    net_job = nil
    if my ~= gen then return end
    cb(res)
  end)
  if not job then
    if err == 'busy' then return ctx:after(300, function() if my == gen then retry() end end) end
    return cb({ ok = false, err = err })
  end
  net_job = job
end

local pump

-- the folder's preview addresses, page by page
local function read_folder(ctx, my, offset, n)
  local url = 'https://cloud-api.yandex.net/v1/disk/public/resources?public_key=' .. yandex.enc(cur.link)
    .. (cur.dir ~= '/' and ('&path=' .. yandex.enc(cur.dir)) or '') .. '&limit=' .. PAGE .. '&offset=' .. offset
    .. '&preview_size=S&fields=' .. yandex.enc('_embedded.total,_embedded.items.path,_embedded.items.preview')
  request(ctx, url, my, function(res)
    local j, e = yandex.answer(ctx, res)
    local emb = j and j._embedded
    log(ctx, 'folder ' .. cur.dir .. ': status ' .. tostring(res.status) .. ' err ' .. tostring(e or res.err)
      .. ' items ' .. tostring(emb and emb.items and #emb.items) .. ' url ' .. #url .. ' B')
    if emb then
      for _, it in ipairs(emb.items or {}) do
        if it.path and type(it.preview) == 'string' then previews[cur.key .. it.path] = it.preview end
      end
      local items = #(emb.items or {})
      if items > 0 and offset + items < (emb.total or 0) and n + 1 < PAGES then
        return read_folder(ctx, my, offset + items, n + 1)
      end
    end
    fetched[cur.key .. cur.dir] = true
    pump(ctx, my)
  end, function() read_folder(ctx, my, offset, n) end)
end

-- a fresh preview address of one file (file info), then fn(address or nil); Yandex answers 429 when
-- asked too often, so that is tried again a little later (3 s, 6 s, 9 s)
local RETRIES = 3
local function ask(ctx, my, link, path, size, fn, tries)
  tries = tries or 0
  request(ctx, yandex.meta_url(link, path, size), my, function(res)
    local j, e = yandex.answer(ctx, res)
    if e == 'rate_limited' and tries < RETRIES then
      log(ctx, 'info ' .. size .. ': 429, again in ' .. 3 * (tries + 1) .. ' s')
      return ctx:after(3000 * (tries + 1), function()
        if my == gen then ask(ctx, my, link, path, size, fn, tries + 1) end
      end)
    end
    log(ctx, 'info ' .. size .. ': status ' .. tostring(res.status) .. ' err ' .. tostring(e or res.err)
      .. ' preview ' .. tostring(j and type(j.preview) == 'string'))
    fn(j and type(j.preview) == 'string' and j.preview or nil)
  end, function() ask(ctx, my, link, path, size, fn) end)
end

local function fetch_image(ctx, my, url, fn, retry, hops)
  hops = hops or 0
  request(ctx, url, my, function(res)
    local st = res.status or 0
    if st >= 300 and st < 400 and res.headers and res.headers.location and hops < 3 then
      return fetch_image(ctx, my, res.headers.location, fn, retry, hops + 1)
    end
    log(ctx, 'image ' .. (url:match('^https?://([^/]+)') or '?') .. ': ok ' .. tostring(res.ok) .. ' status ' .. tostring(res.status)
      .. ' err ' .. tostring(res.err) .. ' bytes ' .. tostring(res.body and #res.body) .. ' type ' .. tostring(res.headers and res.headers['content-type']))
    if res.ok and res.status and res.status >= 200 and res.status < 300 and res.body and res.body ~= '' then
      return fn(res.body, nil)
    end
    fn(nil, res.status)
  end, retry)
end

pump = function(ctx, my)
  if my ~= gen or not cur then return end
  if ctx.budget then ctx.budget:extend() end
  for _, path in ipairs(cur.paths) do
    local k = cur.key .. path
    if not loaded[path] and not none[k] then
      local cname = cache_name(cur.key, path)
      if ctx.files:exists(cname) then
        local data = read_all(ctx, cname)
        if data ~= '' then
          local ok = put(ctx, path, data)
          if ok == nil then return end            -- no free slot: the screen holds enough covers
          if ok then return ctx:after(1, function() pump(ctx, my) end) end
        end
        ctx.files:remove(cname)                   -- empty or broken: fetched again below
      end
      if alive_count() >= MAX_IMAGES and not make_room(cur.set) then return end
      if cur.service ~= 'gdrive' and cur.where == 'folder' and not fetched[cur.key .. cur.dir] then
        return read_folder(ctx, my, 0, 0)
      end
      local function got(data)
        if data then
          if ctx.files:write(cname, data) then remember(ctx, cname) end
          if put(ctx, path, data) == false then none[k] = true end
        else
          none[k] = true
        end
        ctx:after(1, function() pump(ctx, my) end)
      end
      local function from(url, retried)
        fetch_image(ctx, my, url, function(data, status)
          if not data and not retried and (status == 403 or status == 404 or status == 410) then
            previews[k] = nil
            return ask(ctx, my, cur.link, path, 'S', function(u)
              if u then return from(u, true) end
              got(nil)
            end)
          end
          got(data)
        end, function() from(url, retried) end)
      end
      if cur.service == 'gdrive' then
        local it = cur.items[path]
        if not (it and it.id and gdrive.has_thumb(it.name or path)) then none[k] = true; return ctx:after(1, function() pump(ctx, my) end) end
        return fetch_image(ctx, my, gdrive.thumb_url(it.id, 120), function(data) got(data) end,
          function() pump(ctx, my) end)
      end
      local url = previews[k]
      if url then return from(url, false) end
      return ask(ctx, my, cur.link, path, 'S', function(u)
        if u then previews[k] = u; return from(u, false) end
        got(nil)
      end)
    end
  end
end

-- the rows now visible: paths of `items` in `dir` ("/"-style folder, or nil for search results);
-- `where` is 'folder' or 'search'
function C.show(ctx, link, key, dir, items, where, service)
  gen = gen + 1
  if net_job then net_job:cancel(); net_job = nil end
  cur = nil
  -- mode: off | folders | search | all (both); plain WebDAV has no thumbnails
  if service == 'webdav' then return end
  if mode == 'off' or (where == 'search' and mode ~= 'all' and mode ~= 'search')
    or (where == 'folder' and mode ~= 'all' and mode ~= 'folders') then return end
  local paths, set, byp = {}, {}, {}
  for _, it in ipairs(items) do paths[#paths + 1] = it.path; set[it.path] = true; byp[it.path] = it end
  cur = { link = link, key = key, dir = dir or '/', where = where, paths = paths, set = set, items = byp,
    service = service or 'yandex' }
  local my = gen
  ctx:after(1, function() pump(ctx, my) end)
end

-- a small-cover address as the large one: Yandex does not sign the size parameter
local function large(url) return (url:gsub('([?&]size=)[^&]*', '%1L')) end
C.large = large

-- the large cover of one file, loaded online and not cached; the folder's small-cover address is
-- reused when known, so the page needs no request to the API (which answers 429 when busy)
function C.page(ctx, link, key, item, service)
  gen = gen + 1
  if net_job then net_job:cancel(); net_job = nil end
  cur = nil
  if page and page.img then page.img:release() end
  page = { path = item.path }
  local my = gen
  if service == 'webdav' then return end
  if service == 'gdrive' then
    if not (item.id and gdrive.has_thumb(item.name or item.path)) then return end
    return fetch_image(ctx, my, gdrive.thumb_url(item.id, 600), function(data)
      if data and my == gen and page then
        make_room()
        page.img = ctx.image and ctx.image:decode(data, LARGE) or nil
      end
      on_change()
    end, function() end)
  end
  local known = previews[key .. item.path]
  local function with(url, retried)
    if not url then return on_change() end
    local function go()
      fetch_image(ctx, my, url, function(data, status)
        if not data and not retried and my == gen then
          -- an old address: ask the API for a fresh one
          return ask(ctx, my, link, item.path, 'L', function(u) with(u, true) end)
        end
        if data and my == gen and page then
          make_room()
          local img, err = nil, 'no ctx.image'
          if ctx.image then img, err = ctx.image:decode(data, LARGE) end
          page.img = img
          if not img then log(ctx, 'large decode failed: ' .. tostring(err) .. ', ' .. #data .. ' B') end
        end
        on_change()
      end, go)
    end
    go()
  end
  if known then with(large(known), false)
  else ask(ctx, my, link, item.path, 'L', function(u) with(u, true) end) end
end

-- leaving a file's page: its request is stopped and an answer still on its way is dropped
function C.page_done()
  gen = gen + 1
  if net_job then net_job:cancel(); net_job = nil end
  if page and page.img then page.img:release() end
  page = nil
end

return C
