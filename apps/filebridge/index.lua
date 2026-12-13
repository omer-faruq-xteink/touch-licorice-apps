-- File Bridge (API 2.41): Mac <-> Xteink, two tabs.
--
-- Nhận (receive): the Mac's outbox is listed; each file not yet here is downloaded in 64 KB
-- pieces (Range requests), appended to the card, and acknowledged when whole. A break is resumed
-- from the file's current size.
--
-- Gửi (send): a file from a card folder (Public, Pushed Books, ...) is read in 64 KB pieces and
-- posted to the Mac's inbox at its offset. The Mac answers 409 with the offset it has when a
-- send was broken, and the send continues from there. Sending only READS the card.
--
-- Nothing on the card is deleted or overwritten by the app: a name already taken on the card gets
-- " (2)", " (3)" (receive). The Mac never overwrites a finished file either (it answers 409).
--
-- The Mac's address and PIN are set in the app (tap the Mac or PIN line on the Nhận tab) and kept in
-- settings.txt in the app's own folder. No PIN ships with the app.

local SETTINGS = 'settings.txt'
local HOST = ''                   -- the Mac's address, e.g. 192.168.1.20:8080 (set in the app)
local PIN = ''
local TARGET = 'Public'           -- receive folder: 'Downloads', 'Documents' or 'Public' (probe 4)
local SOURCES = { 'Public', 'Pushed Books', 'Pushed Images', 'Pushed Fonts', 'Fonts' }
local CHUNK = 64 * 1024           -- one piece; the reader cannot POST or GET more safely (probe 6)
local STATE = 'state.txt'         -- in the app's own folder: one line per file received
local ROWS = 8                    -- files per page on the send tab
local page = 1                    -- current page of the send list
local pin_pad = nil               -- while entering the PIN on the keypad: the digits typed so far, else nil

