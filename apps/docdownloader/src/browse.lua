-- Folders and search over a link's stored list, read in 64 KB pieces so the whole list never sits
-- in memory. Names are compared folded (case and accents off; Turkish and Cyrillic included).
local fold = require('fold')
local store = require('store')
local B = {}

local CHUNK = 65536
local SORT_MAX = 300      -- folders with at most this many files are sorted by name; bigger ones keep
                          -- the server's order (sorting thousands of names is too slow on the reader)
B.stats = { parsed = 0 }  -- lines parsed into rows (tests check that views stay lazy)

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
local function slow_folder(ctx, key, dir, types)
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
  return { dirs = dirs, files = files, nfiles = #files, file = function(i) return files[i] end }
end

-- files whose folded name holds every folded word of `query`; at most `max`, and whether more matched
-- `within`: a folder ("/" or nil = the whole link); only files in it and its subfolders
local function slow_search(ctx, key, words, max, types, prefix)
  local out, more = {}, false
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

---------------------------------------------------------------- with the folder index

local function read_all(ctx, name)
  local parts, off = {}, 0
  while true do
    local s = ctx.files:read(name, off, CHUNK)
    if not s or s == '' then break end
    parts[#parts + 1] = s
    off = off + #s
    if #s < CHUNK then break end
  end
  return table.concat(parts)
end

local function index(ctx, key)
  local name = store.dirs_file(ctx, key)
  if not name then return nil end
  local out = {}
  for dpath, dn, doff, dlen, exts in read_all(ctx, name):gmatch('([^\t\n]*)\t(%d+)\t(%d+)\t(%d+)\t([^\n]*)\n') do
    local ec = {}
    for e, c in exts:gmatch('([^:,]*):(%d+)') do ec[e] = tonumber(c) end
    out[#out + 1] = { path = dpath, n = tonumber(dn), off = tonumber(doff), len = tonumber(dlen), ext = ec }
  end
  return out
end

local function count_of(r, types)
  if not types then return r.n end
  local c = 0
  for e in pairs(types) do c = c + (r.ext[e] or 0) end
  return c
end

-- one stored line -> a row
local function row_of(line)
  B.stats.parsed = B.stats.parsed + 1
  local path, size, id, k = line:match('^([^\t]*)\t(%d+)\t([^\t]*)\t(.*)$')
  if not path then return nil end
  local dir, name = split(path)
  return { name = name, path = path, dir = dir, size = tonumber(size), id = id ~= '' and id or nil, key = k }
end

-- offsets and lengths of the lines in [from, to) of the list, of the given types; only the reader's
-- own string search runs per line here, nothing is parsed
local function lines_in(ctx, list, from, to, types, rows)
  local offs, lens = {}, {}
  local at = from
  while at < to do
    if ctx.budget then ctx.budget:extend() end
    local s = ctx.files:read(list, at, math.min(CHUNK, to - at))
    if not s or s == '' then break end
    local pos, last = 1, nil
    while true do
      local e = s:find('\n', pos, true)
      if not e then break end
      local ok = true
      if types then
        local t = s:find('\t', pos, true)
        local ex = t and s:sub(pos, t - 1):match('%.([^./]+)$')
        ok = ex ~= nil and types[ex:lower()] == true
      end
      if ok then
        if rows then
          local r = row_of(s:sub(pos, e - 1))
          if r then rows[#rows + 1] = r end
        else
          offs[#offs + 1] = at + pos - 1; lens[#lens + 1] = e - pos
        end
      end
      pos = e + 1
      last = e
    end
    if not last then break end          -- a line longer than a piece: not ours to read
    at = at + last
  end
  return offs, lens
end

-- the folder `dir` ("/" = the link itself): { dirs = { {name, path, count} }, nfiles, file(i) };
-- `types` (a set of lower-case extensions, or nil for all) keeps only those files, and folders count
-- only those (folders without any are left out)
function B.folder(ctx, key, dir, types)
  local idx = index(ctx, key)
  if not idx then return slow_folder(ctx, key, dir, types) end
  local list = store.file(ctx, key)
  local prefix = dir == '/' and '/' or dir .. '/'
  local dirs, seen, me = {}, {}, nil
  for _, r in ipairs(idx) do
    if r.path == dir then me = r
    elseif r.path:sub(1, #prefix) == prefix then
      local name = r.path:sub(#prefix + 1):match('^([^/]+)')
      local d = seen[name]
      if not d then
        d = { name = name, path = prefix .. name, count = 0 }
        seen[name] = d
        dirs[#dirs + 1] = d
      end
      d.count = d.count + count_of(r, types)
    end
  end
  local shown = {}
  for _, d in ipairs(dirs) do if d.count > 0 then d.key = fold.fold(d.name); shown[#shown + 1] = d end end
  table.sort(shown, by_name)
  for _, d in ipairs(shown) do d.key = nil end
  local view = { dirs = shown, nfiles = 0, file = function() return nil end }
  if not me or me.len == 0 then return view end
  if me.n <= SORT_MAX then
    -- a small folder: its rows parsed from the part read, sorted by name
    local files = {}
    lines_in(ctx, list, me.off, me.off + me.len, types, files)
    table.sort(files, by_name)
    view.nfiles = #files
    view.file = function(i) return files[i] end
    return view
  end
  local offs, lens = lines_in(ctx, list, me.off, me.off + me.len, types)
  view.nfiles = #offs
  -- a big folder: rows read when shown
  local cache = {}
  view.file = function(i)
    local r = cache[i]
    if r == nil and offs[i] then
      r = row_of(ctx.files:read(list, offs[i], lens[i]) or '') or false
      cache[i] = r
    end
    return r or nil
  end
  return view
end

-- files whose folded name holds every folded word of `query`; at most `max`, and whether more matched;
-- `within`: a folder ("/" or nil = the whole link): only files in it and its subfolders. With the
-- folder index, the reader's own string search jumps from match to match of the longest word.
function B.search(ctx, key, query, max, types, within)
  local prefix = (within and within ~= '/') and (within .. '/') or nil
  local words = {}
  for w in fold.fold(query):gmatch('%S+') do words[#words + 1] = w end
  if #words == 0 then return {}, false end
  local list = store.file(ctx, key)
  if not list or not store.dirs_file(ctx, key) then return slow_search(ctx, key, words, max, types, prefix) end
  local w1 = words[1]
  for _, w in ipairs(words) do if #w > #w1 then w1 = w end end
  local out, more = {}, false
  local at = 0
  while true do
    if ctx.budget then ctx.budget:extend() end
    local s = ctx.files:read(list, at, CHUNK)
    if not s or s == '' then break end
    local lastnl = nil
    do local p = 1; while true do local e = s:find('\n', p, true); if not e then break end; lastnl = e; p = e + 1 end end
    if not lastnl then break end
    local pos, ls = 1, 1
    while true do
      local p = s:find(w1, pos, true)
      if not p or p > lastnl then break end
      local e = s:find('\n', p, true)
      -- the start of the line holding p
      while true do
        local nl = s:find('\n', ls, true)
        if not nl or nl >= p then break end
        ls = nl + 1
      end
      local line = s:sub(ls, e - 1)
      local k = line:match('\t([^\t]*)$')
      if k and k:find(w1, 1, true) then
        local good = true
        for _, w in ipairs(words) do if not k:find(w, 1, true) then good = false; break end end
        if good then
          local r = row_of(line)
          if r and (not prefix or r.path:sub(1, #prefix) == prefix)
            and (not types or types[(r.name:match('%.([^./]+)$') or ''):lower()]) then
            if #out >= max then more = true; return out, more end
            r.key = nil
            out[#out + 1] = r
          end
        end
      end
      pos, ls = e + 1, e + 1
    end
    if #s < CHUNK then break end
    at = at + lastnl
  end
  return out, more
end

return B
