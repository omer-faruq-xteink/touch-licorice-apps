-- Highlights for the reading apps (Instapaper, wallabag, Readwise, RSS, Hacker News): a long press
-- on a word starts one, dragging extends it, lifting the finger ends it; lifting on the page's
-- last word goes on to the next page. Highlights are kept per document in the app's private
-- storage and drawn underlined; every new one is also appended, in Kindle's layout, to
-- Public/MyClippings.txt, an archive that is never rewritten or shortened. A long press on a
-- highlight opens a box: Remove highlight, Ask AI, Close.
--
-- The app hands over in E:
--   read(name), write(name, s)   private files
--   public()                     ctx.files:folder('Public') or nil
--   now()                        ctx.clock:now() (year month day hour minute second weekday)
--   measure(f, s)                width in px of s in the line font f
--   note(s), refresh(), fit(s, font, w), dims() (W, H)
--   has_next()                   another page follows the one on screen
--   ai_on(), ask_ai(passage, mode)   optional: the AI questions about a passage; mode 'passage'
--                                (the passage with the title, source and link) or 'article' (and the text)
--   sync                         optional: sending highlights to the service, { name, auto(),
--                                send(it, done(remote_id) | done(nil, err)), delete(rid, done(err)),
--                                explain(err) -> text, resend (true: sending a highlight again
--                                updates its note there, so a changed note is not deleted first) };
--                                it.send_text, it.pos (which copy of the text, from 0) go along
--
-- Documents: HL.doc(dk, { text, title, site, pct = function(offset) -> 0..100, kind = 'article' |
-- 'comment' | 'ai', by = author }); an 'ai' document is an AI answer: its highlights go to
-- MyClippings.txt but are kept only while the app runs (temp), never sent to the service. Rows on screen: { { ln = line, x = left, y = top }, ... }; a text
-- line has s, f, h, dk and wo (the 1-based byte offset in its document's text of each
-- space-separated word of s). Offsets a..b are 1-based and inclusive.
--
-- highlights.txt: one line per highlight, "dk \t a \t b \t epoch \t text \t rid \t pos \t note \t
-- cend \t stamp" (text and note with \n, \t, \ escaped; rid: the service's id once sent, "p" while
-- it waits for the network, "~<id>" sent but its note changed since (older files: "r<digits>"); pos: which copy of the text;
-- cend: the size of MyClippings.txt right after this highlight was written there; stamp: its
-- "Added on" date). hl_delete.txt: service ids to delete, waiting for the network.
--
-- Notes: the long-press box shows a highlight's note and Add note / Edit note; the note screen
-- (M.editing(), M.note_draw(gg)) edits it with the host's docked keyboard (ctx.input:edit).

local HL = {}

local DAYS = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }
local MONTHS = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
                 'September', 'October', 'November', 'December' }
local GOES_ON = 'The highlight goes on: tap or drag to where it ends. Back ends it on the previous page.'

-- a JSON string (the request bodies of the services)
function HL.json_str(s)
  return '"' .. tostring(s):gsub('[%c"\\]', function(c)
    if c == '"' then return '\\"' elseif c == '\\' then return '\\\\' elseif c == '\n' then return '\\n'
    elseif c == '\t' then return '\\t' elseif c == '\r' then return '\\r' end
    return string.format('\\u%04x', c:byte())
  end) .. '"'
end

-- an error from the network, not from the service: worth trying again later
-- a stored rid: the id of a sent highlight whose note changed since; the id of any sent one
local function changed_id(rid)
  rid = tostring(rid or '')
  return rid:match('^~(.+)$') or rid:match('^r(%d+)$')
end
local function sent_id(rid)
  rid = tostring(rid or '')
  if rid == '' or rid == 'p' then return nil end
  return changed_id(rid) or rid
end

