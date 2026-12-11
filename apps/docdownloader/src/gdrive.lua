-- Google Drive shared links, without a key. A folder's page drive.google.com/embeddedfolderview
-- lists its entries (id, name, file or folder; no sizes); it is saved to an app file and read in
-- 64 KB pieces, since a big folder passes the 131072-byte answer limit. Files download from
-- drive.usercontent.google.com in Range parts; the first part's Content-Range gives the size.
-- Pictures and PDFs have thumbnails (drive.google.com/thumbnail, a redirect); epubs do not.
local store = require('store')
local G = {}

local TMP = 'gdlist.tmp'
local CHUNK = 65536
local ENTRY = 'class="flip-entry" id="entry-'

-- "folder", id / "file", id of a Drive link; nil when it is neither
function G.parse_link(url)
  url = tostring(url or '')
  if not url:match('^https?://drive%.google%.com/') then return nil end
  local id = url:match('/drive/folders/([%w_%-]+)') or url:match('/drive/u/%d+/folders/([%w_%-]+)')
  if id then return 'folder', id end
  id = url:match('/file/d/([%w_%-]+)')
  if id then return 'file', id end
  id = url:match('[?&]id=([%w_%-]+)')
  if id then return 'file', id end
  return nil
end

function G.folder_url(id) return 'https://drive.google.com/embeddedfolderview?id=' .. id end
function G.download_url(id) return 'https://drive.usercontent.google.com/download?id=' .. id .. '&export=download' end
function G.thumb_url(id, px) return 'https://drive.google.com/thumbnail?id=' .. id .. '&sz=w' .. px end

-- the types Drive makes thumbnails for
local PICTURES = { pdf = true, jpg = true, jpeg = true, png = true, gif = true, webp = true, bmp = true, tif = true, tiff = true }
function G.has_thumb(name) return PICTURES[(tostring(name):match('%.([^./]+)$') or ''):lower()] == true end

local ENT = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'", nbsp = ' ' }
local function unhtml(s)
  return (s:gsub('&(#?)([%w]+);', function(hash, v)
    if hash == '#' then
      local n = v:sub(1, 1) == 'x' and tonumber(v:sub(2), 16) or tonumber(v)
      if n and n > 0 and n < 0x110000 then return utf8.char(n) end
      return ''
    end
    return ENT[v] or ('&' .. v .. ';')
  end))
end
G.unhtml = unhtml

-- "bytes a-b/total" -> a, b, total
function G.content_range(h)
  local a, b, t = tostring(h or ''):match('bytes%s+(%d+)%-(%d+)/(%d+)')
  return tonumber(a), tonumber(b), tonumber(t)
end

local function answer_err(res)
  if not res.ok then return res.err or 'no_network' end
  local st = res.status or 0
  if st == 404 or st == 403 or st == 410 then return 'link_gone' end
  if st == 429 then return 'rate_limited' end
  if st < 200 or st >= 300 then return 'http_' .. st end
  return nil
end

-- the file name of a download answer (Content-Disposition)
local function disposition_name(h)
  h = tostring(h or '')
  local n = h:match("filename%*=UTF%-8''([^;]+)")
  if n then return (n:gsub('%%(%x%x)', function(x) return string.char(tonumber(x, 16)) end)) end
  return h:match('filename="([^"]*)"') or h:match('filename=([^;]+)')
end

-- one byte of a file: its name and size (single-file links, and the link check)
local function probe(ctx, id, cb)
  local job, err = ctx.net:request({ url = G.download_url(id), headers = { Range = 'bytes=0-0' }, timeout_ms = 30000 }, function(_, res)
    local e = answer_err(res)
    if e then return cb(nil, e) end
    local _, _, total = G.content_range(res.headers and res.headers['content-range'])
    local ct = tostring(res.headers and res.headers['content-type'] or '')
    if ct:find('text/html', 1, true) and not total then return cb(nil, 'link_gone') end
    cb({ name = disposition_name(res.headers and res.headers['content-disposition']) or (id .. '.bin'),
      size = total or res.bytes or 0 })
  end)
  if not job then
    if err == 'busy' then return ctx:after(300, function() probe(ctx, id, cb) end) end
    cb(nil, err)
  end
  return job
end

