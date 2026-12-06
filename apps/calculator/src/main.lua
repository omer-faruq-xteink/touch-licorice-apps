-- Calculator for XTOS Licorice, API 2.9 (uses tools/gamekit and src/decimal.lua).
--
-- Basic: digits, + - x /, %, +/-, backspace, clear. Sci adds sin cos tan (and their inverses, in
-- degrees or radians), ln log, square root, x^2, x^y, n!, 1/x, pi, e, brackets and Ans; its 2nd
-- page has 10^x, e^x, x^3, cube and n-th roots, abs, int, round, mod, nPr, nCr, gcd, lcm, rand,
-- EE, variables A-F (Sto, Var) and Frac (the result as a fraction); its 3rd page has calculus:
-- sum(f, a, b) and prod(f, a, b) exact in decimal over whole X, integ(f, a, b) and d/dx(f, at)
-- in floats through modes/fexpr.lua (X is bound inside f; anywhere else it is an error).
-- The expression is typed as on paper and worked out with the usual precedence; brackets left
-- open close at the end, "2pi" and "3(4)" multiply. Labels keep to ASCII and Latin-1 (x ÷ ± ² ³):
-- the reader's font may not have the minus sign, root or pi signs.
--
-- Arithmetic is exact in decimal (src/decimal.lua, 22 digits, shown to 16): 0.1 + 0.2 - 0.3 is 0.
-- Square and other roots are refined in decimal too. Functions like sin or ln go through Lua's
-- floats; how many digits those carry is measured at start (the reader's Lua has 32-bit numbers),
-- and a result that went through them is shown to that many digits and marked "~". The last
-- results stay above the display (tap one to use it); everything is kept between visits.
--
-- The other modes (Graph, Table, Stats, Distributions, Solve, Matrix, Units, Base, Finance,
-- Dates) are files of their own under modes/, loaded with require only when one is chosen with
-- the Mode button (top right): Basic and Sci run the same code, at the same speed, whether they exist or not. A mode
-- asks for numbers and expressions through this screen (api.edit), so every key works there.
-- History (modes/history.lua: the last 100 calculations with their tokens) is a mode too, also
-- opened by holding one of the two result lines; Display: on paper lays the expression out after
-- = with modes/paper.lua, loaded only when that setting is on.
--
-- Files: calc.txt (the mode, Deg / Rad, Ans, the variables, the open mode, the display setting
-- and the last two calculations: small, written on every =) and history.txt (the last 100, read
-- only when History opens or the app leaves, written then).

local D = require('decimal')
local W, H = kit.W, kit.H

-- digits a float carries here: 15 with 64-bit floats, about 6 with 32-bit ones
local FLOAT_DIGITS = (1 + 2 ^ -40 ~= 1) and 15 or 6
local PI = D.parse('3.1415926535897932384626')
local E = D.parse('2.7182818284590452353603')
local ONE, TEN = D.parse('1'), D.parse('10')

local mode = 'basic'               -- basic | sci
local sci_page = 1                 -- Sci's keys: page 1, or page 2 after 2nd
local deg = true
local tokens = {}                  -- the expression: { t = kind, s = text }
local result, approx, err = nil, false, nil
local fresh = false                -- the result is showing: a digit starts anew, an operator goes on from it
local ans = D.zero()
local history = {}                 -- { expr, value, packed tokens or nil } newest last
local HISTORY_MAX = 100
local hist_full = true             -- history holds every entry (else the last two from calc.txt, then this visit's)
local hist_base = 0                -- how many entries came from calc.txt while not hist_full
local hist_dirty = false           -- history.txt lags behind
local hist_file = false            -- history.txt is in use (calc.txt then keeps only the last two)
local display_paper = false        -- Display: on paper after = (modes/paper.lua), or one line
local LETTERS = { 'A', 'B', 'C', 'D', 'E', 'F' }
local vars = {}                    -- A-F: decimal values
local frac = nil                   -- the result as a fraction while Frac is on
local ERR = nil
local screen, screen_label = nil, nil   -- an open mode (its module) and its menu name
local editing = nil                -- a mode asked for a value: { opts, saved }

------------------------------------------------------------------ evaluation

local FUNCS = { sin = true, cos = true, tan = true, asin = true, acos = true, atan = true,
                ln = true, log = true, sqrt = true }
local LABEL = { tenpow = '10^', exp = 'e^', cbrt = '³sqrt', deriv = 'd/dx' }
local ARGS = { round = { 1, 2 }, gcd = { 2, 2 }, lcm = { 2, 2 }, root = { 2, 2 } }  -- the rest take one

local function fail(msg) error({ calc = msg }, 0) end

local function to_rad(x) return deg and x * math.pi / 180 or x end
local function from_rad(x) return deg and x * 180 / math.pi or x end

local function float_fn(name, v)
  approx = true
  local x = D.to_number(v)
  local y
  if name == 'sin' then y = math.sin(to_rad(x))
  elseif name == 'cos' then y = math.cos(to_rad(x))
  elseif name == 'tan' then
    if deg and math.abs((x - 90) % 180) < 1e-9 then fail('tan of ' .. D.format(v, 8) .. ' is undefined') end
    y = math.tan(to_rad(x))
  elseif name == 'asin' or name == 'acos' then
    if x < -1 or x > 1 then fail(name .. ' needs -1 to 1') end
    y = from_rad(name == 'asin' and math.asin(x) or math.acos(x))
  elseif name == 'atan' then y = from_rad(math.atan(x))
  elseif name == 'ln' or name == 'log' then
    if x <= 0 then fail(name .. ' needs a number above 0') end
    y = name == 'ln' and math.log(x) or math.log(x, 10)
  elseif name == 'exp' then y = math.exp(x)
  elseif name == 'tenpow' then y = 10 ^ x
  end
  -- values that are whole in degrees: sin 30 = 0.5, cos 90 = 0
  if deg and (name == 'sin' or name == 'cos' or name == 'tan') and math.abs(y) < 1e-12 then y = 0 end
  local r = D.from_number(y, FLOAT_DIGITS)
  if not r then fail('out of range') end
  return r
end

local function sqrt(v)
  if v.neg then fail('square root of a negative number') end
  if D.is_zero(v) then return v end
  -- a float's guess, then Newton in decimal: x = (x + v / x) / 2
  local x = D.from_number(math.sqrt(D.to_number(v)), FLOAT_DIGITS)
  if not x or D.is_zero(x) then approx = true; return D.from_number(math.sqrt(D.to_number(v)), FLOAT_DIGITS) end
  local half = D.parse('0.5')
  for _i = 1, 4 do x = D.mul(D.add(x, D.div(v, x)), half) end
  return x
end

local function factorial(v)
  local n = D.small_int(v, 1000)
  if not n or n < 0 then fail('n! needs a whole number from 0') end
  local r = D.parse('1')
  for k = 2, n do r = D.mul(r, D.parse(tostring(k))) end
  return r
end

local function power(a, b)
  local n = D.small_int(b, 10000)
  if n then
    local r = D.pow_int(a, n)
    if not r then fail('0 to a negative power') end
    return r
  end
  if a.neg then fail('a negative number to a fraction') end
  approx = true
  local r = D.from_number(D.to_number(a) ^ D.to_number(b), FLOAT_DIGITS)
  if not r then fail('out of range') end
  return r
end

-- the n-th root: a float's guess, then Newton in decimal (odd roots of negatives too)
local function root(v, nv)
  local n = D.small_int(nv, 1000)
  if not n or n < 1 then
    if D.is_zero(nv) then fail('a 0th root') end
    local inv = D.div(ONE, nv)
    if v.neg then fail('that root of a negative number') end
    return power(v, inv)
  end
  if n == 1 then return v end
  if n == 2 then return sqrt(v) end
  if v.neg and n % 2 == 0 then fail('an even root of a negative number') end
  if D.is_zero(v) then return v end
  local a = v.neg and D.neg(v) or v
  local x = D.from_number(D.to_number(a) ^ (1 / n), FLOAT_DIGITS)
  if not x or D.is_zero(x) then fail('out of range') end
  local nd, n1 = D.parse(tostring(n)), D.parse(tostring(n - 1))
  for _i = 1, 6 do x = D.div(D.add(D.mul(n1, x), D.div(a, D.pow_int(x, n - 1))), nd) end
  return v.neg and D.neg(x) or x
end

local function whole(v, what, limit)
  local n = D.small_int(v, limit or 1000000000)
  if not n then fail(what .. ' needs whole numbers') end
  return n
end

local function round_to(v, nv)
  local n = nv and whole(nv, 'round', 20) or 0
  if n < 0 then fail('round needs 0 to 20 places') end
  local s = D.pow_int(TEN, n)
  local x, h = D.mul(v, s), D.parse('0.5')
  local r = x.neg and D.neg(D.floor(D.add(D.neg(x), h))) or D.floor(D.add(x, h))
  return D.div(r, s)
end

local function gcd_int(a, b)
  a, b = math.abs(a), math.abs(b)
  while b ~= 0 do a, b = b, a % b end
  return a
end

-- calculus: sum, prod, integ, deriv take the expression first, with X bound inside it
local CALC = { sum = 3, prod = 3, integ = 3, deriv = 2 }
local CALC_WORDS = { [2] = 'two', [3] = 'three' }
local MAX_TERMS = 100000
local X_ONLY = 'X only inside sum, prod, integ, d/dx'
local fexpr = nil                  -- modes/fexpr, loaded the first time integ or d/dx is worked out
local api
local calc_t0, calc_ext = nil, nil -- a long calculation's clock: started by its first term or integral
-- the host gives 11 s from each extend, at most 30 s a callback: a calculation ends by CALC_LIMIT,
-- and a sum that would not end in decimal by CALC_PLAN goes over to floats
local CALC_LIMIT, CALC_PLAN = 24000, 20000

-- a long sum, product or integral: more time from the host now and then, and an end before it
-- runs out; the time now (nil without a clock)
local function guard()
  local now = kit.now_ms()
  if not now then return nil end
  if not calc_t0 or now - calc_ext > 5000 then
    calc_t0, calc_ext = calc_t0 or now, now
    pcall(function() ctx.budget:extend() end)
  end
  if now - calc_t0 > CALC_LIMIT then fail('takes too long') end
  return now
end

local function call(name, args)
  local want = ARGS[name] or { 1, 1 }
  if #args < want[1] or #args > want[2] then
    fail(name .. (want[2] == 1 and ' takes one value' or ' takes ' .. want[1] .. ' values, with a comma'))
  end
  local v = args[1]
  if name == 'sqrt' then return sqrt(v)
  elseif name == 'cbrt' then return root(v, D.parse('3'))
  elseif name == 'root' then return root(v, args[2])
  elseif name == 'abs' then return v.neg and D.neg(v) or v
  elseif name == 'int' then return D.floor(v)
  elseif name == 'round' then return round_to(v, args[2])
  elseif name == 'gcd' or name == 'lcm' then
    local a, b = whole(v, name), whole(args[2], name)
    local g = gcd_int(a, b)
    if name == 'gcd' then return D.parse(tostring(g)) end
    if g == 0 then return D.zero() end
    return D.mul(D.parse(tostring(math.abs(a) // g)), D.parse(tostring(math.abs(b))))
  elseif name == 'tenpow' then
    local n = D.small_int(v, 10000)
    if n then return D.pow_int(TEN, n) end
  end
  return float_fn(name, v)
end

local function perm(nv, rv, choose)
  local n, r = whole(nv, 'nPr and nCr', 1000), whole(rv, 'nPr and nCr', 1000)
  if n < 0 or r < 0 then fail('nPr and nCr need numbers from 0') end
  if r > n then return D.zero() end
  if choose and r > n - r then r = n - r end
  local out = ONE
  for i = 0, r - 1 do
    out = D.mul(out, D.parse(tostring(n - i)))
    if choose then out = D.div(out, D.parse(tostring(i + 1))) end   -- whole at every step
  end
  return out
end

-- where the first value of a call ends: its comma or closing bracket (or the end)
local function arg_end(toks, from)
  local depth = 0
  for i = from, #toks do
    local k = toks[i].t
    if k == 'lp' or k == 'func' then depth = depth + 1
    elseif k == 'rp' then
      if depth == 0 then return i end
      depth = depth - 1
    elseif k == 'sep' and depth == 0 then return i end
  end
  return #toks + 1
end

local eval_toks

-- integ and d/dx (and a sum too long for decimal): the first value compiled to floats by
-- modes/fexpr, the bounds in decimal; fexpr stops at the calculation's deadline
local FLOAT_FAIL = { integ = 'integ does not converge', deriv = 'd/dx is undefined there',
                     sum = 'takes too long (too large for floats)', prod = 'takes too long (too large for floats)' }
local function float_calculus(name, inner, args)
  if not fexpr then fexpr = _G.require('modes.fexpr')(api()) end
  local toks = { { t = 'func', s = name } }
  for _k, t in ipairs(inner) do toks[#toks + 1] = t end
  for _k, v in ipairs(args) do
    toks[#toks + 1] = { t = 'sep', s = ',' }
    toks[#toks + 1] = { t = 'num', s = D.format(v, 17) }
  end
  toks[#toks + 1] = { t = 'rp', s = ')' }
  local f, e = fexpr.compile(toks)
  if not f then fail(e) end
  local now = guard()
  if now then
    calc_ext = now
    pcall(function() ctx.budget:extend() end)                -- 11 s from here
    fexpr.deadline(math.min(calc_t0 + CALC_LIMIT, now + 10000))
  end
  local y = f(0, 0)
  local slow = fexpr.too_slow()
  fexpr.deadline(nil)
  if slow then fail('takes too long') end
  if not fexpr.finite(y) then fail(FLOAT_FAIL[name]) end
  approx = true
  local r = D.from_number(y, FLOAT_DIGITS >= 15 and 10 or 5)
  if not r then fail('out of range') end
  return r
end

-- sum and prod: the first value's tokens worked out again for each whole X, exactly in decimal;
-- when the terms so far say the rest would not end in time, the whole goes over to floats (fexpr,
-- marked ~), which take a few dozen instructions a term instead of thousands
local function series(inner, lo_v, hi_v, product)
  local lo, hi = D.neg(D.floor(D.neg(lo_v))), D.floor(hi_v)        -- rounded inward
  local acc = product and ONE or D.zero()
  if D.cmp(hi, lo) < 0 then return acc end
  local n = D.small_int(D.sub(hi, lo), MAX_TERMS - 1)
  if not n then fail('too many terms') end
  local x = lo
  local t0 = guard()
  for k = 0, n do
    local now = guard()                          -- every term: one term may take long (X! at 400)
    if now and k >= 16 and now - t0 > 200 and now + (now - t0) / k * (n + 1 - k) > calc_t0 + CALC_PLAN then
      return float_calculus(product and 'prod' or 'sum', inner, { lo, hi })
    end
    local v = eval_toks(inner, x)
    acc = product and D.mul(acc, v) or D.add(acc, v)
    x = D.add(x, ONE)
  end
  return acc
end

local function calculus(name, inner, args)
  if #args + 1 ~= CALC[name] then
    fail((LABEL[name] or name) .. ' takes ' .. CALC_WORDS[CALC[name]] .. ' values, with commas')
  end
  if #inner == 0 then fail('incomplete') end
  if name == 'sum' or name == 'prod' then return series(inner, args[1], args[2], name == 'prod') end
  return float_calculus(name, inner, args)
end

-- recursive descent over the tokens; xv is X's value inside sum, prod, integ and d/dx
eval_toks = function(toks, xv)
  local pos = 1
  local function peek() return toks[pos] end
  local function take() pos = pos + 1; return toks[pos - 1] end
  local expr
  local function starts_primary(t)
    return t and (t.t == 'num' or t.t == 'const' or t.t == 'func' or t.t == 'lp' or t.t == 'var')
  end
  local function primary()
    local t = take()
    if not t then fail('incomplete') end
    if t.t == 'num' then
      local v = D.parse((t.s:gsub('E', 'e')))
      if not v then fail('bad number ' .. t.s) end
      return v
    elseif t.t == 'const' then
      if t.s == 'pi' then return PI elseif t.s == 'e' then return E elseif t.s == 'Ans' then return ans end
      if t.s == 'rand' then return D.from_number(math.random(), FLOAT_DIGITS) or D.zero() end
      if t.s == 'x' then
        if xv then return xv end
        fail(X_ONLY)
      end
      if t.s == 't' or t.s == 'y' or t.s == 'u' or t.s == 'v' then fail(t.s:upper() .. ' is for Graph, Table and Solve') end
      fail('unexpected ' .. t.s)
    elseif t.t == 'var' then
      return vars[t.s] or D.zero()
    elseif t.t == 'func' and CALC[t.s] then
      local stop = arg_end(toks, pos)
      local inner = {}
      for i = pos, stop - 1 do inner[#inner + 1] = toks[i] end
      pos = stop
      local args = {}
      while peek() and peek().t == 'sep' do take(); args[#args + 1] = expr() end
      if peek() and peek().t == 'rp' then take() end
      return calculus(t.s, inner, args)
    elseif t.t == 'lp' or t.t == 'func' then
      local args = { expr() }
      while peek() and peek().t == 'sep' do take(); args[#args + 1] = expr() end
      if peek() and peek().t == 'rp' then take() end
      if t.t == 'func' then return call(t.s, args) end
      if #args > 1 then fail('a comma outside a function') end
      return args[1]
    end
    fail('unexpected ' .. t.s)
  end
  local function postfix()
    local v = primary()
    while peek() and peek().t == 'post' do
      local p = take().s
      if p == '!' then v = factorial(v)
      elseif p == '%' then v = D.div(v, D.parse('100'))
      elseif p == '²' then v = D.mul(v, v)
      elseif p == '³' then v = D.mul(v, D.mul(v, v))
      elseif p == '^-1' then
        v = D.div(D.parse('1'), v)
        if not v then fail('1/0') end
      end
    end
    return v
  end
  local function unary()
    local t = peek()
    if t and t.t == 'op' and (t.s == '-' or t.s == '+') then
      take()
      local v = unary()
      return t.s == '-' and D.neg(v) or v
    end
    local v = postfix()
    if peek() and peek().t == 'op' and peek().s == '^' then
      take()
      v = power(v, unary())
    end
    return v
  end
  local function term()
    local v = unary()
    while true do
      local t = peek()
      if t and t.t == 'op' and (t.s == '×' or t.s == '÷') then
        take()
        local r = unary()
        if t.s == '×' then v = D.mul(v, r)
        else
          v = D.div(v, r)
          if not v then fail('division by zero') end
        end
      elseif t and t.t == 'op' and (t.s == 'nPr' or t.s == 'nCr' or t.s == 'mod') then
        take()
        local r = unary()
        if t.s == 'mod' then
          if D.is_zero(r) then fail('mod 0') end
          v = D.sub(v, D.mul(r, D.floor(D.div(v, r))))
        else
          v = perm(v, r, t.s == 'nCr')
        end
      elseif starts_primary(t) then
        v = D.mul(v, unary())                  -- 2pi, 3(4)
      else
        return v
      end
    end
  end
  expr = function()
    local v = term()
    while peek() and peek().t == 'op' and (peek().s == '+' or peek().s == '-') do
      local op = take().s
      local r = term()
      v = op == '+' and D.add(v, r) or D.sub(v, r)
    end
    return v
  end
  local v = expr()
  if pos <= #toks then fail('unexpected ' .. toks[pos].s) end
  return v
end

local function evaluate(toks)
  calc_t0 = nil
  return eval_toks(toks, nil)
end

-- the result as a fraction: continued fractions on the exact decimal, denominators below 10^9
local function to_frac(v)
  local x = v.neg and D.neg(v) or v
  local h0, h1, k0, k1 = D.zero(), ONE, ONE, D.zero()
  local y = x
  local want = D.format(x, 16)
  for _i = 1, 60 do
    local a = D.floor(y)
    local h2, k2 = D.add(D.mul(a, h1), h0), D.add(D.mul(a, k1), k0)
    if #k2.m + k2.e > 9 then return nil end
    h0, h1, k0, k1 = h1, h2, k1, k2
    if D.format(D.div(h1, k1), 16) == want then
      if D.format(k1, 16) == '1' then return nil end
      return (v.neg and '-' or '') .. D.format(h1, 22) .. '/' .. D.format(k1, 22)
    end
    local rest = D.sub(y, a)
    if D.is_zero(rest) then return nil end
    y = D.div(ONE, rest)
  end
  return nil
end

------------------------------------------------------------------ the expression

local function text_of(toks)
  local out = {}
  for _k, t in ipairs(toks) do
    if t.t == 'func' then out[#out + 1] = (LABEL[t.s] or t.s) .. '('
    elseif t.t == 'op' then out[#out + 1] = (t.s == '^') and '^' or (' ' .. t.s .. ' ')
    elseif t.t == 'sep' then out[#out + 1] = ', '
    elseif t.t == 'const' and (t.s == 'x' or t.s == 't' or t.s == 'y' or t.s == 'u' or t.s == 'v') then out[#out + 1] = t.s:upper()
    else out[#out + 1] = t.s end
  end
  return table.concat(out)
end

-- tokens <-> compact text for calc.txt: a kind letter and the token's text, joined by spaces
-- (no token's text has a space, a tab or a line break)
local KIND_CODE = { num = 'n', op = 'o', func = 'f', post = 'p', lp = 'l', rp = 'r', sep = 's', const = 'c', var = 'v' }
local CODE_KIND = {}
for kind, code in pairs(KIND_CODE) do CODE_KIND[code] = kind end
local function pack(toks)
  local out = {}
  for _k, t in ipairs(toks) do
    if KIND_CODE[t.t] then out[#out + 1] = KIND_CODE[t.t] .. t.s end
  end
  return table.concat(out, ' ')
end
local function unpack_toks(s)
  local toks = {}
  for part in (s or ''):gmatch('[^ ]+') do
    local kind = CODE_KIND[part:sub(1, 1)]
    if kind and #part > 1 then toks[#toks + 1] = { t = kind, s = part:sub(2) } end
  end
  return toks
end

local function add_history(expr, value, toks)
  history[#history + 1] = { expr, value, toks and pack(toks) or nil }
  if hist_full then
    while #history > HISTORY_MAX do table.remove(history, 1) end
  end
  hist_dirty = true
end

-- a history entry per line: expression, value and (since 1.2) the packed tokens, tab-separated;
-- older lines have only the first two
local function hist_line(e) return e[1] .. '\t' .. e[2] .. (e[3] and ('\t' .. e[3]) or '') end
local function parse_history(s, out)
  for line in ((s or '') .. '\n'):gmatch('([^\n]*)\n') do
    local e, v, p = line:match('^([^\t]*)\t([^\t]+)\t?([^\t]*)$')
    if e then out[#out + 1] = { e, v, p ~= '' and p or nil } end
  end
  return out
end

-- calc.txt: small, written on every =; its list is the last two calculations once history.txt
-- holds all of them (a calc.txt from 1.1 still holds its whole list, until history.txt is written)
local function save()
  local h, from = {}, 1
  if hist_file then from = math.max(1, #history - 1) end
  for i = from, #history do h[#h + 1] = hist_line(history[i]) end
  local v = {}
  for _k, L in ipairs(LETTERS) do if vars[L] then v[#v + 1] = L .. ':' .. D.format(vars[L], 22) end end
  kit.write('calc.txt', 'mode=' .. (editing and editing.saved.mode or mode) .. '\ndeg=' .. tostring(deg) ..
    '\nans=' .. D.format(ans, 22) .. '\nvars=' .. table.concat(v, ',') .. '\nscreen=' .. (screen_label or '') ..
    '\ndisplay=' .. (display_paper and 'paper' or 'line') .. (hist_file and '\nhist=file' or '') ..
    '\n--\n' .. table.concat(h, '\n'))
end

-- the whole history: history.txt, then what this visit added (and calc.txt's last two, if a visit
-- ended before history.txt was written)
local function full_history()
  if hist_full then return end
  hist_full = true
  local all = parse_history(kit.read('history.txt'), {})
  local function same(a, b) return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] end
  local keep = 0                               -- calc.txt's entries already at the end of the file
  for m = hist_base, 1, -1 do
    local ok = #all >= m
    for i = 1, m do ok = ok and same(all[#all - m + i], history[i]) end
    if ok then keep = m; break end
  end
  for i = keep + 1, #history do all[#all + 1] = history[i] end
  history = all
  while #history > HISTORY_MAX do table.remove(history, 1) end
end

-- history.txt: written when History opens or changes and when the app leaves, if it lags behind
local function save_history()
  if not hist_dirty then return end
  full_history()
  kit.write('history.txt', table.concat((function()
    local h = {}
    for _k, e in ipairs(history) do h[#h + 1] = hist_line(e) end
    return h
  end)(), '\n'))
  hist_dirty = false
  if not hist_file then hist_file = true; save() end
end

local function load()
  local s = kit.read('calc.txt') or ''
  local t = kit.kv(s:match('^(.-)\n%-%-\n') or s)
  mode = t.mode == 'sci' and 'sci' or 'basic'
  deg = t.deg ~= 'false'
  display_paper = t.display == 'paper'
  ans = (t.ans and D.parse(t.ans)) or D.zero()
  vars = {}
  for L, val in (t.vars or ''):gmatch('(%u):([^,]+)') do vars[L] = D.parse(val) end
  history = parse_history(s:match('\n%-%-\n(.*)$'), {})
  hist_file = t.hist == 'file'
  -- with history.txt in use, calc.txt has only the last two: the rest is read when needed
  hist_full, hist_base, hist_dirty = not hist_file, #history, false
  if not hist_file then
    while #history > HISTORY_MAX do table.remove(history, 1) end
    hist_dirty = #history > 0                  -- a list from 1.1: over to history.txt when next written
  end
  return t.screen ~= '' and t.screen or nil
end

local function last() return tokens[#tokens] end

local function begin_from_result(keep)
  -- after "=": an operator goes on from the answer, anything else starts afresh
  if not fresh then return end
  fresh, result, err = false, nil, nil
  tokens = keep and { { t = 'const', s = 'Ans' } } or {}
end

local function press_digit(ch)
  begin_from_result(false)
  local t = last()
  if t and t.t == 'num' then
    if ch == '.' and (t.s:find('%.') or t.s:find('E')) then return end
    if #t.s >= 20 then return end
    t.s = t.s .. ch
  else
    tokens[#tokens + 1] = { t = 'num', s = ch == '.' and '0.' or ch }
  end
end

local function press_op(op)
  begin_from_result(true)
  local t = last()
  if t and t.t == 'op' and op ~= '-' then t.s = op; return end
  tokens[#tokens + 1] = { t = 'op', s = op }
end

local function press(kind, s)
  begin_from_result(kind == 'post')
  tokens[#tokens + 1] = { t = kind, s = s }
end

local function backspace()
  if fresh then fresh, result, err = false, nil, nil; return end
  local t = last()
  if not t then return end
  if t.t == 'num' and #t.s > 1 then t.s = t.s:sub(1, -2) else table.remove(tokens) end
end

local function negate()
  begin_from_result(true)
  local t = last()
  if t and t.t == 'num' then
    local prev = tokens[#tokens - 1]
    if prev and prev.t == 'op' and prev.s == '-' and (#tokens == 2 or tokens[#tokens - 2].t == 'op' or tokens[#tokens - 2].t == 'lp') then
      table.remove(tokens, #tokens - 1)          -- "-5" back to "5"
    else
      table.insert(tokens, #tokens, { t = 'op', s = '-' })
    end
  else
    tokens[#tokens + 1] = { t = 'op', s = '-' }
  end
end

local function equals()
  if #tokens == 0 or fresh then return end
  approx, err = false, nil
  local ok, v = pcall(evaluate, tokens)
  if not ok then
    err = type(v) == 'table' and v.calc or 'cannot work that out'
    return
  end
  result, ans, fresh = v, v, true
  local shown = D.format(v, approx and FLOAT_DIGITS or 16)
  add_history(text_of(tokens), (approx and '~' or '') .. shown, tokens)
  save()
end

------------------------------------------------------------------ the other modes

-- name in Modes, module (modes/<module>.lua), the view it opens on
local MODES = {
  { 'Graph', 'graph', 'graph' }, { 'Table', 'graph', 'table' },
  { 'Stats', 'stats', 'lists' }, { 'Distributions', 'stats', 'distr' },
  { 'Solve', 'solve', 'solve' }, { 'Matrix', 'matrix', 'matrix' },
  { 'Units', 'units', 'units' }, { 'Base', 'base', 'base' },
  { 'Finance', 'finance', 'tvm' }, { 'Dates', 'dates', 'dates' },
  { 'History', 'history', 'history' },
}
local loaded = {}
local api_t = nil

local function close_mode()
  if screen and screen.leave then pcall(screen.leave) end
  screen, screen_label = nil, nil
  save()
end

local function start_edit(opts)
  editing = { opts = opts, screen = screen,
              saved = { tokens = tokens, result = result, approx = approx, err = err, fresh = fresh,
                        mode = mode, page = sci_page, frac = frac } }
  tokens = {}
  for _k, t in ipairs(opts.tokens or {}) do tokens[#tokens + 1] = { t = t.t, s = t.s } end
  result, approx, err, fresh, frac = nil, false, nil, false, nil
  mode, sci_page = 'sci', 1
  screen = nil
end

local function end_edit()
  local e = editing
  local s = e.saved
  tokens, result, approx, err, fresh = s.tokens, s.result, s.approx, s.err, s.fresh
  mode, sci_page, frac = s.mode, s.page, s.frac
  screen = e.screen
  editing = nil
end

local function finish_edit()
  local o = editing.opts
  local toks = tokens
  local value, ap
  if #toks == 0 then
    if not o.empty then err = 'type a value first'; return end
  elseif o.value then
    approx = false
    local ok, v = pcall(evaluate, toks)
    if not ok then err = type(v) == 'table' and v.calc or 'cannot work that out'; return end
    value, ap = v, approx
  end
  end_edit()
  o.on_done(#toks > 0 and toks or nil, value, ap)
end

local open_mode

-- a history entry's value into the expression (as tapping one of the two lines)
local function use_result(h)
  begin_from_result(false)
  frac = nil
  local v = h[2]:gsub('^~', '')
  tokens[#tokens + 1] = { t = 'num', s = (v:gsub('e%+?', 'E')) }
end

-- a history entry's tokens back in the display, not worked out
local function edit_entry(h)
  if not h[3] then return end
  tokens, result, err, fresh, frac = unpack_toks(h[3]), nil, nil, false, nil
end

-- what a mode gets: the calculator's numbers and its editing screen
api = function()
  if api_t then return api_t end
  local function keep_approx(fn)
    return function(...)
      local saved = approx
      approx = false
      local ok, v = pcall(fn, ...)
      local ap = approx
      approx = saved
      if ok then return v, ap end
      return nil, type(v) == 'table' and v.calc or tostring(v)
    end
  end
  api_t = {
    kit = kit, D = D, W = W, H = H, FLOAT_DIGITS = FLOAT_DIGITS, PI = PI, E = E,
    evaluate = keep_approx(evaluate),            -- tokens -> value, approx | nil, error
    sqrt = keep_approx(sqrt),
    text_of = text_of,
    format = function(v, ap) return D.format(v, ap and FLOAT_DIGITS or 16) end,
    deg = function() return deg end,
    letters = LETTERS,
    var = function(L) return vars[L] end,
    ans = function() return ans end,
    set_ans = function(v) ans = v; save() end,
    edit = start_edit,                           -- { title, tokens, x, value, empty, on_done(tokens, value, approx) }
    close = close_mode,
    open = function(label, arg) open_mode(label, arg) end,
    -- { expr, value, packed tokens or nil } newest last (the whole list: history.txt read if needed)
    history = function() full_history(); return history end,
    save_history = save_history,                 -- history.txt, if it lags behind
    tokens_of = function(h) return h[3] and unpack_toks(h[3]) or nil end,
    use_result = function(h) use_result(h); save() end,
    edit_entry = function(h) edit_entry(h); save() end,
    clear_history = function() history, hist_full, hist_dirty = {}, true, true; save_history(); save() end,
    paper_on = function() return display_paper end,
    read = kit.read, write = kit.write,
  }
  return api_t
end

open_mode = function(label, arg)
  local spec
  for _k, m in ipairs(MODES) do if m[1] == label then spec = m end end
  if not spec then return end
  local ok, e = pcall(function()
    pcall(function() ctx.budget:extend() end)
    local m = loaded[spec[2]]
    if not m then
      -- the package's own require (the bundle's local one only knows src/ modules)
      m = _G.require('modes.' .. spec[2])(api())
      loaded[spec[2]] = m
    end
    screen, screen_label = m, label
    m.open(spec[3], arg)
  end)
  if not ok then ERR = tostring(e); screen, screen_label = nil, nil end
  save()
end

-- the one Mode button: Basic, Sci and History first, then the other modes and the display setting
local function modes_menu()
  local function calc(m) return function() kit.close(); mode, sci_page = m, 1; save() end end
  local function go(label) return function() kit.close(); open_mode(label) end end
  local rows = { { { 'Basic', calc('basic') }, { 'Sci', calc('sci') }, { 'History', go('History') } } }
  local k = 0
  for _j, m in ipairs(MODES) do
    if m[1] ~= 'History' then
      k = k + 1
      local r = rows[(k - 1) // 2 + 2] or {}
      rows[(k - 1) // 2 + 2] = r
      r[#r + 1] = { m[1], go(m[1]) }
    end
  end
  rows[#rows + 1] = { { display_paper and 'Display: on paper' or 'Display: one line',
                        function() kit.close(); display_paper = not display_paper; save() end } }
  rows[#rows + 1] = { { 'Cancel', function() kit.close() end } }
  kit.show({ title = 'Modes', rows = rows, cancel = kit.close })
end

local function letter_rows(fn)
  local rows = { {}, {} }
  for k, L in ipairs(LETTERS) do
    local r = rows[(k - 1) // 3 + 1]
    r[#r + 1] = { L, function() kit.close(); fn(L) end }
  end
  rows[3] = { { 'Cancel', function() kit.close() end } }
  return rows
end

local function var_lines()
  local out = {}
  for _k, L in ipairs(LETTERS) do out[#out + 1] = L .. ' = ' .. D.format(vars[L] or D.zero(), 10) end
  return { table.concat(out, ',  ') }
end

------------------------------------------------------------------ keys

local BASIC = {
  { 'C', 'clear' }, { 'Del', 'back' }, { '%', 'post', '%' }, { '÷', 'op', '÷' },
  { '7', 'd' }, { '8', 'd' }, { '9', 'd' }, { '×', 'op', '×' },
  { '4', 'd' }, { '5', 'd' }, { '6', 'd' }, { '-', 'op', '-' },
  { '1', 'd' }, { '2', 'd' }, { '3', 'd' }, { '+', 'op', '+' },
  { '±', 'neg' }, { '0', 'd' }, { '.', 'd' }, { '=', 'eq' },
}
local SCI = {
  { 'sin', 'func', 'sin' }, { 'cos', 'func', 'cos' }, { 'tan', 'func', 'tan' }, { 'pi', 'const', 'pi' }, { 'e', 'const', 'e' },
  { 'asin', 'func', 'asin' }, { 'acos', 'func', 'acos' }, { 'atan', 'func', 'atan' }, { 'ln', 'func', 'ln' }, { 'log', 'func', 'log' },
  { 'sqrt', 'func', 'sqrt' }, { 'x²', 'post', '²' }, { 'x^y', 'op', '^' }, { '(', 'lp', '(' }, { ')', 'rp', ')' },
  { 'n!', 'post', '!' }, { '1/x', 'post', '^-1' }, { '2nd', 'page' }, { 'Deg', 'deg' }, { 'Ans', 'const', 'Ans' },
}
local SCI2 = {
  { '10^x', 'func', 'tenpow' }, { 'e^x', 'func', 'exp' }, { 'x³', 'post', '³' }, { '³sqrt', 'func', 'cbrt' }, { 'root', 'func', 'root' },
  { 'abs', 'func', 'abs' }, { 'int', 'func', 'int' }, { 'round', 'func', 'round' }, { 'mod', 'op', 'mod' }, { ',', 'sep', ',' },
  { 'nPr', 'op', 'nPr' }, { 'nCr', 'op', 'nCr' }, { 'gcd', 'func', 'gcd' }, { 'lcm', 'func', 'lcm' }, { 'rand', 'const', 'rand' },
  { 'EE', 'ee' }, { 'Sto', 'sto' }, { '2nd', 'page' }, { 'Frac', 'frac' }, { 'Var', 'var' },
}
-- the third page: calculus, X (bound inside it) and what an inner expression needs most
local SCI3 = {
  { 'sum(', 'func', 'sum' }, { 'prod(', 'func', 'prod' }, { 'integ(', 'func', 'integ' }, { 'd/dx(', 'func', 'deriv' }, { 'X', 'const', 'x' },
  { '(', 'lp', '(' }, { ')', 'rp', ')' }, { ',', 'sep', ',' }, { 'x²', 'post', '²' }, { 'x^y', 'op', '^' },
  { 'sqrt', 'func', 'sqrt' }, { 'pi', 'const', 'pi' }, { 'e', 'const', 'e' }, { 'sin', 'func', 'sin' }, { 'cos', 'func', 'cos' },
  { 'ln', 'func', 'ln' }, { 'abs', 'func', 'abs' }, { '2nd', 'page' }, { 'Deg', 'deg' }, { 'Ans', 'const', 'Ans' },
}
-- while a mode asks for a function, its variable takes Ans's place: X (opts.x = true), T (opts.x =
-- 't': polar and parametric graphs), X with Y in n!'s place (opts.x = 'xy': implicit curves and
-- 3D z = f(X, Y)), or U with V in n!'s place (opts.x = 'uv': parametric 3D surfaces)
local SCI_X, SCI_T, SCI_XY, SCI_UV = {}, {}, {}, {}
for k, def in ipairs(SCI) do SCI_X[k], SCI_T[k], SCI_XY[k], SCI_UV[k] = def, def, def, def end
SCI_X[20], SCI_T[20], SCI_XY[20], SCI_UV[20] = { 'X', 'const', 'x' }, { 'T', 'const', 't' }, { 'X', 'const', 'x' }, { 'U', 'const', 'u' }
SCI_XY[16], SCI_UV[16] = { 'Y', 'const', 'y' }, { 'V', 'const', 'v' }
local function sci_keys()
  local vx = editing and editing.opts.x
  if vx == 't' then return SCI_T elseif vx == 'xy' then return SCI_XY elseif vx == 'uv' then return SCI_UV elseif vx then return SCI_X end
  return SCI
end

local function key_action(k)
  local kind = k[2]
  err = nil
  if kind ~= 'frac' and kind ~= 'page' and kind ~= 'deg' then frac = nil end
  if kind == 'd' then press_digit(k[1])
  elseif kind == 'op' then press_op(k[3])
  elseif kind == 'clear' then tokens, result, err, fresh = {}, nil, nil, false
  elseif kind == 'back' then backspace()
  elseif kind == 'neg' then negate()
  elseif kind == 'eq' then if editing then finish_edit() else equals() end
  elseif kind == 'post' then press('post', k[3])
  elseif kind == 'func' then press('func', k[3])
  elseif kind == 'lp' or kind == 'rp' or kind == 'sep' then press(kind, k[3])
  elseif kind == 'const' then
    begin_from_result(false)
    tokens[#tokens + 1] = { t = 'const', s = k[3] }
  elseif kind == 'ee' then
    local t = last()
    if t and t.t == 'num' and not t.s:find('E') then t.s = t.s .. 'E' end
  elseif kind == 'deg' then deg = not deg; save()
  elseif kind == 'page' then sci_page = sci_page % 3 + 1
  elseif kind == 'frac' then
    if editing then return end
    if not fresh then equals() end
    if fresh and result then
      if frac then frac = nil else frac = to_frac(result) or 'no simple fraction' end
    end
  elseif kind == 'var' then
    kit.show({ title = 'Insert a variable', lines = var_lines(), cancel = kit.close, rows = letter_rows(function(L)
      begin_from_result(false)
      tokens[#tokens + 1] = { t = 'var', s = L }
    end) })
  elseif kind == 'sto' then
    if editing then return end
    if not fresh and #tokens > 0 then equals() end
    if err then return end
    local v = (fresh and result) or ans
    kit.show({ title = 'Store ' .. D.format(v, 12) .. ' in', cancel = kit.close, rows = letter_rows(function(L)
      vars[L] = v
      add_history('Sto ' .. L, D.format(v, 16))
      save()
    end) })
  end
end

-- the key grid: Sci keys above the basic pad
local PAD_TOP = 230
local function layout()
  local keys = {}
  local top = PAD_TOP
  if mode == 'sci' then
    local defs = sci_page == 2 and SCI2 or sci_page == 3 and SCI3 or sci_keys()
    local kw, kh = (W - 24 - 4 * 6) // 5, 56
    for i, def in ipairs(defs) do
      local r, c = (i - 1) // 5, (i - 1) % 5
      keys[#keys + 1] = { x = 12 + c * (kw + 6), y = top + r * (kh + 6), w = kw, h = kh, k = def, small = true }
    end
    top = top + 4 * (kh + 6) + 6
  end
  local rows = 5
  local kh = (H - 10 - top - (rows - 1) * 8) // rows
  local kw = (W - 24 - 3 * 8) // 4
  for i, def in ipairs(BASIC) do
    local r, c = (i - 1) // 4, (i - 1) % 4
    keys[#keys + 1] = { x = 12 + c * (kw + 8), y = top + r * (kh + 8), w = kw, h = kh, k = def }
  end
  return keys
end

-- top right: the Mode button, named after the mode (Done while a mode asks for a value, with
-- Cancel left of it)
local MODE_BTN = { x = W - 112, y = 8, w = 100, h = 44 }
local CANCEL_BTN = { x = W - 220, y = 8, w = 100, h = 44 }

------------------------------------------------------------------ drawing

local function rtext(gg, s, y, fname)
  local f = kit.font(fname)
  while #s > 1 and kit.width(f, s) > W - 32 do s = kit.drop_last(s) end
  gg:text(W - 16 - kit.width(f, s), y, s, { font = f })
end

-- Display: on paper: modes/paper.lua, loaded the first time an expression is shown after =
local PAPER_TOP, PAPER_BOTTOM = 80, 148      -- the expression's area above the result line
local paper_mod, paper_failed = nil, false
local function paper()
  if not paper_mod and not paper_failed then
    local ok, m = pcall(function() return _G.require('modes.paper')(api()) end)
    if ok then paper_mod = m else paper_failed = true; ERR = tostring(m) end
  end
  return paper_mod
end

-- after =, with the setting on: the expression laid out as on paper, if it fits its area
local function draw_paper(gg)
  if not (display_paper and fresh and result and not editing) then return false end
  local P = paper()
  local box = P and P.fit(tokens, W - 32, PAPER_BOTTOM - PAPER_TOP, { 'medium', 'small' })
  if not box then return false end
  P.draw(gg, box, W - 16 - box.w, PAPER_BOTTOM - box.h)
  return true
end

local function draw_calc(gg)
  if editing then
    gg:text(16, 18, kit.short(editing.opts.title or 'Value', 16), { font = kit.font('medium') })
    kit.button(gg, CANCEL_BTN.x, CANCEL_BTN.y, CANCEL_BTN.w, CANCEL_BTN.h, 'Cancel', { font = 'medium' })
    kit.button(gg, MODE_BTN.x, MODE_BTN.y, MODE_BTN.w, MODE_BTN.h, 'Done', { font = 'medium', line_width = 3 })
  else
    -- the last two results, tap one to use it
    for k = 1, 2 do
      local h = history[#history - 2 + k]
      if h then
        local f, s = kit.font('small'), kit.short(h[1] .. ' = ' .. h[2], 34)
        while #s > 1 and kit.width(f, s) > MODE_BTN.x - 28 do s = kit.drop_last(s) end
        gg:text(16, 8 + (k - 1) * 26, s, { font = f })
      end
    end
    kit.button(gg, MODE_BTN.x, MODE_BTN.y, MODE_BTN.w, MODE_BTN.h, mode == 'basic' and 'Basic' or 'Sci', { font = 'medium' })
  end
  if mode == 'sci' then gg:text(W - 112, 60, deg and 'degrees' or 'radians', { font = kit.font('small') }) end
  -- the expression (wrapped from the right) and the result
  if not draw_paper(gg) then
    local expr = text_of(tokens)
    local lines_ = kit.wrap(expr, 'medium', W - 32)
    local y = 88
    for k = math.max(1, #lines_ - 1), #lines_ do rtext(gg, lines_[k], y, 'medium'); y = y + 28 end
  end
  if err then rtext(gg, 'Error: ' .. err, 160, 'small')
  elseif frac then rtext(gg, '= ' .. frac, 150, 'large')
  elseif result then rtext(gg, (approx and '~ ' or '= ') .. D.format(result, approx and FLOAT_DIGITS or 16), 150, 'large')
  elseif #tokens == 0 then rtext(gg, '0', 150, 'large') end
  gg:line(12, PAD_TOP - 14, W - 12, PAD_TOP - 14)
  for _k, key in ipairs(layout()) do
    local label = key.k[1]
    if key.k[2] == 'deg' then label = deg and 'Deg' or 'Rad' end
    kit.button(gg, key.x, key.y, key.w, key.h, label, { font = key.small and 'medium' or 'large',
                                                      line_width = (key.k[2] == 'eq' or (key.k[2] == 'page' and sci_page ~= 1)) and 3 or 2 })
  end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    if screen and not editing then screen.draw(gg) else draw_calc(gg) end
    if kit.modal() then kit.draw_modal(gg) end
    if ERR then gg:text(12, H - 24, kit.short('ERR ' .. ERR, 48), { font = kit.font('small') }) end
  end)
  if not ok then pcall(function() gg:text(8, H - 60, kit.short('draw ERR ' .. tostring(e), 46)) end) end
end

------------------------------------------------------------------ input

local function inside(b, x, y) return x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h end

local function tap(x, y, ev)
  if kit.modal() then kit.tap_modal(x, y); return end
  if screen and not editing then screen.tap(x, y, ev); return end      -- ev: a mode may read a drag
  if inside(MODE_BTN, x, y) then
    if editing then finish_edit() else modes_menu() end
    return
  end
  if editing and inside(CANCEL_BTN, x, y) then end_edit(); return end
  if y < 60 and x < MODE_BTN.x then
    if editing then return end
    -- a result from the list: its value goes into the expression
    local k = y < 34 and 1 or 2
    local h = history[#history - 2 + k]
    if h then use_result(h) end
    return
  end
  for _k, key in ipairs(layout()) do
    if inside(key, x, y) then key_action(key.k); return end
  end
end

-- before a tap or key reaches an open mode: a mode that works formulas out (Graph) takes its time
-- from the host here (nothing happens while no mode is open: Basic and Sci)
local function begin()
  local open = screen or (editing and editing.screen)
  if open and open.begin then open.begin() end
end

-- a long press on the two result lines opens History
local long_done = false
local function on_lines(x, y)
  return not kit.modal() and not screen and not editing and y < 60 and x < MODE_BTN.x
end

-- one frame per tap: the finger going down changes nothing on the screen, and a frame for it
-- (about 0.65 s on the panel) would hold back the frame of the tap itself
function on_input(c, ev)
  local handled, redraw = true, false
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      local x, y = ev.x or 0, ev.y or 0
      if ev.phase == 'down' then long_done = false
      elseif ev.phase == 'hold' then
        -- the host may repeat it while the finger stays down: once per press
        if not long_done and on_lines(x, y) then long_done = true; ERR = nil; open_mode('History'); redraw = true end
      elseif ev.phase == 'up' then
        if long_done then long_done = false                       -- History is open already
        elseif ev.gesture == 'long' and on_lines(x, y) then ERR = nil; open_mode('History'); redraw = true
        else ERR = nil; begin(); tap(x, y, ev); redraw = true end
      end
    elseif ev.type == 'key' and ev.phase == 'up' then
      if ev.key == 'back' then
        redraw = true
        if kit.modal() then kit.close()
        elseif editing then end_edit()
        elseif screen then
          begin()
          if not (screen.back and screen.back()) then close_mode() end
        else
          handled, redraw = false, false             -- the host asks whether to leave
        end
      elseif screen and not editing and not kit.modal() and screen.key then
        begin()
        redraw = screen.key(ev.key) and true or false
      end
    end
  end)
  if not ok then ERR = tostring(e); redraw = true end
  -- a mode works out what its next frame shows here, so that on_draw only draws
  if redraw and screen and not editing and screen.prepare then
    local ok2, e2 = pcall(screen.prepare)
    if not ok2 then ERR = tostring(e2) end
  end
  if redraw then kit.refresh() end
  return handled
end

function on_load(c)
  local ok, e = pcall(load)
  if not ok then ERR = tostring(e) end
  -- left in a mode last time: open it again (only then is its module loaded), told that this is
  -- the start (no extra time from the host here)
  if ok and e then open_mode(e, { restore = true }) end
end
function on_leave()
  local open = screen or (editing and editing.screen)
  if open and open.leave then pcall(open.leave) end
  pcall(save)
  pcall(save_history)
end

if rawget(_G, '__TEST') then
  __TEST.api = { D = D, evaluate = function(toks) approx = false; return evaluate(toks), approx end,
                 result = function() return result and D.format(result, approx and FLOAT_DIGITS or 16) end,
                 result22 = function() return result and D.format(result, 22) end,
                 err = function() return err end, expr = function() return text_of(tokens) end,
                 mode = function() return mode end, layout = layout, history = function() full_history(); return history end,
                 FLOAT_DIGITS = FLOAT_DIGITS, frac = function() return frac end,
                 var = function(L) return vars[L] and D.format(vars[L], 16) end,
                 screen = function() return screen_label end, editing = function() return editing ~= nil end,
                 loaded = function() local n = 0; for _k in pairs(loaded) do n = n + 1 end; return n end,
                 mod = function(n) return loaded[n] end, ans = function() return D.format(ans, 16) end,
                 paper = function() return display_paper end }
end
