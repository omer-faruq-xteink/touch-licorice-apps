-- CSV files (Google Contacts, Outlook, Excel, hand-made) read a chunk at a time, the column each
-- value goes to guessed from the header, and a row turned into a contact.
local text = require('text')
local fold = require('fold')
local book = require('book')
local C = {}

-- the separator of the first line: , ; or tab, whichever it has most of (outside quotes)
function C.sniff(head)
  local line = head:match('^[^\n]*') or ''
  line = line:gsub('"[^"]*"', '')
  local best, n = ',', -1
  for _, d in ipairs({ ',', ';', '\t' }) do
    local _, k = line:gsub(d == '\t' and '\t' or '%' .. d, '')
    if k > n then best, n = d, k end
  end
  return best
end

-- a reader: feed it bytes as they come, then finish; on_row gets each row as a list of cells
function C.reader(delim, on_row)
  local P = { inq = false, cell = {}, row = {}, cr = false, pend = '', n = 0 }
  local spec = '[' .. (delim == '\t' and '\t' or '%' .. delim) .. '"\r\n]'
  local function end_cell()
    P.row[#P.row + 1] = table.concat(P.cell)
    P.cell = {}
  end
  local function end_row()
    end_cell()
    local r = P.row
    P.row = {}
    if #r > 1 or r[1] ~= '' then P.n = P.n + 1; on_row(r) end
  end
  function P:feed(s)
    local b = self.pend .. s
    self.pend = ''
    local i, n = 1, #b
    while i <= n do
      if self.cr then
        self.cr = false
        if b:sub(i, i) == '\n' then i = i + 1 end
      elseif self.inq then
        local j = b:find('"', i, true)
        if not j then self.cell[#self.cell + 1] = b:sub(i); i = n + 1
        elseif j == n then self.cell[#self.cell + 1] = b:sub(i, j - 1); self.pend = '"'; i = n + 1   -- "" or the end? the next chunk says
        elseif b:sub(j + 1, j + 1) == '"' then self.cell[#self.cell + 1] = b:sub(i, j); i = j + 2
        else self.cell[#self.cell + 1] = b:sub(i, j - 1); self.inq = false; i = j + 1 end
      else
        local j = b:find(spec, i)
        if not j then self.cell[#self.cell + 1] = b:sub(i); i = n + 1
        else
          local ch = b:sub(j, j)
          self.cell[#self.cell + 1] = b:sub(i, j - 1)
          i = j + 1
          if ch == '"' then self.inq = true
          elseif ch == delim then end_cell()
          else end_row(); self.cr = ch == '\r' end
        end
      end
    end
  end
  function P:finish()
    if self.pend == '"' then self.pend = ''; self.inq = false end
    if self.inq or #self.cell > 0 or #self.row > 0 then end_row() end
  end
  return P
end

function C.parse(s, delim)
  local out = {}
  local P = C.reader(delim or C.sniff(s), function(r) out[#out + 1] = r end)
  P:feed(s)
  P:finish()
  return out
end

-- a row kept as one string: a 40-column export of 1000 contacts as tables would not fit in memory
local US = '\31'
function C.pack(r)
  local last = #r
  while last > 0 and r[last] == '' do last = last - 1 end
  return table.concat(r, US, 1, last)
end
function C.unpack(s)
  local r = {}
  for c in (s .. US):gmatch('([^' .. US .. ']*)' .. US) do r[#r + 1] = c end
  return r
end

------------------------------------------------------------------ the columns

local function words(h)
  local w = {}
  for x in fold.fold(h):gmatch('%S+') do w[x] = true end
  return w
end
local function any(w, list)
  for _, x in ipairs(list) do if w[x] then return true end end
  return false
end
local function has(h, list)
  for _, x in ipairs(list) do if h:find(x, 1, true) then return true end end
  return false
end

-- the kind a header names (book.KINDS ids, or 'skip') and, for an address, its type
local function guess_one(header, all)
  local h = fold.fold(header)
  local w = words(header)
  if h == '' then return 'skip' end
  if any(w, { 'type', 'label', 'etiket', 'tur', 'yomi', 'phonetic', 'prefix', 'suffix', 'nickname', 'initials',
    'gender', 'language', 'hobby', 'priority', 'sensitivity', 'mileage', 'billing', 'categories', 'group',
    'groups', 'membership', 'photo', 'file', 'directory', 'account', 'manager', 'assistant', 'spouse',
    'children', 'anniversary', 'location', 'office', 'department', 'profession', 'referred', 'user', 'keywords',
    'id', 'pobox', 'box', 'custom', 'relation', 'event', 'im', 'sip' }) then return 'skip' end
  local work = any(w, { 'work', 'business', 'office', 'is', 'company', 'sirket' })
  local home = any(w, { 'home', 'ev', 'personal', 'private' })
  if has(h, { 'mail', 'posta' }) then return work and 'email_work' or 'email' end
  if has(h, { 'phone', 'tel', 'mobile', 'cell', 'gsm', 'cep', 'fax', 'pager', 'faks' }) then
    if any(w, { 'mobile', 'cell', 'cep', 'gsm', 'cellular' }) then return 'cell' end
    if any(w, { 'fax', 'faks', 'pager', 'telex', 'isdn', 'tty' }) then return 'skip' end
    if work then return 'tel_work' end
    if home then return 'tel_home' end
    return 'tel'
  end
  if any(w, { 'middle', 'additional' }) then return 'skip' end
  if h == 'ad soyad' or h == 'adi soyadi' or h == 'ad soyadi' or h == 'isim soyisim' or h == 'full name' then return 'name' end
  if has(h, { 'first name', 'given name', 'firstname', 'givenname' }) or h == 'ad' or h == 'adi' or h == 'isim' or h == 'first' or h == 'forename' then return 'given' end
  if has(h, { 'last name', 'family name', 'surname', 'lastname', 'familyname', 'soyad', 'soyisim' }) or h == 'last' then return 'family' end
  if has(h, { 'job title', 'position', 'unvan', 'gorev', 'jobtitle' }) or h:find('organization %d* ?title') or h:find('organization title') then return 'title' end
  if h == 'title' then return all.job_title and 'skip' or 'title' end     -- Outlook's Title is Mr. / Ms.
  if has(h, { 'company', 'organization', 'organisation', 'sirket', 'firma', 'kurum' }) then return 'org' end
  if has(h, { 'name', 'isim', 'ad soyad', 'adi soyadi', 'contact', 'kisi' }) then return 'name' end
  if has(h, { 'web', 'url', 'site', 'homepage', 'home page' }) then return 'url' end
  if has(h, { 'birthday', 'birth', 'dogum' }) then return 'bday' end
  if has(h, { 'note', 'aciklama', 'notlar', 'comment', 'yorum' }) or h == 'not' then return 'note' end
  if has(h, { 'address', 'adres', 'street', 'city', 'postal', 'zip', 'country', 'region', 'state', 'sehir',
    'ilce', 'posta kodu', 'ulke', 'mahalle', 'cadde', 'sokak', 'formatted', 'province' }) then
    return 'adr', work and 'work' or home and 'home' or ''
  end
  return 'skip'
end

-- for every column: { id = kind or 'skip', t = address type, label_col = the column naming the type
-- of a Google "Phone 1 - Value" }
function C.guess(headers)
  local all = {}
  for _, hd in ipairs(headers) do if fold.fold(hd):find('job title', 1, true) then all.job_title = true end end
  local maps, index = {}, {}
  for i, hd in ipairs(headers) do index[fold.fold(hd)] = i end
  for i, hd in ipairs(headers) do
    local id, t = guess_one(hd, all)
    local m = { id = id, t = t }
    local f = fold.fold(hd)
    if f:match(' value$') then
      local base = f:gsub(' value$', '')
      m.label_col = index[base .. ' type'] or index[base .. ' label']
    end
    maps[i] = m
  end
  -- Google's "Address 1 - Formatted" is the whole address: its Street, City, ... columns would repeat it
  for i, hd in ipairs(headers) do
    local f = fold.fold(hd)
    if maps[i].id == 'adr' and f:match(' formatted$') then
      local base = f:gsub(' formatted$', '') .. ' '
      for j, hd2 in ipairs(headers) do
        if j ~= i and maps[j].id == 'adr' and fold.fold(hd2):sub(1, #base) == base then maps[j].id = 'skip' end
      end
    end
  end
  return maps
end

local function tel_type_of(label)
  local w = words(label or '')
  if any(w, { 'mobile', 'cell', 'cep', 'iphone' }) then return 'cell' end
  if any(w, { 'work', 'business', 'is' }) then return 'work' end
  if any(w, { 'home', 'ev' }) then return 'home' end
  return nil
end

-- a row (cells) into a contact with the maps; enc: the encoding of the cells. nil when it has nothing
function C.to_contact(cells, maps, enc)
  local c = { fields = {} }
  local joined, order = {}, {}
  local function put(k, t, v, sep)
    local key = k .. ':' .. (t or '')
    if joined[key] then joined[key].v = joined[key].v .. sep .. v
    else
      local f = { k = k, t = t or '', v = v }
      joined[key] = f
      order[#order + 1] = f
    end
  end
  for i, m in ipairs(maps) do
    local raw = cells[i]
    if m.id ~= 'skip' and raw and raw ~= '' then
      local v = text.trim(text.clean(raw, enc))
      if v ~= '' then
        local d = book.BY_ID[m.id]
        if d.k == 'tel' or d.k == 'email' then
          local t = d.t
          if m.label_col and cells[m.label_col] then
            local lt = tel_type_of(text.clean(cells[m.label_col], enc))
            if d.k == 'tel' then t = lt or t elseif lt == 'work' or lt == 'home' then t = lt end
          end
          for part in (v .. ' ::: '):gmatch('(.-) ::: ') do   -- Google keeps several numbers in one cell
            local p = text.trim(part)
            if p ~= '' then order[#order + 1] = { k = d.k, t = t, v = p } end
          end
        elseif d.k == 'adr' then put('adr', m.t or '', v, ', ')
        elseif d.k == 'note' then put('note', '', v, '\n')
        else put(d.k, '', v, ' ') end
      end
    end
  end
  c.fields = order
  if #c.fields == 0 then return nil end
  return book.tidy(c)
end

return C
