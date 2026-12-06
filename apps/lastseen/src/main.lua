-- Last Seen for XTOS Licorice, API 2.0 (uses tools/gamekit): a floor-plan murder mystery.
--
-- The board is the plan of a house on an n x n grid, split into rooms (thick borders), with
-- furniture on some cells. Place every suspect (A, B, ...) and the victim (V): one person in each
-- row and each column, nobody on blocking furniture (table, bookshelf, piano, plant, wine rack).
-- The clues say where people were; the culprit is the one suspect alone in a room with the
-- victim. Choose a person (or the cross) in the row under the clues, then tap a cell.
--
-- The banks (make_bank.py) hold one case a line, every line of a bank the same length, so case N
-- is a seek away; src/case.lua reads a line and words its clues, src/themes.lua holds the houses.

local Case = require('case')

local W, H = kit.W, kit.H
local MARGIN = 12
local BOARD_Y = 76
local BORDER = 5
local PICK_Y, PICK_H = 694, 48
local BTN_Y, BTN_H = 750, 44
local ORDER = { 'easy', 'medium', 'hard' }
local LABEL = { easy = 'Easy', medium = 'Medium', hard = 'Hard' }
local GOAL = 'Who was alone with the victim?'
local KEEP = 40                   -- cases whose progress is kept (the most recent)
local BLACK = { fill = true }
local PAPER = { fill = true, color = 0 }

local banks = {}
local bank = nil
local idx = 1
local pz = nil            -- the case (Case.parse)
local pos = {}            -- person -> cell
local cross = {}          -- cell -> true
local struck = {}         -- clue -> true: crossed out by the player
local page = 1
local undo = {}
local chosen = 1          -- 1..n a person, n + 1 the cross
local solved, revealed = false, false
local legend = false      -- the furniture key is on screen
local labels = {}         -- room -> { row, col, cells, text }
local done, places, progress, recent = {}, {}, {}, {}
local msg = nil
local ERR = nil
local how_to

------------------------------------------------------------------ data

local function open_text(name)
  local P = ctx.package
  if not P then return nil end
  local ok, r = pcall(function() return P:open_text(name, { max_line_bytes = 512 }) end)
  if ok and r ~= nil and type(r) ~= 'string' then return r end
  return nil
end

