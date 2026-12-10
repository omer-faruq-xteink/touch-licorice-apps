-- A contact: { fields = { { k = kind, t = type, v = value }, ... } }. Kinds: fn (full name), given,
-- family, org, title, tel, email, adr, url, bday, note. Types: tel cell/work/home/other, email
-- work/home/'' and adr work/home/''. Saved one contact a line: fields split by tabs, each
-- "kind:type=value" with \t \n \\ escaped, in private files of at most 200 KB (book1.txt, ...).
local fold = require('fold')
local B = {}

B.KINDS = {
  { id = 'name', label = 'Full name', k = 'fn' },
  { id = 'given', label = 'First name', k = 'given' },
  { id = 'family', label = 'Last name', k = 'family' },
  { id = 'cell', label = 'Mobile', k = 'tel', t = 'cell' },
  { id = 'tel_work', label = 'Work phone', k = 'tel', t = 'work' },
  { id = 'tel_home', label = 'Home phone', k = 'tel', t = 'home' },
  { id = 'tel', label = 'Phone', k = 'tel', t = 'other' },
  { id = 'email', label = 'Email', k = 'email', t = '' },
  { id = 'email_work', label = 'Work email', k = 'email', t = 'work' },
  { id = 'org', label = 'Company', k = 'org' },
  { id = 'title', label = 'Job title', k = 'title' },
  { id = 'adr', label = 'Address', k = 'adr', t = '' },
  { id = 'url', label = 'Website', k = 'url' },
  { id = 'bday', label = 'Birthday', k = 'bday' },
  { id = 'note', label = 'Note', k = 'note' },
}
B.BY_ID = {}
for _, d in ipairs(B.KINDS) do B.BY_ID[d.id] = d end

local ORDER = { fn = 1, given = 2, family = 3, org = 4, title = 5, tel = 6, email = 7, adr = 8, url = 9, bday = 10, note = 11 }

function B.label(f)
  if f.k == 'tel' then
    return ({ cell = 'Mobile', work = 'Work phone', home = 'Home phone' })[f.t] or 'Phone'
  elseif f.k == 'email' then return f.t == 'work' and 'Work email' or f.t == 'home' and 'Home email' or 'Email'
  elseif f.k == 'adr' then return f.t == 'work' and 'Work address' or f.t == 'home' and 'Home address' or 'Address'
  end
  return ({ fn = 'Full name', given = 'First name', family = 'Last name', org = 'Company', title = 'Job title',
    url = 'Website', bday = 'Birthday', note = 'Note' })[f.k] or f.k
end

function B.get(c, k)
  for _, f in ipairs(c.fields) do if f.k == k and f.v ~= '' then return f.v end end
  return nil
end

function B.name(c)
  local fn = B.get(c, 'fn')
  if fn then return fn end
  local g, f = B.get(c, 'given'), B.get(c, 'family')
  if g or f then return (((g or '') .. ' ' .. (f or '')):gsub('^ ', ''):gsub(' $', '')) end
  return B.get(c, 'org') or B.get(c, 'tel') or B.get(c, 'email') or '(no name)'
end

