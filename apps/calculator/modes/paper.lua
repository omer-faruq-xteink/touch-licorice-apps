-- The expression as on paper (Display: on paper; loaded only when that setting is on and an
-- expression is shown after =, or by History). The tokens are parsed into a tree with the same
-- precedence as main.lua's evaluate, then laid out as boxes: a / b stacked (no brackets around a
-- whole numerator or denominator), powers and ² ³ raised in the smaller font, sqrt / cube / n-th
-- roots under a bar with a small index, abs between bars, sum and prod as Σ and Π, integ as ∫
-- and d/dx as a small fraction, with their limits small. The reader's font is Latin-1, so the
-- signs are drawn with lines, never glyphs. Sizes come from the fonts (kit.width, kit.line_h),
-- never from counting characters.
-- require('modes.paper')(api) -> P
--   P.fit(tokens, maxw, maxh, fonts, max_items) -> box | nil   (fonts tried in order: { 'medium', 'small' })
--   P.draw(gg, box, x, y)                                     (x, y: the box's top left)

return function(api)
  local kit = api.kit
  local P = {}
  local SMALLER = { large = 'medium', medium = 'small', small = 'small' }
  local LABEL = { tenpow = '10^', exp = 'e^', cbrt = '³sqrt', deriv = 'd/dx' }
  local OPS = { ['×'] = ' × ', ['+'] = ' + ', ['-'] = ' - ', mod = ' mod ', nPr = ' nPr ', nCr = ' nCr ' }

  ---------------------------------------------------------------- the tree

  local function parse(toks)
    local pos = 1
    local function peek() return toks[pos] end
    local function take() pos = pos + 1; return toks[pos - 1] end
    local function bad() error('cannot lay out', 0) end
    local expr
    local function starts_primary(t)
      return t and (t.t == 'num' or t.t == 'const' or t.t == 'func' or t.t == 'lp' or t.t == 'var')
    end
    local function primary()
      local t = take()
      if not t then bad() end
      if t.t == 'num' or t.t == 'var' then return { k = 'text', s = t.s } end
      if t.t == 'const' then
        local s = t.s
        if s == 'x' or s == 't' or s == 'y' then s = s:upper() end
        return { k = 'text', s = s }
      end
      if t.t == 'lp' or t.t == 'func' then
        local args = { expr() }
        while peek() and peek().t == 'sep' do take(); args[#args + 1] = expr() end
        if peek() and peek().t == 'rp' then take() end
        if t.t == 'lp' then
          if #args > 1 then bad() end
          return { k = 'paren', a = args[1] }
        end
        return { k = 'func', name = t.s, args = args }
      end
      bad()
    end
    local function postfix()
      local v = primary()
      while peek() and peek().t == 'post' do v = { k = 'post', p = take().s, a = v } end
      return v
    end
    local function unary()
      local t = peek()
      if t and t.t == 'op' and (t.s == '-' or t.s == '+') then
        take()
        return { k = 'sign', s = t.s, a = unary() }
      end
      local v = postfix()
      if peek() and peek().t == 'op' and peek().s == '^' then
        take()
        v = { k = 'pow', a = v, b = unary() }
      end
      return v
    end
    local function term()
      local v = unary()
      while true do
        local t = peek()
        if t and t.t == 'op' and (t.s == '×' or t.s == '÷' or t.s == 'mod' or t.s == 'nPr' or t.s == 'nCr') then
          take()
          v = { k = 'bin', op = t.s, a = v, b = unary() }
        elseif starts_primary(t) then
          v = { k = 'bin', op = '', a = v, b = unary() }          -- 2pi, 3(4)
        else
          return v
        end
      end
    end
    expr = function()
      local v = term()
      while peek() and peek().t == 'op' and (peek().s == '+' or peek().s == '-') do
        local op = take().s
        v = { k = 'bin', op = op, a = v, b = term() }
      end
      return v
    end
    if #toks == 0 then bad() end
    local v = expr()
    if pos <= #toks then bad() end
    return v
  end

  ---------------------------------------------------------------- boxes
  -- a box: w, h, c (the axis: where a fraction's bar or a text's middle is, from the top) and
  -- items { 't', x, y, s, font } | { 'l', x1, y1, x2, y2 } relative to its top left

  local function text(s, f)
    local h = kit.line_h(f)
    return { w = kit.width(kit.font(f), s), h = h, c = h // 2, items = { { 't', 0, 0, s, f } } }
  end

  -- a box being put together: pieces at any coordinates, then finish() moves it to (0, 0)
  local function new() return { items = {}, x0 = math.huge, y0 = math.huge, x1 = -math.huge, y1 = -math.huge } end
  local function grow(d, x0, y0, x1, y1)
    if x0 < d.x0 then d.x0 = x0 end
    if y0 < d.y0 then d.y0 = y0 end
    if x1 > d.x1 then d.x1 = x1 end
    if y1 > d.y1 then d.y1 = y1 end
  end
  local function put(d, b, x, y)
    for _k, it in ipairs(b.items) do
      if it[1] == 't' then d.items[#d.items + 1] = { 't', it[2] + x, it[3] + y, it[4], it[5] }
      else d.items[#d.items + 1] = { 'l', it[2] + x, it[3] + y, it[4] + x, it[5] + y } end
    end
    grow(d, x, y, x + b.w, y + b.h)
  end
  local function line(d, x1, y1, x2, y2)
    d.items[#d.items + 1] = { 'l', x1, y1, x2, y2 }
    grow(d, math.min(x1, x2), math.min(y1, y2), math.max(x1, x2) + 1, math.max(y1, y2) + 1)
  end
  local function finish(d, c)
    local dx, dy = -d.x0, -d.y0
    for _k, it in ipairs(d.items) do
      it[2], it[3] = it[2] + dx, it[3] + dy
      if it[1] == 'l' then it[4], it[5] = it[4] + dx, it[5] + dy end
    end
    return { w = d.x1 - d.x0, h = d.y1 - d.y0, c = c + dy, items = d.items }
  end

  -- boxes side by side, their axes on one line
  local function row(boxes, gap)
    local up = 0
    for _k, b in ipairs(boxes) do if b.c > up then up = b.c end end
    local d, x = new(), 0
    for k, b in ipairs(boxes) do
      put(d, b, x, up - b.c)
      x = x + b.w + ((k < #boxes) and (gap or 0) or 0)
    end
    return finish(d, up)
  end

  local lay

  -- brackets: glyphs around one line, drawn with lines around anything taller
  local function paren_box(inner, f)
    if inner.h <= kit.line_h(f) + 2 then return row({ text('(', f), inner, text(')', f) }) end
    local d, h = new(), inner.h
    line(d, 5, 0, 2, 3); line(d, 2, 3, 2, h - 4); line(d, 2, h - 4, 5, h - 1)
    put(d, inner, 8, 0)
    local r = 8 + inner.w + 2
    line(d, r, 0, r + 3, 3); line(d, r + 3, 3, r + 3, h - 4); line(d, r + 3, h - 4, r, h - 1)
    return finish(d, inner.c)
  end

  local function unparen(n)
    while n.k == 'paren' do n = n.a end
    return n
  end

  -- a sum or difference beside a sign (Σ x + 1) needs its brackets on paper
  local function operand(n, f)
    local b = lay(n, f)
    if n.k == 'bin' and (n.op == '+' or n.op == '-') then return paren_box(b, f) end
    return b
  end

  local function fraction(a, b, f)
    local top, bot = lay(unparen(a), f), lay(unparen(b), f)
    local w = math.max(top.w, bot.w) + 6
    local d = new()
    put(d, top, (w - top.w) // 2, 0)
    line(d, 0, top.h + 1, w - 1, top.h + 1)
    put(d, bot, (w - bot.w) // 2, top.h + 3)
    return finish(d, top.h + 1)
  end

  local function raised(base, ex)
    local d = new()
    put(d, base, 0, 0)
    put(d, ex, base.w + 1, base.c + 2 - ex.h)          -- a line box has room above its digits
    return finish(d, base.c)
  end

  local function radical(inner, index, f)
    local d, h = new(), inner.h + 3
    local x0 = index and math.max(0, index.w - 4) or 0
    if index then put(d, index, x0 + 5 - index.w, (h * 11) // 20 - index.h) end
    line(d, x0, (h * 3) // 5, x0 + 3, h - 1)
    line(d, x0 + 3, h - 1, x0 + 8, 0)
    line(d, x0 + 8, 0, x0 + 11 + inner.w, 0)
    put(d, inner, x0 + 10, 3)
    return finish(d, inner.c + 3)
  end

  local function bars(inner)
    local d, h = new(), inner.h
    line(d, 1, 0, 1, h - 1)
    put(d, inner, 5, 0)
    line(d, inner.w + 8, 0, inner.w + 8, h - 1)
    return finish(d, inner.c)
  end

  -- Σ or Π with the upper limit above and X=lower below, then the expression
  local function big_op(name, args, f)
    local s = SMALLER[f]
    local body = operand(args[1], f)
    local upper = lay(args[3], s)
    local lower = row({ text('X=', s), lay(args[2], s) })
    local sh = kit.line_h(f)                            -- one line high: a raised power may stand above it
    local sw = (sh * 7) // 10
    local cw = math.max(upper.w, sw, lower.w)
    local d = new()
    put(d, upper, (cw - upper.w) // 2, 0)
    -- the bars keep clear of the limits: the reader's fonts fill their line boxes (in Studio the top
    -- bar underlined the upper limit and the bottom one ran into "X=")
    local x0, y0 = (cw - sw) // 2, upper.h + 1
    if name == 'sum' then
      line(d, x0 + sw, y0, x0, y0)
      line(d, x0, y0, x0 + sw // 2, y0 + sh // 2)
      line(d, x0 + sw // 2, y0 + sh // 2, x0, y0 + sh)
      line(d, x0, y0 + sh, x0 + sw, y0 + sh)
    else
      line(d, x0, y0, x0 + sw, y0)
      line(d, x0 + 2, y0, x0 + 2, y0 + sh)
      line(d, x0 + sw - 2, y0, x0 + sw - 2, y0 + sh)
    end
    put(d, lower, (cw - lower.w) // 2, y0 + sh + 2)
    local c = y0 + sh // 2
    put(d, body, cw + 4, c - body.c)
    return finish(d, c)
  end

  -- ∫ with the limits beside it, the expression, then dX
  local function integral(args, f)
    local s = SMALLER[f]
    local body = row({ operand(args[1], f), text(' dX', f) })
    local upper, lower = lay(args[3], s), lay(args[2], s)
    local sh = math.max(body.h + 4, kit.line_h(f) + 6)
    local d = new()
    line(d, 8, 2, 6, 0)
    line(d, 6, 0, 3, sh)
    line(d, 3, sh, 1, sh - 2)
    put(d, upper, 10, 4 - upper.h // 2)
    put(d, lower, 7, sh - 4 - lower.h // 2)
    local c = sh // 2
    put(d, body, 12 + math.max(upper.w, lower.w), c - body.c)
    return finish(d, c)
  end

  -- d/dX as a small fraction, the expression, and a bar with X=at below it
  local function derivative(args, f)
    local s = SMALLER[f]
    local dd, ddx = text('d', s), text('dX', s)
    local fw = math.max(dd.w, ddx.w) + 4
    local fr = new()
    put(fr, dd, (fw - dd.w) // 2, 0)
    line(fr, 0, dd.h + 1, fw - 1, dd.h + 1)
    put(fr, ddx, (fw - ddx.w) // 2, dd.h + 3)
    local head = row({ finish(fr, dd.h + 1), operand(args[1], f) }, 3)
    local at = row({ text('X=', s), lay(args[2], s) })
    local d = new()
    put(d, head, 0, 0)
    local bx = head.w + 3
    line(d, bx, 0, bx, head.h + 2)
    put(d, at, bx + 2, head.h + 2 - at.h // 2)
    return finish(d, head.c)
  end

  local function args_row(args, f)
    local parts = {}
    for k, a in ipairs(args) do
      if k > 1 then parts[#parts + 1] = text(', ', f) end
      parts[#parts + 1] = lay(a, f)
    end
    return row(parts)
  end

  local function func(n, f)
    local name, args = n.name, n.args
    local s = SMALLER[f]
    if name == 'sqrt' and #args == 1 then return radical(lay(unparen(args[1]), f), nil, f) end
    if name == 'cbrt' and #args == 1 then return radical(lay(unparen(args[1]), f), text('3', s), f) end
    if name == 'root' and #args == 2 then return radical(lay(unparen(args[1]), f), lay(args[2], s), f) end
    if name == 'abs' and #args == 1 then return bars(lay(unparen(args[1]), f)) end
    if name == 'tenpow' and #args == 1 then return raised(text('10', f), lay(unparen(args[1]), s)) end
    if name == 'exp' and #args == 1 then return raised(text('e', f), lay(unparen(args[1]), s)) end
    if (name == 'sum' or name == 'prod') and #args == 3 then return big_op(name, args, f) end
    if name == 'integ' and #args == 3 then return integral(args, f) end
    if name == 'deriv' and #args == 2 then return derivative(args, f) end
    return row({ text(LABEL[name] or name, f), paren_box(args_row(args, f), f) })
  end

  lay = function(n, f)
    local k = n.k
    if k == 'text' then return text(n.s, f) end
    if k == 'paren' then return paren_box(lay(n.a, f), f) end
    if k == 'func' then return func(n, f) end
    if k == 'sign' then return row({ text(n.s, f), lay(n.a, f) }) end
    if k == 'pow' then return raised(lay(n.a, f), lay(unparen(n.b), SMALLER[f])) end
    if k == 'post' then
      local p = n.p
      if p == '²' or p == '³' then return raised(lay(n.a, f), text(p == '²' and '2' or '3', SMALLER[f])) end
      if p == '^-1' then return raised(lay(n.a, f), text('-1', SMALLER[f])) end
      return row({ lay(n.a, f), text(p, f) })
    end
    -- bin
    if n.op == '÷' then return fraction(n.a, n.b, f) end
    if n.op == '' then return row({ lay(n.a, f), lay(n.b, f) }, 2) end
    return row({ lay(n.a, f), text(OPS[n.op] or (' ' .. n.op .. ' '), f), lay(n.b, f) })
  end

  ---------------------------------------------------------------- the two calls

  function P.fit(toks, maxw, maxh, fonts, max_items)
    local ok, tree = pcall(parse, toks)
    if not ok then return nil end
    for _k, f in ipairs(fonts or { 'medium', 'small' }) do
      local ok2, box = pcall(lay, tree, f)
      if ok2 and box.w <= maxw and box.h <= maxh and #box.items <= (max_items or 300) then return box end
    end
    return nil
  end

  local LINE = { line_width = 2 }
  function P.draw(gg, box, x, y)
    for _k, it in ipairs(box.items) do
      if it[1] == 't' then gg:text(x + it[2], y + it[3], it[4], { font = kit.font(it[5]) })
      else gg:line(x + it[2], y + it[3], x + it[4], y + it[5], LINE) end   -- as heavy as the text
    end
  end

  if rawget(_G, '__TEST') then P.test = { parse = parse } end
  return P
end
