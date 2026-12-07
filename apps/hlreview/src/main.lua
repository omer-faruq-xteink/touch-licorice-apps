-- Highlight Review for XTOS Licorice, API 2.33 (uses tools/gamekit). No network.
--
-- Brings back the highlights of Public/MyClippings.txt (the reading apps' archive: Instapaper,
-- wallabag, Readwise, RSS, Hacker News, Wikipedia) on a spaced schedule: each day a few, due
-- ones first; "Recall first" hides a few words (the note, if any, shows under them) until a
-- tap, "Just reread" shows them whole. The file is read from where the last read stopped; the only
-- writes are the reader's "Export highlight" passages, appended (src/export.lua).
-- src/clip.lua holds the parsing, the index, the schedule and the hidden words.

local C = require('clip')
local X = require('export')         -- the reader's Export highlight button
local TD = require('today')         -- what is due, for Reading Home (tools/gamekit/today.lua)
local W, H = kit.W, kit.H
local NAME = 'MyClippings.txt'
local DAILY = { 3, 5, 10, 20 }
local ROWS = 12                       -- All highlights: rows a page

local cfg = { mode = 'recall', daily = 5, lock = false, cover = false }
local screen = 'home'                 -- home | review | all | item | settings
local ix = C.new()
local today = 0
local set = { day = -1, ids = {}, pos = 1 }   -- today's highlights, fixed for the day
local card = nil                      -- { id, text, note, masked, hidden, revealed }
local cur = nil                       -- the highlight open in "item"
local all_top, all_rows = 1, nil
local src = 'ok'                      -- ok | nofolder | nofile
local status, ERR = nil, nil

local function sread(n) return kit.read(n) end
local function refresh() kit.refresh() end

------------------------------------------------------------------ files

local function load_cfg()
  local t = kit.kv(kit.read('cfg.txt') or '')
  cfg.mode = t.mode == 'reread' and 'reread' or 'recall'
  cfg.daily = tonumber(t.daily) or 5
  cfg.lock, cfg.cover = t.lock == '1', t.cover == '1'
end
local function save_cfg()
  kit.write('cfg.txt', 'mode=' .. cfg.mode .. '\ndaily=' .. cfg.daily .. '\nlock=' .. (cfg.lock and '1' or '0')
    .. '\ncover=' .. (cfg.cover and '1' or '0'))
end