-- the second line of a list row
function B.sub(c)
  local tel, org, email = B.get(c, 'tel'), B.get(c, 'org'), B.get(c, 'email')
  local name = B.name(c)
  local parts = {}
  if tel and tel ~= name then parts[#parts + 1] = tel end
  if org and org ~= name then parts[#parts + 1] = org
  elseif email and email ~= name then parts[#parts + 1] = email end
  return table.concat(parts, ' · ')
end

-- fields in a steady order: names, company, phones, emails, ...; the same kinds keep their order
function B.tidy(c)
  for i, f in ipairs(c.fields) do f.i = i end
  table.sort(c.fields, function(a, b)
    local oa, ob = ORDER[a.k] or 99, ORDER[b.k] or 99
    if oa ~= ob then return oa < ob end
    return a.i < b.i
  end)
  for _, f in ipairs(c.fields) do f.i = nil end
  return c
end

local function esc(s) return (s:gsub('\\', '\\\\'):gsub('\t', '\\t'):gsub('\r?\n', '\\n')) end
local function unesc(s)
  return (s:gsub('\\(.)', function(ch) return ch == 't' and '\t' or ch == 'n' and '\n' or ch end))
end

function B.to_line(c)
  local out = {}
  for _, f in ipairs(c.fields) do
    if f.v and f.v ~= '' then out[#out + 1] = f.k .. ':' .. (f.t or '') .. '=' .. esc(f.v) end
  end
  return table.concat(out, '\t')
end

function B.from_line(s)
  local c = { fields = {} }
  for part in (s .. '\t'):gmatch('([^\t]*)\t') do
    local k, t, v = part:match('^(%a+):(%a*)=(.*)$')
    if k then c.fields[#c.fields + 1] = { k = k, t = t, v = unesc(v) } end
  end
  return c
end

local function digits(s) return (tostring(s or ''):gsub('%D', '')) end

-- one entry of the list: the line and what the list, sorting and search need
function B.entry(c)
  local name = B.name(c)
  return { line = B.to_line(c), name = name, sort = fold.fold(name), sub = B.sub(c),
    dup = fold.fold(name) .. '|' .. digits(B.get(c, 'tel')):sub(-9) .. '|' .. (B.get(c, 'email') or ''):lower() }
end

function B.sort(list)
  table.sort(list, function(a, b)
    if a.sort ~= b.sort then return a.sort < b.sort end
    return a.line < b.line
  end)
end

-- search: every word of the query in the folded name, company or email, or the digits in a phone
function B.matches(e, words, num)
  if not e.hay then
    local c = B.from_line(e.line)
    local h, d = { e.sort }, {}
    for _, f in ipairs(c.fields) do
      if f.k == 'tel' then d[#d + 1] = digits(f.v)
      elseif f.k == 'org' or f.k == 'email' or f.k == 'title' or f.k == 'given' or f.k == 'family' then h[#h + 1] = fold.fold(f.v) end
    end
    e.hay, e.digits = table.concat(h, ' '), table.concat(d, ' ')
  end
  for _, w in ipairs(words) do
    if not e.hay:find(w, 1, true) then
      if not (num and #num >= 3 and e.digits:find(num, 1, true)) then return false end
    end
  end
  return true
end

function B.search(list, q)
  local words = {}
  for w in fold.fold(q):gmatch('%S+') do words[#words + 1] = w end
  local num = digits(q)
  if #num < 3 or #num < #q:gsub('[%s%-%+%(%)%.]', '') then num = nil end   -- only a number counts as one
  local out = {}
  for _, e in ipairs(list) do if #words == 0 or B.matches(e, words, num) then out[#out + 1] = e end end
  return out
end

------------------------------------------------------------------ storage

local CHUNK = 200000

local function read(name)
  local ok, s = pcall(function() return ctx.storage:read(name) end)
  return (ok and type(s) == 'string') and s or nil
end

-- the saved contacts as entries, sorted
function B.load()
  local list = {}
  local n = tonumber((read('book.txt') or ''):match('files=(%d+)')) or 0
  for i = 1, n do
    for line in (read('book' .. i .. '.txt') or ''):gmatch('[^\n]+') do
      list[#list + 1] = B.entry(B.from_line(line))
    end
  end
  B.sort(list)
  return list
end

-- true when every file was written
function B.save(list)
  local files, cur, size = {}, {}, 0
  for _, e in ipairs(list) do
    if size + #e.line + 1 > CHUNK and #cur > 0 then files[#files + 1] = table.concat(cur, '\n') .. '\n'; cur, size = {}, 0 end
    cur[#cur + 1] = e.line
    size = size + #e.line + 1
  end
  if #cur > 0 then files[#files + 1] = table.concat(cur, '\n') .. '\n' end
  local old = tonumber((read('book.txt') or ''):match('files=(%d+)')) or 0
  for i, s in ipairs(files) do
    local ok, r = pcall(function() return ctx.storage:write('book' .. i .. '.txt', s) end)
    if not ok or not r then return false end
  end
  pcall(function() ctx.storage:write('book.txt', 'files=' .. #files .. '\ncount=' .. #list .. '\n') end)
  for i = #files + 1, old do pcall(function() ctx.storage:remove('book' .. i .. '.txt') end) end
  return true
end

return B
