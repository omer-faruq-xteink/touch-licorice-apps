-- Graph and Table for the Calculator (loaded only when one of them is opened from Modes).
--
-- Four types, one on screen at a time (the Type row on Y=), each with four slots of its own:
-- Function Y1-Y4 of X; Polar r1-r4 of T (the angle, Deg / Rad as set); Parametric X(T) and Y(T);
-- Implicit Left = Right in X and Y (the contour is in modes/implicit.lua, loaded only when an
-- implicit curve is drawn). Each slot is on or off, drawn as a line, a thick line or dashes so
-- they can be told apart in black and white. Window sets the ranges (and Tmin, Tmax, Tstep for
-- Polar and Parametric), Zoom offers Standard, Trig, In, Out, Square, Fit (and Stat for a plot
-- sent from Stats). Trace: < > move along the curve (a pixel of X, or a Tstep of T; << >> 15),
-- Next changes curve, a tap on the plot jumps to the nearest point. Calc: for a function, value,
-- zero, minimum, maximum, intersection, dy/dx and the integral, worked out from the formula
-- (bisection, golden section, Simpson); for Polar and Parametric, the point at T and dy/dx.
-- Table lists X and the Y's from Start by Step (T with r, or with X and Y).
--
-- A curve is worked out once per change in the input callback and drawn as a few polylines; a
-- step of the trace draws the same picture with the cursor moved. Everything a frame shows (the
-- trace point, the shading, the Table's values) is worked out in the input callback (M.prepare,
-- called by main.lua after each input); on_draw only draws.
--
-- Time: the host allows 1000 ms an input, 11 s from each extend (30 s at most), and 2000 ms at
-- start without more. fexpr stops at a deadline (8 s for a picture), so a heavy formula ends with
-- "Too slow" instead of overrunning; at start a picture gets 0.9 s, else it waits for a tap on the
-- plot. graphrun.txt is "1" while a long picture is worked out: left behind by a crash, it keeps
-- the next start from drawing it again.

