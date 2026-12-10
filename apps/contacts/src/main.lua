-- Contacts: an address book on the reader, offline. Contacts come from .vcf and .csv files copied to
-- the app's folder (AppFiles/contacts/); a contact's page shows a QR code that a phone camera turns
-- into a new contact. A CSV is checked before import: where each column goes, row by row.
local text = require('text')
local book = require('book')
local vcard = require('vcard')
local csv = require('csv')

local VERSION = '1.0.0'
local W, H = 480, 800
local HEAD = 52
local ROW = 64          -- a list row
local FROW = 60         -- a field row (edit page)
local CROW = 62         -- a column row (CSV check)
local BTN = 48
local SLICE = 250       -- ms of work per callback in long jobs
local CHUNK = 65536
local MAX_ROWS = 5000
local MSG_MS = 4000
local EXPORT = 'contacts-export.vcf'
local LOCK = 'lock.txt'   -- the sleep screen's card, read by lockscreen.lua

local screen = 'list'   -- list | contact | edit | files | read | vcf | csv | about
local all = {}          -- every contact (entries, sorted)
local shown = nil       -- the search results, or nil
local query = ''
local page = 1
local cur, cur_c = nil, nil       -- the contact shown: its entry and its fields
local epage = 1                   -- the edit page's page
local qr_img, qr_left, qr_fail = nil, {}, false
local files = nil                 -- the folder's .vcf / .csv files
local files_err = nil
local imp = nil                   -- the file being imported
local job = 0                     -- a long job's number: a newer job or Back stops the older one
local msg, msg_until = nil, 0
local down = nil
local held = false        -- a long press answered on hold; its up is ignored
local ERR = nil
local lock_asked = nil      -- the name asked for as the sleep screen, until on_resume tells

------------------------------------------------------------------ helpers

local function now() return kit.now_ms() or 0 end
local function say(s)
  msg, msg_until = s, now() + MSG_MS
  pcall(function() ctx:after(MSG_MS + 50, function() kit.refresh() end) end)
