-- Yandex Disk public links: the listing, download and file-info addresses of the public API (no
-- key needed), and the crawl that pages through a whole link into the stored list, one request at
-- a time. A single-file link is stored as one line whose path is "!" .. name.
local store = require('store')
local Y = {}

local API = 'https://cloud-api.yandex.net/v1/disk/public/resources'
local PAGE = 200
local LIST_FIELDS = 'type,name,size,_embedded.total,_embedded.items.type,_embedded.items.size,_embedded.items.path'
local MAX_URL = 1024             -- the host refuses longer addresses

local function enc(s)
  return (tostring(s):gsub('[^A-Za-z0-9%-%._~]', function(c) return string.format('%%%02X', c:byte()) end))
end
Y.enc = enc
-- a query value: / , : stay as they are (allowed there), which keeps long paths short
local function encq(s)
  return (tostring(s):gsub('[^A-Za-z0-9%-%._~/,:]', function(c) return string.format('%%%02X', c:byte()) end))
end
Y.MAX_URL = MAX_URL

local function q(link, path)
  local s = '?public_key=' .. encq(link)
  if path and path ~= '' and path:sub(1, 1) ~= '!' then s = s .. '&path=' .. encq(path) end
  return s
end

function Y.list_url(link, path, offset)
  return API .. q(link, path) .. '&limit=' .. PAGE .. '&offset=' .. math.tointeger(offset or 0)
    .. '&fields=' .. enc(LIST_FIELDS)
end

function Y.download_url(link, path) return API .. '/download' .. q(link, path) end

function Y.meta_url(link, path, preview_size)
  return API .. q(link, path) .. '&preview_size=' .. enc(preview_size or 'S')
    .. '&fields=' .. enc('name,size,type,preview')
end

-- res of a request -> decoded JSON, or nil, err (in the app's words)
function Y.answer(ctx, res)
  if not res.ok then return nil, res.err or 'no_network' end
  if res.err == 'limit_exceeded' then return nil, 'too_big' end
  local st = res.status or 0
  local j = (res.body and res.body ~= '') and ctx.json:decode(res.body) or nil
  if st == 429 then return nil, 'rate_limited' end
  if st == 404 or st == 403 or (type(j) == 'table' and (j.error == 'DiskNotFoundError' or j.error == 'DiskResourceNotFoundError')) then
    return nil, 'link_gone'
  end
  if st < 200 or st >= 300 then return nil, 'http_' .. st end
  if type(j) ~= 'table' then return nil, 'bad_answer' end
  return j
end

-- cb(true) when the link answers, cb(false, err) otherwise (Add link)
function Y.check(ctx, url, cb)
  local job, err = ctx.net:request({ url = Y.list_url(url, nil, 0), timeout_ms = 30000 }, function(_, res)
    local j, e = Y.answer(ctx, res)
    cb(j ~= nil, e)
  end)
  if not job then cb(false, err) end
end

-- lists the whole link into the stored list under `key`; returns a handle with :cancel()
function Y.crawl(ctx, link, key, on_progress, on_done)
  local h = { dead = false }
  local stack = { false }        -- false = the link itself (no path)
  local dir, offset = nil, 0
  local files, skipped = 0, 0
  store.begin(ctx, key)
  local function finish(ok, err)
    if h.dead then return end
    h.dead = true
    if ok then
      local n, e = store.commit(ctx, key)
      if not n then return on_done(false, e or 'io_error', nil, skipped) end
      return on_done(true, nil, n, skipped)
    end
    store.abort(ctx, key)
    on_done(false, err, nil, skipped)
  end
  local step
  local function got(_, res)
    h.job = nil
    if h.dead then return end
    if ctx.budget then ctx.budget:extend() end
    local j, err = Y.answer(ctx, res)
    if not j then return finish(false, err) end
    if dir == false and j.type == 'file' then
      local ok, e = store.add(ctx, key, '!' .. tostring(j.name), j.size or 0)
      if not ok then return finish(false, e) end
      files = 1
      on_progress(files)
      return finish(true)
    end
    local emb = j._embedded or {}
    local items = emb.items or {}
    for _, it in ipairs(items) do
      if it.type == 'dir' then
        stack[#stack + 1] = it.path
      elseif it.path then
        local ok, e = store.add(ctx, key, it.path, it.size or 0)
        if not ok then return finish(false, e) end
        files = files + 1
      end
    end
    on_progress(files)
    offset = offset + #items
    if #items > 0 and offset < (emb.total or 0) then
      ctx:after(1, function() step() end)
    else
      dir = nil
      ctx:after(1, function() step() end)
    end
  end
  step = function()
    if h.dead then return end
    if dir == nil then
      if #stack == 0 then return finish(true) end
      dir = table.remove(stack)
      offset = 0
      store.dir(ctx, key, dir == false and '/' or dir)
    end
    local url = Y.list_url(link, dir or nil, offset)
    if #url > MAX_URL then
      -- a folder too deep for an address the reader can send: skipped, and counted
      if dir == false then return finish(false, 'path_too_long') end
      skipped = skipped + 1
      dir = nil
      return ctx:after(1, function() step() end)
    end
    local job, err = ctx.net:request({ url = url, timeout_ms = 30000 }, got)
    if not job then
      if err == 'busy' then return ctx:after(300, function() step() end) end
      return finish(false, err)
    end
    h.job = job
  end
  function h:cancel()
    if self.job then self.job:cancel() end
    self.job = nil
    if not self.dead then self.dead = true; store.abort(ctx, key) end
  end
  step()
  return h
end

return Y