local busy = false                -- receive in progress
local current = nil               -- the file being received
local dst = nil                   -- the receive folder object
local own = nil                   -- ctx.files (the app's own folder)
local tab = 'recv'                -- 'recv' or 'send'
local src_idx = 1
local src_entries = {}           -- files of the source folder shown on the send tab
local sending = nil              -- the file being sent

local last_msg = ''               -- the newest message: the only line shown under the controls
local link_msg = nil              -- connection state for the Nhận tab, set by each answer from the computer
local function say(s)
  last_msg = tostring(s)
end

local function refresh() pcall(function() ctx.invalidate() end) end

-- Any Lua error inside a callback or the screen code is caught here: the app shows it on the
-- screen, keeps its own error log (error.txt) and drops the operation in progress, so it does not
-- stay stuck or close.
local report = function(where, err)
  local msg = tostring(err):gsub('^[^:]*:%d+: ', '')
  pcall(function()
    last_msg = '! error (' .. where .. '): ' .. msg:sub(1, 120)
    if where ~= 'draw' then
      busy = false
      current = nil
      sending = nil
    end
    if own then own:append('error.txt', where .. ': ' .. msg .. '\n') end
  end)
  pcall(function() ctx.invalidate() end)
end

-- run fn(...) and report any error instead of letting it close the app
local function guard(where, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then report(where, err) end
  return ok
end


-- the saved state: id -> {local_name, size, done}
local function load_state()
  local st = {}
  local ok, text = pcall(function() return own:read(STATE, 0, 65536) end)
  if not ok or type(text) ~= 'string' then return st end
  for line in text:gmatch('[^\n]+') do
    local id, local_name, size, done = line:match('^([^\t]+)\t([^\t]+)\t(%d+)\t(%d)$')
    if id then st[id] = { local_name = local_name, size = tonumber(size), done = done == '1' } end
  end
  return st
end

local function save_state(st)
  local lines = {}
  for id, e in pairs(st) do
    lines[#lines + 1] = id .. '\t' .. e.local_name .. '\t' .. e.size .. '\t' .. (e.done and '1' or '0')
  end
  table.sort(lines)
  own:write(STATE, table.concat(lines, '\n') .. '\n')
end

local function load_settings()
  local ok, text = pcall(function() return own:read(SETTINGS, 0, 4096) end)
  if not ok or type(text) ~= 'string' then return end
  for line in text:gmatch('[^\n]+') do
    local k, v = line:match('^(%a+)=(.*)$')
    if k == 'host' and v ~= '' then HOST = v end
    if k == 'pin' then PIN = v end
  end
end

local function save_settings()
  pcall(function() own:write(SETTINGS, 'host=' .. HOST .. '\npin=' .. PIN .. '\n') end)
end

-- the size of a file on the receive folder, 0 when it is not there
local function local_size(name)
  local ok, e = pcall(function() return dst:exists(name) end)
  if not ok or not e then return 0 end
  local ok2, sz = pcall(function() return dst:size(name) end)
  return ok2 and tonumber(sz) or 0
end

-- a free name in the receive folder: name, then "stem (2).ext", "stem (3).ext", ...
local function free_name(name)
  local ok, e = pcall(function() return dst:exists(name) end)
  if not ok or not e then return name end
  local stem, ext = name:match('^(.*)(%.[^.]+)$')
  if not stem or stem == '' then stem, ext = name, '' end
  for i = 2, 999 do
    local cand = stem .. ' (' .. i .. ')' .. ext
    local ok2, e2 = pcall(function() return dst:exists(cand) end)
    if not ok2 or not e2 then return cand end
  end
  return nil
end

-- why there was no usable answer: the HTTP status, or the host's reason for the failed request
local function why(resp)
  if type(resp) == 'table' and resp.err then return 'no connection: ' .. resp.err end
  local st = type(resp) == 'table' and (tonumber(resp.status) or tonumber(resp.code))
  return st and tostring(st) or 'no answer'
end

local function status_of(resp)
  if type(resp) ~= 'table' then return nil end
  return tonumber(resp.status) or tonumber(resp.code)
end

-- The reader accepts one network request at a time: a second one while the first is open is
-- refused as "busy". So requests wait in a queue and start one after the other.
local net_queue = {}
local net_open = false
local net_pump

local function net_finish(cb, resp)
  net_open = false
  local st = status_of(resp)
  if type(resp) == 'table' and resp.err then
    link_msg = 'Not connected: ' .. tostring(resp.err)
  elseif st == 200 then
    link_msg = 'Connected to ' .. HOST
  elseif st == 401 then
    link_msg = 'Wrong PIN: enter the PIN shown by the server'
  elseif st then
    link_msg = 'Not connected: answer ' .. tostring(st)
  end
  guard('request', cb, resp)
  net_pump()
end

net_pump = function()
  if net_open or #net_queue == 0 then return end
  local item = table.remove(net_queue, 1)
  net_open = true
  local h = { ['X-PIN'] = PIN }
  for k, v in pairs(item.headers or {}) do h[k] = v end
  local opts = { url = 'http://' .. HOST .. item.path, method = item.method, headers = h, body = item.body, timeout_ms = 30000 }
  local ok, job, err = pcall(function()
    return ctx.net:request(opts, function(_, resp) net_finish(item.cb, resp) end)
  end)
  if not ok then net_finish(item.cb, { err = tostring(job) }) return end
  if job == nil then net_finish(item.cb, { err = tostring(err) }) end
end

-- one HTTP request to the Mac, with an optional body. cb(resp); when no answer came back,
-- resp is { err = reason } so the screen can say why
local function call_mac_body(method, path, headers, body, cb)
  net_queue[#net_queue + 1] = { method = method, path = path, headers = headers, body = body, cb = cb }
  net_pump()
end

local function call_mac(method, path, headers, cb)
  call_mac_body(method, path, headers, nil, cb)
end


local function body_of(resp)
  if type(resp) ~= 'table' or type(resp.body) ~= 'string' then return '' end
  return resp.body
end

-- percent-encode a file name for a URL path
local function url_encode(s)
  return (s:gsub('[^%w%-_%.]', function(c) return string.format('%%%02X', c:byte()) end))
end

-- ---------------------------------------------------------------- receive (Nhận)

local step, sync

local function finish(ok, msg)
  busy = false
  if msg then say('! ' .. msg) end
  refresh()
end

local function ack_and_mark(entry)
  call_mac('POST', '/outbox/' .. entry.id .. '/ack', nil, function(resp)
    if status_of(resp) ~= 200 then
      finish(false, 'ack failed for ' .. entry.name .. ' (' .. why(resp) .. ')')
      return
    end
    local st = load_state()
    if st[entry.id] then st[entry.id].done = true; save_state(st) end
    say('done ' .. entry.local_name)
    current = nil
    busy = false
    sync()                          -- the next file on the Mac, if any
  end)
end

step = function()
  local f = current
  if not f then finish(true, nil) return end
  local got = local_size(f.local_name)
  if got >= f.size then
    ack_and_mark(f)
    return
  end
  local last = math.min(got + CHUNK, f.size) - 1
  call_mac('GET', '/file/' .. f.id, { Range = 'bytes=' .. got .. '-' .. last }, function(resp)
    local code = status_of(resp)
    local body = body_of(resp)
    if code ~= 206 or #body == 0 then
      finish(false, 'piece at ' .. got .. ' failed (' .. tostring(code) .. ')')
      return
    end
    local ok, err = pcall(function()
      if got == 0 then dst:write(f.local_name, body) else dst:append(f.local_name, body) end
    end)
    if not ok then finish(false, 'write failed: ' .. tostring(err)) return end
    f.progress = math.floor((got + #body) * 100 / f.size)
    refresh()
    step()
  end)
end

-- the list from the Mac: start on the first file that is not done yet
sync = function()
  if busy then return end
  busy = true
  call_mac('GET', '/outbox', nil, function(resp)
    if status_of(resp) ~= 200 then
      finish(false, 'no answer from the computer (' .. why(resp) .. ')')
      return
    end
    local ok, list = pcall(function() return ctx.json:decode(body_of(resp)) end)
    if not ok or type(list) ~= 'table' then finish(false, 'bad outbox list') return end
    local st = load_state()
    for i = 1, #list do
      local e = list[i]
      local id = tostring(e.id)
      if not (st[id] and st[id].done) then
        if not st[id] then
          local lname = free_name(tostring(e.name))
          if not lname then finish(false, 'no free name for ' .. tostring(e.name)) return end
          st[id] = { local_name = lname, size = tonumber(e.size) or 0, done = false }
          save_state(st)
        end
        current = { id = id, name = tostring(e.name), size = st[id].size, local_name = st[id].local_name }
        say('get ' .. current.name .. ' (' .. current.size .. ' B)')
        step()
        return
      end
    end
    say('nothing new on the computer')
    finish(true, nil)
  end)
end

-- ---------------------------------------------------------------- send (Gửi)

local function fail_send(msg)
  say('! ' .. msg)
  sending = nil
  refresh()
end

local send_piece

send_piece = function()
  local s = sending
  if not s then return end
  if s.offset >= s.total then
    call_mac('POST', '/inbox/' .. url_encode(s.name) .. '/done?total=' .. s.total, nil, function(resp)
      local code = status_of(resp)
      if code == 200 then
        say('sent ' .. s.name)
        sending = nil
        refresh()
        return
      end
      local why = body_of(resp):match('"error":%s*"(%w+)"') or ''
      fail_send('done failed (' .. tostring(code) .. ') ' .. why)
    end)
    return
  end
  local ok, piece = pcall(function() return s.src:read(s.name, s.offset, math.min(CHUNK, s.total - s.offset)) end)
  if not ok or type(piece) ~= 'string' or #piece == 0 then
    fail_send('read failed at ' .. s.offset .. ': ' .. tostring(piece))
    return
  end
  local path = '/inbox/' .. url_encode(s.name) .. '?offset=' .. s.offset .. '&total=' .. s.total
  call_mac_body('POST', path, nil, piece, function(resp)
    local code = status_of(resp)
    if code == 200 then
      s.offset = s.offset + #piece
      s.progress = math.floor(s.offset * 100 / s.total)
      refresh()
      send_piece()
    elseif code == 409 then
      -- the Mac has a different number of bytes: continue from its offset
      local at = tonumber(body_of(resp):match('"offset":%s*(%d+)'))
      if not at or at == s.offset or at > s.total then
        fail_send('offset mismatch at ' .. s.offset .. ' (Mac: ' .. tostring(at) .. ')')
        return
      end
      say('resume at ' .. at)
      s.offset = at
      send_piece()
    else
      fail_send('piece at ' .. s.offset .. ' failed (' .. tostring(code) .. ')')
    end
  end)
end

-- hex of a binary digest (ctx.hash:sha256 returns the 32 raw bytes)
local function hexs(s)
  return (s:gsub('.', function(c) return string.format('%02x', c:byte()) end))
end

-- Where to start sending. The Mac's partial copy is compared with the card's file piece by piece
-- (sha256 of each full 64 KB piece). The first piece that differs, or the end of the Mac's copy
-- if all match, is the offset to send from; the Mac's copy is cut back to that point. So a stale
-- partial copy of another file with the same name is replaced, not continued.
local function plan_resume(s, go)
  call_mac('GET', '/inbox/' .. url_encode(s.name) .. '/sums', nil, function(resp)
    if status_of(resp) ~= 200 then fail_send('sums failed (' .. why(resp) .. ')') return end
    local ok, info = pcall(function() return ctx.json:decode(body_of(resp)) end)
    if not ok or type(info) ~= 'table' then fail_send('bad sums answer') return end
    -- the finished file is already on the Mac, byte for byte: nothing to send
    local fin = info.final
    if type(fin) == 'table' and tonumber(fin.size) == s.total and type(fin.sums) == 'table' then
      local same = true
      local off = 0
      local i = 1
      while off < s.total and same do
        local len = math.min(CHUNK, s.total - off)
        local ok2, piece = pcall(function() return s.src:read(s.name, off, len) end)
        if not ok2 or type(piece) ~= 'string' or #piece ~= len then fail_send('read failed at ' .. off) return end
        local ok3, dig = pcall(function() return ctx.hash:sha256(piece) end)
        if not ok3 or type(dig) ~= 'string' then fail_send('hash failed: ' .. tostring(dig)) return end
        if hexs(dig) ~= fin.sums[i] then same = false end
        off = off + len
        i = i + 1
      end
      if same then
        sending = nil
        say('already on the computer: ' .. s.name)
        refresh()
        return
      end
    end
    local mac = info.sums
    local have = type(mac) == 'table' and #mac or 0
    local macsize = tonumber(info.size) or 0
    local limit = math.min(have, s.total // CHUNK)
    local n = 0
    while n < limit do
      local off = n * CHUNK
      local ok2, piece = pcall(function() return s.src:read(s.name, off, CHUNK) end)
      if not ok2 or type(piece) ~= 'string' or #piece ~= CHUNK then fail_send('read failed at ' .. off) return end
      local ok3, dig = pcall(function() return ctx.hash:sha256(piece) end)
      if not ok3 or type(dig) ~= 'string' then fail_send('hash failed: ' .. tostring(dig)) return end
      if hexs(dig) ~= mac[n + 1] then break end
      n = n + 1
    end
    local keep = n * CHUNK
    if macsize > keep then
      say('computer copy differs: restart at ' .. math.floor(keep / 1024) .. ' KB')
      call_mac('POST', '/inbox/' .. url_encode(s.name) .. '/truncate?size=' .. keep, nil, function(r2)
        if status_of(r2) ~= 200 then fail_send('truncate failed (' .. tostring(status_of(r2)) .. ')') return end
        s.offset = keep
        go()
      end)
    else
      if keep > 0 then say('resume at ' .. keep) end
      s.offset = keep
      go()
    end
  end)
end

-- send one file of a card folder to the Mac. Global: the tests and the taps call it.
function send_entry(folder_name, file_name, size)
  if sending then say('busy: a file is being sent'); refresh(); return end
  local ok, f = pcall(function() return ctx.files:folder(folder_name) end)
  if not ok or not f then say('cannot open ' .. folder_name); refresh(); return end
  local total = size
  if not total then
    local ok2, s2 = pcall(function() return f:size(file_name) end)
    total = ok2 and tonumber(s2) or 0
  end
  if not total or total <= 0 then say('empty or unknown file: ' .. file_name); refresh(); return end
  total = math.tointeger(total) or math.floor(total)
  sending = { name = file_name, src = f, total = total, offset = 0, progress = 0 }
  say('send ' .. file_name .. ' (' .. total .. ' B)')
  refresh()
  plan_resume(sending, send_piece)
end

-- the files of the source folder shown on the send tab
local function open_source()
  src_entries = {}
  page = 1
  local name = SOURCES[src_idx]
  local ok, f = pcall(function() return ctx.files:folder(name) end)
  if not ok or not f then say('cannot open ' .. name); return end
  local ok2, list = pcall(function() return f:list() end)
  if not ok2 or type(list) ~= 'table' then return end
  for i = 1, #list do
    local e = list[i]
    if type(e) == 'table' and not e.dir then src_entries[#src_entries + 1] = e end
  end
end

-- ---------------------------------------------------------------- screen

-- ---- drawing helpers. Text is measured with the device font and cut to the screen width.
local SCREEN_W = 480
local MARGIN = 15
local TEXT_W = SCREEN_W - 2 * MARGIN

local function font_of(name)
  local ok, f = pcall(function() return ctx.fonts[name] end)
  if ok and f then return f end
  return nil
end

local function measure(f, s)
  if f then
    local ok, w = pcall(function() return f:measure(s) end)
    if ok and type(w) == 'number' then return w end
  end
  return (utf8.len(s) or #s) * 12
end

-- remove the last character (UTF-8 aware)
local function drop_last(s)
  local o = utf8.offset(s, -1)
  if o then return s:sub(1, o - 1) end
  return s:sub(1, -2)
end

-- cut s so that it fits in maxw, with '...' at the end
local function fit(f, s, maxw)
  s = tostring(s)
  if measure(f, s) <= maxw then return s end
  while #s > 0 and measure(f, s .. '...') > maxw do s = drop_last(s) end
  return s .. '...'
end

-- a file name that keeps its extension visible: "Very long title...Author.epub"
local function fit_name(f, name, maxw)
  name = tostring(name)
  if measure(f, name) <= maxw then return name end
  local ext = name:match('(%.[^%.]+)$') or ''
  local head = name:sub(1, #name - #ext)
  while #head > 0 and measure(f, head .. '...' .. ext) > maxw do head = drop_last(head) end
  return head .. '...' .. ext
end

local function put(gg, x, y, s, f)
  pcall(function()
    if f then gg:text(x, y, s, { font = f }) else gg:text(x, y, s) end
  end)
end

local function frame(gg, x, y, w, h)
  pcall(function() gg:rect(x, y, w, h) end)
end

local function bar(gg, x, y, w, h)
  pcall(function() gg:rect(x, y, w, h, { fill = true }) end)
end

local function send_pages()
  return math.max(1, math.ceil(#src_entries / ROWS))
end

local function draw_screen(gg)
  pcall(function() gg:clear(0) end)
  local f = font_of('medium')
  local fs = font_of('small') or f

  -- tab bar: two halves, the active one underlined
  local tabs = { { 'recv', 'Receive' }, { 'send', 'Send' }, { 'settings', 'Settings' } }
  local TW = SCREEN_W // #tabs
  for i = 1, #tabs do
    local x = (i - 1) * TW
    local label = tabs[i][2]
    put(gg, x + TW // 2 - measure(f, label) // 2, 18, label, f)
    if tab == tabs[i][1] then bar(gg, x + 16, 56, TW - 32, 4) end
  end

  if tab == 'recv' then
    local configured = HOST ~= '' and PIN ~= ''
    local head = link_msg or (configured and ('Server ' .. HOST) or 'Set the address and PIN in Settings')
    put(gg, MARGIN, 84, fit(f, head, TEXT_W), f)
    put(gg, MARGIN, 116, fit(fs, 'Saves to ' .. TARGET, TEXT_W), fs)
    put(gg, MARGIN, 200, fit(f, last_msg, TEXT_W), f)
    if current and current.progress then
      local pct = current.progress or 0
      frame(gg, MARGIN, 270, TEXT_W, 18)
      bar(gg, MARGIN, 270, math.floor(TEXT_W * pct / 100), 18)
      put(gg, MARGIN, 296, fit(fs, 'downloading ' .. (current.name or '') .. '  ' .. pct .. '%', TEXT_W), fs)
    end
    frame(gg, 10, 728, SCREEN_W - 20, 60)
    put(gg, SCREEN_W // 2 - measure(f, busy and 'working...' or 'Check the computer') // 2, 746,
      busy and 'working...' or 'Check the computer', f)
  elseif tab == 'settings' then
    put(gg, MARGIN, 84, 'Computer address', fs)
    frame(gg, 10, 104, SCREEN_W - 20, 62)
    put(gg, MARGIN + 5, 116, fit(f, HOST ~= '' and HOST or 'not set, tap to enter', TEXT_W - 10), f)
    put(gg, MARGIN, 186, 'PIN (6 digits)', fs)
    frame(gg, 10, 206, SCREEN_W - 20, 62)
    if pin_pad then
      put(gg, MARGIN + 5, 218, string.rep('*', #pin_pad) .. string.rep('-', 6 - #pin_pad), f)
      local keys = { '1', '2', '3', '4', '5', '6', '7', '8', '9', '<', '0', 'OK' }
      for i, k in ipairs(keys) do
        local col = (i - 1) % 3
        local row = (i - 1) // 3
        local x = col * (SCREEN_W // 3)
        local y = 290 + row * 96
        frame(gg, x + 6, y, SCREEN_W // 3 - 12, 88)
        put(gg, x + SCREEN_W // 6 - measure(f, k) // 2, y + 30, k, f)
      end
      put(gg, MARGIN, 700, 'Enter the PIN shown by the server, then OK.', fs)
    else
      put(gg, MARGIN + 5, 218, fit(f, PIN ~= '' and '******' or 'not set, tap to enter', TEXT_W - 10), f)
      put(gg, MARGIN, 300, fit(fs, 'Files are saved to ' .. TARGET, TEXT_W), fs)
      put(gg, MARGIN, 340, 'The address and PIN stay in this app.', fs)
      put(gg, MARGIN, 368, 'Enter the PIN shown by the server.', fs)
    end
  else
    -- source picker: the whole box is a tap target
    frame(gg, 10, 66, SCREEN_W - 20, 50)
    put(gg, MARGIN + 5, 80, fit(f, 'Folder: ' .. SOURCES[src_idx] .. '  >', TEXT_W - 10), f)

    if #src_entries == 0 then
      put(gg, MARGIN, 150, 'no files in this folder', fs)
    end
    local base = (page - 1) * ROWS
    for i = 1, ROWS do
      local e = src_entries[base + i]
      if not e then break end
      local y = 140 + (i - 1) * 58
      put(gg, MARGIN, y, fit_name(f, e.name, TEXT_W), f)
      local kb = math.max(1, math.floor((tonumber(e.size) or 0) / 1024))
      put(gg, MARGIN, y + 28, kb .. ' KB', fs)
      bar(gg, MARGIN, y + 54, TEXT_W, 1)
    end

    -- pager at the bottom of the list
    local pages = send_pages()
    frame(gg, 10, 612, SCREEN_W - 20, 44)
    if page > 1 then put(gg, MARGIN + 10, 622, '< prev', fs) end
    put(gg, SCREEN_W // 2 - 40, 622, page .. ' / ' .. pages, fs)
    if page < pages then put(gg, SCREEN_W - MARGIN - 80, 622, 'next >', fs) end

    put(gg, MARGIN, 672, fit(f, last_msg, TEXT_W), f)
    if sending then
      local pct = sending.progress or 0
      frame(gg, MARGIN, 710, TEXT_W, 18)
      bar(gg, MARGIN, 710, math.floor(TEXT_W * pct / 100), 18)
      put(gg, MARGIN, 736, fit(fs, 'sending ' .. sending.name .. '  ' .. pct .. '%', TEXT_W), fs)
    else
      put(gg, MARGIN, 736, 'tap a file to send it', fs)
    end
  end
end

local draw_failed = false          -- a drawing error is reported once, not on every frame
function on_draw(c, gg)
  local ok, err = pcall(draw_screen, gg)
  if not ok and not draw_failed then
    draw_failed = true
    pcall(function()
      if own then own:append('error.txt', 'draw: ' .. tostring(err) .. '\n') end
    end)
  end
end

-- Editors use the firmware keyboard (ctx.input:text). The address takes host or host:port (port 8080
-- by default); the PIN is the six digits the server shows when it starts.
local function open_host_editor()
  pcall(function()
    ctx.input:text({ title = 'Computer address (host:port)', text = HOST, max_bytes = 64 }, function(c2, text)
      guard('address', function()
      text = (text or ''):gsub('%s', '')
      if text == '' then return end
      if not text:find(':') then text = text .. ':8080' end
      if not text:match('^[%w%.%-]+:%d+$') then say('bad address: ' .. text); refresh(); return end
      HOST = text
      save_settings()
      say('Address saved')
      refresh()
      end)
    end)
  end)
end


function on_input(c, ev)
  if type(ev) == 'table' and ev.type == 'key' then
    -- Back: the host reads its release (so it can offer to leave). Other keys, such as the screenshot
    -- shortcut, are kept by the app: answering false would let the host act on them and close the app.
    local st = ev.phase or ev.state
    if ev.key == 'back' then return st ~= nil and st ~= 'up' end
    return true
  end
  pcall(function()
    if type(ev) ~= 'table' or ev.type ~= 'pointer' or ev.phase ~= 'up' then return end
    if ev.gesture ~= nil and ev.gesture ~= 'tap' then return end
    local x, y = ev.x or 0, ev.y or 0
    if y < 60 then
      local names = { 'recv', 'send', 'settings' }
      tab = names[math.min(3, x // (SCREEN_W // 3) + 1)]
      pin_pad = nil
      if tab == 'send' and #src_entries == 0 then open_source() end
      refresh()
      return
    end
    if tab == 'recv' then
      if y >= 728 and not busy then sync() end
    elseif tab == 'settings' then
      if pin_pad then
        if y >= 290 and y < 290 + 4 * 96 then
          local col = math.min(2, x // (SCREEN_W // 3))
          local row = (y - 290) // 96
          local keys = { '1', '2', '3', '4', '5', '6', '7', '8', '9', '<', '0', 'OK' }
          local k = keys[row * 3 + col + 1]
          if k == '<' then
            if #pin_pad > 0 then pin_pad = pin_pad:sub(1, -2) end
          elseif k == 'OK' then
            if #pin_pad == 6 then
              PIN = pin_pad
              pin_pad = nil
              save_settings()
              say('PIN saved')
            else
              say('the PIN is 6 digits')
            end
          elseif #pin_pad < 6 then
            pin_pad = pin_pad .. k
          end
        end
      elseif y >= 104 and y < 166 then
        open_host_editor()
      elseif y >= 206 and y < 268 then
        pin_pad = ''
      end
    elseif y < 130 then
      src_idx = src_idx % #SOURCES + 1
      open_source()
      refresh()
    elseif y >= 140 and y < 604 then
      local row = math.floor((y - 140) / 58) + 1
      local e = src_entries[(page - 1) * ROWS + row]
      if e and row >= 1 and row <= ROWS then
        send_entry(SOURCES[src_idx], tostring(e.name), tonumber(e.size))
      end
    elseif y >= 612 and y < 656 then
      if x < SCREEN_W // 2 then
        if page > 1 then page = page - 1 end
      elseif page < send_pages() then
        page = page + 1
      end
    end
  end)
  refresh()
  return true
end

local function start(c)
  own = ctx.files
  load_settings()
  local ok, folder = pcall(function() return ctx.files:folder(TARGET) end)
  if not ok or not folder then
    say('cannot open ' .. TARGET)
    refresh()
    return
  end
  dst = folder
  pcall(function() ctx.net:keep_wifi(300000) end)
  if HOST == '' or PIN == '' then
    say('Set the address and PIN in Settings first')
    refresh()
    return
  end
  sync()
end


function on_load(c)
  guard('load', start, c)
end

function on_leave()
  pcall(function() ctx.net:keep_wifi(1) end)
end