end
local function F(n) return kit.font(n) end
local function dir() return kit.files_dir('AppFiles/contacts') end
local function inside(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end
local function list() return shown or all end
local function size_text(n) return n < 1048576 and (((n + 512) // 1024) .. ' KB') or string.format('%.1f MB', n / 1048576) end
local function plural(n, one, many) return n .. ' ' .. (n == 1 and one or (many or one .. 's')) end

local function sync_screen()
  local okw, w = pcall(function() return tonumber(ctx.screen.width) end)
  local okh, h = pcall(function() return tonumber(ctx.screen.height) end)
  W, H = (okw and w) or 480, (okh and h) or 800
  kit.W, kit.H = W, H
end

local function ask(title, value, fn)
  pcall(function()
    ctx.input:text({ title = title, text = value or '', max_bytes = 240 }, function(_c, s)
      if s then
        local ok, e = pcall(fn, s)
        if not ok then ERR = tostring(e) end
      end
      kit.refresh()
    end)
  end)
end

-- a long job in slices of SLICE ms, each in its own callback: step() returns true when done
local function run_job(step, done, fail)
  job = job + 1
  local mine = job
  local function run()
    if mine ~= job then return end
    pcall(function() ctx.budget:extend() end)
    local t0, finished = now(), false
    local ok, e = pcall(function()
      repeat
        if step() then finished = true; return end
      until now() - t0 >= SLICE
    end)
    if mine ~= job then return end
    if not ok then fail(tostring(e))
    elseif finished then done()
    else pcall(function() ctx:after(1, run) end) end
    kit.refresh()
  end
  pcall(function() ctx:after(1, run) end)
end

------------------------------------------------------------------ the list

local function per_page() return (H - HEAD - BTN - 16 - BTN - 20) // ROW end
local function pages(n, per) return math.max(1, (n + per - 1) // per) end

local function run_search(q)
  query = text.trim(q)
  shown = query ~= '' and book.search(all, query) or nil
  page = 1
end

local function save_all()
  pcall(function() ctx.budget:extend() end)
  if not book.save(all) then say('Could not save the contacts') end
end

local function release_qr()
  if qr_img then pcall(function() qr_img:release() end) end
  qr_img, qr_left, qr_fail = nil, {}, false
end

local function qr_size() return math.min(W - 40, H - 340) end

-- the vCard as a QR code; too long a card leaves out the note, then the address, then more
local contact_btns          -- defined with the contact page
local LEAVE = {
  {},
  { note = true },
  { note = true, adr = true },
  { note = true, adr = true, url = true, bday = true, title = true },
}
local function make_qr()
  release_qr()
  local name = book.name(cur_c)
  for _, leave in ipairs(LEAVE) do
    local s = vcard.encode(cur_c, name, leave)
    if #s <= 1024 then
      for _, ecc in ipairs({ 'medium', 'low' }) do
        local ok, im = pcall(function() return ctx.qr:encode(s, { size = qr_size(), ecc = ecc }) end)
        if ok and im then
          qr_img = im
          qr_left = {}
          for _, f in ipairs(cur_c.fields) do
            if leave[f.k] and not qr_left[f.k] then qr_left[#qr_left + 1] = book.label({ k = f.k }); qr_left[f.k] = true end
          end
          return
        end
      end
    end
  end
  qr_fail = true
end

------------------------------------------------------------------ the sleep screen
-- lock.txt: dup=, name= and info= lines, then the vCard in shorter and shorter versions, each after a
-- line "==" (the lock screen shows the first one that fits a QR code)
local function lock_dup() return (kit.read(LOCK) or ''):match('^dup=([^\n]*)') end
local function lock_on()
  local ok, r = pcall(function() return ctx.lockscreen and ctx.lockscreen:is_default() end)
  return ok and r == true
end
local function one_line(v) return (tostring(v):gsub('[\r\n]+', ' ')) end
local function write_lock(e, c)
  local name = book.name(c)
  local L = { 'dup=' .. one_line(e.dup), 'name=' .. one_line(name) }
  local tel, mail, org, title = nil, nil, book.get(c, 'org'), book.get(c, 'title')
  for _, f in ipairs(c.fields) do
    if f.k == 'tel' and not tel then tel = f.v elseif f.k == 'email' and not mail then mail = f.v end
  end
  local role = title and org and (title .. ', ' .. org) or title or org
  local lines = { role or false, tel or false, mail or false }
  for i = 1, 3 do                                -- in order; ipairs would stop at a missing one
    local v = lines[i]
    if v and v ~= name then L[#L + 1] = 'info=' .. one_line(v) end
  end
  local out = { table.concat(L, '\n') }
  for _, leave in ipairs(LEAVE) do out[#out + 1] = vcard.encode(c, name, leave) end
  kit.write(LOCK, table.concat(out, '\n==\n'))
end
local function lock_off()
  pcall(function() ctx.lockscreen:clear_default() end)
  pcall(function() ctx.storage:remove(LOCK) end)
end

local function sleep_screen()
  if not ctx.lockscreen then say('This reader has no sleep screen for apps'); return end
  local name = book.name(cur_c)
  if lock_dup() == cur.dup and lock_on() then
    kit.show({ title = 'On the sleep screen', lines = { kit.short(name, 40) .. ' is shown when the reader sleeps.' },
      rows = { { { 'Stop using', function() kit.close(); lock_off(); say('Sleep screen given back') end },
        { 'Keep', function() kit.close() end } } },
      cancel = function() kit.close() end })
    return
  end
  write_lock(cur, cur_c)
  if lock_on() then say('Sleep screen: ' .. name)
  else
    lock_asked = name
    pcall(function() ctx.lockscreen:set_default() end)     -- the reader asks the user first
  end
end

local function open_contact(e)
  cur, cur_c = e, book.from_line(e.line)
  screen = 'contact'
  make_qr()
end

-- the contact changed: a new entry in its place, sorted, saved
local function changed()
  local e = book.entry(book.tidy(cur_c))
  if lock_dup() == cur.dup then write_lock(e, cur_c) end
  for i, x in ipairs(all) do if x == cur then all[i] = e; break end end
  cur = e
  book.sort(all)
  if query ~= '' then shown = book.search(all, query) end
  save_all()
end

local function draw_title(gg, s, right)
  gg:text(12, 14, kit.short(s, right and 26 or 36), { font = F('medium') })
  if right then
    local f = F('small')
    gg:text(W - 12 - kit.width(f, right), 18, right, { font = f })
  end
  gg:line(0, HEAD - 2, W, HEAD - 2)
end

local function top_btns()
  local labels = { 'Search', shown and 'Show all' or 'Import', 'Menu' }
  local out, w = {}, (W - 24 - 2 * 8) // 3
  for i, l in ipairs(labels) do out[i] = { l, 12 + (i - 1) * (w + 8), HEAD + 6, w, BTN } end
  return out
end

local function page_btns(y)
  local w = (W - 24) // 3
  return { { '<', 12, y, w, BTN }, { '>', W - 12 - w, y, w, BTN } }
end

local function draw_page_bar(gg, p, n)
  if n <= 1 then return end
  local y = H - BTN - 8
  for _, b in ipairs(page_btns(y)) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
  local s = p .. ' / ' .. n
  gg:text((W - kit.width(F('small'), s)) // 2, y + 14, s, { font = F('small') })
end

local function draw_list(gg)
  local L = list()
  draw_title(gg, shown and ('Search: ' .. query) or 'Contacts', shown and plural(#L, 'found', 'found') or plural(#all, 'contact'))
  for _, b in ipairs(top_btns()) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
  local y0 = HEAD + BTN + 16
  if #all == 0 then
    local y = y0 + 10
    local paras = { 'No contacts yet.',
      'Copy a .vcf or .csv file (an export from your phone, Google Contacts or Outlook) to ' .. dir() .. '/ by USB, then tap Import.',
      'Or add one with Menu > New contact.' }
    for _, p in ipairs(paras) do
      for _, l in ipairs(kit.wrap(p, 'small', W - 24)) do gg:text(12, y, l, { font = F('small') }); y = y + 24 end
      y = y + 10
    end
    return
  end
  if shown and #L == 0 then gg:text(12, y0 + 10, 'Nothing found.', { font = F('small') }) end
  local n = per_page()
  for i = 1, n do
    local e = L[(page - 1) * n + i]
    if not e then break end
    local y = y0 + (i - 1) * ROW
    gg:text(12, y + 6, kit.short(e.name, 34), { font = F('medium') })
    if e.sub ~= '' then gg:text(12, y + 36, kit.short(e.sub, 44), { font = F('small') }) end
    gg:line(12, y + ROW - 2, W - 12, y + ROW - 2)
  end
  draw_page_bar(gg, page, pages(#L, n))
end

------------------------------------------------------------------ the contact

contact_btns = function()
  local w = 104                                  -- Back and Edit narrow, the long label in the middle wide
  local y = H - BTN - 8
  local on = lock_dup() == cur.dup and lock_on()
  return { { 'Back', 12, y, w, BTN, 'back' }, { on and 'Sleep: on' or 'Sleep screen', 20 + w, y, W - 40 - 2 * w, BTN, 'sleep' },
    { 'Edit', W - 12 - w, y, w, BTN, 'edit' } }
end

local function draw_contact(gg)
  draw_title(gg, book.name(cur_c))
  local s = qr_size()
  local y = HEAD + 8
  if qr_img then
    local okd, d = pcall(function() return ctx.device:display() end)
    local dark = okd and type(d) == 'table' and d.dark == true
    local w = tonumber(qr_img.width) or s
    gg:image(qr_img, (W - w) // 2, y, { invert = dark })   -- in dark mode the frame is inverted: the code stays black on white
    y = y + w + 6
    gg:text(12, y, 'Scan with a phone camera to add the contact.', { font = F('small') })
    y = y + 24
    if #qr_left > 0 then
      gg:text(12, y, kit.short('Too long, left out: ' .. table.concat(qr_left, ', '), 46), { font = F('small') })
      y = y + 24
    end
  else
    gg:text(12, y + 20, qr_fail and 'Too long for a QR code.' or 'No QR code on this reader.', { font = F('small') })
    y = y + 60
  end
  y = y + 6
  local f = F('small')
  local limit = H - BTN - 20
  local title = book.name(cur_c)
  local rows = {}
  for _, fl in ipairs(cur_c.fields) do if not (fl.k == 'fn' and fl.v == title) then rows[#rows + 1] = fl end end   -- the title shows it
  for i, fl in ipairs(rows) do
    if y + 24 > limit then
      gg:text(12, y, '+' .. (#rows - i + 1) .. ' more (Edit)', { font = f })
      break
    end
    local v = fl.v:gsub('\n', ' ')
    gg:text(12, y, kit.short(book.label(fl) .. ': ' .. v, 46), { font = f })
    y = y + 24
  end
  for _, b in ipairs(contact_btns()) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
end

------------------------------------------------------------------ editing

local function fields_per_page() return (H - HEAD - BTN - 16 - 2 * (BTN + 8) - 10) // FROW end

local function choose_kind(title, fn)
  local rows, row = {}, {}
  for _, d in ipairs(book.KINDS) do
    row[#row + 1] = { d.label, function() kit.close(); fn(d) end }
    if #row == 2 then rows[#rows + 1] = row; row = {} end
  end
  row[#row + 1] = { 'Cancel', function() kit.close() end }
  rows[#rows + 1] = row
  kit.show({ title = title, rows = rows, cancel = function() kit.close() end })
end

local function delete_contact()
  kit.show({ title = 'Delete ' .. kit.short(book.name(cur_c), 24) .. '?', lines = { 'This cannot be undone.' },
    rows = { { { 'Delete', function()
      kit.close()
      for i, x in ipairs(all) do if x == cur then table.remove(all, i); break end end
      if query ~= '' then shown = book.search(all, query) end
      if lock_dup() == cur.dup then lock_off() end
      save_all()
      release_qr()
      cur, cur_c = nil, nil
      screen = 'list'
      say('Deleted')
    end }, { 'Cancel', function() kit.close() end } } },
    cancel = function() kit.close() end })
end

local function field_menu(i)
  local fl = cur_c.fields[i]
  kit.show({ title = book.label(fl), lines = { kit.short((fl.v:gsub('\n', ' ')), 120) },
    rows = {
      { { 'Change', function()
          kit.close()
          ask(book.label(fl), fl.v, function(s)
            s = text.trim(s)
            if s == '' then table.remove(cur_c.fields, i) else fl.v = s end
            changed()
          end)
        end },
        { 'Change kind', function()
          kit.close()
          choose_kind('What is "' .. kit.short(fl.v, 20) .. '"?', function(d)
            fl.k, fl.t = d.k, d.t or ''
            changed()
          end)
        end } },
      { { 'Remove', function() kit.close(); table.remove(cur_c.fields, i); changed() end },
        { 'Cancel', function() kit.close() end } },
    },
    cancel = function() kit.close() end })
end

local function add_field()
  choose_kind('Add which field?', function(d)
    ask(d.label, '', function(s)
      s = text.trim(s)
      if s == '' then return end
      cur_c.fields[#cur_c.fields + 1] = { k = d.k, t = d.t or '', v = s }
      changed()
    end)
  end)
end

local function edit_btns()
  local w = (W - 32) // 2
  return { { 'Add field', 12, HEAD + 6, w, BTN, add_field }, { 'Done', W - 12 - w, HEAD + 6, w, BTN, function() open_contact(cur) end } }
end

local function draw_edit(gg)
  draw_title(gg, 'Edit: ' .. book.name(cur_c))
  for _, b in ipairs(edit_btns()) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
  local n = fields_per_page()
  local y0 = HEAD + BTN + 16
  if #cur_c.fields == 0 then gg:text(12, y0 + 10, 'No fields. Tap Add field.', { font = F('small') }) end
  for i = 1, n do
    local fl = cur_c.fields[(epage - 1) * n + i]
    if not fl then break end
    local y = y0 + (i - 1) * FROW
    gg:text(12, y + 4, book.label(fl), { font = F('small') })
    gg:text(12, y + 28, kit.short((fl.v:gsub('\n', ' ')), 36), { font = F('medium') })
    gg:line(12, y + FROW - 2, W - 12, y + FROW - 2)
  end
  local np = pages(#cur_c.fields, n)
  if np > 1 then
    local y = H - 2 * (BTN + 8)
    for _, b in ipairs(page_btns(y)) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
    local s = epage .. ' / ' .. np
    gg:text((W - kit.width(F('small'), s)) // 2, y + 14, s, { font = F('small') })
  end
  kit.button(gg, 12, H - BTN - 8, W - 24, BTN, 'Delete contact')
end

local function new_contact()
  kit.close()
  ask('Name of the new contact', '', function(s)
    s = text.trim(s)
    if s == '' then return end
    local c = { fields = { { k = 'fn', t = '', v = s } } }
    local e = book.entry(c)
    all[#all + 1] = e
    book.sort(all)
    if query ~= '' then shown = book.search(all, query) end
    save_all()
    cur, cur_c = e, c
    epage = 1
    screen = 'edit'
  end)
end

------------------------------------------------------------------ files and import

local function scan_files()
  files, files_err = {}, nil
  local ok, l, le = pcall(function() return ctx.files:list() end)
  if not ok or type(l) ~= 'table' then files_err = tostring(ok and (le or 'no list') or l); return end
  for _, f in ipairs(l) do
    local n = tostring(f.name or '')
    local ext = n:lower():match('%.(%a+)$')
    if ext == 'vcf' or ext == 'vcard' or ext == 'csv' then files[#files + 1] = { name = n, size = tonumber(f.size) or 0, kind = ext == 'csv' and 'csv' or 'vcf' } end
  end
end

local function open_files()
  kit.close()
  scan_files()
  screen = 'files'
end

local function file_rows() return HEAD + 16 + 2 * 24 end
local function draw_files(gg)
  draw_title(gg, 'Import a file')
  local y = HEAD + 12
  local f = F('small')
  if files_err then gg:text(12, y, kit.short('The folder could not be read: ' .. files_err, 46), { font = f }); y = y + 24 end
  if #files == 0 then
    local paras = { 'No .vcf or .csv file in ' .. dir() .. '/.',
      'Export your contacts from the phone (Contacts > Share or Export), Google Contacts (Export, vCard or Google CSV) or Outlook (Export, CSV), and copy the file to that folder by USB.',
      'The file stays on the reader: nothing is sent anywhere.' }
    for _, p in ipairs(paras) do
      for _, l in ipairs(kit.wrap(p, 'small', W - 24)) do gg:text(12, y, l, { font = f }); y = y + 24 end
      y = y + 10
    end
  else
    gg:text(12, y, 'Files in ' .. kit.short(dir(), 30) .. '/:', { font = f })
    local y0 = file_rows()
    for i, fl in ipairs(files) do
      local ry = y0 + (i - 1) * ROW
      if ry + ROW > H - BTN - 20 then break end
      gg:text(12, ry + 6, kit.short(fl.name, 34), { font = F('medium') })
      gg:text(12, ry + 36, (fl.kind == 'csv' and 'CSV' or 'vCard') .. ', ' .. size_text(fl.size), { font = f })
      gg:line(12, ry + ROW - 2, W - 12, ry + ROW - 2)
    end
  end
  local w = (W - 32) // 2
  kit.button(gg, 12, H - BTN - 8, w, BTN, 'Look again')
  kit.button(gg, W - 12 - w, H - BTN - 8, w, BTN, 'Back')
end

local function cancel_import(why)
  job = job + 1
  imp = nil
  scan_files()
  screen = 'files'
  if why then say(why) end
end

-- CSV rows: the first row (names, or data when the file has none) and the rest
local function rec_count()
  if not imp.first then return 0 end
  return #imp.rows + (imp.header and 0 or 1)
end
local function rec(i)
  if imp.header then return imp.rows[i] end
  if i == 1 then return imp.first end
  return imp.rows[i - 1]
end
local function headers()
  local h = {}
  local first = csv.unpack(imp.first or '')
  for i = 1, imp.cols do h[i] = imp.header and text.trim(text.clean(first[i] or '', imp.enc)) or ('Column ' .. i) end
  return h
end
-- the columns with a value somewhere (an export has many empty ones)
local function visible()
  local out = {}
  local first = csv.unpack(imp.first or '')
  for i = 1, imp.cols do
    if (imp.ne[i] or 0) > 0 or (not imp.header and (first[i] or '') ~= '') then out[#out + 1] = i end
  end
  return out
end

local function csv_ready()
  if not imp.first then cancel_import('The file has no rows'); return end
  imp.header = true
  imp.maps = csv.guess(headers())
  imp.r, imp.cpage = 1, 1
  screen = 'csv'
end

local function start_read(fl)
  imp = { file = fl.name, size = fl.size, kind = fl.kind, pos = 0, list = {}, rows = {}, ne = {}, cols = 0, cut = false }
  screen = 'read'
  local dec, reader
  local function take(t)
    if t ~= '' then reader:feed(t) end
  end
  run_job(function()
    local chunk, err = ctx.files:read(imp.file, imp.pos, CHUNK)
    if not chunk then error('read: ' .. tostring(err)) end
    if not dec then
      dec = text.decoder(chunk, #chunk >= CHUNK)
      if imp.kind == 'vcf' then
        reader = vcard.reader(function(c) imp.list[#imp.list + 1] = book.entry(book.tidy(c)) end)
      else
        imp.enc = dec:cells()
        local head = dec.enc:match('^utf16') and (text.utf16(chunk:sub(3), dec.enc == 'utf16be')) or chunk
        reader = csv.reader(csv.sniff(head), function(r)
          if #r > imp.cols then imp.cols = #r end
          if not imp.first then imp.first = csv.pack(r); return end
          if #imp.rows >= MAX_ROWS then imp.cut = true; return end
          imp.rows[#imp.rows + 1] = csv.pack(r)
          for i, v in ipairs(r) do if v ~= '' then imp.ne[i] = (imp.ne[i] or 0) + 1 end end
        end)
      end
    end
    if chunk == '' then reader:finish(); return true end
    imp.pos = imp.pos + #chunk
    take(dec:feed(chunk))
    if #chunk < CHUNK then reader:finish(); return true end
    return false
  end, function()
    if imp.kind == 'vcf' then
      if #imp.list == 0 then cancel_import('No contacts found in ' .. kit.short(imp.file, 24)); return end
      local have = {}
      for _, e in ipairs(all) do have[e.dup] = true end
      imp.dups = 0
      for _, e in ipairs(imp.list) do if have[e.dup] then imp.dups = imp.dups + 1 end end
      imp.r = 1
      screen = 'vcf'
    else
      csv_ready()
    end
  end, function(e) cancel_import('Could not read the file: ' .. kit.short(e, 60)) end)
end

local function draw_read(gg)
  draw_title(gg, 'Reading')
  local pct = imp.size > 0 and math.min(100, imp.pos * 100 // imp.size) or 0
  gg:text(12, HEAD + 20, kit.short(imp.file, 40), { font = F('medium') })
  gg:text(12, HEAD + 56, pct .. ' %', { font = F('medium') })
  gg:rect(12, HEAD + 96, W - 24, 24)
  if pct > 0 then gg:rect(14, HEAD + 98, (W - 28) * pct // 100, 20, { fill = true, color = 2 }) end
  kit.button(gg, 12, H - BTN - 8, W - 24, BTN, 'Cancel')
end

-- the new contacts into the book: add (skip the ones already here) or replace
local function finish_import(entries, replace)
  local have, added, skipped = {}, 0, 0
  if replace then all = {} end
  for _, e in ipairs(all) do have[e.dup] = true end
  for _, e in ipairs(entries) do
    if have[e.dup] then skipped = skipped + 1
    else have[e.dup] = true; all[#all + 1] = e; added = added + 1 end
  end
  book.sort(all)
  shown, query, page = nil, '', 1
  save_all()
  imp = nil
  screen = 'list'
  say('Added ' .. plural(added, 'contact') .. (skipped > 0 and (', ' .. skipped .. ' already here') or ''))
end

local function vcf_btns()
  local w = (W - 32) // 2
  local y1, y2 = H - 2 * BTN - 16, H - BTN - 8
  if #all == 0 then
    return { { 'Import ' .. #imp.list, 12, y2, w, BTN, function() finish_import(imp.list, false) end },
      { 'Cancel', W - 12 - w, y2, w, BTN, function() cancel_import() end } }
  end
  return { { 'Add ' .. (#imp.list - imp.dups) .. ' new', 12, y1, w, BTN, function() finish_import(imp.list, false) end },
    { 'Replace all', W - 12 - w, y1, w, BTN, function()
      kit.show({ title = 'Replace all ' .. plural(#all, 'contact') .. '?', lines = { 'The contacts here now are deleted; the ' .. #imp.list .. ' of the file take their place.' },
        rows = { { { 'Replace', function() kit.close(); finish_import(imp.list, true) end }, { 'Cancel', function() kit.close() end } } },
        cancel = function() kit.close() end })
    end },
    { 'Cancel', 12, y2, W - 24, BTN, function() cancel_import() end } }
end

local function rec_btns(y)
  return { { '<', 12, y, 70, 44 }, { '>', 12 + 70 + 8 + 170 + 8, y, 70, 44 } }
end

local function draw_card(gg, c, y, limit)
  local f = F('small')
  gg:text(12, y, kit.short(book.name(c), 34), { font = F('medium') })
  y = y + 32
  for i, fl in ipairs(c.fields) do
    if y + 24 > limit then gg:text(12, y, '+' .. (#c.fields - i + 1) .. ' more', { font = f }); break end
    gg:text(12, y, kit.short(book.label(fl) .. ': ' .. fl.v:gsub('\n', ' '), 46), { font = f })
    y = y + 24
  end
end

local function draw_vcf(gg)
  draw_title(gg, imp.file)
  local f = F('small')
  local y = HEAD + 12
  gg:text(12, y, plural(#imp.list, 'contact') .. ' in the file.', { font = f }); y = y + 24
  if imp.dups > 0 then gg:text(12, y, imp.dups .. ' of them are already here (same name and phone).', { font = f }) end
  y = y + 34
  for _, b in ipairs(rec_btns(y)) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
  local s = 'Contact ' .. imp.r .. ' of ' .. #imp.list
  gg:text(12 + 78 + (170 - kit.width(f, s)) // 2, y + 12, s, { font = f })
  y = y + 56
  draw_card(gg, book.from_line(imp.list[imp.r].line), y, H - 2 * BTN - 30)
  for _, b in ipairs(vcf_btns()) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
end

-- the CSV check
local function cols_per_page() return (H - HEAD - 164 - 2 * BTN - 60) // CROW end
local function csv_contact(i)
  local r = rec(i)
  return r and csv.to_contact(csv.unpack(r), imp.maps, imp.enc)
end

local function csv_top()
  local y1, y2 = HEAD + 6, HEAD + 56
  return {
    { '<', 12, y1, 60, 44, 'prev' },
    { '>', 12 + 60 + 8 + 150 + 8, y1, 60, 44, 'next' },
    { imp.header and 'Names row: yes' or 'Names row: no', 12 + 2 * 68 + 158, y1, W - 24 - 2 * 68 - 158, 44, 'header' },
    { 'Text: ' .. (text.NAMES[imp.enc] or imp.enc), 12, y2, W - 24, 44, 'enc' },
  }
end

local function csv_bottom()
  local w = (W - 32) // 2
  local y1, y2 = H - 2 * BTN - 16, H - BTN - 8
  local out = { { 'Cancel', 12, y2, w, BTN, 'cancel' }, { 'Import ' .. rec_count(), W - 12 - w, y2, w, BTN, 'import' } }
  local vis = visible()
  if #vis > cols_per_page() then
    out[#out + 1] = { '< Columns', 12, y1, w, BTN, 'cprev' }
    out[#out + 1] = { 'Columns >', W - 12 - w, y1, w, BTN, 'cnext' }
  end
  return out
end

local function draw_csv(gg)
  draw_title(gg, imp.file)
  local f = F('small')
  for _, b in ipairs(csv_top()) do kit.button(gg, b[2], b[3], b[4], b[5], b[1], { font = 'small' }) end
  local s = 'Row ' .. imp.r .. ' of ' .. rec_count()
  gg:text(12 + 68 + (150 - kit.width(f, s)) // 2, HEAD + 18, s, { font = f })
  local y = HEAD + 108
  local vis = visible()
  local hidden = imp.cols - #vis
  gg:text(12, y, kit.short('Tap a column to change it.' .. (hidden > 0 and (' (' .. hidden .. ' empty hidden)') or ''), 46), { font = f })
  local hd = headers()
  local r = csv.unpack(rec(imp.r) or '')
  local n = cols_per_page()
  local y0 = HEAD + 140
  for i = 1, n do
    local col = vis[(imp.cpage - 1) * n + i]
    if not col then break end
    local ry = y0 + (i - 1) * CROW
    local m = imp.maps[col] or { id = 'skip' }
    local to = m.id == 'skip' and 'Skip' or book.BY_ID[m.id].label
    local tw = kit.width(f, '> ' .. to)
    gg:text(12, ry + 4, kit.short(hd[col] or '', 26), { font = f })
    gg:text(W - 12 - tw, ry + 4, '> ' .. to, { font = f })
    local v = text.trim(text.clean(r[col] or '', imp.enc)):gsub('\n', ' ')
    gg:text(12, ry + 30, kit.short(v == '' and '(empty)' or v, 36), { font = F('medium') })
    gg:line(12, ry + CROW - 2, W - 12, ry + CROW - 2)
  end
  local c = csv_contact(imp.r)
  local becomes = 'Becomes: nothing (all skipped)'
  if c then
    local tel, mail = 0, 0
    for _, fl in ipairs(c.fields) do if fl.k == 'tel' then tel = tel + 1 elseif fl.k == 'email' then mail = mail + 1 end end
    becomes = 'Becomes: ' .. book.name(c) .. (tel > 0 and (', ' .. plural(tel, 'phone')) or '') .. (mail > 0 and (', ' .. plural(mail, 'email')) or '')
  end
  gg:text(12, H - 2 * BTN - 46, kit.short(becomes, 46), { font = f })
  if imp.cut then gg:text(12, H - 2 * BTN - 70, 'Only the first ' .. MAX_ROWS .. ' rows are read.', { font = f }) end
  for _, b in ipairs(csv_bottom()) do kit.button(gg, b[2], b[3], b[4], b[5], b[1]) end
end

local function csv_import()
  local entries, i = {}, 1
  local n = rec_count()
  screen = 'read'
  imp.pos, imp.size = 0, n
  run_job(function()
    for _ = 1, 50 do
      if i > n then return true end
      local c = csv_contact(i)
      if c then entries[#entries + 1] = book.entry(c) end
      i = i + 1
      imp.pos = i
    end
    return false
  end, function()
    if #entries == 0 then screen = 'csv'; say('No row has a name, phone or email: choose the columns'); return end
    finish_import(entries, false)
  end, function(e) cancel_import('Import failed: ' .. kit.short(e, 60)) end)
end

local function tap_csv(x, y)
  for _, b in ipairs(csv_top()) do
    if inside(x, y, b[2], b[3], b[4], b[5]) then
      local n = rec_count()
      if b[6] == 'prev' then imp.r = math.max(1, imp.r - 1)
      elseif b[6] == 'next' then imp.r = math.min(n, imp.r + 1)
      elseif b[6] == 'header' then
        imp.header = not imp.header
        imp.r = imp.r + (imp.header and -1 or 1)            -- the same data row stays on screen
        if imp.header then
          local old = imp.maps
          imp.maps = csv.guess(headers())
          for j, m in ipairs(old) do if m.set then imp.maps[j] = m end end   -- the user's choices stay
        end
        imp.r = math.max(1, math.min(imp.r, rec_count()))
      elseif b[6] == 'enc' then
        local k = 1
        for j, e in ipairs(text.ORDER) do if e == imp.enc then k = j end end
        imp.enc = text.ORDER[k % #text.ORDER + 1]
        if imp.header then
          local old = imp.maps
          imp.maps = csv.guess(headers())
          for j, m in ipairs(old) do if m.set then imp.maps[j] = m end end   -- the user's choices stay
        end
      end
      return
    end
  end
  for _, b in ipairs(csv_bottom()) do
    if inside(x, y, b[2], b[3], b[4], b[5]) then
      local vis = visible()
      local np = pages(#vis, cols_per_page())
      if b[6] == 'cancel' then cancel_import()
      elseif b[6] == 'import' then csv_import()
      elseif b[6] == 'cprev' then imp.cpage = math.max(1, imp.cpage - 1)
      elseif b[6] == 'cnext' then imp.cpage = math.min(np, imp.cpage + 1) end
      return
    end
  end
  local y0 = HEAD + 140
  local n = cols_per_page()
  if y >= y0 and y < y0 + n * CROW then
    local col = visible()[(imp.cpage - 1) * n + (y - y0) // CROW + 1]
    if col then
      local hd = headers()[col]
      local rows, row = {}, { { 'Skip', function() kit.close(); imp.maps[col] = { id = 'skip', set = true } end } }
      for _, d in ipairs(book.KINDS) do
        row[#row + 1] = { d.label, function()
          kit.close()
          local old = imp.maps[col] or {}
          imp.maps[col] = { id = d.id, t = d.k == 'adr' and (old.t or '') or nil, label_col = old.label_col, set = true }
        end }
        if #row == 2 then rows[#rows + 1] = row; row = {} end
      end
      row[#row + 1] = { 'Cancel', function() kit.close() end }
      rows[#rows + 1] = row
      kit.show({ title = kit.short(hd, 30) .. ' goes to:', rows = rows, cancel = function() kit.close() end })
    end
  end
end

------------------------------------------------------------------ menu, export, about

local function export_all()
  kit.close()
  pcall(function() ctx.budget:extend() end)
  local parts, size, first, ok = {}, 0, true, true
  local function flush()
    local s = table.concat(parts)
    parts, size = {}, 0
    local r
    if first then r = ctx.files:write(EXPORT, s) else r = ctx.files:append(EXPORT, s) end
    first = false
    if not r then ok = false end
  end
  local good = pcall(function()
    for _, e in ipairs(all) do
      local c = book.from_line(e.line)
      local s = vcard.encode(c, e.name)
      parts[#parts + 1] = s
      size = size + #s
      if size > 200000 then flush() end
    end
    flush()
  end)
  if good and ok then say('Saved ' .. plural(#all, 'contact') .. ' to ' .. dir() .. '/' .. EXPORT)
  else say('Could not write ' .. EXPORT) end
end

local function delete_all()
  kit.show({ title = 'Delete all ' .. plural(#all, 'contact') .. '?', lines = { 'This cannot be undone. Export them first to keep a copy.' },
    rows = { { { 'Delete all', function()
      kit.close()
      all, shown, query, page = {}, nil, '', 1
      if kit.read(LOCK) then lock_off() end
      save_all()
      say('All contacts deleted')
    end }, { 'Cancel', function() kit.close() end } } },
    cancel = function() kit.close() end })
end

local function open_menu()
  kit.show({ title = 'Menu', rows = {
    { { 'Import a file', open_files }, { 'New contact', new_contact } },
    { { 'Export all', export_all, #all > 0 }, { 'Delete all', function() kit.close(); delete_all() end, #all > 0 } },
    { { 'About', function() kit.close(); screen = 'about' end }, { 'Close', function() kit.close() end } },
  }, cancel = function() kit.close() end })
end

local function draw_about(gg)
  draw_title(gg, 'About Contacts ' .. VERSION)
  local y = HEAD + 12
  local paras = {
    'An address book that works without a connection. Open a contact and scan its QR code with a phone camera: the phone offers to add it.',
    'Import: copy a .vcf (vCard) or .csv file to ' .. dir() .. '/ by USB, then Menu > Import a file. A CSV is checked first: you see each column with the value of a row and choose where it goes.',
    'Export all writes every contact to ' .. EXPORT .. ' in the same folder.',
    'Sleep screen (on a contact\'s page) shows that contact\'s card and QR code while the reader sleeps: a business card. Tap it again to give the sleep screen back.',
    'Nothing leaves the reader except what you show in a QR code.',
  }
  for _, p in ipairs(paras) do
    for _, l in ipairs(kit.wrap(p, 'small', W - 24)) do gg:text(12, y, l, { font = F('small') }); y = y + 24 end
    y = y + 10
  end
  kit.button(gg, 12, H - BTN - 8, W - 24, BTN, 'Back')
end

------------------------------------------------------------------ callbacks

function on_load()
  local ok, e = pcall(function()
    sync_screen()
    pcall(function() ctx.budget:extend() end)
    all = book.load()
  end)
  if not ok then ERR = tostring(e) end
end

function on_draw(_c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    if screen == 'list' then draw_list(gg)
    elseif screen == 'contact' then draw_contact(gg)
    elseif screen == 'edit' then draw_edit(gg)
    elseif screen == 'files' then draw_files(gg)
    elseif screen == 'read' then draw_read(gg)
    elseif screen == 'vcf' then draw_vcf(gg)
    elseif screen == 'csv' then draw_csv(gg)
    elseif screen == 'about' then draw_about(gg) end
    if msg and now() < msg_until then
      local f = F('small')
      local w = math.min(W - 24, kit.width(f, msg) + 24)
      local y = H - BTN - 60
      gg:rect((W - w) // 2, y, w, 36, { fill = true, color = 0 })
      gg:rect((W - w) // 2, y, w, 36)
      gg:text((W - w) // 2 + 12, y + 8, kit.short(msg, 44), { font = f })
    end
    if kit.modal() then kit.draw_modal(gg) end
    if ERR then gg:text(8, H - 24, 'ERR ' .. kit.short(ERR, 40), { font = F('small') }) end
  end)
  if not ok then pcall(function() gg:text(8, H - 24, 'ERR ' .. tostring(e):sub(1, 40)) end) end
end

local function turn(d)
  if screen == 'list' then
    local np = pages(#list(), per_page())
    page = math.max(1, math.min(np, page + d))
  elseif screen == 'edit' then
    local np = pages(#cur_c.fields, fields_per_page())
    epage = math.max(1, math.min(np, epage + d))
  elseif screen == 'contact' then              -- the next or previous contact of the list
    local L = list()
    for i, e in ipairs(L) do
      if e == cur then
        local nx = L[i + d]
        if nx then
          open_contact(nx)
          page = (i + d - 1) // per_page() + 1
        end
        return
      end
    end
  elseif screen == 'vcf' then imp.r = math.max(1, math.min(#imp.list, imp.r + d))
  elseif screen == 'csv' then imp.r = math.max(1, math.min(rec_count(), imp.r + d)) end
end

-- a long press on a list row: Edit or Delete without opening the contact first
local function row_at(x, y)
  local L = list()
  local n = per_page()
  local y0 = HEAD + BTN + 16
  if y >= y0 and y < y0 + n * ROW then return L[(page - 1) * n + (y - y0) // ROW + 1] end
end
local function row_menu(e)
  kit.show({ title = kit.short(e.name, 30), rows = {
    { { 'Open', function() kit.close(); open_contact(e) end },
      { 'Edit', function() kit.close(); cur, cur_c = e, book.from_line(e.line); epage = 1; screen = 'edit' end } },
    { { 'Delete', function() kit.close(); cur, cur_c = e, book.from_line(e.line); delete_contact() end },
      { 'Cancel', function() kit.close() end } },
  }, cancel = function() kit.close() end })
end

local function tap(x, y)
  if kit.modal() then kit.tap_modal(x, y); return end
  if screen == 'list' then
    for _, b in ipairs(top_btns()) do
      if inside(x, y, b[2], b[3], b[4], b[5]) then
        if b[1] == 'Search' then ask('Search: a name, company or number', query, run_search)
        elseif b[1] == 'Show all' then run_search('')
        elseif b[1] == 'Import' then open_files()
        else open_menu() end
        return
      end
    end
    local L = list()
    local n = per_page()
    if pages(#L, n) > 1 then
      for i, b in ipairs(page_btns(H - BTN - 8)) do
        if inside(x, y, b[2], b[3], b[4], b[5]) then turn(i == 1 and -1 or 1); return end
      end
    end
    local y0 = HEAD + BTN + 16
    if y >= y0 and y < y0 + n * ROW then
      local e = L[(page - 1) * n + (y - y0) // ROW + 1]
      if e then open_contact(e) end
    end
  elseif screen == 'contact' then
    for _, b in ipairs(contact_btns()) do
      if inside(x, y, b[2], b[3], b[4], b[5]) then
        if b[6] == 'back' then release_qr(); screen = 'list'
        elseif b[6] == 'sleep' then sleep_screen()
        else release_qr(); epage = 1; screen = 'edit' end
        return
      end
    end
  elseif screen == 'edit' then
    for _, b in ipairs(edit_btns()) do
      if inside(x, y, b[2], b[3], b[4], b[5]) then b[6](); return end
    end
    if y >= H - BTN - 8 then delete_contact(); return end
    local n = fields_per_page()
    if pages(#cur_c.fields, n) > 1 then
      for i, b in ipairs(page_btns(H - 2 * (BTN + 8))) do
        if inside(x, y, b[2], b[3], b[4], b[5]) then turn(i == 1 and -1 or 1); return end
      end
    end
    local y0 = HEAD + BTN + 16
    if y >= y0 and y < y0 + n * FROW then
      local i = (epage - 1) * n + (y - y0) // FROW + 1
      if cur_c.fields[i] then field_menu(i) end
    end
  elseif screen == 'files' then
    if y >= H - BTN - 8 then
      if x < W // 2 then scan_files() else screen = 'list' end
      return
    end
    local y0 = file_rows()
    if #files > 0 and y >= y0 then
      local fl = files[(y - y0) // ROW + 1]
      if fl then start_read(fl) end
    end
  elseif screen == 'read' then
    if y >= H - BTN - 8 then cancel_import() end
  elseif screen == 'vcf' then
    for i, b in ipairs(rec_btns(HEAD + 12 + 24 + 34)) do
      if inside(x, y, b[2], b[3], b[4], b[5]) then turn(i == 1 and -1 or 1); return end
    end
    for _, b in ipairs(vcf_btns()) do
      if inside(x, y, b[2], b[3], b[4], b[5]) then b[6](); return end
    end
  elseif screen == 'csv' then tap_csv(x, y)
  elseif screen == 'about' then
    if y >= H - BTN - 8 then screen = 'list' end
  end
end

-- Back acts on its release (the host reads only the up event's answer)
local function back()
  if kit.modal() then
    if kit.modal().cancel then kit.modal().cancel() else kit.close() end
  elseif screen == 'contact' then release_qr(); screen = 'list'
  elseif screen == 'edit' then open_contact(cur)
  elseif screen == 'files' or screen == 'about' then screen = 'list'
  elseif screen == 'read' or screen == 'vcf' or screen == 'csv' then cancel_import()
  elseif screen == 'list' and shown then run_search('')
  else return false end
  return true
end

function on_input(_c, ev)
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      local x, y = tonumber(ev.x) or 0, tonumber(ev.y) or 0
      if ev.phase == 'down' then down = { x = x, y = y }; held = false
      elseif ev.phase == 'hold' then
        if screen == 'list' and not kit.modal() then
          local r = row_at(x, y)
          if r then held = true; row_menu(r) end
        end
      elseif ev.phase == 'up' and held then held = false; down = nil
      elseif ev.phase == 'up' then
        local dx = x - (tonumber(ev.down_x) or (down and down.x) or x)
        local dy = y - (tonumber(ev.down_y) or (down and down.y) or y)
        down = nil
        if not kit.modal() and math.abs(dx) > 60 and math.abs(dx) > 2 * math.abs(dy) then turn(dx < 0 and 1 or -1)
        elseif math.abs(dx) <= 20 and math.abs(dy) <= 20 then tap(x, y) end
      end
    elseif ev.type == 'key' and ev.key == 'back' then
      if ev.phase ~= 'up' and ev.phase ~= nil then return end
      handled = back()
    elseif ev.type == 'key' and kit.key_accepted(ev) then
      if ev.key == 'right' or ev.key == 'down' then turn(1) elseif ev.key == 'left' or ev.key == 'up' then turn(-1) end
    end
  end)
  if not ok then ERR = tostring(e) end
  kit.refresh()
  return handled
end

function on_resume()
  local ok, e = pcall(function()
    if screen == 'files' then scan_files() end
    if lock_asked then
      if lock_on() then say('Sleep screen: ' .. lock_asked) else say('The sleep screen was not changed') end
      lock_asked = nil
    end
  end)
  if not ok then ERR = tostring(e) end
end

function on_leave() release_qr() end

if rawget(_G, '__TEST') then
  __TEST.api = {
    text = text, book = book, vcard = vcard, csv = csv,
    state = function() return { screen = screen, n = #all, shown = shown and #shown or nil, page = page, imp = imp,
      cur = cur and cur.name, qr_left = table.concat(qr_left, ','), qr_fail = qr_fail, msg = msg, modal = kit.modal() } end,
    all = function() return all end,
    fields = function() return cur_c and cur_c.fields end,
  }
end
