-- vCard files (2.1, 3.0, 4.0) read a chunk at a time, and vCard 3.0 written for the QR code and the
-- export. Photos, logos and keys are skipped without being kept: an export with photos can be many MB.
local text = require('text')
local V = {}

local SKIP = { PHOTO = true, LOGO = true, SOUND = true, KEY = true }

-- split a structured value on the ; that are not escaped
local function split_semi(s)
  local out, cur, i, n = {}, {}, 1, #s
  while i <= n do
    local ch = s:sub(i, i)
    if ch == '\\' and i < n then cur[#cur + 1] = s:sub(i, i + 1); i = i + 2
    elseif ch == ';' then out[#out + 1] = table.concat(cur); cur = {}; i = i + 1
    else cur[#cur + 1] = ch; i = i + 1 end
  end
  out[#out + 1] = table.concat(cur)
  return out
end

local function unesc(s)
  return (s:gsub('\\(.)', function(ch)
    if ch == 'n' or ch == 'N' then return '\n' end
    return ch
  end))
end

local function qp(s)
  return (s:gsub('=\r?\n', ''):gsub('=(%x%x)', function(h) return string.char(tonumber(h, 16)) end))
end

-- the types named by the parameters: TYPE=CELL,VOICE / type=work / CELL (2.1) / TYPE="home,pref"
local function types(params)
  local t = {}
  for _, p in ipairs(params) do
    local k, v = p:match('^([^=]+)=(.*)$')
    if not k then v = p; k = 'TYPE' end
    if k:upper() == 'TYPE' then
      for w in v:gsub('"', ''):gmatch('[^,]+') do t[w:lower()] = true end
    end
  end
  return t
end

local function tel_type(t)
  if t.cell or t.mobile or t.iphone then return 'cell' end
  if t.work then return 'work' end
  if t.home then return 'home' end
  return 'other'
end

local function add(c, k, t, v)
  v = text.trim(v)
  if v ~= '' then c.fields[#c.fields + 1] = { k = k, t = t, v = v } end
end

-- one unfolded property line into the contact being read
local function property(P, line)
  local head, value = line:match('^([^:]*):(.*)$')
  if not head then return end
  local parts = {}
  for p in (head .. ';'):gmatch('([^;]*);') do parts[#parts + 1] = p end
  local name = table.remove(parts, 1):upper():gsub('^.*%.', '')   -- item1.TEL: the group goes
  if name == 'BEGIN' and value:upper():match('^VCARD') then P.c = { fields = {} }; return end
  if name == 'END' and value:upper():match('^VCARD') then
    local c = P.c
    P.c = nil
    if c and #c.fields > 0 then P.n = P.n + 1; P.on_contact(c) end
    return
  end
  local c = P.c
  if not c then return end
  local enc, charset = nil, nil
  for _, p in ipairs(parts) do
    local k, v = p:match('^([^=]+)=(.*)$')
    local u = (k or p):upper()
    if u == 'ENCODING' then enc = v:upper() elseif u == 'QUOTED-PRINTABLE' then enc = 'QUOTED-PRINTABLE'
    elseif u == 'BASE64' or u == 'B' then enc = 'B'
    elseif u == 'CHARSET' then charset = v:upper() end
  end
  if enc == 'B' or enc == 'BASE64' then return end
  if enc == 'QUOTED-PRINTABLE' then value = qp(value) end
  if charset and charset ~= 'UTF-8' and not utf8.len(value) then
    value = text.convert(value, (charset:match('1254') or charset:match('8859%-9')) and 'cp1254' or 'cp1252')
  end
  value = text.clean(value)
  local t = types(parts)
  if name == 'FN' then add(c, 'fn', '', unesc(value))
  elseif name == 'N' then
    local n = split_semi(value)
    local given = text.trim(unesc(n[2] or '') .. ' ' .. unesc(n[3] or ''))
    add(c, 'given', '', given)
    add(c, 'family', '', unesc(n[1] or ''))
  elseif name == 'ORG' then
    local o = {}
    for _, p in ipairs(split_semi(value)) do if text.trim(p) ~= '' then o[#o + 1] = unesc(p) end end
    add(c, 'org', '', table.concat(o, ', '))
  elseif name == 'TITLE' then add(c, 'title', '', unesc(value))
  elseif name == 'TEL' then add(c, 'tel', tel_type(t), unesc(value):gsub('^[Tt][Ee][Ll]:', ''))
  elseif name == 'EMAIL' then add(c, 'email', t.work and 'work' or t.home and 'home' or '', unesc(value):gsub('^[Mm][Aa][Ii][Ll][Tt][Oo]:', ''))
  elseif name == 'ADR' then
    local a = {}
    for _, p in ipairs(split_semi(value)) do if text.trim(p) ~= '' then a[#a + 1] = text.trim(unesc(p)) end end
    add(c, 'adr', t.work and 'work' or t.home and 'home' or '', table.concat(a, ', '))
  elseif name == 'URL' then add(c, 'url', '', unesc(value))
  elseif name == 'BDAY' then add(c, 'bday', '', unesc(value))
  elseif name == 'NOTE' then add(c, 'note', '', unesc(value))
  end
end

local function is_qp(line)
  local head = line:match('^([^:]*):')
  return head and head:upper():find('QUOTED%-PRINTABLE') ~= nil
end

local function logical(P, line)
  if P.skip then return end
  property(P, line)
end

local function physical(P, line)
  line = line:gsub('\r$', '')
  if P.cur and P.qp_more then                       -- a quoted-printable soft line break
    P.cur = P.cur:sub(1, -2) .. line
    P.qp_more = line:sub(-1) == '='
    return
  end
  local ch = line:sub(1, 1)
  if (ch == ' ' or ch == '\t') and P.cur then       -- a folded line goes on
    if not P.skip then P.cur = P.cur .. line:sub(2) end
    return
  end
  if P.cur then logical(P, P.cur) end
  if line == '' then P.cur = nil; return end
  local name = (line:match('^([^:;]*)') or ''):upper():gsub('^.*%.', '')
  P.skip = SKIP[name] or false
  P.cur = P.skip and '' or line
  P.qp_more = (not P.skip) and is_qp(line) and line:sub(-1) == '='
end

-- a reader: feed it text (UTF-8) as it comes, then finish; on_contact gets each contact
function V.reader(on_contact)
  local P = { on_contact = on_contact, n = 0, buf = '' }
  function P:feed(s)
    local b = self.buf .. s
    local last = 1
    for line, e in b:gmatch('([^\n]*)\n()') do physical(self, line); last = e end
    self.buf = b:sub(last)
  end
  function P:finish()
    if self.buf ~= '' then physical(self, self.buf); self.buf = '' end
    if self.cur then logical(self, self.cur); self.cur = nil end
  end
  return P
end

-- all contacts of a whole text (tests, small files)
function V.parse(s)
  local out = {}
  local P = V.reader(function(c) out[#out + 1] = c end)
  P:feed(s)
  P:finish()
  return out
end

------------------------------------------------------------------ writing

local function e(s) return (tostring(s):gsub('\\', '\\\\'):gsub(',', '\\,'):gsub(';', '\\;'):gsub('\r?\n', '\\n')) end

-- vCard 3.0 of a contact; leave: kinds left out (the QR code drops the note first when it is too long)
function V.encode(c, name, leave)
  leave = leave or {}
  local L = { 'BEGIN:VCARD', 'VERSION:3.0' }
  local given, family = '', ''
  for _, f in ipairs(c.fields) do
    if f.k == 'given' and given == '' then given = f.v elseif f.k == 'family' and family == '' then family = f.v end
  end
  if given == '' and family == '' then given = name end
  L[#L + 1] = 'N:' .. e(family) .. ';' .. e(given) .. ';;;'
  L[#L + 1] = 'FN:' .. e(name)
  for _, f in ipairs(c.fields) do
    if not leave[f.k] then
      if f.k == 'org' then L[#L + 1] = 'ORG:' .. e(f.v)
      elseif f.k == 'title' then L[#L + 1] = 'TITLE:' .. e(f.v)
      elseif f.k == 'tel' then
        local t = ({ cell = 'CELL', work = 'WORK', home = 'HOME' })[f.t]
        L[#L + 1] = 'TEL' .. (t and (';TYPE=' .. t) or '') .. ':' .. e(f.v)
      elseif f.k == 'email' then
        local t = ({ work = 'WORK', home = 'HOME' })[f.t]
        L[#L + 1] = 'EMAIL;TYPE=INTERNET' .. (t and (',' .. t) or '') .. ':' .. e(f.v)
      elseif f.k == 'adr' then
        local t = ({ work = 'WORK', home = 'HOME' })[f.t]
        L[#L + 1] = 'ADR' .. (t and (';TYPE=' .. t) or '') .. ':;;' .. e(f.v) .. ';;;;'
      elseif f.k == 'url' then L[#L + 1] = 'URL:' .. e(f.v)
      elseif f.k == 'bday' then L[#L + 1] = 'BDAY:' .. e(f.v)
      elseif f.k == 'note' then L[#L + 1] = 'NOTE:' .. e(f.v)
      end
    end
  end
  L[#L + 1] = 'END:VCARD'
  return table.concat(L, '\r\n') .. '\r\n'
end

return V