-- cb(true) when the link answers, cb(false, err) otherwise (Add link)
function G.check(ctx, url, cb)
  local kind, id = G.parse_link(url)
  if not kind then return cb(false, 'not_a_drive_link') end
  if kind == 'file' then return probe(ctx, id, function(info, err) cb(info ~= nil, err) end) end
  local job, err = ctx.net:request({ url = G.folder_url(id), timeout_ms = 30000 }, function(_, res)
    local e = answer_err(res)
    if not e and not tostring(res.body or ''):find(ENTRY, 1, true) and not tostring(res.body or ''):find('flip-entries', 1, true) then
      e = 'link_gone'
    end
    cb(e == nil, e)
  end)
  if not job then cb(false, err) end
end

-- lists the whole link into the stored list under `key` (paths, size 0, ids); a handle with :cancel()
function G.crawl(ctx, link, key, on_progress, on_done)
  local h = { dead = false }
  local kind, root = G.parse_link(link)
  local files = 0
  store.begin(ctx, key)
  local function finish(ok, err)
    if h.dead then return end
    h.dead = true
    ctx.files:remove(TMP)
    if ok then
      local n, e = store.commit(ctx, key)
      if not n then return on_done(false, e or 'io_error', nil, 0) end
      return on_done(true, nil, n, 0)
    end
    store.abort(ctx, key)
    on_done(false, err, nil, 0)
  end
  if not kind then
    ctx:after(1, function() finish(false, 'link_gone') end)
    return h
  end
  if kind == 'file' then
    h.job = probe(ctx, root, function(info, err)
      h.job = nil
      if h.dead then return end
      if not info then return finish(false, err) end
      local ok, e = store.add(ctx, key, '!' .. info.name, info.size, root)
      if not ok then return finish(false, e) end
      on_progress(1)
      finish(true)
    end)
  else
    local stack = { { id = root, path = '' } }
    local step
    -- the saved page, read piece by piece; each complete entry goes to the list or the stack
    local function read_page(dir, off, rest)
      if h.dead then return end
      if ctx.budget then ctx.budget:extend() end
      local s = ctx.files:read(TMP, off, CHUNK)
      if not s then return finish(false, 'io_error') end
      local last = #s < CHUNK
      local buf = rest .. s
      local pos = 1
      while true do
        local a = buf:find(ENTRY, pos, true)
        if not a then
          -- keep a possible partial marker at the end
          pos = math.max(pos, #buf - #ENTRY)
          break
        end
        local b = buf:find(ENTRY, a + 1, true)
        if not b and not last then pos = a; break end
        local seg = buf:sub(a, (b or (#buf + 1)) - 1)
        local id = seg:match('id="entry%-([%w_%-]+)"')
        local href = seg:match('href="([^"]+)"') or ''
        local title = seg:match('class="flip%-entry%-title">(.-)</div>')
        if id and title then
          local name = unhtml(title):gsub('/', '_')
          local path = dir.path .. '/' .. name
          if href:find('/drive/folders/', 1, true) then
            stack[#stack + 1] = { id = id, path = path }
          elseif href:find('/file/d/', 1, true) then
            local ok, e = store.add(ctx, key, path, 0, id)
            if not ok then return finish(false, e) end
            files = files + 1
          end
        end
        if not b then pos = #buf + 1; break end
        pos = b
      end
      if not last then
        return ctx:after(1, function() read_page(dir, off + #s, buf:sub(pos)) end)
      end
      on_progress(files)
      ctx.files:remove(TMP)
      ctx:after(1, function() step() end)
    end
    step = function()
      if h.dead then return end
      if #stack == 0 then return finish(true) end
      local dir = table.remove(stack)
      store.dir(ctx, key, dir.path == '' and '/' or dir.path)
      local job, err = ctx.net:request({ url = G.folder_url(dir.id), save = { to = 'files', name = TMP }, timeout_ms = 30000 }, function(_, res)
        h.job = nil
        if h.dead then return end
        local e = answer_err(res)
        if e then return finish(false, e) end
        if not res.saved then return finish(false, res.err == 'limit_exceeded' and 'too_big' or (res.err or 'io_error')) end
        read_page(dir, 0, '')
      end)
      if not job then
        if err == 'busy' then return ctx:after(300, function() step() end) end
        return finish(false, err)
      end
      h.job = job
    end
    step()
  end
  function h:cancel()
    if self.job then self.job:cancel() end
    self.job = nil
    if not self.dead then self.dead = true; store.abort(ctx, key); ctx.files:remove(TMP) end
  end
  return h
end

return G
