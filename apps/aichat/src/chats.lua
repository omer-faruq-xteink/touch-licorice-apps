-- AI Chat's saved conversations: one plain text file a chat in the app's folder on the card
-- (AppFiles/aichat/chat-<n>.txt, ctx.files), readable on a computer, and an index of them
-- (index.txt in ctx.storage: "id \t title \t date \t kind" a line, newest first).
--
--   title: Dune                        the chat's name
--   kind: text                         free | text (a book's passage) | word (a book's word)
--   book: Dune                         from the reader: the book's title and language
--   lang: en
--   created: 2026-12-07 20:05
--   context: Fear is the mind-killer.  the passage, or the word with its definition and sentence
--                                      ("\n" for a line break)
--   (a blank line)
--   === You: Explain ===               a question (its button's name after "You: "), then its text
--   Explain this passage...
--
--   === AI ===                         an answer
--   ...
--
-- Limits (never a stop: the oldest goes): MAX_CHATS chats, the oldest deleted when a new one is
-- saved; MAX_MSGS messages a chat, its oldest dropped as it goes on.

local S = {}
S.MAX_CHATS = 50
S.MAX_MSGS = 100

local function trim(s) return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', '')) end
local function one_line(s) return (tostring(s or ''):gsub('\r', ''):gsub('\\', '\\\\'):gsub('\n', '\\n'):gsub('\t', ' ')) end
local function unline(s) return (s:gsub('\\(.)', function(c) return c == 'n' and '\n' or c end)) end

function S.file(id) return 'chat-' .. id .. '.txt' end

------------------------------------------------------------------ the index

function S.load_index()
  local ok, s = pcall(function() return ctx.storage:read('index.txt') end)
  local out = {}
  if not ok or type(s) ~= 'string' then return out end
  for line in s:gmatch('[^\n]+') do
    local id, title, date, kind = line:match('^(%d+)\t([^\t]*)\t([^\t]*)\t?([^\t]*)$')
    if id then out[#out + 1] = { id = math.tointeger(tonumber(id)), title = title, date = date, kind = kind ~= '' and kind or 'free' } end
  end
  return out
end

function S.save_index(list)
  local t = {}
  for _, e in ipairs(list) do
    t[#t + 1] = table.concat({ e.id, (one_line(e.title):gsub('\\n', ' ')), e.date or '', e.kind or 'free' }, '\t')
  end
  pcall(function() ctx.storage:write('index.txt', table.concat(t, '\n')) end)
end

local function next_id()
  local ok, s = pcall(function() return ctx.storage:read('next.txt') end)
  local n = (ok and math.tointeger(tonumber(s or ''))) or 1
  pcall(function() ctx.storage:write('next.txt', tostring(n + 1)) end)
  return n
end

------------------------------------------------------------------ a chat's file

function S.encode(c)
  local t = { 'title: ' .. one_line(c.title):gsub('\\n', ' '), 'kind: ' .. (c.kind or 'free') }
  if (c.book or '') ~= '' then t[#t + 1] = 'book: ' .. one_line(c.book) end
  if (c.lang or '') ~= '' then t[#t + 1] = 'lang: ' .. one_line(c.lang) end
  if (c.created or '') ~= '' then t[#t + 1] = 'created: ' .. c.created end
  if (c.context or '') ~= '' then t[#t + 1] = 'context: ' .. one_line(c.context) end
  t[#t + 1] = ''
  for _, m in ipairs(c.msgs or {}) do
    if m.role == 'user' then
      local label = trim(m.label)
      t[#t + 1] = (label ~= '' and label ~= trim(m.text)) and ('=== You: ' .. one_line(label):gsub('\\n', ' ') .. ' ===') or '=== You ==='
    else
      t[#t + 1] = '=== AI ==='
    end
    -- a line of the text that looks like a separator gets a space in front
    t[#t + 1] = (tostring(m.text or ''):gsub('\r', ''):gsub('\n===', '\n ==='):gsub('^===', ' ==='))
    t[#t + 1] = ''
  end
  return table.concat(t, '\n')
end

function S.decode(s)
  s = tostring(s or ''):gsub('\r', ''):gsub('^\239\187\191', '')
  local c = { title = '', kind = 'free', book = '', lang = '', created = '', context = '', msgs = {} }
  local head, body = s:match('^(.-)\n\n(.*)$')
  if not head then head, body = s, '' end
  for line in (head .. '\n'):gmatch('([^\n]*)\n') do
    local k, v = line:match('^(%a+):%s?(.*)$')
    if k == 'title' then c.title = v
    elseif k == 'kind' then c.kind = (v == 'text' or v == 'word') and v or 'free'
    elseif k == 'book' then c.book = unline(v)
    elseif k == 'lang' then c.lang = unline(v)
    elseif k == 'created' then c.created = v
    elseif k == 'context' then c.context = unline(v) end
  end
  local cur, lines = nil, nil
  local function close()
    if cur then cur.text = trim(table.concat(lines, '\n')); if cur.text ~= '' then c.msgs[#c.msgs + 1] = cur end end
  end
  for line in (body .. '\n'):gmatch('([^\n]*)\n') do
    local you = line:match('^=== You(.-) ===$')
    if you then
      close()
      local label = you:match('^: (.*)$')
      cur, lines = { role = 'user', label = label }, {}
    elseif line == '=== AI ===' then
      close()
      cur, lines = { role = 'assistant' }, {}
    elseif cur then
      lines[#lines + 1] = line
    end
  end
  close()
  for _, m in ipairs(c.msgs) do if m.role == 'user' and not m.label then m.label = m.text end end
  return c
end

function S.read(id)
  local ok, s = pcall(function()
    local parts, pos = {}, 0
    while true do
      local chunk = ctx.files:read(S.file(id), pos, 65536)
      if type(chunk) ~= 'string' or chunk == '' then break end
      parts[#parts + 1] = chunk
      pos = pos + #chunk
      if #chunk < 65536 then break end
    end
    return #parts > 0 and table.concat(parts) or nil
  end)
  if not ok or not s then return nil end
  local c = S.decode(s)
  c.id = id
  return c
end

------------------------------------------------------------------ saving, limits

-- the oldest messages go past MAX_MSGS (in place: the conversation on screen loses them too)
function S.trim_msgs(msgs)
  local drop = #msgs - S.MAX_MSGS
  if drop <= 0 then return 0 end
  -- keep a question with its answer: start after an answer
  while drop < #msgs and msgs[drop + 1] and msgs[drop + 1].role ~= 'user' do drop = drop + 1 end
  table.move(msgs, drop + 1, #msgs, 1)
  for i = #msgs - drop + 1, #msgs do msgs[i] = nil end
  return drop
end

-- write the chat (a new one gets its id and goes to the top of the index, the oldest past
-- MAX_CHATS deleted); returns true, or nil and why
function S.save(c, date)
  S.trim_msgs(c.msgs)
  local list = S.load_index()
  if not c.id then
    c.id = next_id()
    c.created = c.created ~= '' and c.created or (date or '')
  end
  local okw, r, err = pcall(function() return ctx.files:write(S.file(c.id), S.encode(c)) end)
  if not okw or not r then return nil, tostring(okw and err or r) end
  local out = { { id = c.id, title = c.title, date = date or c.created or '', kind = c.kind } }
  for _, e in ipairs(list) do if e.id ~= c.id then out[#out + 1] = e end end
  while #out > S.MAX_CHATS do
    local old = table.remove(out)
    pcall(function() ctx.files:remove(S.file(old.id)) end)
  end
  S.save_index(out)
  return true
end

function S.rename(id, title)
  local c = S.read(id)
  local list = S.load_index()
  for _, e in ipairs(list) do if e.id == id then e.title = title end end
  if c then
    c.title = title
    pcall(function() ctx.files:write(S.file(id), S.encode(c)) end)
  end
  S.save_index(list)
end

function S.remove(id)
  pcall(function() ctx.files:remove(S.file(id)) end)
  local out = {}
  for _, e in ipairs(S.load_index()) do if e.id ~= id then out[#out + 1] = e end end
  S.save_index(out)
end

function S.clear()
  for _, e in ipairs(S.load_index()) do pcall(function() ctx.files:remove(S.file(e.id)) end) end
  S.save_index({})
end

return S