-- the index to its files: the text shards and the articles first, sched.txt last; a failed write
-- (card full, a file over 256 KB) keeps everything in memory and says so; true when saved
local function save_index()
  pcall(function() ctx.budget:extend() end)
  local files = C.encode(ix, sread)
  local names = {}
  for n in pairs(files) do if n ~= 'sched.txt' then names[#names + 1] = n end end
  table.sort(names)
  names[#names + 1] = 'sched.txt'
  for _, n in ipairs(names) do
    local ok, r, err = pcall(function() return ctx.storage:write(n, files[n]) end)
    if not ok or not r then
      status = 'Highlights could not be saved (' .. tostring(ok and err or r) .. ')'
      return false
    end
  end
  C.committed(ix)
  all_rows = nil
  return true
end

local function save_set() kit.write('today.txt', set.day .. '\t' .. table.concat(set.ids, ',') .. '\t' .. set.pos) end
local function load_set()
  local d, ids, pos = (kit.read('today.txt') or ''):match('^(%-?%d+)\t([^\t]*)\t(%d+)')
  set = { day = tonumber(d) or -1, ids = {}, pos = tonumber(pos) or 1 }
  for id in (ids or ''):gmatch('[^,]+') do set.ids[#set.ids + 1] = id end
end

-- the local day; the clock not set: the day last seen
local function day_now()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if ok and type(t) == 'table' and t.valid and t.local_sec then return t.local_sec // 86400 end
  return set.day >= 0 and set.day or 0
end

-- MyClippings.txt from where the last read stopped (a smaller file is read again from the start)
local function import()
  local ok, pub = pcall(function() return ctx.files and ctx.files.folder and ctx.files:folder('Public') end)
  if not ok or not pub then src = 'nofolder'; return end
  local oks, size = pcall(function() return pub:size(NAME) end)
  size = oks and tonumber(size) or nil
  if not size then src = 'nofile'; return end
  src = 'ok'
  local off = tonumber(kit.read('read.txt') or '') or 0
  if size < off then off = 0 end
  -- read.txt moves on only once what was read is saved; a long first import is saved every few
  -- hundred highlights (the texts leave memory each time)
  local buf, pos, pending = '', off, 0
  local function commit()
    if not save_index() then return false end
    kit.write('read.txt', tostring(off))
    pending = 0
    return true
  end
  while pos < size do
    pcall(function() ctx.budget:extend() end)
    local okr, piece = pcall(function() return pub:read(NAME, pos, 65536) end)
    if not okr or type(piece) ~= 'string' or piece == '' then break end
    pos, buf = pos + #piece, buf .. piece
    local es, used = C.parse(buf)
    if used > 0 then
      pending = pending + #es
      C.merge(ix, es, today)
      off, buf = off + used, buf:sub(used + 1)
      if pending >= 300 and not commit() then return end
    end
  end
  if pending > 0 then commit() end
end

------------------------------------------------------------------ outside the app (lock screen, cover, widget)

local remaining                       -- today's highlights still to review (the day, below)

-- at most n bytes, never inside a UTF-8 character, an ellipsis when cut
local function cut(s, n)
  s = tostring(s or ''):gsub('[\t\n]+', ' ')
  if #s <= n then return s end
  return (s:sub(1, n - 3):gsub('[\192-\255][\128-\191]*$', '')) .. '\226\128\166'
end

-- the highlights shown outside the app (C.outside's order), with their texts: read shard by
-- shard (C.text keeps one shard), so each shard is read once
local function outside_items(k)
  local ids, order, out = C.outside(ix, set.ids, k, today), {}, {}
  for i, oid in ipairs(ids) do order[i] = { i = i, id = oid, sh = ix.byid[oid].shard } end
  table.sort(order, function(a, b) if a.sh ~= b.sh then return a.sh < b.sh end return a.i < b.i end)
  for _, o in ipairs(order) do
    local it = ix.byid[o.id]
    out[o.i] = { id = o.id, title = it.title, source = it.source, text = C.text(ix, o.id, sread) or '' }
  end
  return out
end

-- the lock screen and the cover as the host has them (the user may change them in its settings)
local function lock_on()
  local ok, v = pcall(function() return ctx.lockscreen and ctx.lockscreen:is_default() end)
  return ok and v == true
end
local function cover_on()
  local ok, v = pcall(function() return ctx.lockscreen and ctx.lockscreen:is_wallpaper() end)
  if ok and v ~= nil then return v == true end
  return cfg.cover
end

local function due_today() return remaining() end

-- the cover: a quote card in the lower part of a transparent layer (the page shows above it)
local function set_cover(q)
  local layer = ctx.layers:create(W, H)
  if not layer then return end
  -- as tall as its quote (at most 8 lines), ending near the bottom: a short one covers less page
  local lh = kit.line_h('medium') + 4
  local lines = kit.wrap('\226\128\156' .. cut(q.text, 400) .. '\226\128\157', 'medium', W - 72)
  while #lines > 8 do table.remove(lines) end
  local h = 20 + #lines * lh + 14 + 28 + 16
  local top = 790 - h
  local foot = q.title .. ((q.source or '') ~= '' and ('  \194\183  ' .. q.source) or '')
  layer:draw(function(lg)
    lg:rect(16, top, W - 32, h, { fill = true, color = 0 })
    lg:rect(16, top, W - 32, h)
    lg:rect(19, top + 3, W - 38, h - 6)
    local y = top + 20
    for _, ln in ipairs(lines) do lg:text(36, y, ln, { font = kit.font('medium') }); y = y + lh end
    lg:text(36, y + 14, kit.short(foot, 42), { font = kit.font('small') })
  end)
  pcall(function() ctx.lockscreen:set_wallpaper(layer) end)
  pcall(function() layer:release() end)
end

-- an upper bound of the JSON the host makes of v (each non-ASCII character counted as a \u
-- escape): the widget's snapshot must stay within 4096 bytes
local function json_len(v)
  local t = type(v)
  if t == 'string' then
    local n = 2
    for i = 1, #v do
      local b = v:byte(i)
      if b < 32 or b == 34 or b == 92 then n = n + 6 elseif b < 128 then n = n + 1 elseif b >= 192 then n = n + 6 end
    end
    return n
  elseif t == 'number' then return #tostring(math.floor(v)) + 1
  elseif t == 'table' then
    local n = 2
    if #v > 0 then for _, x in ipairs(v) do n = n + json_len(x) + 1 end
    else for k, x in pairs(v) do n = n + json_len(tostring(k)) + json_len(x) + 2 end end
    return n
  end
  return 5
end

-- the desk widget: today's quote now, then one a day at each of the next 7 local midnights
local function publish_widget(items)
  if not ctx.widget or #items == 0 then return end
  local ok, now = pcall(function() return ctx.clock:now() end)
  if not ok or type(now) ~= 'table' or not now.valid or not now.epoch_sec or not now.local_sec then return end
  local mid = now.epoch_sec - now.local_sec % 86400 + 86400
  local max, snap = 320, nil
  repeat
    local function field(key, n)
      local tl = {}
      for k = 1, 7 do tl[k] = { at = mid + (k - 1) * 86400, text = cut(items[k % #items + 1][key], n) } end
      return { text = cut(items[1][key], n), timeline = tl }
    end
    snap = { title = field('title', 80), source = field('source', 40), text = field('text', max),
             expires_at = mid + 7 * 86400, open = { page = 'review' } }
    max = max - 20
  until json_len(snap) <= 4000 or max < 40
  pcall(function() ctx.widget:publish('quote', snap) end)
end

-- the lock screen's file, the widget and the cover: when the app opens, a new day begins, the
-- day's set is done or the cover is turned on (not after every card: it reads many shards)
local lock_quotes = nil               -- the lock file's quote lines, kept to update its count
local function write_lock()
  if lock_quotes then
    kit.write('lock.txt', due_today() .. '\t' .. today .. (#lock_quotes > 0 and ('\n' .. table.concat(lock_quotes, '\n')) or ''))
  end
end
local function refresh_outside(force_cover)
  pcall(function() ctx.budget:extend() end)
  local items = outside_items(24)
  local first8 = {}
  for i = 1, math.min(8, #items) do first8[i] = items[i] end
  publish_widget(first8)
  lock_quotes = {}
  for _, q in ipairs(items) do lock_quotes[#lock_quotes + 1] = cut(q.title, 120) .. '\t' .. cut(q.source, 60) .. '\t' .. cut(q.text, 600) end
  write_lock()
  if (force_cover or cover_on()) and items[1] and ctx.lockscreen and ctx.layers then pcall(set_cover, items[1]) end
end

------------------------------------------------------------------ the day

remaining = function()
  local n = 0
  for i = set.pos, #set.ids do
    local it = ix.byid[set.ids[i]]
    if it and it.state ~= 'done' then n = n + 1 end
  end
  return n
end

-- quiet: no refresh of the lock screen and widget (on_load does it once itself)
local function ensure_day(quiet)
  today = day_now()
  local changed = false
  if set.day ~= today then
    set = { day = today, ids = {}, pos = 1 }
    changed = true
  end
  -- fixed for the day once made, but topped up to the daily count (the first start before any
  -- highlight, or highlights made later in the day): items graded today are no longer due
  if #set.ids < cfg.daily then
    local have = {}
    for _, id in ipairs(set.ids) do have[id] = true end
    for _, id in ipairs(C.daily(ix, today, cfg.daily + #set.ids)) do
      if #set.ids >= cfg.daily then break end
      if not have[id] then set.ids[#set.ids + 1] = id; changed = true end
    end
  end
  if changed then
    save_set()
    if not quiet and set.pos == 1 then refresh_outside() end   -- a new day (not a top-up)
  end
end

------------------------------------------------------------------ the review

local function open_card()
  while set.pos <= #set.ids do
    local it = ix.byid[set.ids[set.pos]]
    if it and it.state ~= 'done' then break end
    set.pos = set.pos + 1
  end
  if set.pos > #set.ids then
    card, screen, status = nil, 'home', 'Done for today'
    save_set()
    refresh_outside()
    return
  end
  local id = set.ids[set.pos]
  local text, note = C.text(ix, id, sread)
  card = { id = id, text = text or '', note = note or '', revealed = cfg.mode == 'reread' }
  if cfg.mode == 'recall' then card.masked, card.hidden = C.cloze(card.text) end
  screen = 'review'
end

-- Reading Home's "From your apps": the highlights left today, then for the next 30 days how many
-- come due (seen ones due that day, topped up with new ones, up to the daily count)
local function write_today()
  local rows = {}
  local left = remaining()
  if left > 0 then rows[#rows + 1] = 'due\t' .. TD.ymd(today) .. '\t' .. left end
  local per, new = {}, 0
  for _, it in ipairs(ix.items) do
    if it.state == 'seen' and it.due > today and it.due <= today + 30 then per[it.due] = (per[it.due] or 0) + 1
    elseif it.state == 'new' then new = new + 1 end
  end
  for d = today + 1, today + 30 do
    local n = math.min(cfg.daily, (per[d] or 0) + new)
    if n > 0 then rows[#rows + 1] = 'due\t' .. TD.ymd(d) .. '\t' .. n end
  end
  TD.write('hlreview', 'Highlight Review', rows)
end

local function grade(answer)
  local it = card and ix.byid[card.id]
  if not it then return end
  C.grade(it, answer, today)
  set.pos = set.pos + 1
  save_index()
  save_set()
  pcall(write_today)
  open_card()
end

------------------------------------------------------------------ All highlights

-- rows grouped by title, the newest highlight's group first: { head = title, first = id } and { id }
local function rows()
  if all_rows then return all_rows end
  local order, groups = {}, {}
  for i = #ix.items, 1, -1 do
    local it = ix.items[i]
    if not groups[it.title] then groups[it.title] = {}; order[#order + 1] = it.title end
    table.insert(groups[it.title], it.id)
  end
  all_rows = {}
  for _, t in ipairs(order) do
    all_rows[#all_rows + 1] = { head = t, first = groups[t][1] }
    for _, id in ipairs(groups[t]) do all_rows[#all_rows + 1] = { id = id } end
  end
  return all_rows
end

------------------------------------------------------------------ drawing

local function F(n) return kit.font(n) end
local function day_of(added) return (added or ''):match('(%d+ %a+ %d+)') or '' end

-- wrapped lines of s from y, at most up to ymax; the last one cut with an ellipsis
local function para(gg, s, fname, y, ymax, x)
  local lh, w = kit.line_h(fname) + 4, W - 2 * (x or 20)
  local lines = kit.wrap(s, fname, w)
  local fit = math.max(1, (ymax - y) // lh)
  if #lines > fit then                  -- the last line that fits ends with an ellipsis instead
    local last = lines[fit]
    while #last > 0 and kit.width(F(fname), last .. ' \226\128\166') > w do last = kit.drop_last(last) end
    lines[fit] = last .. ' \226\128\166'
    for i = #lines, fit + 1, -1 do lines[i] = nil end
  end
  for _, ln in ipairs(lines) do gg:text(x or 20, y, ln, { font = F(fname) }); y = y + lh end
  return y
end

local function bar(gg, title)
  kit.button(gg, 8, 8, 110, 44, 'Back', { font = 'small' })
  if title then gg:text(W - 20 - kit.width(F('small'), title), 20, title, { font = F('small') }) end
  gg:line(0, 60, W, 60)
end

local HOME_BTNS = { { 'Start', 'start' }, { 'All highlights', 'all' }, { 'Settings', 'settings' } }
local function home_buttons()
  local out = {}
  for _, b in ipairs(HOME_BTNS) do
    if (b[2] ~= 'start' or remaining() > 0) and (b[2] ~= 'all' or #ix.items > 0) then out[#out + 1] = b end
  end
  return out
end
local function home_rect(i) return 40, 330 + (i - 1) * 90, W - 80, 70 end

local function draw_home(gg)
  gg:text(20, 24, 'Highlight Review', { font = F('large') })
  if #ix.items == 0 then
    local y = 100
    for _, l in ipairs({ 'No highlights yet.', '', 'Highlights you make in Instapaper,', 'wallabag, Readwise, RSS, Hacker News',
      'and Wikipedia are collected in', 'Public/MyClippings.txt on the card;', 'they show up here.' }) do
      gg:text(20, y, l, { font = F('small') }); y = y + 28
    end
    if src == 'nofolder' then gg:text(20, y + 10, 'The Public folder could not be opened.', { font = F('small') }) end
  else
    gg:text(20, 70, #ix.items .. ' highlights from MyClippings.txt', { font = F('small') })
    local n = remaining()
    gg:text(20, 200, n > 0 and ('Today: ' .. n .. (n == 1 and ' highlight' or ' highlights')) or 'All done for today', { font = F('large') })
  end
  for i, b in ipairs(home_buttons()) do
    local x, y, w, h = home_rect(i)
    kit.button(gg, x, y, w, h, b[1])
  end
end

local function card_buttons()
  if not card.revealed then return { { 'Tap to reveal', 'reveal' } } end
  if cfg.mode == 'reread' then return { { 'Important', 'important' }, { 'OK', 'ok' }, { 'Done', 'done' } } end
  return { { 'Remembered', 'remembered' }, { 'Forgot', 'forgot' } }
end
local function button_rect(i, n)
  local gap = 12
  local w = (W - 40 - (n - 1) * gap) // n
  return 20 + (i - 1) * (w + gap), H - 130, w, 70
end

local function draw_card(gg)
  local it = ix.byid[card.id]
  bar(gg, set.pos .. ' / ' .. #set.ids)
  local y = para(gg, it.title, 'medium', 76, 150)
  gg:text(20, y + 2, kit.short(it.source .. '  ·  ' .. day_of(it.added), 44), { font = F('small') })
  y = y + 40
  local ymax = H - 150
  if card.revealed then
    y = para(gg, card.text, 'medium', y, ymax)
    if card.note ~= '' then para(gg, 'Note: ' .. card.note, 'small', y + 12, ymax) end
  elseif #(card.hidden or {}) == 0 then
    y = para(gg, card.text, 'medium', y, ymax)
    if card.note ~= '' then y = para(gg, 'Note: ' .. card.note, 'small', y + 12, ymax) end
    gg:text(20, y + 16, 'Do you remember where it comes from?', { font = F('small') })
  else                                  -- a few words hidden; the note, if any, under it as a hint
    y = para(gg, card.masked, 'medium', y, ymax)
    if card.note ~= '' then para(gg, 'Note: ' .. card.note, 'small', y + 12, ymax) end
  end
  local bs = card_buttons()
  for i, b in ipairs(bs) do
    local x, by, w, h = button_rect(i, #bs)
    kit.button(gg, x, by, w, h, b[1], { font = #bs > 2 and 'small' or 'medium' })
  end
end

local function draw_all(gg)
  local rs = rows()
  kit.button(gg, 8, 8, 110, 44, 'Back', { font = 'small' })
  kit.button(gg, 130, 8, 110, 44, 'Prev', { font = 'small' })
  kit.button(gg, 252, 8, 110, 44, 'Next', { font = 'small' })
  gg:line(0, 60, W, 60)
  local y = 72
  for i = all_top, math.min(#rs, all_top + ROWS - 1) do
    local r = rs[i]
    if r.head then
      gg:text(16, y + 10, kit.short(r.head, 40), { font = F('medium') })
    else
      local it = ix.byid[r.id]
      local t = C.text(ix, r.id, sread) or ''
      gg:text(36, y + 12, kit.short((it.state == 'done' and '(hidden) ' or '') .. t, 40), { font = F('small') })
    end
    y = y + 54
  end
  if #rs > ROWS then
    gg:text(W - 120, H - 34, ((all_top - 1) // ROWS + 1) .. ' / ' .. ((#rs - 1) // ROWS + 1), { font = F('small') })
  end
end

local function item_buttons()
  local it = ix.byid[cur]
  return { { 'Review now', 'now' }, { it.state == 'done' and 'Bring back' or 'Hide', 'hide' } }
end
local function draw_item(gg)
  local it = ix.byid[cur]
  local text, note = C.text(ix, cur, sread)
  bar(gg, nil)
  local y = para(gg, it.title, 'medium', 76, 150)
  gg:text(20, y + 2, kit.short(it.source .. '  ·  ' .. day_of(it.added), 44), { font = F('small') })
  y = para(gg, text or '', 'medium', y + 40, H - 150)
  if (note or '') ~= '' then para(gg, 'Note: ' .. note, 'small', y + 12, H - 150) end
  for i, b in ipairs(item_buttons()) do
    local x, by, w, h = button_rect(i, 2)
    kit.button(gg, x, by, w, h, b[1])
  end
end

local function settings_list()
  return { { 'Mode: ' .. (cfg.mode == 'reread' and 'Just reread' or 'Recall first'), 'mode' },
           { 'Daily: ' .. cfg.daily, 'daily' },
           { 'Lock screen: ' .. (lock_on() and 'on' or 'off'), 'lock' },
           { 'Cover: ' .. (cover_on() and 'on' or 'off'), 'cover' } }
end
local function set_rect(i) return 40, 90 + (i - 1) * 90, W - 80, 70 end
local function draw_settings(gg)
  bar(gg, 'Settings')
  for i, s in ipairs(settings_list()) do
    local x, y, w, h = set_rect(i)
    kit.button(gg, x, y, w, h, s[1])
  end
  local y = 90 + #settings_list() * 90 + 10
  for _, l in ipairs({ 'Recall first hides a few words of the passage', '(its note shows as a hint) until you tap;', 'Just reread shows it whole.', '',
                       "The reader's Export highlight button: turn it", "off in the reader's settings." }) do
    gg:text(40, y, l, { font = F('small') }); y = y + 26
  end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    if screen == 'review' and card then draw_card(gg)
    elseif screen == 'all' then draw_all(gg)
    elseif screen == 'item' and cur then draw_item(gg)
    elseif screen == 'settings' then draw_settings(gg)
    else draw_home(gg) end
    local line = status or ERR
    if line then gg:text(20, H - 40, kit.short(line, 44), { font = F('small') }) end
  end)
  if not ok then pcall(function() gg:text(8, H - 70, kit.short('draw ERR ' .. tostring(e), 46)) end) end
end

------------------------------------------------------------------ input

local function inside(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end

local function go_back()
  if screen == 'item' then screen = 'all'
  else screen, card = 'home', nil end
end

local function review_now(id)
  for i = #set.ids, set.pos, -1 do if set.ids[i] == id then table.remove(set.ids, i) end end
  table.insert(set.ids, set.pos, id)
  local it = ix.byid[id]
  if it.state == 'done' then it.state = it.step > 0 and 'seen' or 'new'; save_index() end
  save_set()
  open_card()
end

local function tap(x, y)
  status = nil
  if screen ~= 'home' and inside(x, y, 8, 8, 110, 44) then go_back(); return end
  if screen == 'home' then
    for i, b in ipairs(home_buttons()) do
      if inside(x, y, home_rect(i)) then
        if b[2] == 'start' then open_card()
        elseif b[2] == 'all' then screen, all_top = 'all', 1
        else screen = 'settings' end
        return
      end
    end
  elseif screen == 'review' and card then
    local bs = card_buttons()
    for i, b in ipairs(bs) do
      if inside(x, y, button_rect(i, #bs)) then
        if b[2] == 'reveal' then card.revealed = true else grade(b[2]) end
        return
      end
    end
  elseif screen == 'all' then
    local rs = rows()
    if inside(x, y, 130, 8, 110, 44) then all_top = math.max(1, all_top - ROWS); return end
    if inside(x, y, 252, 8, 110, 44) then if all_top + ROWS <= #rs then all_top = all_top + ROWS end; return end
    local r = y >= 72 and rs[all_top + (y - 72) // 54]
    if r and (y - 72) // 54 < ROWS then cur, screen = r.first or r.id, 'item' end
  elseif screen == 'item' and cur then
    for i, b in ipairs(item_buttons()) do
      if inside(x, y, button_rect(i, 2)) then
        local it = ix.byid[cur]
        if b[2] == 'now' then review_now(cur)
        elseif it.state == 'done' then it.state, it.due = it.step > 0 and 'seen' or 'new', today; save_index()
        else C.grade(it, 'done', today); save_index() end
        return
      end
    end
  elseif screen == 'settings' then
    for i, s in ipairs(settings_list()) do
      if inside(x, y, set_rect(i)) then
        if s[2] == 'mode' then cfg.mode = cfg.mode == 'recall' and 'reread' or 'recall'
        elseif s[2] == 'daily' then
          local k = 1
          for j, n in ipairs(DAILY) do if n == cfg.daily then k = j end end
          cfg.daily = DAILY[k % #DAILY + 1]
        elseif s[2] == 'lock' then              -- on: the host asks the user to confirm
          if lock_on() then pcall(function() ctx.lockscreen:clear_default() end); cfg.lock = false
          else pcall(function() ctx.lockscreen:set_default() end); cfg.lock = true end
        elseif s[2] == 'cover' then
          if cover_on() then pcall(function() ctx.lockscreen:clear_wallpaper() end); cfg.cover = false
          else cfg.cover = true; refresh_outside(true) end
        end
        save_cfg()
        return
      end
    end
  end
end

function on_input(c, ev)
  ERR = nil
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    ensure_day()
    if ev.type == 'pointer' and ev.phase == 'up' then tap(ev.x or 0, ev.y or 0)
    elseif ev.type == 'key' and ev.key == 'back' then
      if ev.phase ~= 'up' and ev.phase ~= nil then return end   -- Back acts on its release
      if screen == 'home' then handled = false else go_back() end
    elseif ev.type == 'key' and kit.key_accepted(ev) and screen == 'all' then
      local rs = rows()
      if ev.key == 'down' or ev.key == 'right' then if all_top + ROWS <= #rs then all_top = all_top + ROWS end
      elseif ev.key == 'up' or ev.key == 'left' then all_top = math.max(1, all_top - ROWS) end
    end
  end)
  if not ok then ERR = tostring(e) end
  refresh()
  return handled
end

function on_load(c)
  local ok, e = pcall(function()
    load_cfg()
    load_set()
    pcall(function() ctx.budget:extend() end)
    ix = C.decode({ ['sched.txt'] = kit.read('sched.txt'), ['heads.txt'] = kit.read('heads.txt') })
    today = day_now()
    local sent = X.run(true)
    import()
    if sent > 0 then status = sent .. (sent == 1 and ' highlight' or ' highlights') .. ' exported from your books' end
    ensure_day(true)
    refresh_outside()
    pcall(write_today)
    -- opened from the desk widget: straight to the review
    local okl, l = pcall(function() return ctx.launch end)
    if okl and type(l) == 'table' and type(l.open) == 'table' and l.open.page == 'review' and remaining() > 0 then open_card() end
    -- opened from Reading Home's highlight of the day: that highlight's page (Back: All highlights)
    if okl and type(l) == 'table' and type(l.open) == 'table' and l.open.page == 'highlight' and ix.byid[l.open.id] then
      cur, screen = l.open.id, 'item'
    end
  end)
  if not ok then ERR = tostring(e) end
end

-- leaving: the lock screen's count of what is left today (one small write)
function on_leave() pcall(write_lock) end

if rawget(_G, '__TEST') then
  __TEST.api = { ix = function() return ix end, screen = function() return screen end,
                 current = function() return (screen == 'item' and cur) or (card and card.id) end,
                 err = function() return ERR end }
end
