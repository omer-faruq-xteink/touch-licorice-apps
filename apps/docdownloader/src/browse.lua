-- Folders and search over a link's stored list, read in 64 KB pieces so the whole list never sits
-- in memory. Names are compared folded (case and accents off; Turkish and Cyrillic included).
local fold = require('fold')
local store = require('store')
local B = {}

local CHUNK = 65536

-- calls fn(path, size, id, key) for every line of the key's list ("path\tsize\tid\tkey"; lists made
-- before keys existed have "path\tsize"); stops early when fn returns true
local function each(ctx, key, fn)
  local name = store.file(ctx, key)
  if not name then return end
  local off, rest = 0, ''
  while true do
    local s = ctx.files:read(name, off, CHUNK)
    if not s or s == '' then break end
    local got = #s
    off = off + got
    if ctx.budget then ctx.budget:extend() end      -- each piece moves the deadline (at most 30 s)
    s = rest .. s
    local last = 1
    for path, size, rest_, stop in s:gmatch('([^\t\n]*)\t(%d+)([^\n]*)\n()') do
      last = stop
      local id, k = rest_:match('^\t([^\t]*)\t(.*)$')
      if not id then id = rest_:match('^\t(.*)$') end
      if id == '' then id = nil end
      if fn(path, tonumber(size), id, k) then return end
    end
    rest = s:sub(last)
    if got < CHUNK then break end
  end
end

local function ext(name) return (name:match('%.([^./]+)$') or ''):lower() end
B.ext = ext

local function split(path)
  if path:sub(1, 1) == '!' then return '/', path:sub(2) end
  local dir, name = path:match('^(.*)/([^/]*)$')
  if not dir then return '/', path end
  return dir == '' and '/' or dir, name
end
B.split = split

local function by_name(a, b)
  if a.key ~= b.key then return a.key < b.key end
  return a.name < b.name
end

-- the folder `dir` ("/" = the link itself): { dirs = { {name, path, count} }, files = { {name, path, size} } };
-- `types` (a set of lower-case extensions, or nil for all) keeps only those files, and folders
-- count only those
function B.folder(ctx, key, dir, types)
  local prefix = dir == '/' and '/' or dir .. '/'
  local dirs, seen, files = {}, {}, {}
  each(ctx, key, function(path, size, id, k)
    if types and not types[ext(path)] then return end
    if path:sub(1, 1) == '!' then
      if dir == '/' then files[#files + 1] = { name = path:sub(2), path = path, size = size, id = id, key = k } end
      return
    end
    if path:sub(1, #prefix) ~= prefix then return end
    local rest = path:sub(#prefix + 1)
    local sub = rest:match('^([^/]+)/')
    if sub then
      local d = seen[sub]
      if not d then
        d = { name = sub, path = prefix .. sub, count = 0 }
        seen[sub] = d
        dirs[#dirs + 1] = d
      end
      d.count = d.count + 1
    else
      files[#files + 1] = { name = rest, path = path, size = size, id = id, key = k }
    end
  end)
  for _, d in ipairs(dirs) do d.key = fold.fold(d.name) end
  for _, f in ipairs(files) do if not f.key then f.key = fold.fold(f.name) end end
  table.sort(dirs, by_name)
  table.sort(files, by_name)
  for _, d in ipairs(dirs) do d.key = nil end      -- the fold keys were only for sorting
  for _, f in ipairs(files) do f.key = nil end
  return { dirs = dirs, files = files }
end

-- files whose folded name holds every folded word of `query`; at most `max`, and whether more matched
-- `within`: a folder ("/" or nil = the whole link); only files in it and its subfolders
function B.search(ctx, key, query, max, types, within)
  local prefix = (within and within ~= '/') and (within .. '/') or nil
  local words = {}
  for w in fold.fold(query):gmatch('%S+') do words[#words + 1] = w end
  local out, more = {}, false
  if #words == 0 then return out, false end
  each(ctx, key, function(path, size, id, k)
    if types and not types[ext(path)] then return end
    if prefix and path:sub(1, #prefix) ~= prefix then return end
    local dir, name = split(path)
    local f = k or fold.fold(name)
    for _, w in ipairs(words) do
      if not f:find(w, 1, true) then return end
    end
    if #out >= max then more = true; return true end
    out[#out + 1] = { name = name, path = path, dir = dir, size = size, id = id }
  end)
  return out, more
end

return B
