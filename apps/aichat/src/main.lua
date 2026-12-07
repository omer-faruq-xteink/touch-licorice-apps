-- AI Chat for XTOS Licorice (API 2.39; uses tools/gamekit with the readers' ai.lua and aiui.lua).
--
-- Chat with an AI on the reader, with your own key, straight to the service (no Worker): Claude,
-- OpenAI, Gemini, OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server.
-- The list of chats (src/chats.lua keeps them as text files); a chat is the readers' AI
-- conversation (aiui.lua: ready questions, your own question with the docked keyboard, paging).
--
-- From the reader (manifest reader_actions, open): "Ask AI" on the word panel and on an excerpt
-- opens a new chat about that word or passage of the book (in the system text); Back from it
-- returns to the book.

local S = require('chats')
local A = require('ai')

local W, H = kit.W, kit.H
local TOP = 50
local ROW_H, LIST_Y = 78, 100
local BTN_Y, BTN_H = 704, 60

-- this app is AI only: no on / off switch on its AI page
for i = #A.SET, 1, -1 do if A.SET[i][1] == 'aion' then table.remove(A.SET, i) end end

local cfg = {}
for k, v in pairs(A.DEFAULTS) do cfg[k] = v end
local screen = 'list'            -- list | settings | help | the AI screens (aiui)
local chats = {}                 -- the index: { id, title, date, kind }
local page = 1
local cur = nil                  -- the open chat: { id, key, title, kind, book, lang, context, created, msgs }
local from_reader = false        -- opened by the reader's Ask AI: Back from its chat returns to the book
local status, ERR = '', nil
local UI
local keys = 0

------------------------------------------------------------------ helpers

local function note(s) status = tostring(s or '') end
local function refresh() kit.refresh() end
local function short(s, n) return kit.short(tostring(s or ''), n) end
local function F() return ctx.fonts end

local function now_text()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if not ok or type(t) ~= 'table' or not t.valid or not t.year then return '' end
  return string.format('%04d-%02d-%02d %02d:%02d', t.year, t.month, t.day, t.hour, t.minute)
end

local function save_cfg()
  cfg.aion = true
  kit.write('config.txt', (A.cfg_lines(cfg):gsub('^\n', '')))
end
local function load_cfg()
  local t = kit.kv(kit.read('config.txt') or '')
  for k in pairs(A.DEFAULTS) do if t[k] ~= nil then cfg[k] = t[k] end end
  cfg.aion = true
end

local function fit(s, f, maxw)
  s = tostring(s)
  if not f then return short(s, maxw // 11) end
  if kit.width(f, s) <= maxw then return s end
  while #s > 1 and kit.width(f, s .. '~') > maxw do s = kit.drop_last(s) end
  return s .. '~'
end

------------------------------------------------------------------ the network (one request at a time)

local job = nil
local queue = {}
local pump

local function finish(j, resp, err)
  if j.done then return end
  j.done = true
  if job == j then job = nil end
  j.fn(resp, err)
  pump()
  refresh()
end

pump = function()
  if job or #queue == 0 or queue.waiting then return end
  local j = table.remove(queue, 1)
  job = j
  j.since = kit.now_ms()
  local why
  local ok, err = pcall(function()
    local h, w = ctx.net:request(j.opts, function(c, resp) finish(j, resp, nil) end)
    j.handle, why = h, w
  end)
  if not ok then finish(j, nil, tostring(err):sub(1, 60)); return end
  if j.handle then return end
  job = nil
  -- a request given up a moment ago still holds the host's slot: ask again every 600 ms
  if why == 'busy' and (j.tries or 0) < 15 then
    local okt, t = pcall(function() return ctx:after(600, function() queue.waiting = nil; pump(); refresh() end) end)
    if okt and t then j.tries = (j.tries or 0) + 1; table.insert(queue, 1, j); queue.waiting = true; return end
  end
  finish(j, nil, tostring(why or 'could not ask'))
end

local function submit(opts, label, timeout, fn)
  opts.timeout_ms = timeout
  queue[#queue + 1] = { opts = opts, label = label, timeout = timeout, fn = fn }
  pump()
end

-- still waiting? (and a request past its time is given up)
local function busy()
  if job and job.since and job.timeout then
    local t = kit.now_ms()
    if t and t - job.since > job.timeout + 5000 then
      if job.handle then pcall(function() job.handle:cancel() end) end
      finish(job, nil, 'no answer within ' .. (job.timeout // 1000) .. ' s')
    end
  end
  return job ~= nil or #queue > 0
end

local function keep_wifi() pcall(function() ctx.net:keep_wifi(5 * 60 * 1000) end) end

------------------------------------------------------------------ drawing helpers (for aiui too)

local function line_h(f) return kit.line_h(f) end
local function wrap(out, text, fname, width, indent)
  for _, l in ipairs(kit.wrap(text, fname, width)) do
    out[#out + 1] = { s = l, f = fname, h = line_h(fname) + 2, x = indent or 0 }
  end
end

local function bar(gg, labels)
  local n = #labels
  local bw = (W - 8) // n - 2
  for i, l in ipairs(labels) do
    local x = 4 + (i - 1) * (bw + 2)
    gg:rect(x, 6, bw, 36)
    gg:text(x + 8, 13, l, { font = F() and F().small })
  end
  gg:line(0, TOP - 4, W, TOP - 4)
end
local function bar_hit(x, n)
  local bw = (W - 8) // n - 2
  local i = (x - 4) // (bw + 2) + 1
  if i >= 1 and i <= n then return i end
end
local function cell(i, y0, row_h, h) return 16, y0 + (i - 1) * row_h, W - 32, h end

local function draw_status(gg)
  local s = (busy() and job and job.label) or status
  if ERR then gg:text(8, H - 48, short('ERR ' .. ERR, 52), { font = F() and F().small }) end
  if s and s ~= '' then gg:text(8, H - 26, short(s, 52), { font = F() and F().small }) end
end

------------------------------------------------------------------ a chat's system text and ready questions

local PLAIN = 'Reply in plain text: short paragraphs, "- " for list items, no tables, no links to follow. Be concise unless asked for more.'

local function system_of(c)
  if c.kind == 'free' then
    return 'You are a helpful assistant. The person reads your answers on a small black-and-white e-reader.\n' .. PLAIN
  end
  local book = (c.book or '') ~= '' and ('"' .. c.book .. '"') or 'a book'
  local lang = (c.lang or '') ~= '' and (' (language: ' .. c.lang .. ')') or ''
  local t = { 'You help someone who is reading ' .. book .. lang .. ' on a small black-and-white e-reader.' }
  if c.kind == 'word' then
    t[#t + 1] = 'They looked up a word in it:'
  else
    t[#t + 1] = 'They selected this passage:'
  end
  t[#t + 1] = ''
  t[#t + 1] = c.context or ''
  t[#t + 1] = ''
  t[#t + 1] = 'Answer about it. Do not give away what happens later in the book unless they ask.'
  t[#t + 1] = PLAIN
  return table.concat(t, '\n')
end

local function word_of(c) return (c.context or ''):match('^Word: ([^\n]*)') or 'the word' end

local function presets(c)
  local to = (cfg.ailang or '') ~= '' and cfg.ailang or 'English'
  if c.kind == 'text' then
    return { { 'Explain', 'Explain this passage: what it says and why it matters here.' },
             { 'Summarize', 'Summarize this passage in a few sentences.' },
             { 'Translate', 'Translate this passage into ' .. to .. '.' },
             { 'Who or what?', 'Who or what are the people, places and things named in this passage?' },
             { 'Background', 'What background (history, culture, references) helps to understand this passage?' } }
  elseif c.kind == 'word' then
    local w = word_of(c)
    return { { 'Explain', 'Explain the word "' .. w .. '" as it is used in this sentence.' },
             { 'Translate', 'Translate "' .. w .. '" into ' .. to .. ', in the sense used in this sentence.' },
             { 'Examples', 'Give three short example sentences with "' .. w .. '" in this sense.' },
             { 'Origin', 'Where does "' .. w .. '" come from, and which related words are there?' } }
  end
  return {}
end

-- the ready questions in A.items' form: the web search switch, the chat's presets, your own buttons,
-- your question, Start over
local function items(has_chat, web)
  local t = {}
  if A.web_ok(cfg) then t[#t + 1] = { 'Web search: ' .. (web and 'on' or 'off'), 'web' } end
  if cur and not has_chat then for _, p in ipairs(presets(cur)) do t[#t + 1] = { p[1], 'ask', p[2] } end end
  for _, b in ipairs(A.buttons()) do t[#t + 1] = { b.label, 'ask', b.q } end
  t[#t + 1] = { has_chat and 'Ask more' or 'Your question', 'own' }
  if has_chat then t[#t + 1] = { 'Start over', 'new' } end
  return t
end

------------------------------------------------------------------ opening chats

local function show_chat(c, ask_now)
  keys = keys + 1
  c.key = 'k' .. keys
  cur = c
  local msgs = {}
  for i, m in ipairs(c.msgs) do msgs[i] = { role = m.role, label = m.label, text = m.text } end
  UI.restore({ screen = #msgs > 0 and 'chat' or 'aimenu', id = c.key, msgs = msgs, page = 999, pages = 1 })
  if #msgs > 0 then UI.layout(true) end
  if ask_now then UI.ask_own() end
end

local function new_chat()
  if not UI.on() then note('set up the AI in Settings first'); return end
  show_chat({ title = '', kind = 'free', book = '', lang = '', context = '', created = '', msgs = {} }, true)
end

local function open_chat(id)
  if not UI.on() then note('set up the AI in Settings first'); return end
  local c = S.read(id)
  if not c then note('could not read ' .. S.file(id)); return end
  show_chat(c, false)
end

-- an answer came: keep the conversation (a new chat is saved now, named by its first question)
local function answered(ch)
  if not cur or ch.id ~= cur.key then return end
  cur.msgs = ch.msgs
  if cur.title == '' then
    for _, m in ipairs(ch.msgs) do
      if m.role == 'user' then cur.title = short((tostring(m.label or m.text):gsub('%s+', ' ')), 48); break end
    end
  end
  local ok, err = S.save(cur, now_text())
  if not ok then note('not saved: ' .. short(err, 30)) end
  chats = S.load_index()
end

local function trim(s) return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', '')) end

-- a reader's record: a new chat about its word or passage
local function chat_from(r)
  local book = trim((tostring(r.book_title or ''):gsub('%c', ' ')))
  local c = { kind = r.kind == 'word' and 'word' or 'text', book = book, lang = trim(r.lang), created = '', msgs = {} }
  if c.kind == 'word' then
    local w = trim(r.headword) ~= '' and trim(r.headword) or trim(r.text)
    local t = { 'Word: ' .. w }
    if trim(r.definition) ~= '' then t[#t + 1] = 'Dictionary: ' .. trim(r.definition) end
    if trim(r.context) ~= '' then t[#t + 1] = 'Sentence: "' .. trim(r.context) .. '"' end
    c.context = table.concat(t, '\n')
    c.title = w .. (book ~= '' and (' (' .. book .. ')') or '')
  else
    c.context = '"' .. trim((tostring(r.text):gsub('\r', ''))) .. '"' .. (r.truncated and ' [the passage goes on]' or '')
    c.title = book ~= '' and book or 'A passage'
  end
  return c
end

------------------------------------------------------------------ the AI screens

local function set_screen(s)
  if s == 'article' then
    -- leaving a chat: to the book it came from, else to the list
    if from_reader then from_reader = false; pcall(function() ctx:quit() end) end
    cur, screen = nil, 'list'
    chats = S.load_index()
    return
  end
  screen = s
end

UI = require('aiui').new({
  cfg = cfg, save = save_cfg, note = note, refresh = refresh, keep_wifi = keep_wifi, submit = submit,
  wrap = wrap, style = function() return { head = 'large', body = 'medium', meta = 'small' } end,
  bar = bar, bar_hit = bar_hit, cell = cell, fit = fit, short = short,
  draw_status = draw_status, busy = busy, status = function() return status end,
  dims = function() return W, H, TOP end,
  get_screen = function() return screen end, set_screen = set_screen,
  article = function()
    if not cur then return nil end
    return { id = cur.key, title = cur.title ~= '' and cur.title or 'New chat', text = '', system = system_of(cur), what = 'a chat' }
  end,
  items = items, answered = answered,
  set_help = function(path)
    return { 'A long key: put ai.txt in ' .. path .. '/', 'with lines service=deepseek, key=..., model=...;',
             'the app takes it in and deletes the file.' }
  end,
  folder = 'AppFiles/aichat', what = 'a chat',
})

------------------------------------------------------------------ list, settings, help

local function per_page() return (BTN_Y - 30 - LIST_Y) // ROW_H end
local function pages() return math.max(1, (#chats + per_page() - 1) // per_page()) end

local function draw_list(gg)
  local f = F()
  gg:text(16, 12, 'AI Chat', { font = f and f.large })
  kit.button(gg, W - 136, 8, 124, 40, 'Settings', { font = 'medium' })
  local sub = UI.on() and ('with ' .. A.prov(cfg).name .. ' · ' .. #chats .. (#chats == 1 and ' chat' or ' chats'))
    or 'Set up the AI in Settings to start.'
  gg:text(16, 58, sub, { font = f and f.small })
  gg:line(0, LIST_Y - 8, W, LIST_Y - 8)
  if page > pages() then page = pages() end
  local first = (page - 1) * per_page() + 1
  for i = first, math.min(#chats, first + per_page() - 1) do
    local e = chats[i]
    local y = LIST_Y + (i - first) * ROW_H
    gg:text(16, y + 8, fit(e.title ~= '' and e.title or 'Chat', f and f.medium, W - 120), { font = f and f.medium })
    local meta = (e.date or '') .. (e.kind ~= 'free' and '  ·  from a book' or '')
    gg:text(16, y + 40, meta, { font = f and f.small })
    kit.button(gg, W - 92, y + 14, 80, 44, 'Edit', { font = 'small', line_width = 1 })
    gg:line(8, y + ROW_H - 2, W - 8, y + ROW_H - 2)
  end
  if #chats == 0 and UI.on() then gg:text(16, LIST_Y + 20, 'No chats yet: tap New chat.', { font = f and f.medium }) end
  if pages() > 1 then gg:text(W - 80, BTN_Y - 30, page .. '/' .. pages(), { font = f and f.small }) end
  kit.button(gg, 12, BTN_Y, 80, BTN_H, '<', { font = 'medium' })
  kit.button(gg, 104, BTN_Y, W - 208, BTN_H, 'New chat', { font = 'medium', line_width = 3 })
  kit.button(gg, W - 92, BTN_Y, 80, BTN_H, '>', { font = 'medium' })
  draw_status(gg)
end

local SETTINGS = { { 'ai', 'AI service' }, { 'help', 'Help' }, { 'clear', 'Clear all chats' } }
local function set_rect(i) return 16, TOP + 24 + (i - 1) * 96, W - 32, 72 end

local function draw_settings(gg)
  local f = F()
  bar(gg, { 'Back' })
  for i, s in ipairs(SETTINGS) do
    local x, y, w, h = set_rect(i)
    local label = s[2]
    if s[1] == 'ai' then label = 'AI service: ' .. UI.value() end
    if s[1] == 'clear' then label = 'Clear all chats (' .. #chats .. ')' end
    kit.button(gg, x, y, w, h, label, { font = 'medium' })
  end
  local y = TOP + 24 + #SETTINGS * 96 + 10
  for _, l in ipairs({ 'The newest ' .. S.MAX_CHATS .. ' chats are kept: a new one deletes', 'the oldest. A chat keeps its last ' .. S.MAX_MSGS .. ' messages.' }) do
    gg:text(16, y, l, { font = f and f.small }); y = y + 24
  end
  draw_status(gg)
end

local HELP = {
  'Chat with an AI using your own key: Claude, OpenAI, Gemini, OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server. Questions go straight to the service; Wi-Fi is needed.',
  'Set it up in Settings > AI service: the service, your key and a model. A long key: put ai.txt in the app\'s folder with lines service=..., key=..., model=...; the app takes it in and deletes the file.',
  'New chat opens the keyboard for your question. Prev / Next turn the pages of an answer; More gives Ask more and Start over. Edit on a chat renames or deletes it.',
  'From a book (firmware with API 2.39): long-press a word or select a passage and tap Ask AI. A new chat opens about it, with ready questions; Back returns to the same page. Turn the button off in the reader\'s settings.',
  'Limits: the newest ' .. S.MAX_CHATS .. ' chats are kept, a new one deletes the oldest; a chat keeps its last ' .. S.MAX_MSGS .. ' messages. Settings > Clear all chats deletes them all. Chats are text files in AppFiles/aichat/.',
}
local function draw_help(gg)
  bar(gg, { 'Back' })
  local y = TOP + 12
  for _, p in ipairs(HELP) do
    for _, l in ipairs(kit.wrap(p, 'small', W - 32)) do
      if y < H - 40 then gg:text(16, y, l, { font = F() and F().small }) end
      y = y + line_h('small') + 2
    end
    y = y + 10
  end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    if kit.modal() then kit.draw_modal(gg); return end
    if screen == 'settings' then draw_settings(gg)
    elseif screen == 'help' then draw_help(gg)
    elseif UI.handles(screen) then UI.draw(gg)
    else draw_list(gg) end
  end)
  if not ok then pcall(function() gg:text(8, H - 70, short('draw ERR ' .. tostring(e), 46)) end) end
end

------------------------------------------------------------------ input

local function edit_menu(e)
  kit.show({ title = fit(e.title ~= '' and e.title or 'Chat', kit.font('medium'), 360),
    rows = { { { 'Rename', function()
                 kit.close()
                 pcall(function()
                   ctx.input:text({ title = 'Name of the chat', text = e.title, max_bytes = 120 }, function(c, v)
                     if type(v) == 'string' and trim(v) ~= '' then S.rename(e.id, (trim(v):gsub('%s+', ' '))); chats = S.load_index() end
                     refresh()
                   end)
                 end)
               end },
               { 'Delete', function() kit.close(); S.remove(e.id); chats = S.load_index(); note('chat deleted') end } },
             { { 'Cancel', kit.close } } },
    cancel = kit.close })
end

local function clear_all()
  if #chats == 0 then note('no chats to clear'); return end
  kit.show({ title = 'Delete all ' .. #chats .. ' chats?', lines = { 'Their files are removed from the card.' },
    rows = { { { 'Delete all', function() kit.close(); S.clear(); chats = {}; page = 1; note('all chats deleted') end },
               { 'Cancel', kit.close } } },
    cancel = kit.close })
end

local function inside(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end

local function tap(x, y)
  if kit.tap_modal(x, y) then return end
  if screen == 'list' then
    note('')
    if inside(x, y, W - 136, 8, 124, 40) then screen = 'settings'; return end
    if y >= BTN_Y then
      if x < 100 then page = math.max(1, page - 1)
      elseif x > W - 100 then page = math.min(pages(), page + 1)
      else new_chat() end
      return
    end
    if y >= LIST_Y and y < LIST_Y + per_page() * ROW_H then
      local i = (page - 1) * per_page() + (y - LIST_Y) // ROW_H + 1
      local e = chats[i]
      if e then if x > W - 100 then edit_menu(e) else open_chat(e.id) end end
    end
  elseif screen == 'settings' then
    if y < TOP then screen = 'list'; return end
    for i, s in ipairs(SETTINGS) do
      if inside(x, y, set_rect(i)) then
        if s[1] == 'ai' then UI.open_settings()
        elseif s[1] == 'help' then screen = 'help'
        else clear_all() end
        return
      end
    end
  elseif screen == 'help' then
    if y < TOP then screen = 'settings' end
  elseif UI.handles(screen) then
    UI.tap(x, y)
  end
end

local function go_back()
  if kit.modal() then kit.close(); return true end
  if screen == 'help' then screen = 'settings'
  elseif screen == 'settings' then screen = 'list'
  elseif screen == 'aiset' then screen = 'settings'
  elseif UI.handles(screen) then UI.back()
  else return false end
  return true
end

function on_input(c, ev)
  ERR = nil
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    busy()
    if ev.type == 'pointer' and ev.phase == 'up' then
      local g = ev.gesture
      if (g == 'swipe_left' or g == 'swipe_right') and not kit.modal() then
        local d = g == 'swipe_left' and 1 or -1
        if screen == 'chat' then UI.page(d) elseif screen == 'list' then page = math.max(1, math.min(pages(), page + d)) end
      elseif g == nil or g == 'tap' then tap(ev.x or 0, ev.y or 0) end
    elseif ev.type == 'key' and ev.key == 'back' then
      if ev.phase ~= nil and ev.phase ~= 'up' then return end
      handled = go_back()
    elseif ev.type == 'key' and kit.key_accepted(ev) and not kit.modal() then
      local d = (ev.key == 'down' or ev.key == 'right') and 1 or (ev.key == 'up' or ev.key == 'left') and -1 or 0
      if d ~= 0 then
        if screen == 'chat' then UI.page(d) elseif screen == 'list' then page = math.max(1, math.min(pages(), page + d)) end
      end
    end
  end)
  if not ok then ERR = tostring(e) end
  refresh()
  return handled
end

function on_load(c)
  local ok, e = pcall(function()
    load_cfg()
    UI.import()                                    -- ai.txt in the app's folder
    chats = S.load_index()
    -- the reader's records: the newest one is this session's (ctx.launch); the inbox is emptied
    local L = ctx.launch
    pcall(function()
      local list = ctx.inbox and ctx.inbox:list(50)
      local last = 0
      for _, r in ipairs(type(list) == 'table' and list or {}) do last = math.max(last, math.tointeger(tonumber(r.seq) or 0) or 0) end
      if last > 0 then ctx.inbox:ack(last) end
    end)
    if type(L) == 'table' and L.source == 'reader' and type(L.item) == 'table' and type(L.item.text) == 'string' and L.item.text ~= '' then
      from_reader = true
      if UI.on() then show_chat(chat_from(L.item), false)
      else screen = 'settings'; note('set up the AI service first, then ask again from the book') end
    end
  end)
  if not ok then ERR = tostring(e) end
end

if rawget(_G, '__TEST') then
  __TEST.api = { screen = function() return screen end, cur = function() return cur end, chats = function() return chats end,
                 status = function() return status end, S = S, ui = function() return UI end, cfg = cfg, system_of = system_of }
end