local function load_banks()
  banks = {}
  local r = open_text('banks.tsv')
  if not r then return end
  local found = {}
  while true do
    local ok, line = pcall(function() return r:read_line() end)
    if not ok or line == nil then break end
    local file, count, stride, label = line:match('^([^\t]+)\t(%d+)\t(%d+)\t?([^\t]*)')
    if file and tonumber(count) > 0 then
      found[label] = { file = file, name = label, label = LABEL[label] or label, count = tonumber(count), stride = tonumber(stride) }
    end
  end
  pcall(function() r:close() end)
  for _k, name in ipairs(ORDER) do if found[name] then banks[#banks + 1] = found[name] end end
end

local function read_line(b, n)
  local r = open_text(b.file)
  if not r then return nil end
  local line
  pcall(function()
    if b.stride > 0 then r:seek((n - 1) * b.stride); line = r:read_line()
    else for _k = 1, n do line = r:read_line() end end
  end)
  pcall(function() r:close() end)
  return line
end

------------------------------------------------------------------ text

local function fit(s, f, w)
  s = tostring(s)
  if kit.width(f, s) <= w then return s end
  while #s > 1 and kit.width(f, s .. '~') > w do s = kit.drop_last(s) end
  return s .. '~'
end

local function count(set) local c = 0; for _k in pairs(set or {}) do c = c + 1 end; return c end

------------------------------------------------------------------ layout

local function cell_size(n) return n <= 5 and 80 or (n == 6 and 70 or 60) end
local function cell_px() return cell_size(pz.n) end
local function board_x0() return (W - pz.n * cell_px()) // 2 end
local function cell_rect(cell)
  local C = cell_px()
  local r, c = Case.rc(pz, cell)
  return board_x0() + (c - 1) * C, BOARD_Y + (r - 1) * C, C
end
-- the centre of a person in a cell (a little below the middle: room names sit at the top)
local function token_xy(cell)
  local x, y, C = cell_rect(cell)
  return x + C // 2, y + C * 58 // 100
end
local function clue_top() return BOARD_Y + pz.n * cell_px() + 10 end
local function clue_lh() return kit.line_h('small') + 2 end
local function clue_cap() return (PICK_Y - 6 - clue_top()) // clue_lh() end
local function more_y() return clue_top() + (clue_cap() - 1) * clue_lh() end

local function pick_count() return pz.n + 1 end
local function pick_rect(k)
  local m, gap = pick_count(), 6
  local bw = (W - 2 * MARGIN - (m - 1) * gap) // m
  return MARGIN + (k - 1) * (bw + gap), PICK_Y, bw, PICK_H
end

local BUTTONS = { 'Undo', 'Accuse', 'Menu' }
local function button_rect(k)
  local bw = (W - 2 * MARGIN - 2 * 10) // 3
  return MARGIN + (k - 1) * (bw + 10), BTN_Y, bw, BTN_H
end

-- the clue pages: { { lines = { { s, x, y, clue, prefix } }, more } }
local function clue_pages()
  local lh, cap = clue_lh(), clue_cap()
  local small = kit.font('small')
  local indent = kit.width(small, '00. ')
  local maxw = W - 2 * MARGIN - indent
  local blocks, total = {}, 0
  for i, c in ipairs(pz.clues) do
    local block = {}
    for j, l in ipairs(kit.wrap(Case.text(pz, c), 'small', maxw)) do
      block[j] = { s = l, x = MARGIN + indent, clue = i, prefix = j == 1 and (i .. '.') or nil }
    end
    blocks[#blocks + 1] = block
    total = total + #block
  end
  local room = total <= cap and cap or cap - 1
  local pages, cur = {}, { lines = {} }
  for _k, block in ipairs(blocks) do
    if #cur.lines > 0 and #cur.lines + #block > room then
      pages[#pages + 1] = cur
      cur = { lines = {} }
    end
    for _j, l in ipairs(block) do cur.lines[#cur.lines + 1] = l end
  end
  pages[#pages + 1] = cur
  for _k, pg in ipairs(pages) do
    pg.more = #pages > 1
    for j, l in ipairs(pg.lines) do l.y = clue_top() + (j - 1) * lh end
  end
  return pages
end

-- where each room's name goes: its longest run of cells side by side, the upper one first
local function place_labels()
  labels = {}
  local n, C = pz.n, cell_px()
  local small = kit.font('small')
  for r = 1, n do
    local c = 1
    while c <= n do
      local g = pz.room[(r - 1) * n + c]
      local e = c
      while e < n and pz.room[(r - 1) * n + e + 1] == g do e = e + 1 end
      local len = e - c + 1
      if not labels[g] or len > labels[g].cells then labels[g] = { row = r, col = c, cells = len } end
      c = e + 1
    end
  end
  for g, L in pairs(labels) do
    local w = L.cells * C - 8
    local R = pz.rooms[g]
    L.text = kit.width(small, R.name) <= w and R.name or fit(R.short, small, w)
  end
end

------------------------------------------------------------------ rules

-- people two to a row or column, or on blocking furniture, and why
local function conflicts()
  local bad, why = {}, nil
  local n = pz.n
  local rows, cols = {}, {}
  for i = 1, n do
    local c = pos[i]
    if c then
      local r, cc = Case.rc(pz, c)
      rows[r] = rows[r] or {}; rows[r][#rows[r] + 1] = i
      cols[cc] = cols[cc] or {}; cols[cc][#cols[cc] + 1] = i
      if Case.blocking(pz, c) then
        bad[i] = true
        why = why or ('Nobody can stand on a ' .. Case.furniture[pz.furn[c]].name .. '.')
      end
    end
  end
  for _r, list in pairs(rows) do
    if #list > 1 then for _k, i in ipairs(list) do bad[i] = true end; why = why or 'Two people in one row.' end
  end
  for _c, list in pairs(cols) do
    if #list > 1 then for _k, i in ipairs(list) do bad[i] = true end; why = why or 'Two people in one column.' end
  end
  return bad, why
end

local function who_at(cell)
  for i = 1, pz.n do if pos[i] == cell then return i end end
  return nil
end

local function closed_line()
  local c = Case.culprit(pz)
  local room = pz.rooms[pz.room[pz.sol[pz.n]]].name
  return pz.people[c].name .. ' was alone with the victim in the ' .. room .. '.'
end

------------------------------------------------------------------ storage

local function key_of(b, n) return b.name .. '_' .. n end

local function prog_string()
  local t = {}
  for i = 1, pz.n do t[i] = string.format('%02d', pos[i] or 0) end
  local cr, st = {}, {}
  for c in pairs(cross) do cr[#cr + 1] = c end
  for i in pairs(struck) do st[#st + 1] = i end
  table.sort(cr); table.sort(st)
  if not next(pos) and #cr == 0 and #st == 0 and not revealed then return nil end
  return table.concat(t) .. '|' .. table.concat(cr, ',') .. '|' .. table.concat(st, ',') .. '|' .. (revealed and 'r' or '')
end

local function prog_apply(s)
  local a, b, c, d = (s or ''):match('^(%d*)|([%d,]*)|([%d,]*)|(%a*)$')
  if not a then return end
  local NN = pz.n * pz.n
  for i = 1, pz.n do
    local v = tonumber(a:sub(2 * i - 1, 2 * i))
    if v and v >= 1 and v <= NN then pos[i] = v end
  end
  -- (a loop variable is const in Lua 5.5: convert into a new local)
  for w in b:gmatch('%d+') do local v = tonumber(w); if v >= 1 and v <= NN then cross[v] = true end end
  for w in c:gmatch('%d+') do local v = tonumber(w); if pz.clues[v] then struck[v] = true end end
  revealed = d == 'r'
end

local function remember()
  if not (bank and pz) then return end
  local k = key_of(bank, idx)
  for i = #recent, 1, -1 do if recent[i] == k then table.remove(recent, i) end end
  progress[k] = prog_string()
  if progress[k] then
    recent[#recent + 1] = k
    while #recent > KEEP do progress[table.remove(recent, 1)] = nil end
  end
end

local function save()
  remember()
  local t = { 'bank=' .. (bank and bank.name or ''), 'idx=' .. idx, 'recent=' .. table.concat(recent, ',') }
  for name, set in pairs(done) do
    local l = {}
    for k in pairs(set) do l[#l + 1] = k end
    table.sort(l)
    t[#t + 1] = 'done_' .. name .. '=' .. table.concat(l, ',')
  end
  for name, k in pairs(places) do t[#t + 1] = 'at_' .. name .. '=' .. k end
  for _k, k in ipairs(recent) do t[#t + 1] = 'p_' .. k .. '=' .. progress[k] end
  kit.write('lastseen.txt', table.concat(t, '\n'))
end

------------------------------------------------------------------ cases

local function open_case(b, n)
  if not b then return end
  n = (n - 1) % b.count + 1
  local p = Case.parse(read_line(b, n))
  if not p then ERR = 'could not read case ' .. n .. ' of ' .. b.file; return end
  if bank and pz then remember() end
  bank, idx, pz = b, n, p
  places[b.name] = n
  pos, cross, struck, undo, msg, page, legend = {}, {}, {}, {}, nil, 1, false
  revealed = false
  if chosen > pz.n + 1 then chosen = 1 end
  place_labels()
  prog_apply(progress[key_of(b, n)])
  solved = (done[b.name] or {})[n] == true
  if solved or revealed then
    if solved and not next(pos) then for i = 1, pz.n do pos[i] = pz.sol[i] end end
    msg = (solved and 'Case closed: ' or 'The answer: ') .. closed_line()
  end
  pcall(function() ctx:invalidate('full') end)
end

local function load_saved()
  local saved = kit.read('lastseen.txt')
  local s = kit.kv(saved)
  for _k, b in ipairs(banks) do
    local set = {}
    for k in (s['done_' .. b.name] or ''):gmatch('%d+') do set[tonumber(k)] = true end
    done[b.name] = set
    places[b.name] = tonumber(s['at_' .. b.name])
  end
  for k in (s.recent or ''):gmatch('[%w_]+') do
    if s['p_' .. k] then progress[k] = s['p_' .. k]; recent[#recent + 1] = k end
  end
  local b = banks[1]
  for _k, x in ipairs(banks) do if x.name == s.bank then b = x end end
  open_case(b, tonumber(s.idx) or 1)
  if not saved or saved == '' then how_to() end
end

------------------------------------------------------------------ play

local function snapshot()
  local p, c = {}, {}
  for i, v in pairs(pos) do p[i] = v end
  for i in pairs(cross) do c[i] = true end
  undo[#undo + 1] = { p, c }
  if #undo > 300 then table.remove(undo, 1) end
end

local function next_case() open_case(bank, idx + 1); save() end

local function closed_box()
  local c = Case.culprit(pz)
  local V = pz.people[pz.n]
  local room = pz.rooms[pz.room[pz.sol[pz.n]]].name
  kit.show({ title = 'Case closed', lines = {
               pz.people[c].name .. ', ' .. pz.people[c].role .. ', was alone with the victim, ' .. V.name .. ', ' .. V.role .. ', in the ' .. room .. '.' },
             rows = { { { 'Next case', function() kit.close(); next_case() end }, { 'Close', kit.close } } },
             cancel = kit.close })
end

local function tap_cell(cell)
  if solved or revealed then
    msg = (solved and 'Case closed.' or 'The answer is shown.') .. ' Next for another.'
    return
  end
  local n = pz.n
  if chosen == n + 1 then
    if who_at(cell) then msg = 'Someone stands there: take them off first.'; return end
    snapshot()
    cross[cell] = not cross[cell] or nil
    msg = nil
  else
    snapshot()
    if pos[chosen] == cell then
      pos[chosen] = nil
    else
      local other = who_at(cell)
      if other then pos[other] = nil end
      pos[chosen] = cell
      cross[cell] = nil
    end
    local _bad, why = conflicts()
    msg = why
  end
  kit.moved()
  save()
end

local function take_back()
  if solved or revealed then return end
  local u = table.remove(undo)
  if not u then msg = 'Nothing to undo.'; return end
  pos, cross = u[1], u[2]
  local _bad, why = conflicts()
  msg = why
  save()
end

local function accuse()
  if solved or revealed then next_case(); return end
  local missing = 0
  for i = 1, pz.n do if not pos[i] then missing = missing + 1 end end
  if missing > 0 then msg = 'Place everyone first: ' .. missing .. ' still to place.'; return end
  local w = Case.wrong(pz, pos)
  if w > 0 then
    msg = 'Not yet: ' .. (w == 1 and '1 person is' or (w .. ' people are')) .. ' in the wrong place.'
    return
  end
  solved = true
  done[bank.name][idx] = true
  msg = 'Case closed: ' .. closed_line()
  save()
  closed_box()
end

local function restart()
  pos, cross, struck, undo, page, msg = {}, {}, {}, {}, 1, nil
  solved, revealed = false, false
  done[bank.name][idx] = nil
  save()
end

local function show_answer()
  kit.show({ title = 'Show the answer?', lines = { 'Everyone is put in place, and this case does not count as solved.' },
             rows = { { { 'Show', function()
               kit.close()
               pos, cross, undo = {}, {}, {}
               for i = 1, pz.n do pos[i] = pz.sol[i] end
               revealed = true
               msg = 'The answer: ' .. closed_line()
               save()
             end }, { 'Cancel', kit.close } } }, cancel = kit.close })
end

------------------------------------------------------------------ drawing

local function furn_draw(gg, f, x, y, C)
  local F = Case.furniture[f]
  if not F then return end
  local bx, by, bw, bh = x + C * 12 // 100, y + C * 36 // 100, C * 76 // 100, C * 56 // 100
  local cx = bx + bw // 2
  local k = F.key
  if k == 'table' then                                   -- a heavy frame
    gg:rect(bx, by + bh // 8, bw, bh * 3 // 4, { line_width = 4 })
  elseif k == 'shelf' then
    local sy, sh = by + bh // 4, bh // 2
    gg:rect(bx, sy, bw, sh, { line_width = 2 })
    for j = 1, 4 do local lx = bx + bw * j // 5; gg:line(lx, sy, lx, sy + sh - 1, { line_width = 2 }) end
  elseif k == 'piano' then
    gg:rect(bx, by, bw, bh, { line_width = 2, radius = 3 })
    local ky = by + bh * 55 // 100
    gg:line(bx, ky, bx + bw - 1, ky, { line_width = 1 })
    for j = 1, 5 do local lx = bx + bw * j // 6; gg:line(lx, ky, lx, by + bh - 3, { line_width = 2 }) end
  elseif k == 'plant' then
    local py = by + bh * 55 // 100
    gg:polygon({ cx - bw // 5, py, cx + bw // 5, py, cx + bw // 8, by + bh - 1, cx - bw // 8, by + bh - 1 }, { line_width = 2 })
    gg:line(cx, py, cx, by, { line_width = 2 })
    gg:line(cx, py, cx - bw // 3, by + bh // 8, { line_width = 2 })
    gg:line(cx, py, cx + bw // 3, by + bh // 8, { line_width = 2 })
  elseif k == 'rack' then
    gg:rect(bx, by, bw, bh, { line_width = 2 })
    gg:line(bx, by, bx + bw - 1, by + bh - 1, { line_width = 1 })
    gg:line(bx + bw - 1, by, bx, by + bh - 1, { line_width = 1 })
    local cy = by + bh // 2
    for _k, d in ipairs({ { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } }) do
      gg:circle(cx + d[1] * bw * 3 // 10, cy + d[2] * bh * 3 // 10, 3, BLACK)
    end
  elseif k == 'chair' then                               -- a seat with a back
    local sx, sw = bx + bw // 6, bw * 2 // 3
    gg:rect(sx, by + bh // 3, sw, bh - bh // 3, { line_width = 1 })
    gg:line(sx, by + bh // 3, sx + sw - 1, by + bh // 3, { line_width = 5 })
  elseif k == 'sofa' then                                -- a wide seat, back and arms
    gg:rect(bx, by + bh // 4, bw, bh - bh // 4, { line_width = 1 })
    gg:line(bx, by + bh // 4, bx + bw - 1, by + bh // 4, { line_width = 5 })
    gg:line(bx + 2, by + bh // 4, bx + 2, by + bh - 1, { line_width = 5 })
    gg:line(bx + bw - 3, by + bh // 4, bx + bw - 3, by + bh - 1, { line_width = 5 })
  elseif k == 'bed' then                                 -- a pillow and a turned-back blanket
    gg:rect(bx + bw // 10, by, bw - bw // 5, bh, { line_width = 2 })
    gg:rect(bx + bw // 10 + 4, by + 3, bw - bw // 5 - 8, bh // 4, { line_width = 1 })
    local fy = by + bh * 45 // 100
    gg:line(bx + bw // 10, fy, bx + bw - bw // 10 - 1, fy, { line_width = 2 })
    gg:line(bx + bw * 6 // 10, fy, bx + bw - bw // 10 - 1, fy + bh // 3, { line_width = 1 })
  elseif k == 'rug' then                                 -- thin, with a fringe at both ends
    local ry, rh = by + bh // 6, bh * 2 // 3
    gg:rect(bx + 5, ry, bw - 10, rh, { line_width = 1 })
    for j = 1, 3 do
      local fy = ry + rh * j // 4
      gg:line(bx, fy, bx + 4, fy, { line_width = 1 })
      gg:line(bx + bw - 5, fy, bx + bw - 1, fy, { line_width = 1 })
    end
  end
end

-- a person: a letter in a circle; the victim a filled circle with a V (drawn in paper colour)
local function token(gg, cx, cy, r, i, bold)
  local P = pz.people[i]
  if P.victim then
    gg:circle(cx, cy, r, BLACK)
    local d = r * 45 // 100
    gg:line(cx - d, cy - d, cx, cy + d, { line_width = 3, color = 0 })
    gg:line(cx, cy + d, cx + d, cy - d, { line_width = 3, color = 0 })
  else
    gg:circle(cx, cy, r, PAPER)
    gg:circle(cx, cy, r, { line_width = bold and 3 or 2 })
    local f = kit.font('medium')
    local tx, ty = cx - kit.width(f, P.letter) // 2, cy - kit.line_h('medium') // 2
    gg:text(tx, ty, P.letter, { font = f })
    if bold then gg:text(tx + 1, ty, P.letter, { font = f }) end     -- bold by hand: api 2.0 has no bold
  end
end

local function draw_cross(gg, cx, cy, d)
  gg:line(cx - d, cy - d, cx + d, cy + d, { line_width = 2 })
  gg:line(cx + d, cy - d, cx - d, cy + d, { line_width = 2 })
end

local function draw_board(gg)
  local n, C = pz.n, cell_px()
  local x0, y0 = board_x0(), BOARD_Y
  local side = n * C
  for k = 1, n - 1 do
    gg:line(x0 + k * C, y0, x0 + k * C, y0 + side - 1, { line_width = 1 })
    gg:line(x0, y0 + k * C, x0 + side - 1, y0 + k * C, { line_width = 1 })
  end
  -- room borders, joined into runs (as Queens draws its regions)
  local half = BORDER // 2
  for r = 0, n - 2 do
    local start = nil
    for c = 0, n do
      local diff = c < n and pz.room[r * n + c + 1] ~= pz.room[(r + 1) * n + c + 1]
      if diff and not start then start = c end
      if not diff and start then
        gg:rect(x0 + start * C - half, y0 + (r + 1) * C - half, (c - start) * C + BORDER, BORDER, BLACK)
        start = nil
      end
    end
  end
  for c = 0, n - 2 do
    local start = nil
    for r = 0, n do
      local diff = r < n and pz.room[r * n + c + 1] ~= pz.room[r * n + c + 2]
      if diff and not start then start = r end
      if not diff and start then
        gg:rect(x0 + (c + 1) * C - half, y0 + start * C - half, BORDER, (r - start) * C + BORDER, BLACK)
        start = nil
      end
    end
  end
  gg:rect(x0 - half, y0 - half, side + BORDER, side + BORDER, { line_width = BORDER })
  for cell = 1, n * n do
    if pz.furn[cell] > 0 then
      local x, y = cell_rect(cell)
      furn_draw(gg, pz.furn[cell], x, y, C)
    end
  end
  local small = kit.font('small')
  for _g, L in pairs(labels) do
    gg:text(x0 + (L.col - 1) * C + 5, y0 + (L.row - 1) * C + 3, L.text, { font = small })
  end
  for cell in pairs(cross) do
    local cx, cy = token_xy(cell)
    draw_cross(gg, cx, cy, C // 6)
  end
  local bad = conflicts()
  local r = C * 28 // 100
  for i = 1, n do
    if pos[i] then
      local cx, cy = token_xy(pos[i])
      token(gg, cx, cy, r, i, false)
      if bad[i] then gg:circle(cx, cy, C * 41 // 100, { line_width = 3 }) end
    end
  end
end

local function draw_clues(gg)
  local pages = clue_pages()
  if page > #pages then page = 1 end
  local pg = pages[page]
  local small = kit.font('small')
  local lh = clue_lh()
  for _k, l in ipairs(pg.lines) do
    if l.prefix then gg:text(MARGIN, l.y, l.prefix, { font = small }) end
    gg:text(l.x, l.y, l.s, { font = small })
    if struck[l.clue] then
      gg:line(l.x, l.y + lh // 2, l.x + kit.width(small, l.s), l.y + lh // 2, { line_width = 2 })
    end
  end
  if pg.more then
    local s = 'Clues ' .. page .. ' of ' .. #pages .. ': tap here for the ' .. (page < #pages and 'next' or 'first')
    gg:text(MARGIN, more_y(), fit(s, small, W - 2 * MARGIN), { font = small })
  end
end

local function draw_picker(gg)
  local n = pz.n
  for k = 1, n + 1 do
    local x, y, w, h = pick_rect(k)
    local on = k == chosen
    gg:rect(x, y, w, h, { line_width = on and 4 or 1 })
    local cx, cy = x + w // 2, y + h // 2
    if k <= n then
      token(gg, cx, cy, math.min(w, h) // 2 - 7, k, on)
    else
      draw_cross(gg, cx, cy, on and 10 or 9)
      if on then draw_cross(gg, cx + 1, cy, 10) end
    end
  end
end

local function draw_legend(gg)
  local small, medium = kit.font('small'), kit.font('medium')
  gg:text(MARGIN, BOARD_Y + 4, 'Furniture', { font = kit.font('large') })
  local C = 70
  local y = BOARD_Y + 50
  for f = 1, #Case.furniture do
    local F = Case.furniture[f]
    gg:rect(MARGIN, y, C, C, { line_width = 1 })
    furn_draw(gg, f, MARGIN, y - C * 15 // 100, C)
    gg:text(MARGIN + C + 14, y + 8, F.name, { font = medium })
    gg:text(MARGIN + C + 14, y + 8 + kit.line_h('medium'), F.block and 'nobody stands here' or 'a person can be here', { font = small })
    y = y + C + 0
  end
  gg:text(MARGIN, H - 34, fit('Tap or Back to return.', small, W - 2 * MARGIN), { font = small })
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    local small, large = kit.font('small'), kit.font('large')
    local right = bank and (bank.label .. '  No. ' .. idx) or ''
    local rw = kit.width(small, right)
    local title = pz and pz.theme.title or 'Last Seen'
    gg:text(MARGIN, 8, fit(title, large, W - 2 * MARGIN - rw - 12), { font = large })
    if right ~= '' then gg:text(W - MARGIN - rw, 18, right, { font = small }) end
    if msg and not kit.modal() and not legend then
      gg:text(MARGIN, 46, fit(msg, small, W - 2 * MARGIN), { font = small })
    elseif bank then
      local g = fit(GOAL, small, W - 2 * MARGIN)
      gg:text(MARGIN, 46, g, { font = small })
      local sv = 'Solved ' .. count(done[bank.name])
      local sw = kit.width(small, sv)
      if MARGIN + kit.width(small, g) + 16 + sw <= W - MARGIN then gg:text(W - MARGIN - sw, 46, sv, { font = small }) end
    end
    gg:line(MARGIN, 70, W - MARGIN, 70, { line_width = 1 })
    if kit.modal() then kit.draw_modal(gg); return end
    if not pz then
      if ERR then gg:text(MARGIN, 120, fit(ERR, small, W - 2 * MARGIN), { font = small }) end
      return
    end
    if legend then draw_legend(gg); return end
    draw_board(gg)
    draw_clues(gg)
    draw_picker(gg)
    for k, b in ipairs(BUTTONS) do
      local x, y, bw, bh = button_rect(k)
      kit.button(gg, x, y, bw, bh, (k == 2 and (solved or revealed)) and 'Next' or b)
    end
    if ERR then gg:text(MARGIN, H - 24, fit('ERR ' .. ERR, small, W - 2 * MARGIN), { font = small }) end
  end)
  if not ok then pcall(function() gg:text(8, H - 60, kit.short('draw ERR ' .. tostring(e), 46)) end) end
end

------------------------------------------------------------------ input

function how_to()
  kit.show({ title = 'How to play', lines = {
    'The board is the plan of a house: rooms inside thick borders, furniture on some cells. Place every suspect (A, B, ...) and the victim (V): exactly one person in each row and each column.',
    'Nobody stands on a table, bookshelf, piano, plant or wine rack; chairs, sofas, beds, rugs and bare floor can hold a person (Menu, Furniture shows which is which).',
    'North is up. North of someone means in a row above, at any distance; next to means beside, not diagonal, unless a clue says diagonally.',
    'Choose a person or the cross under the clues, then tap a cell (again to take it off). Tap a clue to cross it out. The culprit is the one suspect alone in a room with the victim: Accuse when everyone is placed.',
  }, rows = { { { 'Close', kit.close } } }, cancel = kit.close })
end

local function menu()
  local function goto_bank(b) return function() kit.close(); save(); open_case(b, places[b.name] or 1); save() end end
  local lrow = {}
  for _k, b in ipairs(banks) do lrow[#lrow + 1] = { b.label, goto_bank(b), b ~= bank } end
  local rows = { lrow,
    { { 'Previous', function() kit.close(); open_case(bank, idx - 1); save() end },
      { 'Next case', function() kit.close(); next_case() end } },
    { { 'Start over', function() kit.close(); restart() end }, { 'Show answer', show_answer, not (solved or revealed) } },
    { { 'Rules', how_to }, { 'Furniture', function() kit.close(); legend = true end } },
    { { 'Close', kit.close } } }
  local lines = { pz and pz.theme.story or '' }
  if pz then
    for i = 1, pz.n do
      local P = pz.people[i]
      lines[#lines + 1] = P.letter .. '  ' .. P.name .. ', ' .. P.role .. (P.victim and ' (the victim)' or '')
    end
  end
  kit.show({ title = (bank and bank.label or '') .. ' case ' .. idx .. ' of ' .. (bank and bank.count or 0) ..
             ', solved ' .. count(bank and done[bank.name]), lines = lines, rows = rows, cancel = kit.close })
end

local function in_rect(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end

local function tap_clues(x, y)
  local pages = clue_pages()
  local pg = pages[page] or pages[1]
  local lh = clue_lh()
  if pg.more and y >= more_y() and y < more_y() + lh then
    page = page % #pages + 1
    return
  end
  for _k, l in ipairs(pg.lines) do
    if y >= l.y and y < l.y + lh then
      struck[l.clue] = not struck[l.clue] or nil
      save()
      return
    end
  end
end

local function tap(x, y)
  if kit.tap_modal(x, y) then return end
  if legend then legend = false; return end
  for k = 1, #BUTTONS do
    if in_rect(x, y, button_rect(k)) then
      if k == 1 then take_back()
      elseif k == 2 then accuse()
      elseif pz then menu() end
      return
    end
  end
  if not pz then return end
  for k = 1, pick_count() do
    if in_rect(x, y, pick_rect(k)) then chosen = k; return end
  end
  local C = cell_px()
  local x0 = board_x0()
  if x >= x0 and x < x0 + pz.n * C and y >= BOARD_Y and y < BOARD_Y + pz.n * C then
    tap_cell(((y - BOARD_Y) // C) * pz.n + (x - x0) // C + 1)
    return
  end
  if y >= clue_top() and y < PICK_Y then tap_clues(x, y) end
end

function on_input(c, ev)
  ERR = nil
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' and ev.phase == 'up' then
      tap(ev.x or 0, ev.y or 0)
    elseif ev.type == 'key' and ev.key == 'back' then
      -- Back acts on its release: closes a box or the furniture key, else leaves it to the host
      if ev.phase ~= 'up' and ev.phase ~= nil then return end
      if kit.modal() then
        if kit.modal().cancel then kit.modal().cancel() end
      elseif legend then legend = false
      else handled = false end
    elseif ev.type == 'key' and kit.key_accepted(ev) and not kit.modal() and pz then
      local n = #clue_pages()
      if ev.key == 'down' then page = page % n + 1
      elseif ev.key == 'up' then page = (page - 2) % n + 1 end
    end
  end)
  if not ok then ERR = tostring(e) end
  kit.refresh()
  return handled
end

function on_load(c)
  local ok, e = pcall(function()
    load_banks()
    if #banks == 0 then ERR = 'no cases in the package'; return end
    load_saved()
  end)
  if not ok then ERR = tostring(e) end
end
function on_leave() pcall(save) end

if rawget(_G, '__TEST') then
  __TEST.api = { banks = function() return banks end, bank = function() return bank end, idx = function() return idx end,
                 pz = function() return pz end, pos = function() return pos end, cross = function() return cross end,
                 chosen = function() return chosen end, solved = function() return solved end,
                 revealed = function() return revealed end, msg = function() return msg end,
                 struck = function() return struck end, page = function() return page end,
                 done = function() return done end, legend = function() return legend end,
                 clue_pages = clue_pages, more_y = more_y, open_case = open_case,
                 cell_xy = function(cell) local x, y, C = cell_rect(cell); return x + C // 2, y + C // 2 end,
                 pick_xy = function(k) local x, y, w, h = pick_rect(k); return x + w // 2, y + h // 2 end,
                 text = function(i) return Case.text(pz, pz.clues[i]) end }
end
