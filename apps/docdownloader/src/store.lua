-- The stored list of a link: every file as "path\tsize\tid\tkey\n" in an app file (id: the service's
-- file id, empty for Yandex; key: the name folded for search, made once here because folding every
-- name at each search is too slow on the reader). A relist writes the other
-- of two slots (list-<key>-a.txt / -b.txt) and only a finished relist switches the pointer file
-- list-<key>.txt ("a 4606"), so a failed relist keeps the old list. The files API has no rename.
local fold = require('fold')
local S = {}

local FLUSH = 200000      -- bytes buffered before an append (a write may be at most 262144)
local open = {}           -- key -> { slot, buf, n, size }

local function pointer(ctx, key)
  local s = ctx.files:read('list-' .. key .. '.txt')
  if not s then return nil end
  local slot, n = s:match('^([ab]) (%d+)')
  if not slot then return nil end
  return slot, tonumber(n)
end

local function slot_name(key, slot) return 'list-' .. key .. '-' .. slot .. '.txt' end

-- the current list file's name, or nil when the link was never listed
function S.file(ctx, key)
  local slot = pointer(ctx, key)
  return slot and slot_name(key, slot) or nil
end

-- files in the current list, or nil
function S.count(ctx, key)
  local _, n = pointer(ctx, key)
  return n
end

function S.begin(ctx, key)
  local cur = pointer(ctx, key)
  local slot = cur == 'a' and 'b' or 'a'
  ctx.files:remove(slot_name(key, slot))
  open[key] = { slot = slot, buf = {}, size = 0, n = 0 }
end

local function flush(ctx, key, o)
  if o.size == 0 then return true end
  local ok, err = ctx.files:append(slot_name(key, o.slot), table.concat(o.buf))
  o.buf, o.size = {}, 0
  return ok, err
end

-- id: the service's id of the file (Google Drive); Yandex lines have none
function S.add(ctx, key, path, size, id)
  local o = open[key]
  local name = path:match('([^/]*)$') or path
  if name:sub(1, 1) == '!' then name = name:sub(2) end
  local line = path .. '\t' .. tostring(math.tointeger(size) or 0) .. '\t' .. (id or '') .. '\t' .. fold.fold(name) .. '\n'
  o.buf[#o.buf + 1] = line
  o.size = o.size + #line
  o.n = o.n + 1
  if o.size >= FLUSH then return flush(ctx, key, o) end
  return true
end

-- makes the new list current; returns its file count, or nil, err
function S.commit(ctx, key)
  local o = open[key]
  local ok, err = flush(ctx, key, o)
  if not ok then S.abort(ctx, key); return nil, err end
  if o.n == 0 then ctx.files:write(slot_name(key, o.slot), '') end
  ok, err = ctx.files:write('list-' .. key .. '.txt', o.slot .. ' ' .. o.n .. '\n')
  open[key] = nil
  if not ok then return nil, err end
  return o.n
end

function S.abort(ctx, key)
  local o = open[key]
  if o then ctx.files:remove(slot_name(key, o.slot)) end
  open[key] = nil
end

-- forget the link's list (and its covers: names starting with "cov-<key>-")
function S.remove(ctx, key)
  open[key] = nil
  ctx.files:remove('list-' .. key .. '.txt')
  ctx.files:remove(slot_name(key, 'a'))
  ctx.files:remove(slot_name(key, 'b'))
  local all = ctx.files:list() or {}
  local pre = 'cov-' .. key .. '-'
  for _, f in ipairs(all) do
    if f.name:sub(1, #pre) == pre then ctx.files:remove(f.name) end
  end
end

-- a short key for a link: two small rolling hashes (no integer gets near 2^31 on the reader)
function S.key(link)
  local h1, h2 = 7, 11
  for i = 1, #link do
    local b = link:byte(i)
    h1 = (h1 * 31 + b) % 65521
    h2 = (h2 * 37 + b) % 65519
  end
  return string.format('%04x%04x', h1, h2)
end

return S