return function(api)
  local kit, D, W = api.kit, api.D, api.W
  local U = require('modes.ui')(api)
  local F = require('modes.fexpr')(api)
  local finite = F.finite
  local M = {}

  local PX, PY, PW, PH = 12, 66, 456, 440
  local STYLES = { 'line', 'thick', 'dashes' }
  local TYPES = { 'Function', 'Polar', 'Parametric', 'Implicit', '3D' }
  local PREFIX = { Function = 'Y', Polar = 'r', Parametric = 'P', Implicit = 'C', ['3D'] = 'S' }
  local VAR = { Function = true, Polar = 't', Parametric = 't', Implicit = 'xy', ['3D'] = 'xy' }   -- api.edit's x
  local FILE_KEY = { Polar = { 'r' }, Parametric = { 'p', 'q' }, Implicit = { 'i', 'j' }, ['3D'] = { 'a', 'b', 'c' } }
  local TITLE = { Function = 'Graph', Polar = 'Graph: Polar', Parametric = 'Graph: Parametric', Implicit = 'Graph: Implicit',
                  ['3D'] = 'Graph: 3D' }
  local CURVE_DRAWS = 560       -- polylines a picture at most (the reader draws about 1024 commands)

  -- S[type][k] = { a = tokens, b = tokens (Y(T), Right, y(U, V)), c = tokens (z(U, V)), on, style,
  -- form ('z': z = f(X, Y), 'uv': x, y, z of U and V; 3D only) }
  local S = {}
  for _k, t in ipairs(TYPES) do
    S[t] = {}
    for k = 1, 4 do S[t][k] = { a = {}, b = {}, c = {}, on = true, style = k == 2 and 2 or (k == 3 and 3 or 1), form = 'z' } end
  end
  local Y = S.Function
  local gtype = 'Function'
  local trs = {}                -- trs[Polar / Parametric] = { tmin, tmax, tstep } once set; else by Deg / Rad
  local win = { xmin = -10, xmax = 10, xscl = 1, ymin = -10, ymax = 10, yscl = 1 }
  local tbl = { start = 0, step = 1, first = 0 }
  local ttbl = { start = 0, step = nil }          -- the Table of T (step nil: 15 degrees or pi/12)
  local fns, fns2, fns3, errs = {}, {}, {}, {}    -- compiled: fns[k] (fns2[k]: Y(T), y(U, V); fns3[k]: z(U, V))
  -- 3D: its own ranges (Z nil: Auto), the U, V ranges once set (else by Deg / Rad), the view
  local w3 = { xmin = -3, xmax = 3, ymin = -3, ymax = 3, zmin = nil, zmax = nil, n = 24 }
  local uv3 = nil
  local VIEW0 = { turn = 35, tilt = 25, zoom = 1 }
  local view3 = { turn = VIEW0.turn, tilt = VIEW0.tilt, zoom = VIEW0.zoom, box = true }
  local data3, box3, labels3 = nil, {}, {}        -- the sampled surfaces; the box's dashes and labels
  local curves = {}             -- per slot: list of flat point lists
  local trace = { x = 0, f = 1, t = 0 }           -- and ix, iy, line, vi on an implicit curve
  local info = nil              -- a Calc result: { text, ... }
  local shade = nil             -- { a, b, f } after Integral
  local stat = nil              -- { xs, ys, fit, label } from Stats
  local view, stack = 'graph', {}
  local loaded_state = false
  local dirty = false           -- a slot changed but not worked out yet (between two questions)
  local evals = 0               -- F evaluations of the last implicit picture
  local draws_left = 0

  local now = api.kit.now_ms
  local COMPUTE_MS, WORK_MS, START_MS = 8000, 8000, 900
  local RUN_FILE = 'graphrun.txt'
  local SLOW_MSG = { 'Too slow: stopped after 8 seconds.', 'Fewer terms or a narrower window' }
  local START_MSG = { 'Not drawn at start (it takes long):', 'tap the plot to draw it' }
  local CRASH_MSG = { 'Not drawn: it ran out of time last time.', 'Tap the plot to try again' }
  local cb_t0, restoring, held, running = nil, false, false, false
  local gen = 0                 -- bumped by compute: the values below belong to one picture
  local tval, shade_px, cells = nil, nil, nil     -- the trace point, the shading, the Table's values
  local view_dirty = false      -- the 3D view changed since graph.txt was written (saved on leaving)

  -- time for formula work: more from the host (not at start), and fexpr's deadline within it; with
  -- warn, the run marker is written once the work has taken 0.3 s
  local function allow(ms, warn)
    local t = now()
    if not t then F.deadline(nil); return end
    cb_t0 = cb_t0 or t
    local stop
    if restoring then stop = math.min(t + ms, cb_t0 + START_MS)
    else
      pcall(function() ctx.budget:extend() end)
      stop = math.min(t + ms, cb_t0 + 25000)
    end
    if warn then F.deadline(stop, t + 300, function() running = true; api.write(RUN_FILE, '1') end)
    else F.deadline(stop) end
  end
  local function time_msg(i) return i == SLOW_MSG or i == START_MSG or i == CRASH_MSG end

  local function is_t() return gtype == 'Polar' or gtype == 'Parametric' end

  ------------------------------------------------------------------ state

  local function num(s, d) local v = tonumber(s); if v and v == v then return v end return d end

  local function trange()
    local r = trs[gtype]
    if r then return r end
    if api.deg() then return { tmin = 0, tmax = 360, tstep = 1.5 } end
    return { tmin = 0, tmax = 2 * math.pi, tstep = 2 * math.pi / 240 }
  end

  local function slot_line(key, k, s)
    return key .. k .. '=' .. (s.on and '1' or '0') .. '|' .. s.style .. '|' .. U.pack_tokens(s.a)
  end

  local function save()
    local lines = {}
    for k = 1, 4 do lines[#lines + 1] = slot_line('y', k, Y[k]) end
    lines[#lines + 1] = string.format('win=%.9g,%.9g,%.9g,%.9g,%.9g,%.9g', win.xmin, win.xmax, win.xscl, win.ymin, win.ymax, win.yscl)
    lines[#lines + 1] = string.format('tbl=%.9g,%.9g', tbl.start, tbl.step)
    lines[#lines + 1] = 'type=' .. gtype
    for _i, t in ipairs({ 'Polar', 'Parametric', 'Implicit', '3D' }) do
      local keys = FILE_KEY[t]
      for k = 1, 4 do
        lines[#lines + 1] = slot_line(keys[1], k, S[t][k])
        if keys[2] then lines[#lines + 1] = keys[2] .. k .. '=' .. U.pack_tokens(S[t][k].b) end
        if keys[3] then lines[#lines + 1] = keys[3] .. k .. '=' .. U.pack_tokens(S[t][k].c) end
        if t == '3D' then lines[#lines + 1] = 'f' .. k .. '=' .. S[t][k].form end
      end
    end
    local function z(v) return v and string.format('%.9g', v) or 'a' end
    lines[#lines + 1] = string.format('win3=%.9g,%.9g,%.9g,%.9g,%s,%s,%d', w3.xmin, w3.xmax, w3.ymin, w3.ymax, z(w3.zmin), z(w3.zmax), w3.n)
    if uv3 then lines[#lines + 1] = string.format('uv3=%.9g,%.9g,%.9g,%.9g', uv3.umin, uv3.umax, uv3.vmin, uv3.vmax) end
    lines[#lines + 1] = string.format('view3=%.9g,%.9g,%.9g,%d', view3.turn, view3.tilt, view3.zoom, view3.box and 1 or 0)
    for t, key in pairs({ Polar = 'tpol', Parametric = 'tpar' }) do
      local r = trs[t]
      if r then lines[#lines + 1] = string.format('%s=%.9g,%.9g,%.9g', key, r.tmin, r.tmax, r.tstep) end
    end
    lines[#lines + 1] = string.format('ttbl=%.9g', ttbl.start) .. (ttbl.step and string.format(',%.9g', ttbl.step) or '')
    api.write('graph.txt', table.concat(lines, '\n'))
    view_dirty = false
  end

  local function load()
    local s = api.read('graph.txt') or ''
    local by_key = {}
    for t, keys in pairs(FILE_KEY) do
      by_key[keys[1]] = { t, 'a' }
      if keys[2] then by_key[keys[2]] = { t, 'b' } end
      if keys[3] then by_key[keys[3]] = { t, 'c' } end
    end
    by_key.y, by_key.f = { 'Function', 'a' }, { '3D', 'form' }
    for line in s:gmatch('[^\n]+') do
      local key, v = line:match('^(%w+)=(.*)$')
      local letter, digit = (key or ''):match('^(%a)(%d)$')
      local k = tonumber(digit)
      local which = letter and by_key[letter]
      if which and k and k >= 1 and k <= 4 then
        local slot = S[which[1]][k]
        if which[2] == 'b' or which[2] == 'c' then slot[which[2]] = U.unpack_tokens(v)
        elseif which[2] == 'form' then slot.form = v == 'uv' and 'uv' or 'z'
        else
          local on, style, toks = v:match('^(%d)|(%d)|(.*)$')
          if on then
            slot.on, slot.style, slot.a = on == '1', math.max(1, math.min(3, tonumber(style))), U.unpack_tokens(toks)
          end
        end
      elseif key == 'win' then
        local t = {}
        for p in v:gmatch('[^,]+') do t[#t + 1] = tonumber(p) end
        if #t == 6 and t[1] < t[2] and t[4] < t[5] then
          win = { xmin = t[1], xmax = t[2], xscl = t[3], ymin = t[4], ymax = t[5], yscl = t[6] }
        end
      elseif key == 'tbl' then
        local a, b = v:match('^([^,]+),([^,]+)$')
        tbl.start, tbl.step = num(a, 0), num(b, 1)
      elseif key == 'type' then
        for _i, t in ipairs(TYPES) do if t == v then gtype = t end end
      elseif key == 'tpol' or key == 'tpar' then
        local a, b, c = v:match('^([^,]+),([^,]+),([^,]+)$')
        a, b, c = tonumber(a), tonumber(b), tonumber(c)
        if a and b and c and a < b and c > 0 then
          trs[key == 'tpol' and 'Polar' or 'Parametric'] = { tmin = a, tmax = b, tstep = c }
        end
      elseif key == 'win3' then
        local t = {}
        for p in v:gmatch('[^,]+') do t[#t + 1] = p end
        local n = #t == 7 and { tonumber(t[1]), tonumber(t[2]), tonumber(t[3]), tonumber(t[4]), tonumber(t[7]) }
        if n and n[1] and n[2] and n[3] and n[4] and n[5] and n[1] < n[2] and n[3] < n[4] and n[5] >= 8 and n[5] <= 40 then
          w3.xmin, w3.xmax, w3.ymin, w3.ymax, w3.n = n[1], n[2], n[3], n[4], math.floor(n[5])
          local z0, z1 = tonumber(t[5]), tonumber(t[6])
          if z0 and z1 and z0 < z1 then w3.zmin, w3.zmax = z0, z1 else w3.zmin, w3.zmax = nil, nil end
        end
      elseif key == 'uv3' then
        local a, b, c, d = v:match('^([^,]+),([^,]+),([^,]+),([^,]+)$')
        a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
        if a and b and c and d and a < b and c < d then uv3 = { umin = a, umax = b, vmin = c, vmax = d } end
      elseif key == 'view3' then
        local a, b, c, d = v:match('^([^,]+),([^,]+),([^,]+),([^,]+)$')
        a, b, c = tonumber(a), tonumber(b), tonumber(c)
        if a and b and c and c > 0 then view3.turn, view3.tilt, view3.zoom, view3.box = a, b, c, d ~= '0' end
      elseif key == 'ttbl' then
        local a, b = v:match('^([^,]+),?([^,]*)$')
        ttbl.start = num(a, 0)
        local st = tonumber(b)
        ttbl.step = (st and st ~= 0) and st or nil
      end
    end
  end

  ------------------------------------------------------------------ the picture

  local function x_at(i) return win.xmin + i * (win.xmax - win.xmin) / (PW - 1) end
  local function col_of(x) return (x - win.xmin) / (win.xmax - win.xmin) * (PW - 1) end
  local function to_py(y) return PY + (win.ymax - y) / (win.ymax - win.ymin) * (PH - 1) end
  local function wx(px) return win.xmin + (px - PX) * (win.xmax - win.xmin) / (PW - 1) end
  local function wy(py) return win.ymax - (py - PY) * (win.ymax - win.ymin) / (PH - 1) end
  local function round(v) return math.floor(v + 0.5) end

  -- Left - Right as one expression (each side in brackets, its open brackets closed), so a point
  -- costs one call
  local function bracketed(toks, out)
    local depth = 0
    out[#out + 1] = { t = 'lp', s = '(' }
    for _k, t in ipairs(toks) do
      out[#out + 1] = t
      if t.t == 'lp' or t.t == 'func' then depth = depth + 1 elseif t.t == 'rp' then depth = depth - 1 end
    end
    for _i = 1, math.max(0, depth) + 1 do out[#out + 1] = { t = 'rp', s = ')' } end
    return out
  end

  local function compile()
    for k = 1, 4 do
      fns[k], fns2[k], fns3[k], errs[k] = nil, nil, nil, nil
      local s = S[gtype][k]
      if gtype == 'Function' or gtype == 'Polar' then
        if #s.a > 0 then fns[k], errs[k] = F.compile(s.a) end
      elseif gtype == 'Parametric' then
        if #s.a > 0 or #s.b > 0 then
          local fx, ex = F.compile(s.a)
          local fy, ey = F.compile(s.b)
          if #s.a == 0 then errs[k] = 'type X' .. k .. '(T) too'
          elseif #s.b == 0 then errs[k] = 'type Y' .. k .. '(T) too'
          elseif not fx then errs[k] = 'X: ' .. ex
          elseif not fy then errs[k] = 'Y: ' .. ey
          else fns[k], fns2[k] = fx, fy end
        end
      elseif gtype == '3D' then
        if s.form == 'z' then
          if #s.a > 0 then fns[k], errs[k] = F.compile(s.a) end
        elseif #s.a > 0 or #s.b > 0 or #s.c > 0 then
          local fx, ex = F.compile(s.a)
          local fy, ey = F.compile(s.b)
          local fz, ez = F.compile(s.c)
          if not fx then errs[k] = 'x: ' .. ex
          elseif not fy then errs[k] = 'y: ' .. ey
          elseif not fz then errs[k] = 'z: ' .. ez
          else fns[k], fns2[k], fns3[k] = fx, fy, fz end
        end
      elseif #s.a > 0 then
        local right = #s.b > 0 and s.b or { { t = 'num', s = '0' } }
        local lf, el = F.compile(s.a)
        local rf, er = F.compile(right)
        if not lf then errs[k] = 'Left: ' .. el
        elseif not rf then errs[k] = 'Right: ' .. er
        else
          local both = bracketed(s.a, {})
          both[#both + 1] = { t = 'op', s = '-' }
          fns[k], errs[k] = F.compile(bracketed(right, both))
        end
      end
    end
  end

  local function active(k) return S[gtype][k].on and fns[k] ~= nil end

  -- the curve of fn as polylines inside the plot: gaps where it does not exist, a break at a pole
  local function curve(fn)
    local top, bot = PY, PY + PH - 1
    local lines, cur = {}, nil
    local pa, ya = nil, nil
    local function add(x0, y0, x1, y1, fresh)
      if fresh or not cur or #cur >= 254 then
        cur = { round(x0), round(y0) }
        lines[#lines + 1] = cur
      end
      cur[#cur + 1] = round(x1)
      cur[#cur + 1] = round(y1)
    end
    local i = 0
    while true do
      local y = fn(x_at(i))
      local px = PX + i
      if finite(y) then
        local py = to_py(y)
        if pa and finite(ya) then
          local above = ya < top and py < top
          local below = ya > bot and py > bot
          local pole = (ya < top and py > bot) or (ya > bot and py < top)
          if above or below or pole then
            cur = nil
          else
            local x0, y0, x1, y1 = pa, ya, px, py
            local clipped = false
            if y0 < top then x0 = x0 + (x1 - x0) * (top - y0) / (y1 - y0); y0 = top; clipped = true
            elseif y0 > bot then x0 = x0 + (x1 - x0) * (bot - y0) / (y1 - y0); y0 = bot; clipped = true end
            local cut_end = false
            if y1 < top then x1 = x0 + (x1 - x0) * (top - y0) / (y1 - y0); y1 = top; cut_end = true
            elseif y1 > bot then x1 = x0 + (x1 - x0) * (bot - y0) / (y1 - y0); y1 = bot; cut_end = true end
            add(x0, y0, x1, y1, clipped)
            if cut_end then cur = nil end
          end
        end
        pa, ya = px, py
      else
        pa, ya, cur = nil, nil, nil
      end
      if i >= PW - 1 then break end
      i = math.min(i + 2, PW - 1)
    end
    return lines
  end

  -- Polar and Parametric: the point of slot k at T (and r for polar)
  local function tin(t) return api.deg() and t * math.pi / 180 or t end
  local function point(k, t)
    if gtype == 'Polar' then
      local r = fns[k](t)
      local a = tin(t)
      return r * math.cos(a), r * math.sin(a), r
    end
    return fns[k](t), fns2[k](t)
  end

  -- T from Tmin to Tmax in n steps of at most Tstep (at most 2000 of them)
  local function tsteps()
    local r = trange()
    local n = math.ceil((r.tmax - r.tmin) / r.tstep - 1e-6)
    return r.tmin, r.tmax, math.max(1, math.min(n, 2000))
  end

  -- a segment cut to the plot (Liang-Barsky): x0, y0, x1, y1, start cut, end cut | nil
  local function clip(x0, y0, x1, y1)
    local t0, t1 = 0, 1
    local dx, dy = x1 - x0, y1 - y0
    local function edge(p, q)
      if p == 0 then return q >= 0 end
      local r = q / p
      if p < 0 then
        if r > t1 then return false end
        if r > t0 then t0 = r end
      else
        if r < t0 then return false end
        if r < t1 then t1 = r end
      end
      return true
    end
    if edge(-dx, x0 - PX) and edge(dx, PX + PW - 1 - x0) and edge(-dy, y0 - PY) and edge(dy, PY + PH - 1 - y0) then
      return x0 + t0 * dx, y0 + t0 * dy, x0 + t1 * dx, y0 + t1 * dy, t0 > 0, t1 < 1
    end
    return nil
  end

  -- the curve of slot k sampled in T: gaps where it does not exist, a break at a jump larger than
  -- the plot (a pole of r, X or Y)
  local function tcurve(k)
    local lines, cur = {}, nil
    local t0, t1, n = tsteps()
    local pa, pb = nil, nil
    for i = 0, n do
      local x, y = point(k, t0 + (t1 - t0) * i / n)
      if finite(x) and finite(y) then
        local px, py = PX + col_of(x), to_py(y)
        if pa then
          if math.abs(px - pa) + math.abs(py - pb) > PW + PH then
            cur = nil
          else
            local x0, y0, x1, y1, cut0, cut1 = clip(pa, pb, px, py)
            if not x0 then
              cur = nil
            else
              if cut0 or not cur or #cur >= 254 then
                cur = { round(x0), round(y0) }
                lines[#lines + 1] = cur
              end
              cur[#cur + 1] = round(x1)
              cur[#cur + 1] = round(y1)
              if cut1 then cur = nil end
            end
          end
        end
        pa, pb = px, py
      else
        pa, pb, cur = nil, nil, nil
      end
    end
    return lines
  end

  local function first_active()
    if active(trace.f) then return end
    for k = 1, 4 do if active(k) then trace.f = k; return end end
  end

  local function uvrange()
    if uv3 then return uv3 end
    local r = api.deg() and 360 or 2 * math.pi
    return { umin = 0, umax = r, vmin = 0, vmax = r }
  end

  -- 3D: the scale and centre of the projection (the box's corners fit the plot at zoom 1)
  local function scale3() return view3.zoom * math.min(PW, PH) / 2 / 1.8, PX + PW / 2, PY + PH / 2 end
  local RECT = { PX, PY, PX + PW - 1, PY + PH - 1 }

  -- 3D: the sampled points turned and scaled again (a change of the view, not of the formulas)
  local function reproject()
    if gtype ~= '3D' then return end
    curves, box3, labels3 = {}, {}, {}
    if not data3 then return end
    local SURF = require('modes.surface')
    local s, cx, cy = scale3()
    curves = SURF.project(data3, view3, cx, cy, s, RECT, CURVE_DRAWS)    -- shared fairly
    box3, labels3 = SURF.box(view3, cx, cy, s, RECT)
  end

  local function sample()
    if gtype == '3D' then
      local list, any = {}, false
      for k = 1, 4 do
        if active(k) then
          any = true
          if S['3D'][k].form == 'uv' then list[k] = { form = 'uv', fx = fns[k], fy = fns2[k], fz = fns3[k] }
          else list[k] = { form = 'z', f = fns[k] } end
        end
      end
      data3, evals = nil, 0
      if any then
        local uv = uvrange()
        data3 = require('modes.surface').sample(list, { xmin = w3.xmin, xmax = w3.xmax, ymin = w3.ymin, ymax = w3.ymax,
          zmin = w3.zmin, zmax = w3.zmax, umin = uv.umin, umax = uv.umax, vmin = uv.vmin, vmax = uv.vmax, n = w3.n })
        evals = data3.evals
      end
      reproject()
    elseif gtype == 'Implicit' then
      local grid = { px = PX, py = PY, w = PW, h = PH, cell = 4, wx = wx, wy = wy }
      evals = 0
      for k = 1, 4 do
        if active(k) then
          local lines, n = require('modes.implicit').contour(fns[k], grid)
          curves[k] = lines
          evals = evals + n
        end
      end
    else
      for k = 1, 4 do
        if active(k) then curves[k] = (gtype == 'Function') and curve(fns[k]) or tcurve(k) end
      end
    end
  end

  -- the picture worked out again (a change of formula, window or type), within COMPUTE_MS
  local function compute()
    allow(COMPUTE_MS, true)
    held, dirty = false, false
    if time_msg(info) then info = nil end
    compile()
    curves = {}
    trace.line = nil
    sample()
    local slow = F.too_slow()
    if running then running = false; api.write(RUN_FILE, '') end
    if slow then
      curves, data3, box3, labels3 = {}, nil, {}, {}
      if restoring then held, info = true, START_MSG else info = SLOW_MSG end
    end
    gen = gen + 1
    if gtype ~= '3D' then first_active() end
  end

  local function draw_axes(gg)
    gg:rect(PX - 1, PY - 1, PW + 2, PH + 2)
    local top, bot = PY, PY + PH - 1
    local ay = to_py(0)
    local ax = PX + col_of(0)
    if ay >= top and ay <= bot then
      gg:line(PX, round(ay), PX + PW - 1, round(ay))
      local n = (win.xmax - win.xmin) / win.xscl
      if win.xscl > 0 and n <= 60 then
        local k = math.ceil(win.xmin / win.xscl)
        while k * win.xscl <= win.xmax do
          local tx = round(PX + col_of(k * win.xscl))
          gg:line(tx, round(ay) - 4, tx, round(ay) + 4)
          k = k + 1
        end
      end
    end
    if ax >= PX and ax <= PX + PW - 1 then
      gg:line(round(ax), top, round(ax), bot)
      local n = (win.ymax - win.ymin) / win.yscl
      if win.yscl > 0 and n <= 60 then
        local k = math.ceil(win.ymin / win.yscl)
        while k * win.yscl <= win.ymax do
          local ty = round(to_py(k * win.yscl))
          gg:line(round(ax) - 4, ty, round(ax) + 4, ty)
          k = k + 1
        end
      end
    end
  end

  local function polyline(gg, pts, width)
    if draws_left <= 0 then return end
    draws_left = draws_left - 1
    gg:polyline(pts, { line_width = width })
  end

  local function draw_curve(gg, lines, style)
    local width = style == 2 and 4 or 2
    if style == 3 then
      -- dashes: every other piece of about 6 pixels
      for _k, l in ipairs(lines) do
        local n = #l // 2
        local j = 1
        while j < n do
          local e = math.min(j + 2, n)
          if e > j then
            local pts = {}
            for p = j, e do pts[#pts + 1] = l[2 * p - 1]; pts[#pts + 1] = l[2 * p] end
            polyline(gg, pts, width)
          end
          j = j + 6
        end
      end
      return
    end
    for _k, l in ipairs(lines) do
      -- at most 128 points a call
      local n = #l // 2
      local s = 1
      while s < n do
        local e = math.min(s + 127, n)
        local pts = {}
        for p = s, e do pts[#pts + 1] = l[2 * p - 1]; pts[#pts + 1] = l[2 * p] end
        polyline(gg, pts, width)
        s = e
      end
    end
  end

  -- the shading under an integral: a line every 6 pixels (worked out by M.prepare)
  local function shade_lines()
    local fn = fns[shade.f]
    local out = {}
    local ay = math.max(PY, math.min(PY + PH - 1, to_py(0)))
    local c0, c1 = math.max(0, math.ceil(col_of(shade.a))), math.min(PW - 1, math.floor(col_of(shade.b)))
    local c = c0
    while c <= c1 do
      local y = fn(x_at(c))
      if finite(y) then
        local py = math.max(PY, math.min(PY + PH - 1, to_py(y)))
        out[#out + 1] = { PX + c, round(ay), round(py) }
      end
      c = c + 6
    end
    return out
  end

  local function draw_shade(gg)
    if gtype ~= 'Function' or not shade or not shade_px then return end
    for _k, l in ipairs(shade_px) do gg:line(l[1], l[2], l[1], l[3]) end
  end

  local function draw_stat(gg)
    if not stat then return end
    for k = 1, math.min(#stat.xs, 200) do
      local px, py = PX + col_of(stat.xs[k]), to_py(stat.ys[k])
      if px >= PX and px <= PX + PW - 4 and py >= PY and py <= PY + PH - 4 then
        gg:rect(round(px) - 2, round(py) - 2, 5, 5)
      end
    end
    if stat.curve then draw_curve(gg, stat.curve, 1) end
  end

  ------------------------------------------------------------------ Calc

  local function bisect(f, a, b)
    local fa = f(a)
    for _i = 1, 60 do
      local m = (a + b) / 2
      local fm = f(m)
      if fm == 0 then return m end
      if (fa < 0) == (fm < 0) then a, fa = m, fm else b = m end
    end
    return (a + b) / 2
  end

  -- the zero of f nearest x0 in the window: a sign change between samples, then bisection
  local function zero_near(f, x0)
    local best, bestd = nil, math.huge
    local n = PW - 1
    local prevx, prevy = nil, nil
    for i = 0, n do
      local x = x_at(i)
      local y = f(x)
      if finite(y) then
        if y == 0 and math.abs(x - x0) < bestd then best, bestd = x, math.abs(x - x0)
        elseif prevx and finite(prevy) and (prevy < 0) ~= (y < 0) and prevy ~= 0 then
          local r = bisect(f, prevx, x)
          local fr = f(r)
          -- a pole changes sign too: keep only points where f is near 0
          if finite(fr) and math.abs(fr) <= 1e-3 * (math.abs(prevy) + math.abs(y)) + 1e-9 and math.abs(r - x0) < bestd then
            best, bestd = r, math.abs(r - x0)
          end
        end
      end
      prevx, prevy = x, y
    end
    return best
  end

  -- the local minimum (sign 1) or maximum (sign -1) nearest x0: samples, then golden section
  local function extremum_near(f, x0, sign)
    local g = function(x) return sign * f(x) end
    local best, bestd = nil, math.huge
    local n = PW - 1
    local ys = {}
    for i = 0, n do ys[i] = g(x_at(i)) end
    for i = 1, n - 1 do
      local a, b, c = ys[i - 1], ys[i], ys[i + 1]
      if finite(a) and finite(b) and finite(c) and b <= a and b <= c and (b < a or b < c) then
        local lo, hi = x_at(i - 1), x_at(i + 1)
        local phi = (math.sqrt(5) - 1) / 2
        for _j = 1, 50 do
          local m1, m2 = hi - phi * (hi - lo), lo + phi * (hi - lo)
          if g(m1) < g(m2) then hi = m2 else lo = m1 end
        end
        local x = (lo + hi) / 2
        if math.abs(x - x0) < bestd then best, bestd = x, math.abs(x - x0) end
      end
    end
    return best
  end

  local function simpson(f, a, b)
    local n = 200
    local h = (b - a) / n
    local s = f(a) + f(b)
    for i = 1, n - 1 do s = s + (i % 2 == 1 and 4 or 2) * f(a + i * h) end
    return s * h / 3
  end

  local function next_active(k)
    for j = 1, 4 do
      local c = (k + j - 1) % 4 + 1
      if c ~= k and active(c) then return c end
    end
    return nil
  end

  local function name(k) return PREFIX[gtype] .. k end

  local function set_x(x)
    trace.x = x
    if x >= win.xmin and x <= win.xmax then return end
    -- outside the window: centre it there
    local half = (win.xmax - win.xmin) / 2
    win.xmin, win.xmax = x - half, x + half
    compute()
  end

  -- a result within a millionth of the window from 0 is 0 (bisection stops near, not at, 0)
  local function snap(x)
    if math.abs(x) < (win.xmax - win.xmin) * 1e-6 then return 0 end
    return x
  end

  local function calc(which)
    local f = fns[trace.f]
    if not f then info = { 'Type a function in Y= first' }; return end
    pcall(function() ctx.budget:extend() end)
    local nm = name(trace.f)
    if which == 1 then
      U.ask_value('X =', function(v)
        local x = D.to_number(v)
        set_x(x)
        info = { nm .. '(' .. U.fmt(x) .. ') = ' .. U.fmt(f(x)) }
      end)
    elseif which == 2 then
      local r = zero_near(f, trace.x)
      r = r and snap(r)
      if r then set_x(r); info = { 'Zero of ' .. nm .. ': X = ' .. U.fmt(r) }
      else info = { 'No zero of ' .. nm .. ' in the window' } end
    elseif which == 3 or which == 4 then
      local r = extremum_near(f, trace.x, which == 3 and 1 or -1)
      local word = which == 3 and 'Minimum' or 'Maximum'
      r = r and snap(r)
      if r then set_x(r); info = { word .. ' of ' .. nm, 'X = ' .. U.fmt(r) .. '   Y = ' .. U.fmt(f(r)) }
      else info = { 'No ' .. word:lower() .. ' of ' .. nm .. ' in the window' } end
    elseif which == 5 then
      local other = next_active(trace.f)
      if not other then info = { 'Intersect needs two functions on' }; return end
      local g = fns[other]
      local r = zero_near(function(x) return f(x) - g(x) end, trace.x)
      r = r and snap(r)
      if r then set_x(r); info = { nm .. ' meets ' .. name(other), 'X = ' .. U.fmt(r) .. '   Y = ' .. U.fmt(f(r)) }
      else info = { nm .. ' and ' .. name(other) .. ' do not meet in the window' } end
    elseif which == 6 then
      local x = trace.x
      local h = 1e-3 * math.max(1, math.abs(x))
      local d = (f(x + h) - f(x - h)) / (2 * h)
      info = { 'dy/dx of ' .. nm .. ' at X = ' .. U.fmt(x), '~ ' .. U.fmt(d, 5) }
    elseif which == 7 then
      U.ask_value('Integral from', function(a)
        U.ask_value('Integral to', function(b)
          local x0, x1 = D.to_number(a), D.to_number(b)
          local v = simpson(f, x0, x1)
          shade = { a = math.min(x0, x1), b = math.max(x0, x1), f = trace.f }
          info = { 'Integral of ' .. nm .. ' from ' .. U.fmt(x0) .. ' to ' .. U.fmt(x1), '~ ' .. U.fmt(v) }
        end)
      end)
    end
  end

  -- Polar and Parametric: the point at T, and dy/dx = (dy/dT) / (dx/dT)
  local function tcalc(which)
    local k = trace.f
    if not active(k) then info = { 'Type a curve in Y= first' }; return end
    if which == 1 then
      U.ask_value('T =', function(v) trace.t = D.to_number(v); info = nil end)
      return
    end
    local t = trace.t
    local h = (api.FLOAT_DIGITS >= 15 and 1e-4 or 1e-2) * math.max(1, math.abs(t))
    local xa, ya = point(k, t - h)
    local xb, yb = point(k, t + h)
    local d = (yb - ya) / (xb - xa)
    info = { 'dy/dx of ' .. name(k) .. ' at T = ' .. U.fmt(t), finite(d) and ('~ ' .. U.fmt(d, 5)) or 'undefined (a vertical tangent?)' }
  end

  ------------------------------------------------------------------ Trace

  -- the trace point in the window: x, y | nil
  local function trace_xy()
    if gtype == 'Function' then
      local f = fns[trace.f]
      return trace.x, f and active(trace.f) and f(trace.x) or nil
    elseif gtype == 'Implicit' then
      return trace.ix, trace.iy
    end
    if not active(trace.f) then return nil end
    return point(trace.f, trace.t)
  end

  local function refine(k, x, y)
    local IM = require('modes.implicit')
    return IM.refine(fns[k], x, y, (win.xmax - win.xmin) / (PW - 1), (win.ymax - win.ymin) / (PH - 1))
  end

  local function implicit_at(k, line, vi)
    local l = curves[k][line]
    trace.f, trace.line, trace.vi = k, line, vi
    trace.ix, trace.iy = refine(k, wx(l[2 * vi - 1]), wy(l[2 * vi]))
  end

  -- the curve point nearest pixel (x, y) within 40 pixels: implicit (on the segments) or in T
  local function tap_curve(x, y)
    local best, bd = nil, 40 * 40
    if gtype == 'Implicit' then
      for k = 1, 4 do
        for li, l in ipairs(active(k) and curves[k] or {}) do
          for p = 1, #l // 2 - 1 do
            local x0, y0, x1, y1 = l[2 * p - 1], l[2 * p], l[2 * p + 1], l[2 * p + 2]
            local dx, dy = x1 - x0, y1 - y0
            local len = dx * dx + dy * dy
            local s = len > 0 and math.max(0, math.min(1, ((x - x0) * dx + (y - y0) * dy) / len)) or 0
            local qx, qy = x0 + s * dx, y0 + s * dy
            local d = (qx - x) ^ 2 + (qy - y) ^ 2
            if d < bd then bd, best = d, { k, li, s < 0.5 and p or p + 1, qx, qy } end
          end
        end
      end
      if best then
        trace.f, trace.line, trace.vi = best[1], best[2], best[3]
        trace.ix, trace.iy = refine(best[1], wx(best[4]), wy(best[5]))
      end
      return
    end
    local t0, t1, n = tsteps()
    for k = 1, 4 do
      if active(k) then
        for i = 0, n do
          local t = t0 + (t1 - t0) * i / n
          local px, py = point(k, t)
          if finite(px) and finite(py) then
            local d = (PX + col_of(px) - x) ^ 2 + (to_py(py) - y) ^ 2
            if d < bd then bd, best = d, { k, t } end
          end
        end
      end
    end
    if best then trace.f, trace.t = best[1], best[2] end
  end

  -- < > << >>: a pixel of X, a Tstep of T, or a point of the implicit curve
  local function step_trace(step)
    info = nil
    if gtype == 'Function' then
      local c = round(col_of(trace.x)) + step
      trace.x = x_at(math.max(0, math.min(PW - 1, c)))
    elseif is_t() then
      local r = trange()
      trace.t = math.max(r.tmin, math.min(r.tmax, trace.t + step * r.tstep))
    else
      if not trace.line and trace.ix then tap_curve(PX + col_of(trace.ix), to_py(trace.iy)) end
      local l = trace.line and curves[trace.f] and curves[trace.f][trace.line]
      if not l then
        -- not on a curve yet: the first point of the first curve
        for k = 1, 4 do if active(k) and curves[k] and curves[k][1] then implicit_at(k, 1, 1); return end end
        return
      end
      local n = #l // 2
      local closed = n > 2 and l[1] == l[2 * n - 1] and l[2] == l[2 * n]
      local vi = trace.vi + step
      if closed then vi = (vi - 1) % (n - 1) + 1 else vi = math.max(1, math.min(n, vi)) end
      implicit_at(trace.f, trace.line, vi)
    end
  end

  local function next_curve()
    info = nil
    local k = next_active(trace.f)
    if not k then return end
    trace.f = k
    if gtype == 'Implicit' then
      local l = curves[k] and curves[k][1]
      if l then implicit_at(k, 1, (#l // 2 + 1) // 2) else trace.ix, trace.iy, trace.line = nil, nil, nil end
    end
  end

  ------------------------------------------------------------------ Zoom

  local function zoom(which)
    local tx, ty = trace_xy()
    local inside
    if gtype == 'Function' then inside = trace.x >= win.xmin and trace.x <= win.xmax; tx = trace.x
    else inside = tx and ty and finite(tx) and finite(ty) and tx >= win.xmin and tx <= win.xmax end
    local cx = inside and tx or (win.xmin + win.xmax) / 2
    local cy = (gtype ~= 'Function' and inside and ty >= win.ymin and ty <= win.ymax) and ty or (win.ymin + win.ymax) / 2
    if which == 'Standard' then win = { xmin = -10, xmax = 10, xscl = 1, ymin = -10, ymax = 10, yscl = 1 }
    elseif which == 'Trig' then
      local r = api.deg() and 360 or 2 * math.pi
      win = { xmin = -r, xmax = r, xscl = api.deg() and 90 or math.pi / 2, ymin = -4, ymax = 4, yscl = 1 }
    elseif which == 'In' or which == 'Out' then
      local s = which == 'In' and 0.5 or 2
      local hx, hy = (win.xmax - win.xmin) / 2 * s, (win.ymax - win.ymin) / 2 * s
      win.xmin, win.xmax, win.ymin, win.ymax = cx - hx, cx + hx, cy - hy, cy + hy
    elseif which == 'Square' then
      -- the plot is PW x PH: the same units per pixel both ways
      local ux, uy = (win.xmax - win.xmin) / PW, (win.ymax - win.ymin) / PH
      local u = math.max(ux, uy)
      local mx, my = (win.xmin + win.xmax) / 2, (win.ymin + win.ymax) / 2
      win.xmin, win.xmax = mx - u * PW / 2, mx + u * PW / 2
      win.ymin, win.ymax = my - u * PH / 2, my + u * PH / 2
    elseif which == 'Fit' and gtype == 'Function' then
      local lo, hi = math.huge, -math.huge
      for k = 1, 4 do
        if active(k) then
          for i = 0, PW - 1, 3 do
            local y = fns[k](x_at(i))
            if finite(y) then lo, hi = math.min(lo, y), math.max(hi, y) end
          end
        end
      end
      if lo < hi then
        local pad = (hi - lo) * 0.05
        win.ymin, win.ymax = lo - pad, hi + pad
      elseif lo == hi then win.ymin, win.ymax = lo - 1, hi + 1 end
    elseif which == 'Fit' then
      -- Polar and Parametric: both ranges around the points of T
      local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
      local t0, t1, n = tsteps()
      for k = 1, 4 do
        if active(k) then
          for i = 0, n do
            local x, y = point(k, t0 + (t1 - t0) * i / n)
            if finite(x) and finite(y) then
              x0, x1, y0, y1 = math.min(x0, x), math.max(x1, x), math.min(y0, y), math.max(y1, y)
            end
          end
        end
      end
      if x0 <= x1 then
        if x0 == x1 then x0, x1 = x0 - 1, x1 + 1 end
        if y0 == y1 then y0, y1 = y0 - 1, y1 + 1 end
        local px, py = (x1 - x0) * 0.05, (y1 - y0) * 0.05
        win.xmin, win.xmax, win.ymin, win.ymax = x0 - px, x1 + px, y0 - py, y1 + py
      end
    elseif which == 'Stat' and stat then
      local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
      for k = 1, #stat.xs do
        x0, x1 = math.min(x0, stat.xs[k]), math.max(x1, stat.xs[k])
        y0, y1 = math.min(y0, stat.ys[k]), math.max(y1, stat.ys[k])
      end
      if x0 == x1 then x0, x1 = x0 - 1, x1 + 1 end
      if y0 == y1 then y0, y1 = y0 - 1, y1 + 1 end
      local px, py = (x1 - x0) * 0.1, (y1 - y0) * 0.1
      win.xmin, win.xmax, win.ymin, win.ymax = x0 - px, x1 + px, y0 - py, y1 + py
    end
    -- tick marks: about 10 a way
    local function scl(span)
      local raw = span / 10
      local p = 10 ^ math.floor(math.log(raw, 10))
      for _k, m in ipairs({ 1, 2, 5, 10 }) do if raw <= m * p then return m * p end end
      return 10 * p
    end
    if which ~= 'Standard' and which ~= 'Trig' then
      win.xscl, win.yscl = scl(win.xmax - win.xmin), scl(win.ymax - win.ymin)
    end
    save()
    compute()
    if stat and stat.fit then stat.curve = curve(stat.fit) end
  end

  ------------------------------------------------------------------ screens

  local function go(v) stack[#stack + 1] = view; view = v end

  local ROWS12 = { U.row(566, { 'Y=', 'Window', 'Zoom', 'Calc' }), U.row(626, { '<<', '<', '>', '>>' }) }
  local GRAPH_ROWS = { ROWS12[1], ROWS12[2], U.row(686, { 'Next Y', 'Table', 'Clear' }) }
  local CURVE_ROWS = { ROWS12[1], ROWS12[2], U.row(686, { 'Next', 'Table', 'Clear' }) }
  local VIEW_ROWS = { U.row(566, { 'Y=', 'Window', 'Calc', 'Table' }), U.row(626, { '-', '+', 'Box', 'Reset' }),
                      U.row(686, { '<', '>', 'Up', 'Down' }) }
  local function graph_rows()
    if gtype == '3D' then return VIEW_ROWS end
    return gtype == 'Function' and GRAPH_ROWS or CURVE_ROWS
  end

  local function info_lines(gg, lines)
    for j, s in ipairs(lines) do
      local f, t = kit.font('small'), s
      while #t > 1 and kit.width(f, t) > W - 32 do t = kit.drop_last(t) end
      U.text(gg, 16, 512 + (j - 1) * 24, t)
    end
  end

  -- 3D: the box, the wireframes, the view
  local function draw_3d(gg)
    U.header(gg, TITLE['3D'], nil)
    if view3.box then
      for _k, d in ipairs(box3) do gg:line(d[1], d[2], d[3], d[4]) end
      for _k, l in ipairs(labels3) do U.text(gg, l[2], l[3], l[1]) end
    end
    draws_left = CURVE_DRAWS
    for k = 1, 4 do if curves[k] then draw_curve(gg, curves[k], S['3D'][k].style == 2 and 2 or 1) end end
    local lines
    if info then lines = info
    elseif not data3 then lines = { 'Y= : type a surface (Type: 3D)' }
    else
      local b = data3.box
      lines = { 'Drag to turn.  Turn ' .. U.fmt(view3.turn) .. ', tilt ' .. U.fmt(view3.tilt),
                'Z from ' .. U.fmt(b.z0, 4) .. ' to ' .. U.fmt(b.z1, 4) .. (w3.zmin and '' or '  (Auto)') }
    end
    info_lines(gg, lines)
    for _k, r in ipairs(VIEW_ROWS) do U.draw_buttons(gg, r) end
  end

  local function turn3(dt, dp)
    info = nil
    view3.turn = (view3.turn + dt + 180) % 360 - 180
    view3.tilt = math.max(-90, math.min(90, view3.tilt + dp))
    view_dirty = true                            -- written on leaving, not on every turn
    reproject()
  end

  local function tap_3d(x, y)
    local b
    for _k, r in ipairs(VIEW_ROWS) do b = b or U.hit(r, x, y) end
    if not b then return end
    local l = b.label
    if l == 'Y=' then go('y')
    elseif l == 'Window' then go('window')
    elseif l == 'Table' then go('table')
    elseif l == 'Calc' then info = { '3D has no Trace, Calc or Table: drag the plot to turn it' }
    elseif l == '<' or l == '>' then turn3(l == '<' and -15 or 15, 0)
    elseif l == 'Up' or l == 'Down' then turn3(0, l == 'Up' and 15 or -15)
    else
      info = nil
      if l == '+' then view3.zoom = math.min(4, view3.zoom * 1.25)
      elseif l == '-' then view3.zoom = math.max(0.25, view3.zoom / 1.25)
      elseif l == 'Box' then view3.box = not view3.box
      else view3.turn, view3.tilt, view3.zoom = VIEW0.turn, VIEW0.tilt, VIEW0.zoom end
      view_dirty = true
      reproject()
    end
  end

  local function cursor(gg, x, y)
    if not (x and y and finite(x) and finite(y)) then return end
    local px, py = PX + col_of(x), to_py(y)
    if px >= PX and px < PX + PW and py >= PY and py < PY + PH then
      gg:circle(round(px), round(py), 7, { line_width = 2 })
    end
  end

  local function draw_graph(gg)
    if gtype == '3D' then draw_3d(gg); return end
    U.header(gg, TITLE[gtype], nil)
    draw_axes(gg)
    draw_shade(gg)
    draws_left = CURVE_DRAWS
    for k = 1, 4 do if curves[k] then draw_curve(gg, curves[k], S[gtype][k].style) end end
    draw_stat(gg)
    local lines = {}
    local k = trace.f
    if not active(k) then
      lines[1] = gtype == 'Function' and 'Y= : type a function of X' or 'Y= : type a curve (Type: ' .. gtype .. ')'
    elseif gtype == 'Function' then
      local y = tval and tval.y
      cursor(gg, trace.x, y)
      lines[1] = name(k) .. '   X = ' .. U.fmt(trace.x) .. '   Y = ' .. U.fmt(y)
    elseif gtype == 'Implicit' then
      if trace.ix then
        cursor(gg, trace.ix, trace.iy)
        lines[1] = name(k) .. ':  X = ' .. U.fmt(trace.ix)
        lines[2] = 'Y = ' .. U.fmt(trace.iy)
      else
        lines[1] = 'Tap a curve for the coordinates of its point'
      end
    else
      local x, y, r
      if tval then x, y, r = tval.x, tval.y, tval.r end
      cursor(gg, x, y)
      lines[1] = name(k) .. '   T = ' .. U.fmt(trace.t) .. (r and ('   r = ' .. U.fmt(r)) or '')
      lines[2] = 'X = ' .. U.fmt(x) .. '   Y = ' .. U.fmt(y)
    end
    if info then lines[1] = info[1]; lines[2] = info[2] end
    info_lines(gg, lines)
    for _k, r in ipairs(graph_rows()) do U.draw_buttons(gg, r) end
  end

  local function tap_graph(x, y)
    local on_plot = x >= PX and x < PX + PW and y >= PY and y < PY + PH
    if held and on_plot then compute(); return end           -- a picture that waited: now
    if gtype == '3D' then tap_3d(x, y); return end
    if on_plot then
      info = nil
      if gtype ~= 'Function' then tap_curve(x, y); return end
      trace.x = x_at(x - PX)
      -- the function drawn nearest to the tap
      local best, bd = nil, 40
      for k = 1, 4 do
        if active(k) then
          local v = fns[k](trace.x)
          if finite(v) and math.abs(to_py(v) - y) < bd then best, bd = k, math.abs(to_py(v) - y) end
        end
      end
      if best then trace.f = best end
      return
    end
    local b
    for _k, r in ipairs(graph_rows()) do b = b or U.hit(r, x, y) end
    if not b then return end
    local l = b.label
    if l == 'Y=' then go('y')
    elseif l == 'Window' then go('window')
    elseif l == 'Table' then go('table')
    elseif l == 'Zoom' then
      local opts = { 'Standard', 'Trig', 'In', 'Out', 'Square' }
      if gtype ~= 'Implicit' then opts[#opts + 1] = 'Fit' end
      if stat then opts[#opts + 1] = 'Stat' end
      U.pick('Zoom', opts, function(k) info = nil; zoom(opts[k]) end)
    elseif l == 'Calc' then
      if gtype == 'Function' then
        U.pick('Calc ' .. name(trace.f), { 'Value', 'Zero', 'Minimum', 'Maximum', 'Intersect', 'dy/dx', 'Integral' },
               function(k) shade = nil; calc(k) end)
      elseif gtype == 'Implicit' then
        info = { 'Implicit curves have no Calc: tap a curve for a point' }
      else
        U.pick('Calc ' .. name(trace.f), { 'Value', 'dy/dx' }, function(k) tcalc(k) end)
      end
    elseif l == 'Clear' then info, shade, stat = nil, nil, nil
    elseif l == 'Next Y' then trace.f = next_active(trace.f) or trace.f; info = nil
    elseif l == 'Next' then next_curve()
    else
      step_trace((l == '<<' and -15) or (l == '<' and -1) or (l == '>' and 1) or 15)
    end
  end

  -- Y=
  local NFIELDS = { Parametric = 2, Implicit = 2 }
  local FIELD = { 'a', 'b', 'c' }
  -- the expressions of slot k: 1, 2 (X and Y of T; Left and Right) or 3 (x, y, z of U and V)
  local function nfields(k)
    if gtype == '3D' then return S['3D'][k].form == 'uv' and 3 or 1 end
    return NFIELDS[gtype] or 1
  end
  local function y_block(k) return 70 + (k - 1) * 112 end
  local FORM_LABEL = { z = 'z(X,Y)', uv = 'xyz(U,V)' }
  local function y_buttons(k)
    local s = S[gtype][k]
    if gtype == '3D' then return U.row(y_block(k) + 66, { 'Edit', s.on and 'On' or 'Off', FORM_LABEL[s.form], 'Clear' }, 42) end
    -- two lines above (Parametric X and Y, Implicit Left and Right): the buttons a little lower, so
    -- the second line (about 28 px high on the reader) stays clear of them
    if gtype == 'Parametric' or gtype == 'Implicit' then
      return U.row(y_block(k) + 54, { 'Edit', s.on and 'On' or 'Off', STYLES[s.style], 'Clear' }, 44)
    end
    return U.row(y_block(k) + 48, { 'Edit', s.on and 'On' or 'Off', STYLES[s.style], 'Clear' }, 46)
  end
  local TYPE_ROW = U.row(530, { TYPES[1], TYPES[2], TYPES[3] }, 48)          -- the Type: a row of three, one of two
  for _k, b in ipairs(U.row(584, { TYPES[4], TYPES[5] }, 48)) do TYPE_ROW[#TYPE_ROW + 1] = b end
  local Y_NOTE = {
    Function = 'X takes Ans\'s place on the keypad while you type.',
    Polar = 'r of the angle T (Deg or Rad as set): T takes Ans\'s place on the keypad.',
    Parametric = 'X and Y of T: T takes Ans\'s place on the keypad.',
    Implicit = 'Left = Right in X and Y: X takes Ans\'s place on the keypad, Y takes n!\'s.',
    ['3D'] = 'z of X and Y, or x, y, z of U and V (the button beside On): Y or V takes n!\'s place.',
  }

  local function slot_texts(k)
    local s = S[gtype][k]
    local function t(toks) return #toks > 0 and api.text_of(toks) or '' end
    if gtype == 'Parametric' then return { 'X' .. k .. ' = ' .. t(s.a), 'Y' .. k .. ' = ' .. t(s.b) } end
    if gtype == 'Implicit' then
      return { name(k) .. ':  ' .. t(s.a), '      = ' .. (#s.b > 0 and t(s.b) or (#s.a > 0 and '0' or '')) }
    end
    if gtype == '3D' and s.form == 'uv' then
      return { 'x' .. k .. ' = ' .. t(s.a), 'y' .. k .. ' = ' .. t(s.b), 'z' .. k .. ' = ' .. t(s.c) }
    end
    if gtype == '3D' then return { 'z' .. k .. ' = ' .. t(s.a) } end
    return { name(k) .. ' = ' .. t(s.a) }
  end

  local function draw_y(gg)
    U.header(gg, 'Y=', { 'Graph' })
    for k = 1, 4 do
      local top = y_block(k)
      local ls = slot_texts(k)
      if #ls == 3 then
        if errs[k] then ls[3] = 'Error: ' .. errs[k] end
        for j, l in ipairs(ls) do U.text(gg, 16, top + 1 + (j - 1) * 21, kit.short(l, 44)) end
      elseif #ls == 2 then
        U.text(gg, 16, top + 2, kit.short(ls[1], 34), 'medium')
        if errs[k] then U.text(gg, 16, top + 28, kit.short('Error: ' .. errs[k], 40))
        else U.text(gg, 16, top + 24, kit.short(ls[2], 34), 'medium') end
      else
        U.text(gg, 16, top + 8, kit.short(ls[1], 34), 'medium')
        if errs[k] then U.note(gg, top + 30, 'Error: ' .. errs[k], 1) end
      end
      U.draw_buttons(gg, y_buttons(k), { bold = function(b) return b.label == 'On' end })
    end
    U.draw_buttons(gg, TYPE_ROW, { bold = function(b) return b.label == gtype end })
    U.note(gg, 646, Y_NOTE[gtype])
  end

  -- expression j of slot k (1: X(T), r, Left, z or x(U, V); 2: Y(T), Right, y(U, V); 3: z(U, V));
  -- chain asks for the next ones too
  local function edit_slot(k, j, chain)
    local s = S[gtype][k]
    local t = gtype
    local title, var = nil, VAR[t]
    if t == 'Parametric' then title = (j == 2 and 'Y' or 'X') .. k .. '(T) ='
    elseif t == 'Implicit' then title = (j == 2 and 'Right ' or 'Left ') .. k .. ' ='
    elseif t == '3D' and s.form == 'uv' then title = ({ 'x', 'y', 'z' })[j] .. k .. '(U, V) ='; var = 'uv'
    elseif t == '3D' then title = 'z' .. k .. '(X, Y) ='
    else title = name(k) .. ' =' end
    local key = FIELD[j]
    api.edit({ title = title, x = var, empty = true, tokens = s[key], on_done = function(toks)
      s[key] = toks or {}
      save()
      if chain and j < nfields(k) then dirty = true; edit_slot(k, j + 1, true) else compute() end
    end })
  end

  local function set_type(t)
    if t == gtype then return end
    gtype = t
    info, shade = nil, nil
    trace.ix, trace.iy, trace.line = nil, nil, nil
    local r = trange()
    if trace.t < r.tmin or trace.t > r.tmax then trace.t = r.tmin end
    save()
    compute()
  end

  local function tap_y(x, y)
    local tb = U.hit(TYPE_ROW, x, y)
    if tb then set_type(tb.label); return end
    for k = 1, 4 do
      local top = y_block(k)
      local nf = nfields(k)
      local zone = gtype == '3D' and 63 or (nf == 2 and 48 or 44)
      if y >= top and y < top + zone then edit_slot(k, math.min(nf, (y - top) // (zone // nf) + 1), false); return end
      local b = U.hit(y_buttons(k), x, y)
      if b then
        local s = S[gtype][k]
        if b.label == 'Edit' then edit_slot(k, 1, nf > 1); return
        elseif b.label == 'On' or b.label == 'Off' then s.on = not s.on
        elseif b.label == 'Clear' then s.a, s.b, s.c = {}, {}, {}
        elseif gtype == '3D' then s.form = s.form == 'z' and 'uv' or 'z'
        else s.style = s.style % 3 + 1 end
        save()
        compute()
        return
      end
    end
  end

  -- Window
  local FIELDS6 = { 'xmin', 'xmax', 'xscl', 'ymin', 'ymax', 'yscl' }
  local FIELDS9 = { 'xmin', 'xmax', 'xscl', 'ymin', 'ymax', 'yscl', 'tmin', 'tmax', 'tstep' }
  local FIELD_LABEL = { xmin = 'Xmin', xmax = 'Xmax', xscl = 'Xscl', ymin = 'Ymin', ymax = 'Ymax', yscl = 'Yscl',
                        tmin = 'Tmin', tmax = 'Tmax', tstep = 'Tstep' }
  local function field_rows()
    local out = {}
    local list, pitch, h = FIELDS6, 66, 56
    if is_t() then list, pitch, h = FIELDS9, 60, 52 end
    for k, f in ipairs(list) do
      out[#out + 1] = { x = 12, y = 72 + (k - 1) * pitch, w = W - 24, h = h, label = f }
    end
    return out
  end
  local window_msg = nil

  -- 3D: two values a row
  local W3_FIELDS = { { 'xmin', 'xmax' }, { 'ymin', 'ymax' }, { 'zmin', 'zmax' }, { 'umin', 'umax' }, { 'vmin', 'vmax' }, { 'n' } }
  local W3_LABEL = { xmin = 'Xmin', xmax = 'Xmax', ymin = 'Ymin', ymax = 'Ymax', zmin = 'Zmin', zmax = 'Zmax',
                     umin = 'Umin', umax = 'Umax', vmin = 'Vmin', vmax = 'Vmax', n = 'Grid' }
  local function w3_cells()
    local out, cw = {}, (W - 32) // 2
    for r, row in ipairs(W3_FIELDS) do
      for c, key in ipairs(row) do out[#out + 1] = { x = 12 + (c - 1) * (cw + 8), y = 72 + (r - 1) * 66, w = cw, h = 56, label = key } end
    end
    return out
  end
  local function w3_value(key)
    if key == 'n' then return w3.n end
    if key == 'zmin' or key == 'zmax' then return w3[key] or 'Auto' end
    if key:sub(1, 1) == 'u' or key:sub(1, 1) == 'v' then return uvrange()[key] end
    return w3[key]
  end

  local function draw_window3(gg)
    U.header(gg, 'Window', { 'Graph' })
    for _k, r in ipairs(w3_cells()) do
      gg:rect(r.x, r.y, r.w, r.h, { line_width = 2 })
      U.text(gg, r.x + 12, r.y + 14, W3_LABEL[r.label], 'medium')
      local v = w3_value(r.label)
      U.rtext(gg, r.x + r.w - 12, r.y + 14, type(v) == 'number' and U.fit(v, r.w - 80, 'medium') or v, 'medium')
    end
    if window_msg then U.note(gg, 480, window_msg, 1) end
    U.note(gg, 510, 'Tap a value. Zmin or Zmax left empty: Auto (from the values). U and V are for x, y, z of U and V; Grid is points a way (8 to 40).', 3)
  end

  local function tap_window3(x, y)
    local r = U.hit(w3_cells(), x, y)
    if not r then return end
    local key = r.label
    local z = key == 'zmin' or key == 'zmax'
    U.ask_value(W3_LABEL[key], function(v)
      local m = v and D.to_number(v)
      window_msg = nil
      if key == 'n' then
        if m and m == math.floor(m) and m >= 8 and m <= 40 then w3.n = math.floor(m)
        else window_msg = 'Grid: a whole number from 8 to 40' end
      elseif z then
        if not m then w3.zmin, w3.zmax = nil, nil
        else
          local z0, z1 = w3.zmin, w3.zmax
          if not z0 then
            local b = data3 and data3.box
            z0, z1 = b and b.z0 or -1, b and b.z1 or 1
          end
          if key == 'zmin' then z0 = m else z1 = m end
          if z0 < z1 then w3.zmin, w3.zmax = z0, z1 else window_msg = 'Zmin must be below Zmax' end
        end
      elseif not m then return
      elseif key:sub(1, 1) == 'u' or key:sub(1, 1) == 'v' then
        local o = uvrange()
        local nr = { umin = o.umin, umax = o.umax, vmin = o.vmin, vmax = o.vmax }
        nr[key] = m
        if nr.umin < nr.umax and nr.vmin < nr.vmax then uv3 = nr else window_msg = 'Umin must be below Umax, Vmin below Vmax' end
      else
        local old = w3[key]
        w3[key] = m
        if w3.xmin >= w3.xmax or w3.ymin >= w3.ymax then
          w3[key] = old
          window_msg = 'Xmin must be below Xmax, Ymin below Ymax'
        end
      end
      save()
      compute()
    end, { empty = z })
  end

  local function draw_window(gg)
    if gtype == '3D' then draw_window3(gg); return end
    U.header(gg, 'Window', { 'Graph' })
    local rows = field_rows()
    local tr = trange()
    for _k, r in ipairs(rows) do
      gg:rect(r.x, r.y, r.w, r.h, { line_width = 2 })
      local top = r.y + (r.h == 56 and 14 or 12)
      U.text(gg, r.x + 14, top, FIELD_LABEL[r.label], 'medium')
      U.rtext(gg, r.x + r.w - 14, top, U.fmt(win[r.label] or tr[r.label]), 'medium')
    end
    local y = rows[#rows].y + rows[#rows].h + 22
    if window_msg then U.note(gg, y, window_msg, 1) end
    U.note(gg, y + 30, is_t() and 'Tap a value to change it. T runs from Tmin to Tmax by Tstep.'
                              or 'Tap a value to change it. Xscl and Yscl space the tick marks.')
  end

  local function tap_window(x, y)
    if gtype == '3D' then tap_window3(x, y); return end
    local r = U.hit(field_rows(), x, y)
    if not r then return end
    local key = r.label
    U.ask_value(FIELD_LABEL[key], function(v)
      local n = D.to_number(v)
      window_msg = nil
      if key == 'tmin' or key == 'tmax' or key == 'tstep' then
        local tr = trange()
        local nt = { tmin = tr.tmin, tmax = tr.tmax, tstep = tr.tstep }
        nt[key] = n
        if not (nt.tmin < nt.tmax) then window_msg = 'Tmin must be below Tmax'
        elseif not (nt.tstep > 0) then window_msg = 'Tstep must be above 0'
        else trs[gtype] = nt end
      else
        local old = win[key]
        win[key] = n
        if win.xmin >= win.xmax or win.ymin >= win.ymax then
          win[key] = old
          window_msg = 'Xmin must be below Xmax, Ymin below Ymax'
        elseif (key == 'xscl' or key == 'yscl') and win[key] < 0 then
          win[key] = old
          window_msg = 'Scl must be 0 or more'
        end
      end
      save()
      compute()
    end)
  end

  -- Table
  local ROWS = 13
  local TABLE_BTNS = U.row(566, { 'Start', 'Step', 'Up', 'Down' })

  local function fit(gg, v, w)
    local f = kit.font('small')
    for d = api.FLOAT_DIGITS, 2, -1 do
      local s = U.fmt(v, d)
      if kit.width(f, s) <= w then return s end
    end
    return U.fmt(v, 2)
  end

  local function tstart() return ttbl.start end
  local function tstep() return ttbl.step or (api.deg() and 15 or math.pi / 12) end

  -- the columns: { label, fn(value of the first column) }; Parametric shows the first two pairs on
  local function table_cols()
    local cols = { { gtype == 'Function' and 'X' or 'T', function(v) return v end } }
    local pairs_shown = 0
    for k = 1, 4 do
      if active(k) then
        if gtype == 'Function' or gtype == 'Polar' then
          cols[#cols + 1] = { name(k), fns[k] }
        elseif pairs_shown < 2 then
          pairs_shown = pairs_shown + 1
          cols[#cols + 1] = { 'X' .. k, fns[k] }
          cols[#cols + 1] = { 'Y' .. k, fns2[k] }
        end
      end
    end
    return cols
  end

  local function draw_table(gg)
    U.header(gg, 'Table', { 'Graph' })
    if gtype == 'Implicit' then
      U.note(gg, 90, 'Implicit curves have no table: Left = Right gives no single value of Y for an X.')
      return
    end
    if gtype == '3D' then
      U.note(gg, 90, '3D surfaces have no table (nor Trace or Calc): turn the picture in Graph instead.')
      return
    end
    local cols = table_cols()
    local cw = (W - 24) // #cols
    for c, col in ipairs(cols) do
      local x = 12 + (c - 1) * cw
      U.rtext(gg, x + cw - 8, 70, col[1], 'medium')
      if c > 1 then gg:line(x, 66, x, 66 + (ROWS + 1) * 34) end
    end
    gg:line(12, 100, W - 12, 100)
    local start, step = tbl.start, tbl.step
    if gtype ~= 'Function' then start, step = tstart(), tstep() end
    for r = 0, ROWS - 1 do
      local row = cells and cells[r]
      for c = 1, #cols do
        local x = 12 + (c - 1) * cw
        U.rtext(gg, x + cw - 8, 108 + r * 34, fit(gg, row and row[c], cw - 12))
      end
    end
    if #cols == 1 then U.note(gg, 540, 'Type a curve in Graph, Y= to see its values.')
    elseif cells and cells.slow then U.note(gg, 540, 'Too slow: stopped after 8 seconds (fewer terms?)') end
    U.draw_buttons(gg, TABLE_BTNS)
    local var = gtype == 'Function' and '' or 'T '
    U.text(gg, 16, 630, var .. 'Start ' .. U.fmt(start) .. ',  Step ' .. U.fmt(step))
  end

  local function tap_table(x, y)
    if gtype == 'Implicit' or gtype == '3D' then return end
    local b = U.hit(TABLE_BTNS, x, y)
    if not b then return end
    if b.label == 'Up' then tbl.first = tbl.first - ROWS
    elseif b.label == 'Down' then tbl.first = tbl.first + ROWS
    else
      local key = b.label == 'Start' and 'start' or 'step'
      U.ask_value(b.label, function(v)
        local n = D.to_number(v)
        if key == 'step' and n == 0 then return end
        if gtype == 'Function' then tbl[key] = n else ttbl[key] = n end
        tbl.first = 0
        save()
      end)
    end
  end

  ------------------------------------------------------------------ the mode

  -- what the next frame shows, worked out here (after each input, and on opening) so that
  -- on_draw only draws: the trace point, the shading, the Table's values (each once per change)
  function M.prepare()
    if F.too_slow() and not info then info = SLOW_MSG end
    local deg = tostring(api.deg())
    if view == 'graph' and (gtype == 'Function' or is_t()) then
      local key = table.concat({ gen, gtype, trace.f, trace.x, trace.t, deg }, '|')
      if not tval or tval.key ~= key then
        allow(WORK_MS)
        tval = { key = key }
        if active(trace.f) then
          if gtype == 'Function' then tval.y = fns[trace.f](trace.x)
          else tval.x, tval.y, tval.r = point(trace.f, trace.t) end
        end
      end
      if gtype == 'Function' and shade and fns[shade.f] then
        local key2 = table.concat({ gen, shade.a, shade.b, shade.f }, '|')
        if not shade_px or shade_px.key ~= key2 then
          allow(WORK_MS)
          shade_px = shade_lines()
          shade_px.key = key2
        end
      else
        shade_px = nil
      end
      if F.too_slow() and not info then info = SLOW_MSG end
    elseif view == 'table' and gtype ~= 'Implicit' and gtype ~= '3D' then
      local key = table.concat({ gen, gtype, tbl.first, tbl.start, tbl.step, ttbl.start, tostring(ttbl.step), deg }, '|')
      if not cells or cells.key ~= key then
        allow(WORK_MS)
        cells = { key = key }
        local cols = table_cols()
        local start, step = tbl.start, tbl.step
        if gtype ~= 'Function' then start, step = tstart(), tstep() end
        for r = 0, ROWS - 1 do
          local xv = start + (tbl.first + r) * step
          local row = {}
          for c, col in ipairs(cols) do row[c] = col[2](xv) end
          cells[r] = row
        end
        cells.slow = F.too_slow()
      end
    end
  end

  -- leaving Graph (Back, Calc, or the app itself): the 3D view, if it changed
  function M.leave()
    if view_dirty then save() end
  end

  -- an input begins: its time for formula work (main.lua calls this before a tap or key)
  function M.begin()
    cb_t0, restoring = now(), false
    allow(WORK_MS)
  end

  function M.open(v, arg)
    restoring = arg and arg.restore or false     -- at start: no more time from the host
    cb_t0 = now()
    allow(WORK_MS)
    local crashed = false
    if not loaded_state then
      load(); loaded_state = true
      local r = api.read(RUN_FILE)
      if r and r ~= '' then crashed = true; api.write(RUN_FILE, '') end
    end
    view, stack = v == 'table' and 'table' or 'graph', {}
    tbl.first = 0
    if arg and arg.stat then
      stat = arg.stat
      gtype = 'Function'
      zoom('Stat')
    elseif crashed then
      -- the last picture ran out of time (the app was stopped): not again, until asked
      compile()
      curves, data3, box3, labels3 = {}, nil, {}, {}
      held, info = true, CRASH_MSG
      gen = gen + 1
    else
      compute()
    end
    if trace.x < win.xmin or trace.x > win.xmax then trace.x = (win.xmin + win.xmax) / 2 end
    M.prepare()
    restoring = false
  end

  function M.draw(gg)
    if view == 'graph' then draw_graph(gg)
    elseif view == 'y' then draw_y(gg)
    elseif view == 'window' then draw_window(gg)
    else draw_table(gg) end
  end

  function M.tap(x, y, ev)
    if dirty then compute() end
    -- 3D: a drag that starts on the plot turns it (one redraw a drag, on the finger's lift); a
    -- press that starts elsewhere is a tap, even if the finger slid a little
    if view == 'graph' and gtype == '3D' and type(ev) == 'table' and ev.down_x and ev.down_y then
      local dx, dy = x - ev.down_x, y - ev.down_y
      local on_plot = ev.down_x >= PX and ev.down_x < PX + PW and ev.down_y >= PY and ev.down_y < PY + PH
      if on_plot and math.abs(dx) + math.abs(dy) >= 12 and not held then turn3(dx * 0.5, dy * 0.5); return end
    end
    local right = (view == 'graph') and nil or { 'Graph' }
    local h = U.header_hit(x, y, right)
    if h == 'calc' then api.close(); return end
    if h == 'Graph' then
      if view == 'table' and #stack == 0 then go('graph') else view = 'graph'; stack = {} end
      return
    end
    if view == 'graph' then tap_graph(x, y)
    elseif view == 'y' then tap_y(x, y)
    elseif view == 'window' then tap_window(x, y)
    else tap_table(x, y) end
  end

  function M.back()
    if dirty then compute() end
    if #stack == 0 then return false end
    view = table.remove(stack)
    return true
  end

  function M.key(k)
    if view ~= 'graph' then return false end
    if k == 'left' or k == 'right' then
      if dirty then compute() end
      if gtype == '3D' then turn3(k == 'left' and -15 or 15, 0); return true end
      step_trace(k == 'left' and -1 or 1)
      return true
    end
    return false
  end

  if rawget(_G, '__TEST') then
    M.test = { win = function() return win end, trace = trace, fns = fns, curves = function() return curves end,
               info = function() return info end, view = function() return view end, Y = Y, tbl = tbl,
               zero_near = zero_near, extremum_near = extremum_near, simpson = simpson,
               type = function() return gtype end, set_type = set_type, S = function() return S end,
               trange = trange, compute = compute, evals = function() return evals end,
               view3 = function() return view3 end, reproject = reproject, w3 = function() return w3 end,
               box3 = function() return data3 and data3.box end, scale3 = scale3, data3 = function() return data3 end,
               held = function() return held end, CURVE_DRAWS = CURVE_DRAWS }
  end
  return M
end