local function net_error(err)
  err = tostring(err or '')
  return not (err:match('^HTTP') or err:match('^token') or err:match('^bad json') or err:match('rejected')
    or err:match('refused') or err:match('^no access') or err:match('^set the') or err:match('^not '))
end

function HL.new(E)
  local M = {}
  local IDX, CLIPS, DEL = 'highlights.txt', 'MyClippings.txt', 'hl_delete.txt'
  local items = nil            -- { { dk, a, b, t, text } }
  local docs = {}              -- dk -> { d = doc, spans = { { a, b, item } } }
  local sel = nil              -- { dk, s0, e0, s, e, going, prev_e }
  local box = nil              -- { item, lines, btns = { { label, again, armed, fn } } }

  local function esc(s) return (s:gsub('\\', '\\\\'):gsub('\n', '\\n'):gsub('\t', '\\t')) end
  local function unesc(s)
    return (s:gsub('\\(.)', function(c) return c == 'n' and '\n' or c == 't' and '\t' or c end))
  end

  local function load()
    if items then return items end
    items = {}
    for line in (E.read(IDX) or ''):gmatch('[^\n]+') do
      local f = {}
      for v in (line .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = v end
      if #f >= 5 and tonumber(f[2]) and tonumber(f[3]) then
        items[#items + 1] = { dk = f[1], a = tonumber(f[2]), b = tonumber(f[3]), t = tonumber(f[4]) or 0, text = unesc(f[5]),
                              rid = f[6] or '', pos = tonumber(f[7]) or 0, note = unesc(f[8] or ''),
                              cend = tonumber(f[9]), stamp = f[10] or '' }
      end
    end
    return items
  end
  local function save_index()
    local out = {}
    for _, it in ipairs(load()) do
      if not it.temp then out[#out + 1] = table.concat({ it.dk, it.a, it.b, it.t or 0, esc(it.text), it.rid or '', it.pos or 0,
        esc(it.note or ''), it.cend or '', ((it.stamp or ''):gsub('\t', ' ')) }, '\t') end
    end
    E.write(IDX, table.concat(out, '\n'))
  end

  -- where a stored highlight is in the document now: its offsets when the text there is the
  -- same, else the first place the text is found, else nowhere
  local function place(it, text)
    if text:sub(it.a, it.b) == it.text then return it.a, it.b end
    local s = text:find(it.text, 1, true)
    if s then return s, s + #it.text - 1 end
    -- the same words with other blanks between them (a link's mark blanked in, or a copy without it)
    if it.text:find('%s') then
      local pat = it.text:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0'):gsub('%s+', '%%s+')
      local a, b = text:find(pat)
      if a then return a, b end
    end
    return nil
  end
  local function relocate(dk)
    local D = docs[dk]
    if not D then return end
    D.spans = {}
    for _, it in ipairs(load()) do
      if it.dk == dk then
        local a, b = place(it, D.d.text or '')
        if a then D.spans[#D.spans + 1] = { a = a, b = b, item = it } end
      end
    end
  end

  function M.doc(dk, d)
    docs[dk] = { d = d, spans = {} }
    relocate(dk)
  end
  function M.doc_data(dk) local D = docs[dk]; return D and D.d end   -- what M.doc was given (tests)
  function M.forget() docs, sel, box = {}, nil, nil end

  ---------------------------------------------------------------- words on screen

  -- the words of a row: { s, e (byte offsets in the document), x1, x2 (px) }
  local function words(r)
    local ln = r.ln
    if r.words and r.words.s == ln.s then return r.words.list end
    local list, i, pos = {}, 0, 1
    for w in (ln.s or ''):gmatch('[^ ]+') do
      i = i + 1
      local at = ln.s:find(w, pos, true)
      local off = ln.wo and ln.wo[i]
      if off then
        local x1 = r.x + E.measure(ln.f, ln.s:sub(1, at - 1))
        list[#list + 1] = { s = off, e = off + #w - 1, x1 = x1, x2 = x1 + E.measure(ln.f, w) }
      end
      pos = at + #w
    end
    r.words = { s = ln.s, list = list }
    return list
  end
  local function text_row(r) return r.ln and r.ln.wo and r.ln.dk and #r.ln.wo > 0 end

  -- the word at (x, y): on a text row of the given document (dk; nil: any); strict: only when
  -- (x, y) is on that row, else the nearest row and word
  local function hit(x, y, rows, dk, strict)
    local best, bd = nil, nil
    for _, r in ipairs(rows) do
      if text_row(r) and (not dk or r.ln.dk == dk) then
        local top, bot = r.y, r.y + (r.ln.h or 24)
        local d = (y < top and top - y) or (y >= bot and y - bot + 1) or 0
        if not bd or d < bd then best, bd = r, d end
      end
    end
    if not best or (strict and bd > 0) then return nil end
    local list = words(best)
    if #list == 0 then return nil end
    if strict and x > list[#list].x2 + 24 then return nil end
    local w = list[#list]
    for _, c in ipairs(list) do
      if x < c.x2 + 6 then w = c; break end
    end
    return { dk = best.ln.dk, s = w.s, e = w.e, row = best }
  end

  -- the last word of a document on these rows
  local function last_word(rows, dk)
    local lw, lr = nil, nil
    for _, r in ipairs(rows) do
      if text_row(r) and r.ln.dk == dk then
        local list = words(r)
        if #list > 0 then lw, lr = list[#list], r end
      end
    end
    return lw, lr
  end
  local function first_word(rows, dk)
    for _, r in ipairs(rows) do
      if text_row(r) and r.ln.dk == dk then
        local list = words(r)
        if #list > 0 then return list[1] end
      end
    end
    return nil
  end

  local function in_span(dk, s)
    local D = docs[dk]
    for _, sp in ipairs(D and D.spans or {}) do
      if s >= sp.a and s <= sp.b then return sp end
    end
    return nil
  end

  ---------------------------------------------------------------- the clippings file

  local function clean(t)
    t = t:gsub('%[%[img:%d+%]%]', ' '):gsub('\n[#>] ', '\n'):gsub('^[#>] ', '')
    return (t:gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', ''))
  end
  local function stamp()
    local c = E.now() or {}
    if not c.year then return '' end
    return string.format('%s, %d %s %d %02d:%02d:%02d', DAYS[(c.weekday or 0) + 1] or '', c.day or 0,
      MONTHS[c.month or 1] or '', c.year, c.hour or 0, c.minute or 0, c.second or 0)
  end
  -- one entry in Kindle's layout: what = 'Highlight' or 'Note'
  local function entry(d, a, what, when, text)
    local head, where
    if d.kind == 'comment' then
      head = (d.title or '') .. ' (Hacker News comments)'
      where = 'on a comment by ' .. (d.by or 'someone')
    elseif d.kind == 'ai' then
      head = (d.title or '') .. ' (AI answer)'
      where = 'on an AI answer'
    else
      head = (d.title or '') .. ((d.site or '') ~= '' and (' (' .. d.site .. ')') or '')
      where = 'at ' .. math.floor(tonumber(d.pct and d.pct(a)) or 0) .. '%'
    end
    return head .. '\n- Your ' .. what .. ' ' .. where .. ' | Added on ' .. when .. '\n\n' .. text .. '\n==========\n'
  end
  -- append to MyClippings.txt; the file's size afterwards, or nil when it could not be written
  local function append(text)
    local f = E.public()
    if not f then return nil end
    local ok = pcall(function() local r, e = f:append(CLIPS, text); if r == nil and e then error(e) end end)
    if not ok then return nil end
    local okz, n = pcall(function() return f:size(CLIPS) end)
    return (okz and tonumber(n)) or 0
  end
  local function clip(it, d)
    it.stamp = stamp()
    it.cend = append(entry(d, it.a, 'Highlight', it.stamp, clean(it.text)))
    return it.cend ~= nil
  end
  -- a note entry, alone (Kindle's way): tools that read the file pair it with its highlight by
  -- the title and the place ("at 42%"); writing the highlight again would import it twice
  local function clip_note(it, d)
    local size = append(entry(d, it.a, 'Note', stamp(), it.note))
    if size then it.cend = size end
    return size ~= nil
  end

  local function store_sel()
    local dk, D = sel.dk, docs[sel.dk]
    local s, e = sel.s, sel.e
    if sel.going and sel.prev_e then e = sel.prev_e end
    if s > e then s, e = e, s end
    sel = nil
    if not D then return nil end
    local full = D.d.text or ''
    local raw = full:sub(s, e)
    -- nothing but blanks and punctuation (a link's "[URL]" mark is blank in the text): no highlight
    if not clean(raw):gsub('%p', ''):match('%S') then E.refresh(); return nil end
    local pos, from = 0, 1                        -- which copy of the text this is
    while true do
      local at = full:find(raw, from, true)
      if not at or at >= s then break end
      pos, from = pos + 1, at + 1
    end
    local it = { dk = dk, a = s, b = e, t = (E.now() or {}).epoch_sec or 0, text = raw, rid = '', pos = pos, note = '',
                 temp = D.d.kind == 'ai' or nil }
    table.insert(load(), it)
    local written = clip(it, D.d)
    save_index()
    relocate(it.dk)
    if written then E.note('Highlighted')
    else E.note('Highlighted (MyClippings.txt could not be written)') end
    if E.sync and E.sync.auto() and not it.temp then M.push(it) end
    E.refresh()
    return 'saved'
  end

  ---------------------------------------------------------------- the service

  -- send one highlight; without a network it waits ("p") for send_pending
  local remote_delete
  function M.push(it)
    local Y = E.sync
    if not Y or it.temp then return end
    local old = changed_id(it.rid)
    if old and not Y.resend then remote_delete(old) end   -- its note changed: the old one goes first
    it.send_text, it.rid = clean(it.text), 'p'
    save_index()
    Y.send(it, function(rid, err)
      if rid then it.rid = tostring(rid); E.note('Sent to ' .. Y.name)
      elseif net_error(err) then it.rid = 'p'; E.note(Y.name .. ': the highlight goes when online')
      else it.rid = ''; E.note(Y.explain and Y.explain(err) or (Y.name .. ': ' .. tostring(err))) end
      save_index()
      E.refresh()
    end)
  end

  local function del_list()
    local t = {}
    for rid in (E.read(DEL) or ''):gmatch('[^\n]+') do t[#t + 1] = rid end
    return t
  end
  local function del_write(t) E.write(DEL, table.concat(t, '\n')) end
  remote_delete = function(rid)
    local Y = E.sync
    Y.delete(rid, function(err)
      local t = {}
      for _, r in ipairs(del_list()) do if r ~= rid then t[#t + 1] = r end end
      if err and net_error(err) then t[#t + 1] = rid end
      del_write(t)
    end)
  end

  -- at the start: what waited for the network
  function M.send_pending()
    if not E.sync then return end
    for _, it in ipairs(load()) do if it.rid == 'p' then M.push(it) end end
    for _, rid in ipairs(del_list()) do remote_delete(rid) end
  end

  ---------------------------------------------------------------- selecting

  local function extend(w)
    if not w then return end
    if sel.going then
      sel.e = math.max(w.e, sel.page_s or w.e)
      sel.s = sel.s0
      return
    end
    if w.s >= sel.s0 then sel.s, sel.e = sel.s0, w.e else sel.s, sel.e = w.s, sel.e0 end
  end

  function M.going() return sel ~= nil and sel.going == true end
  function M.selecting() return sel ~= nil end
  function M.banner() return M.going() and GOES_ON or nil end

  -- a long press: 'select' (a highlight started), 'box' (on a highlight), false (not on text)
  function M.hold(x, y, rows)
    if sel and sel.going then return 'select' end
    local w = hit(x, y, rows, nil, true)
    if not w then return false end
    local sp = in_span(w.dk, w.s)
    if sp then M.open_box(sp.item); return 'box' end
    sel = { dk = w.dk, s0 = w.s, e0 = w.e, s = w.s, e = w.e }
    E.refresh()
    return 'select'
  end

  function M.move(x, y, rows)
    if not sel then return end
    extend(hit(x, y, rows, sel.dk, false))
  end

  -- the finger lifts: 'saved', or 'continue' when it lifts on the page's last word (or below
  -- the last line) and another page follows
  function M.up(x, y, rows)
    if not sel then return nil end
    local w = hit(x, y, rows, sel.dk, false)
    extend(w)
    local lw, lr = last_word(rows, sel.dk)
    local below = lr and y >= lr.y + (lr.ln.h or 24)
    if lw and (sel.e >= lw.e or below) and sel.e >= sel.s0 and E.has_next() then
      sel.e = lw.e
      sel.going, sel.prev_e = true, lw.e
      E.refresh()
      return 'continue'
    end
    sel.going = false
    return store_sel()
  end
  M.tap = M.up

  -- the next page is on screen: the marking starts at its first word
  function M.next_page(rows)
    if not (sel and sel.going) then return end
    local fw = first_word(rows, sel.dk)
    if not fw then return M.finish() end
    sel.page_s = fw.e
    sel.e = fw.e
  end

  -- Back, or a page turned while going on: it ends at the end of the previous page
  function M.finish()
    if not sel then return nil end
    if not sel.going then sel = nil; return nil end
    return store_sel()
  end
  function M.cancel() sel = nil end

  -- marks for one row: { x1, x2, sel } spans, words next to each other joined
  function M.marks(r)
    local out = {}
    if not text_row(r) then return out end
    local dk = r.ln.dk
    local D = docs[dk]
    -- nothing on this row (most rows): no measuring at all, it is drawn every frame
    local wo = r.ln.wo
    local rlo, rhi = wo[1], wo[#wo] + #((r.ln.s or ''):match('[^ ]+$') or '') - 1
    local any = sel and sel.dk == dk and math.min(sel.s, sel.e) <= rhi and math.max(sel.s, sel.e) >= rlo
    if not any then
      for _, sp in ipairs(D and D.spans or {}) do
        if sp.a <= rhi and sp.b >= rlo then any = true; break end
      end
    end
    if not any then return out end
    local cur = nil
    for _, w in ipairs(words(r)) do
      local is_sel = sel and sel.dk == dk and w.s >= math.min(sel.s, sel.e) and w.e <= math.max(sel.s, sel.e)
      if sel and sel.dk == dk and not is_sel then
        local lo, hi = math.min(sel.s, sel.e), math.max(sel.s, sel.e)
        is_sel = w.s <= hi and w.e >= lo
      end
      local kind, noted = is_sel and 'sel' or nil, false
      if not kind then
        for _, sp in ipairs(D and D.spans or {}) do
          if w.s <= sp.b and w.e >= sp.a then
            kind = 'hl'
            noted = (sp.item.note or '') ~= '' and w.e >= sp.b
            break
          end
        end
      end
      if kind then
        if cur and cur.kind == kind then cur.x2 = w.x2
        else cur = { x1 = w.x1, x2 = w.x2, kind = kind, sel = kind == 'sel' }; out[#out + 1] = cur end
        if noted then cur.note = true end
      else
        cur = nil
      end
    end
    return out
  end

  ---------------------------------------------------------------- the box

  function M.box() return box ~= nil end

  local function remove(it)
    local list = load()
    for i, x in ipairs(list) do if x == it then table.remove(list, i); break end end
    save_index()
    relocate(it.dk)
    local rid = sent_id(it.rid)
    if E.sync and rid then remote_delete(rid) end
  end

  function M.open_box(it)
    local btns = { { label = 'Remove highlight', again = 'Tap again: remove', fn = function()
      remove(it); box = nil; E.note('Highlight removed') end } }
    local noted = (it.note or '') ~= ''
    btns[#btns + 1] = { label = noted and 'Edit note' or 'Add note', fn = function() box = nil; M.edit_note(it) end }
    local Y = not it.temp and E.sync
    if Y then
      local done = sent_id(it.rid) ~= nil and not changed_id(it.rid)
      btns[#btns + 1] = { label = (done and 'Sent to ' or 'Send to ') .. Y.name, fn = function()
        box = nil
        if not done then M.push(it) end
      end }
    end
    if E.ai_on and E.ai_on() and E.ask_ai and not it.temp then
      btns[#btns + 1] = { label = 'Ask AI: passage only', fn = function() box = nil; E.ask_ai(clean(it.text), 'passage') end }
      btns[#btns + 1] = { label = 'Ask AI: with the article', fn = function() box = nil; E.ask_ai(clean(it.text), 'article') end }
    end
    btns[#btns + 1] = { label = 'Close', fn = function() box = nil end }
    box = { item = it, btns = btns }
  end

  local function wrap(text, width, max)
    local lines, line = {}, ''
    for w in text:gmatch('%S+') do
      local t = line == '' and w or (line .. ' ' .. w)
      if E.measure('small', t) > width and line ~= '' then
        lines[#lines + 1] = line
        line = w
        if #lines >= max then lines[#lines] = lines[#lines] .. ' …'; return lines end
      else line = t end
    end
    if line ~= '' then lines[#lines + 1] = line end
    return lines
  end

  local function layout()
    local W, H = E.dims()
    local x, w, y = 16, W - 32, math.max(16, math.floor(H / 8))
    box.lines = box.lines or wrap(clean(box.item.text), w - 32, 6)
    box.note = box.note or ((box.item.note or '') ~= '' and wrap('Note: ' .. clean(box.item.note), w - 32, 4) or {})
    local cy = y + 20 + 44 + (#box.lines + #box.note) * 26 + (#box.note > 0 and 10 or 0) + 14
    local btns = {}
    for i = 1, #box.btns do btns[i] = { x = x + 16, y = cy, w = w - 32, h = 52 }; cy = cy + 64 end
    return { box = { x = x, y = y, w = w, h = cy - y + 4 }, btns = btns }
  end
  local function inside(r, x, y) return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h end

  function M.box_draw(gg)
    local F = ctx.fonts
    local Lb = layout()
    local b = Lb.box
    gg:rect(b.x, b.y, b.w, b.h, { fill = true, color = 0 })
    gg:rect(b.x, b.y, b.w, b.h)
    gg:rect(b.x + 3, b.y + 3, b.w - 6, b.h - 6)
    gg:text(b.x + 16, b.y + 20, 'Highlight', { font = F and F.large })
    for i, ln in ipairs(box.lines) do
      gg:text(b.x + 16, b.y + 64 + (i - 1) * 26, ln, { font = F and F.small })
    end
    local ny = b.y + 64 + #box.lines * 26 + 10
    for i, ln in ipairs(box.note) do
      gg:text(b.x + 16, ny + (i - 1) * 26, ln, { font = F and F.small })
    end
    for i, r in ipairs(Lb.btns) do
      local c = box.btns[i]
      gg:rect(r.x, r.y, r.w, r.h)
      gg:text(r.x + 16, r.y + 14, E.fit(c.armed and c.again or c.label, F and F.medium, r.w - 32), { font = F and F.medium })
    end
  end

  local function press(c)
    if c.again and not c.armed then
      for _, o in ipairs(box.btns) do o.armed = nil end
      c.armed = true
      return
    end
    c.fn()
  end

  function M.box_tap(x, y)
    local Lb = layout()
    for i, r in ipairs(Lb.btns) do
      if inside(r, x, y) then press(box.btns[i]); E.refresh(); return end
    end
    if not inside(Lb.box, x, y) then box = nil end
    E.refresh()
  end
  function M.box_back() box = nil; E.refresh() end

  ---------------------------------------------------------------- the note screen

  local edit = nil             -- { item, lines, rect, ed }
  function M.editing() return edit ~= nil end

  local function note_rect()
    local W, H = E.dims()
    local kh = 0
    pcall(function() kh = tonumber(ctx.input.keyboard_h) or 0 end)
    local y = 56 + 44 + #edit.lines * 26 + 16
    return { x = 16, y = y, w = W - 32, h = math.max(48, H - kh - y - 12) }
  end

  -- save keeps the text (empty: no note), Back leaves the note as it was
  function M.set_note(it, text)
    text = tostring(text or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if text == (it.note or '') then return end
    it.note = text
    local D = docs[it.dk]
    if text ~= '' and D then
      if not clip_note(it, D.d) then E.note('Note kept (MyClippings.txt could not be written)') end
    end
    if E.sync and sent_id(it.rid) and not changed_id(it.rid) then it.rid = '~' .. it.rid end
    save_index()
    relocate(it.dk)
    if text ~= '' then E.note('Note saved') else E.note('Note removed') end
    if E.sync and E.sync.auto() and not it.temp and changed_id(it.rid) then M.push(it) end
    E.refresh()
  end

  function M.edit_note(it)
    local W = E.dims()
    edit = { item = it, lines = wrap(clean(it.text), W - 32, 5) }
    local r = note_rect()
    edit.rect = r
    local why = nil
    local ok, ed = pcall(function()
      -- rect with named fields (section 4); the text area stays above the docked keyboard
      local e, err = ctx.input:edit({ rect = { x = r.x + 4, y = r.y + 4, w = r.w - 8, h = r.h - 8 }, text = it.note or '', multiline = true,
        max_chars = 512, enter = 'save', placeholder = 'Your note',
        on_end = function(_, text, how)
          local target = edit and edit.item
          edit = nil
          if target and how == 'enter' then M.set_note(target, text) end
          E.refresh()
        end })
      why = err
      return e
    end)
    if not ok or not ed then
      edit = nil
      E.note('the keyboard could not be opened (' .. tostring(ok and why or ed) .. ')')
      E.refresh()
      return
    end
    edit.ed = ed
    E.refresh()
  end
  -- Back reached the app while the note screen is open: it closes, the note stays as it was
  function M.note_back()
    local ed = edit and edit.ed
    edit = nil
    if ed then pcall(function() ed:close() end) end
    E.refresh()
  end

  function M.note_draw(gg)
    if not edit then return end
    local F = ctx.fonts
    local W, H = E.dims()
    gg:rect(0, 0, W, H, { fill = true, color = 0 })
    gg:text(16, 12, (edit.item.note or '') ~= '' and 'Edit note' or 'Add note', { font = F and F.large })
    gg:text(16, 62, 'On:', { font = F and F.small })
    for i, ln in ipairs(edit.lines) do gg:text(16, 88 + (i - 1) * 26, ln, { font = F and F.small }) end
    local r = edit.rect
    gg:rect(r.x, r.y, r.w, r.h)
  end

  -- for tests: the labels shown, the note's lines, and a press by label
  function M.box_note_lines()
    if not box then return {} end
    layout()
    return box.note
  end
  function M.box_labels()
    local t = {}
    for i, c in ipairs(box and box.btns or {}) do t[i] = c.armed and c.again or c.label end
    return t
  end
  function M.box_tap_label(label)
    for _, c in ipairs(box and box.btns or {}) do
      if (c.armed and c.again or c.label) == label then press(c); return true end
    end
    return false
  end

  return M
end

return HL
