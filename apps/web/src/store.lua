-- Web's files, as text (the app reads and writes them with ctx.storage):
--
--   search.txt     engine=langsearch, keep=10, then <engine>.<option>=<value> lines
--   bookmarks.txt, history.txt (pages), searches.txt (past searches)   url \t title \t day lines
--   saved.txt      the saved result lists, newest first: file \t query \t engine \t day
--   r<k>.txt       one saved list: query \t engine \t day \t page \t has_more, then
--                  title \t url \t site \t snippet \t detail \t date lines
--
-- No %s / %w classes: they may match bytes of UTF-8 letters under some C locales.

local S = {}
S.PAGES, S.SEARCHES = 100, 30
S.KEEP_MIN, S.KEEP_MAX, S.KEEP = 1, 30, 10
S.ENGINE = 'langsearch'

local function clean(v) return (tostring(v == nil and '' or v):gsub('[\t\r\n]', ' ')) end
local function trim(s) return (tostring(s or ''):gsub('^[ \t\r\n]+', ''):gsub('[ \t\r\n]+$', '')) end
local function fields(line)
  local t = {}
  for f in (line .. '\t'):gmatch('([^\t]*)\t') do t[#t + 1] = f end
  return t
end
local function lines(text) return tostring(text or ''):gmatch('[^\r\n]+') end

-- ---- search.txt
function S.parse_search(text)
  local t = { engine = S.ENGINE, keep = S.KEEP }
  for line in lines(text) do
    local k, v = line:match('^([%a_][%w_%.]*)=(.*)$')
    if k == 'engine' then t.engine = trim(v) ~= '' and trim(v) or S.ENGINE
    elseif k == 'keep' then
      local n = tonumber(trim(v))
      t.keep = n and math.max(S.KEEP_MIN, math.min(S.KEEP_MAX, math.floor(n))) or S.KEEP
    elseif k then
      local e, o = k:match('^([%a_]+)%.([%a_]+)$')
      if e then t[e] = t[e] or {}; t[e][o] = trim(v) end
    end
  end
  return t
end

function S.search_text(t)
  local out = { 'engine=' .. clean(t.engine or S.ENGINE), 'keep=' .. tostring(t.keep or S.KEEP) }
  local engines = {}
  for e, opts in pairs(t) do if type(opts) == 'table' then engines[#engines + 1] = e end end
  table.sort(engines)
  for _, e in ipairs(engines) do
    local keys = {}
    for o in pairs(t[e]) do keys[#keys + 1] = o end
    table.sort(keys)
    for _, o in ipairs(keys) do out[#out + 1] = e .. '.' .. o .. '=' .. clean(t[e][o]) end
  end
  return table.concat(out, '\n') .. '\n'
end

-- ---- url \t title \t day lists
function S.parse_list(text)
  local out = {}
  for line in lines(text) do
    local f = fields(line)
    if f[1] and f[1] ~= '' then out[#out + 1] = { url = f[1], title = f[2] or '', day = f[3] or '', extra = f[4] or '' } end
  end
  return out
end

function S.list_text(items)
  local out = {}
  for _, it in ipairs(items) do
    local ex = (it.extra ~= nil and it.extra ~= '') and ('\t' .. clean(it.extra)) or ''
    out[#out + 1] = clean(it.url) .. '\t' .. clean(it.title) .. '\t' .. clean(it.day) .. ex
  end
  return table.concat(out, '\n') .. (#out > 0 and '\n' or '')
end

function S.push(items, item, max, same)
  same = same or function(a, b) return a.url == b.url end
  local out = { item }
  for _, it in ipairs(items) do
    if #out >= max then break end
    if not same(it, item) then out[#out + 1] = it end
  end
  return out
end

-- ---- saved result lists
function S.result_text(r)
  local out = { table.concat({ clean(r.query), clean(r.engine), clean(r.day), tostring(r.page or 1), r.has_more and '1' or '0' }, '\t') }
  for _, it in ipairs(r.items or {}) do
    out[#out + 1] = table.concat({ clean(it.title), clean(it.url), clean(it.site), clean(it.snippet), clean(it.detail), clean(it.date) }, '\t')
  end
  return table.concat(out, '\n') .. '\n'
end

function S.parse_result(text)
  local r = nil
  for line in lines(text) do
    local f = fields(line)
    if not r then
      if #f < 5 or f[1] == '' then return nil end
      r = { query = f[1], engine = f[2], day = f[3], page = tonumber(f[4]) or 1, has_more = f[5] == '1', items = {} }
    elseif f[2] and f[2] ~= '' then
      r.items[#r.items + 1] = { title = f[1], url = f[2], site = f[3] or '', snippet = f[4] or '', detail = f[5] or f[4] or '', date = f[6] or '' }
    end
  end
  return r
end

function S.parse_index(text)
  local out = {}
  for line in lines(text) do
    local f = fields(line)
    if f[1] and f[1]:match('^r%d+%.txt$') then out[#out + 1] = { file = f[1], query = f[2] or '', engine = f[3] or '', day = f[4] or '' } end
  end
  return out
end

function S.index_text(idx)
  local out = {}
  for _, e in ipairs(idx) do out[#out + 1] = table.concat({ e.file, clean(e.query), clean(e.engine), clean(e.day) }, '\t') end
  return table.concat(out, '\n') .. (#out > 0 and '\n' or '')
end

-- keep at most n lists: index, the files of the dropped ones
function S.trim_index(idx, n)
  local out, dropped = {}, {}
  for i, e in ipairs(idx) do
    if i <= n then out[#out + 1] = e else dropped[#dropped + 1] = e.file end
  end
  return out, dropped
end

-- r goes on top: index, its file, the files of the lists that had to go
function S.keep_result(idx, r, n)
  local file, rest = nil, {}
  for _, e in ipairs(idx) do
    if not file and e.query == r.query and e.engine == r.engine then file = e.file else rest[#rest + 1] = e end
  end
  local kept, dropped = S.trim_index(rest, n - 1)
  if not file then
    local used = {}
    for _, e in ipairs(kept) do used[e.file] = true end
    for k = 1, n do
      if not used['r' .. k .. '.txt'] then file = 'r' .. k .. '.txt'; break end
    end
  end
  local out = { { file = file, query = r.query, engine = r.engine, day = r.day or '' } }
  for _, e in ipairs(kept) do out[#out + 1] = e end
  local gone = {}
  for _, f in ipairs(dropped) do if f ~= file then gone[#gone + 1] = f end end
  return out, file, gone
end

-- ---- an address typed in the search box: the URL to open, or nil for a query
function S.is_address(s)
  s = trim(s)
  if s == '' or s:find('[ \t]') then return nil end
  if s:match('^[Hh][Tt][Tt][Pp][Ss]?://[^/]') then return s end
  local host, path = s:match('^([^/?#]+)(.*)$')
  if not host then return nil end
  local name = host:gsub(':%d+$', '')                    -- example.com:8080
  if not (name:match('^[A-Za-z0-9%-]+%.[A-Za-z0-9%-%.]*[A-Za-z][A-Za-z0-9%-]*$') and name:match('%.[A-Za-z][A-Za-z]+$')) then return nil end
  -- a file name alone (node.js, README.md) is a query; with a path or a port it is an address
  local ext = name:match('%.([A-Za-z]+)$'):lower()
  if path == '' and name == host and S.FILE_EXT[ext] then return nil end
  return 'https://' .. s
end
S.FILE_EXT = {}
for e in ('js md html htm txt py lua json pdf css php xml csv java ts go rs cpp c h sh exe zip png jpg jpeg gif mp3 mp4 doc docx '
    .. 'xls xlsx ppt pptx epub yml yaml toml ini log'):gmatch('%a+') do S.FILE_EXT[e] = true end

return S
