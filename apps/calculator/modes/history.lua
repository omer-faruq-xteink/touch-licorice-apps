-- History for the Calculator (loaded only when opened): the last 100 calculations, newest first,
-- a page of rows with Prev / Next. Tap a row: Use result (its value goes into the expression) or
-- Edit expression (its tokens back in the display, not worked out; only for entries kept with
-- their tokens, since 1.2). Clear history asks once more. With Display: on paper, a row's
-- expression is laid out by modes/paper.lua in the small font (one line when it does not fit).
-- require('modes.history')(api) -> M

return function(api)
  local kit, W, H = api.kit, api.W, api.H
  local U = require('modes.ui')(api)
  local M = {}
  local P = nil                    -- modes/paper, only when the display setting is on

  local ROW_TOP, ROW_H, PER_PAGE = 66, 80, 8
  local EXPR_H = 48                -- the expression's part of a row; the value goes below it
  local BTNS = U.row(H - 70, { 'Prev', 'Next', 'Clear' }, 52)
  local page = 1

  local function list() return api.history() end
  local function pages() return math.max(1, (#list() + PER_PAGE - 1) // PER_PAGE) end
  -- the i-th row of this page: newest first
  local function entry(i)
    local h = list()
    return h[#h - ((page - 1) * PER_PAGE + i) + 1]
  end

  local function value_text(e)
    local v = e[2]
    if v:sub(1, 1) == '~' then return '~ ' .. v:sub(2) end
    return '= ' .. v
  end

  -- a string cut to w pixels in the font, with "..." when cut
  local function fit_text(s, w, fname)
    local f = kit.font(fname)
    if kit.width(f, s) <= w then return s end
    while #s > 1 and kit.width(f, s .. '...') > w do s = kit.drop_last(s) end
    return s .. '...'
  end

  local function draw_expr(gg, e, x, y, w)
    if api.paper_on() and e[3] then
      if not P then P = require('modes.paper')(api) end
      local box = P.fit(api.tokens_of(e), w, EXPR_H - 2, { 'small' }, 80)
      if box then P.draw(gg, box, x, y + 1); return end
    end
    U.text(gg, x, y + 6, fit_text(e[1], w, 'small'), 'small')
  end

  function M.open()
    page = 1
    api.save_history()               -- history.txt brought up to date while the list is looked at
  end

  function M.draw(gg)
    U.header(gg, 'History', nil)
    if page > pages() then page = pages() end
    U.rtext(gg, W - 16, 22, 'Page ' .. page .. ' of ' .. pages(), 'small')
    if #list() == 0 then
      U.note(gg, ROW_TOP + 20, 'No calculations yet. Each result worked out with = is kept here (the last 100).', 3)
    end
    for i = 1, PER_PAGE do
      local e = entry(i)
      if not e then break end
      local y = ROW_TOP + (i - 1) * ROW_H
      draw_expr(gg, e, 16, y, W - 32)
      U.rtext(gg, W - 16, y + EXPR_H + 2, fit_text(value_text(e), W - 32, 'medium'), 'medium')
      gg:line(12, y + ROW_H - 2, W - 12, y + ROW_H - 2)
    end
    U.draw_buttons(gg, BTNS, { bold = function(b)
      return (b.label == 'Prev' and page > 1) or (b.label == 'Next' and page < pages())
    end })
  end

  local function row_box(e)
    local rows = { { { 'Use result', function() kit.close(); api.use_result(e); api.close() end } } }
    if e[3] then
      rows[#rows + 1] = { { 'Edit expression', function() kit.close(); api.edit_entry(e); api.close() end } }
    end
    rows[#rows + 1] = { { 'Cancel', function() kit.close() end } }
    kit.show({ title = fit_text(e[1], W - 80, 'medium'), lines = { value_text(e) }, rows = rows, cancel = kit.close })
  end

  function M.tap(x, y)
    if U.header_hit(x, y, nil) == 'calc' then api.close(); return end
    local b = U.hit(BTNS, x, y)
    if b then
      if b.label == 'Prev' then page = math.max(1, page - 1)
      elseif b.label == 'Next' then page = math.min(pages(), page + 1)
      elseif #list() > 0 then
        kit.show({ title = 'Clear the whole history?', cancel = kit.close, rows = { {
          { 'Clear', function() kit.close(); api.clear_history(); page = 1 end },
          { 'Cancel', function() kit.close() end } } } })
      end
      return
    end
    if y >= ROW_TOP and y < ROW_TOP + PER_PAGE * ROW_H then
      local e = entry((y - ROW_TOP) // ROW_H + 1)
      if e then row_box(e) end
    end
  end

  function M.back() return false end

  if rawget(_G, '__TEST') then M.test = { page = function() return page end } end
  return M
end
