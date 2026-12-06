-- Float functions of X for Graph, Table and Solve: the calculator's tokens compiled once into Lua
-- closures, so a curve of a few hundred points costs a few hundred calls, not a few hundred
-- parses. Same grammar and precedence as main.lua's evaluate, but in floats (the reader's are
-- 32-bit: about 7 digits, plenty for a picture and shown to 6 digits). A value that does not
-- exist (sqrt of a negative, a pole) comes out as nan or infinity; callers check.
-- Every value is a float (number literals, X and Y included): the reader's integers are 32-bit and
-- would wrap past 2^31 - 1 (13! or 1300³), its floats only lose digits.
-- require('modes.fexpr')(api) -> F;  F.compile(tokens) -> fn(x, y) | nil, error
-- F.deadline(ms, warn_ms, on_warn) sets a time (on api.now's or api.kit.now_ms's clock; nil: none)
-- past which every value is nan at once, so a long sum or integral cannot overrun the host's time
-- budget (on_warn() is called once when the clock passes warn_ms first); F.too_slow() says
-- whether the deadline passed since the last F.deadline.

return function(api)
  local F = {}
  local D = api.D
  local NAN = 0 / 0
  local CALC, calculus            -- the calculus functions (below the one-value ones)

  -- the deadline: the clock is read every 32 steps of work (calls, terms, integrand values)
  local now = api.now or (api.kit and api.kit.now_ms)
  local stop_at, slow, work = nil, false, 0
  local warn_at, on_warn = nil, nil
  local SLOW = {}
  local function tick()
    work = work + 1
    if work < 32 then return end
    work = 0
    if not stop_at then return end
    local t = now and now()
    if not t then return end
    if warn_at and t > warn_at then
      local w = on_warn
      warn_at, on_warn = nil, nil
      w()
    end
    if t > stop_at then slow = true; error(SLOW, 0) end
  end
  function F.deadline(t, w_at, w_fn) stop_at, slow, work, warn_at, on_warn = t, false, 0, w_fn and w_at, w_fn end
  function F.too_slow() return slow end

  local function fact(n)
    if n < 0 or n ~= math.floor(n) or n > 170 then return NAN end
    local r = 1.0
    for k = 2, n do r = r * k end
    return r
  end

  local function root(v, n)
    if n == 0 then return NAN end
    if v < 0 then
      if n == math.floor(n) and n % 2 == 1 then return -((-v) ^ (1 / n)) end
      return NAN
    end
    return v ^ (1 / n)
  end

  local function gcd(a, b)
    if a ~= math.floor(a) or b ~= math.floor(b) then return NAN end
    a, b = math.abs(a), math.abs(b)
    while b ~= 0 do a, b = b, a % b end
    return a
  end

  local function perm(n, r, choose)
    if n ~= math.floor(n) or r ~= math.floor(r) or n < 0 or r < 0 then return NAN end
    if r > n then return 0 end
    if choose and r > n - r then r = n - r end
    local out = 1.0
    for i = 0, r - 1 do
      out = out * (n - i)
      if choose then out = out / (i + 1) end
    end
    return out
  end

  -- one-argument functions; angles follow Deg / Rad at the time of the call
  local function trig_in(x) return api.deg() and x * math.pi / 180 or x end
  local function trig_out(x) return api.deg() and x * 180 / math.pi or x end
  local ONE = {
    sin = function(x) return math.sin(trig_in(x)) end,
    cos = function(x) return math.cos(trig_in(x)) end,
    tan = function(x) return math.tan(trig_in(x)) end,
    asin = function(x) if x < -1 or x > 1 then return NAN end return trig_out(math.asin(x)) end,
    acos = function(x) if x < -1 or x > 1 then return NAN end return trig_out(math.acos(x)) end,
    atan = function(x) return trig_out(math.atan(x)) end,
    ln = function(x) if x <= 0 then return NAN end return math.log(x) end,
    log = function(x) if x <= 0 then return NAN end return math.log(x, 10) end,
    sqrt = function(x) if x < 0 then return NAN end return math.sqrt(x) end,
    cbrt = function(x) return root(x, 3) end,
    abs = math.abs,
    int = function(x) return math.floor(x) + 0.0 end,
    exp = math.exp,
    tenpow = function(x) return 10 ^ x end,
  }

  -- Calculus: X is bound inside the first value; the other values are ordinary (in a graph they
  -- may use the outer X: integ(sin(X), 0, X) is the area function). Y passes through unchanged.
  local DIGITS = api.FLOAT_DIGITS or 15                 -- 6 on the reader's 32-bit floats
  local function finite(v) return v == v and v ~= math.huge and v ~= -math.huge end
  local MAX_TERMS = 100000
  -- whole numbers from a up to b, rounded inward (a float a hair off a whole number still counts),
  -- as floats: the count of terms is worked out without 32-bit integers
  local HAIR = DIGITS >= 15 and 1e-9 or 1e-6
  local function bounds(a, b)
    return math.ceil(a - HAIR * math.max(1, math.abs(a))) + 0.0, math.floor(b + HAIR * math.max(1, math.abs(b))) + 0.0
  end

  local function series(f, a, b, y, product)
    if not (finite(a) and finite(b)) then return NAN end
    local lo, hi = bounds(a, b)
    local n = hi - lo + 1
    if n > MAX_TERMS then return NAN end
    local acc = product and 1.0 or 0.0
    for i = 0, n - 1 do
      tick()
      local v = f(lo + i, y)
      if not finite(v) then return NAN end
      if product then acc = acc * v else acc = acc + v end
    end
    return acc
  end

  -- adaptive Simpson on 16 panels of uneven width, so that a period of the integrand cannot line
  -- up with the samples and make a wrong first split look settled (abs(sin(X)) over 0..4pi); a
  -- value that is not a number anywhere (a pole) makes the whole not a number; past the depth a
  -- panel keeps the estimate it has; past MAX_EVALS it gives up
  local MAX_EVALS, MAX_DEPTH, PANELS = 60000, 18, 16
  local CUTS = { [0] = 0.0, [PANELS] = 1.0 }
  for k = 1, PANELS - 1 do
    local j = (k * 0.6180339887) % 1 - 0.5                    -- -0.5 .. 0.5, never the same twice
    CUTS[k] = (k + 0.4 * j) / PANELS
  end
  local function integrate(f, a, b, y)
    if not (finite(a) and finite(b)) then return NAN end
    if a == b then return 0.0 end
    local sign = 1.0
    if a > b then a, b, sign = b, a, -1.0 end
    local evals, bad_value = 0, false
    local function at(x)
      evals = evals + 1
      tick()
      local v = f(x, y)
      if not finite(v) then bad_value = true; return 0.0 end
      return v
    end
    local function simpson(fa, fm, fb, w) return (fa + 4 * fm + fb) * w / 6 end
    local tol0 = DIGITS >= 15 and 1e-10 or 1e-5
    local scale = 1
    local function step(lo, hi, fa, fm, fb, whole, tol, depth)
      local m = (lo + hi) / 2
      local lm, rm = (lo + m) / 2, (m + hi) / 2
      local flm, frm = at(lm), at(rm)
      local left, right = simpson(fa, flm, fm, m - lo), simpson(fm, frm, fb, hi - m)
      if bad_value or evals > MAX_EVALS then return 0.0 end
      if depth >= MAX_DEPTH then
        -- still unsettled this narrow: a jump (bounded values) is fine, a pole (1/X across 0:
        -- values that grow as fast as the piece narrows) does not converge
        local peak = math.max(math.abs(fa), math.abs(flm), math.abs(fm), math.abs(frm), math.abs(fb))
        if peak * (hi - lo) > 0.01 * scale then bad_value = true; return 0.0 end
      end
      if depth >= MAX_DEPTH or math.abs(left + right - whole) <= 15 * tol then
        return left + right + (left + right - whole) / 15
      end
      return step(lo, m, fa, flm, fm, left, tol / 2, depth + 1) + step(m, hi, fm, frm, fb, right, tol / 2, depth + 1)
    end
    local xs, fs, fms, whole = {}, {}, {}, 0.0
    for k = 0, PANELS do xs[k] = a + (b - a) * CUTS[k]; fs[k] = at(xs[k]) end
    for k = 1, PANELS do
      fms[k] = at((xs[k - 1] + xs[k]) / 2)
      whole = whole + simpson(fs[k - 1], fms[k], fs[k], xs[k] - xs[k - 1])
    end
    if bad_value then return NAN end
    scale = math.max(1, math.abs(whole))
    local tol = tol0 * scale
    local v = 0.0
    for k = 1, PANELS do
      local w = xs[k] - xs[k - 1]
      v = v + step(xs[k - 1], xs[k], fs[k - 1], fms[k], fs[k], simpson(fs[k - 1], fms[k], fs[k], w), tol * w / (b - a), 0)
    end
    if bad_value or evals > MAX_EVALS then return NAN end
    return sign * v
  end

  -- d/dx: central differences D(h), from a wide step (a fifth of |at|) narrowing by 1.6 (not 2: a
  -- period of the function could line up with halved steps and look settled), until three in a
  -- row agree and settle as a formula's error does (a polynomial at a large |at| settles at once,
  -- sin(X) at 100 only below about 0.1); then Ridders' table of Richardson extrapolations from
  -- there, whose entry with the closest neighbours wins, never counted better than the rounding of
  -- its values (8 float steps of f over the step). The step does not grow with |at| beyond that
  -- search, and the step divided by is the one the floats really take, (at + h) - at.
  local CON, EPSF = 1.6, DIGITS >= 15 and 2.3e-16 or 1.2e-7
  local function derivative(f, a, y)
    if not finite(a) then return NAN end
    local h = 0.2 * math.max(1, math.abs(a))
    local function row()
      local s = (a + h) - a
      h = h / CON
      if not (s > 0) then return nil end
      local p, q = f(a + s, y), f(a - s, y)
      if not (finite(p) and finite(q)) then return nil end
      return (p - q) / (2 * s), 8 * EPSF * (math.abs(p) + math.abs(q)) / (2 * s)
    end
    local D, N, start = {}, {}, nil
    local function settled(d, i) return d <= N[i] or d <= 1e-3 * math.abs(D[i]) end
    for _k = 1, 60 do
      local d, nz = row()
      if d then
        D[#D + 1], N[#N + 1] = d, nz
        local n = #D
        if n >= 3 then
          local d1, d2 = math.abs(D[n - 1] - D[n - 2]), math.abs(D[n] - D[n - 1])
          if settled(d1, n - 1) and settled(d2, n) and (d2 <= N[n] or d2 <= 0.6 * d1) then start = n - 2; break end
        end
      elseif #D > 0 then
        break                                    -- narrower steps leave the domain or the floats
      end
    end
    if #D == 0 then return NAN end
    start = start or math.max(1, #D - 2)
    local rows, noise = {}, {}
    for i = start, #D do rows[#rows + 1], noise[#noise + 1] = D[i], N[i] end
    while #rows < 12 do
      local d, nz = row()
      if not d then break end
      rows[#rows + 1], noise[#noise + 1] = d, nz
    end
    local prev, best, err = {}, rows[1], math.huge
    for i = 1, #rows do
      local col, fac = { rows[i] }, CON * CON
      for j = 2, i do
        col[j] = (col[j - 1] * fac - prev[j - 1]) / (fac - 1)
        fac = fac * CON * CON
        local e = math.max(math.abs(col[j] - col[j - 1]), math.abs(col[j] - prev[j - 1]), noise[i])
        if e <= err then err, best = e, col[j] end
      end
      prev = col
      if noise[i] > err then break end
    end
    return best
  end

  CALC = { sum = 3, prod = 3, integ = 3, deriv = 2 }
  local WORDS = { [2] = 'two', [3] = 'three' }
  calculus = function(name, args, bad)
    local n = CALC[name]
    if #args ~= n then bad(name .. ' takes ' .. WORDS[n] .. ' values, with commas') end
    local f, a, b = args[1], args[2], args[3]
    if name == 'sum' or name == 'prod' then
      local product = name == 'prod'
      return function(x, y) return series(f, a(x, y), b(x, y), y, product) end
    elseif name == 'integ' then
      return function(x, y) return integrate(f, a(x, y), b(x, y), y) end
    end
    return function(x, y) return derivative(f, a(x, y), y) end
  end

  function F.compile(toks)
    local pos = 1
    local function peek() return toks[pos] end
    local function take() pos = pos + 1; return toks[pos - 1] end
    local function bad(msg) error({ calc = msg }, 0) end
    local expr

    local function starts_primary(t)
      return t and (t.t == 'num' or t.t == 'const' or t.t == 'func' or t.t == 'lp' or t.t == 'var')
    end

    local function primary()
      local t = take()
      if not t then bad('incomplete') end
      if t.t == 'num' then
        local v = tonumber((t.s:gsub('E', 'e')))
        if not v then bad('bad number ' .. t.s) end
        v = v + 0.0                                    -- a float: 1300 * 1300 * 1300 must not wrap
        return function() return v end
      elseif t.t == 'const' then
        if t.s == 'x' or t.s == 't' or t.s == 'u' then return function(x, y) return x end end   -- T, U: the first value too
        if t.s == 'y' or t.s == 'v' then return function(x, y) return y end end                 -- V: the second
        if t.s == 'rand' then return function() return math.random() end end
        local v = t.s == 'pi' and math.pi or t.s == 'e' and math.exp(1) or D.to_number(api.ans())
        return function() return v end
      elseif t.t == 'var' then
        local d = api.var(t.s)
        local v = d and D.to_number(d) or 0
        return function() return v end
      elseif t.t == 'lp' or t.t == 'func' then
        local args = { expr() }
        while peek() and peek().t == 'sep' do take(); args[#args + 1] = expr() end
        if peek() and peek().t == 'rp' then take() end
        if t.t == 'lp' then
          if #args > 1 then bad('a comma outside a function') end
          return args[1]
        end
        local a, b = args[1], args[2]
        if CALC[t.s] then return calculus(t.s, args, bad) end
        local two = (t.s == 'gcd' or t.s == 'lcm' or t.s == 'root')
        if two and not b then bad(t.s .. ' takes two values, with a comma') end
        if t.s == 'round' then
          if b then return function(x, y) local m = 10 ^ math.floor(b(x, y)); local v = a(x, y) * m
            return (v < 0 and -math.floor(-v + 0.5) or math.floor(v + 0.5)) / m end end
          return function(x, y) local v = a(x, y); return (v < 0 and -math.floor(-v + 0.5) or math.floor(v + 0.5)) + 0.0 end
        end
        if not two and b then bad(t.s .. ' takes one value') end
        if t.s == 'root' then return function(x, y) return root(a(x, y), b(x, y)) end end
        if t.s == 'gcd' then return function(x, y) return gcd(a(x, y), b(x, y)) end end
        if t.s == 'lcm' then return function(x, y)
          local p, q = a(x, y), b(x, y)
          local g = gcd(p, q)
          if g ~= g then return NAN end
          if g == 0 then return 0 end
          return math.abs(p // g * q)
        end end
        local f = ONE[t.s]
        if not f then bad('unknown ' .. t.s) end
        return function(x, y) return f(a(x, y)) end
      end
      bad('unexpected ' .. t.s)
    end

    local function postfix()
      local v = primary()
      while peek() and peek().t == 'post' do
        local p = take().s
        local inner = v
        if p == '!' then v = function(x, y) return fact(inner(x, y)) end
        elseif p == '%' then v = function(x, y) return inner(x, y) / 100 end
        elseif p == '²' then v = function(x, y) local a = inner(x, y); return a * a end
        elseif p == '³' then v = function(x, y) local a = inner(x, y); return a * a * a end
        elseif p == '^-1' then v = function(x, y) return 1 / inner(x, y) end
        end
      end
      return v
    end

    local function unary()
      local t = peek()
      if t and t.t == 'op' and (t.s == '-' or t.s == '+') then
        take()
        local v = unary()
        if t.s == '-' then return function(x, y) return -v(x, y) end end
        return v
      end
      local v = postfix()
      if peek() and peek().t == 'op' and peek().s == '^' then
        take()
        local base, ex = v, unary()
        v = function(x, y)
          local a, b = base(x, y), ex(x, y)
          if a < 0 and b ~= math.floor(b) then return NAN end
          return a ^ b
        end
      end
      return v
    end

    local function term()
      local v = unary()
      while true do
        local t = peek()
        local l = v
        if t and t.t == 'op' and (t.s == '×' or t.s == '÷' or t.s == 'mod' or t.s == 'nPr' or t.s == 'nCr') then
          take()
          local r = unary()
          if t.s == '×' then v = function(x, y) return l(x, y) * r(x, y) end
          elseif t.s == '÷' then v = function(x, y) return l(x, y) / r(x, y) end
          elseif t.s == 'mod' then v = function(x, y) local b = r(x, y); if b == 0 then return NAN end return l(x, y) % b end
          else
            local choose = t.s == 'nCr'
            v = function(x, y) return perm(l(x, y), r(x, y), choose) end
          end
        elseif starts_primary(t) then
          local r = unary()
          v = function(x, y) return l(x, y) * r(x, y) end          -- 2X, 3(X+1)
        else
          return v
        end
      end
    end

    expr = function()
      local v = term()
      while peek() and peek().t == 'op' and (peek().s == '+' or peek().s == '-') do
        local op = take().s
        local l, r = v, term()
        if op == '+' then v = function(x, y) return l(x, y) + r(x, y) end
        else v = function(x, y) return l(x, y) - r(x, y) end end
      end
      return v
    end

    if #toks == 0 then return nil, 'empty' end
    local ok, fn = pcall(function()
      local f = expr()
      if pos <= #toks then bad('unexpected ' .. toks[pos].s) end
      return f
    end)
    if not ok then return nil, type(fn) == 'table' and fn.calc or tostring(fn) end
    -- a call that raises (a Lua error deep inside, or the deadline) counts as undefined; X and Y
    -- come in as floats
    local function run(x, y) tick(); return fn(x, y) end
    return function(x, y)
      if slow then return NAN end
      local ok2, v = pcall(run, x and x + 0.0, y and y + 0.0)
      if ok2 and type(v) == 'number' then return v + 0.0 end
      return NAN
    end
  end

  function F.finite(y) return y == y and y ~= math.huge and y ~= -math.huge end

  return F
end
