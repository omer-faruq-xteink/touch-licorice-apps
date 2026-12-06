-- 3D surfaces for Graph (loaded with require only when a 3D graph is drawn): z = f(X, Y) or
-- x, y, z of U and V on an N x N grid, drawn see-through as 2N polylines (no hidden lines), in an
-- orthographic view turned about the vertical axis and tilted, inside a dashed box.
--
-- sample() works the formulas out once per change (N² points, plus one point a sign change of z
-- to tell a pole from a crossing of 0); project() only turns and scales them (cheap), so a drag
-- costs a projection, not the formulas.
-- require('modes.surface') -> M

local M = {}

local function finite(v) return v == v and v ~= math.huge and v ~= -math.huge end
local function round(v) return math.floor(v + 0.5) end

-- list[k] = { form = 'z', f = fn(x, y) } or { form = 'uv', fx, fy, fz = fn(u, v) } (nil: off)
-- w = { xmin, xmax, ymin, ymax, zmin, zmax (nil: Auto), umin, umax, vmin, vmax, n }
-- returns { surf = { [k] = { n, X, Y, Z, NX, NY, NZ, bi, bj } }, box = { x0, x1, y0, y1, z0, z1 }, evals }
-- X, Y, Z are the points (false where undefined); NX, NY, NZ the same in the box, -1..1 (false
-- outside it); bi[idx] / bj[idx]: no line from point idx to its neighbour along i (idx + n) / j (idx + 1)
function M.sample(list, w)
  local n = w.n
  local evals = 0
  local surf = {}
  local anyz, anyuv = false, false
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  local function seen(a, x)
    if x < lo[a] then lo[a] = x end
    if x > hi[a] then hi[a] = x end
  end
  for k = 1, 4 do
    local s = list[k]
    if s then
      local X, Y, Z, bi, bj = {}, {}, {}, {}, {}
      if s.form == 'z' then
        anyz = true
        local f = s.f
        for i = 0, n - 1 do
          local x = w.xmin + (w.xmax - w.xmin) * i / (n - 1)
          for j = 0, n - 1 do
            local y = w.ymin + (w.ymax - w.ymin) * j / (n - 1)
            local idx = i * n + j + 1
            local z = f(x, y)
            evals = evals + 1
            X[idx], Y[idx] = x, y
            if finite(z) then Z[idx] = z; seen(3, z) else Z[idx] = false end
          end
        end
        -- a sign change between neighbours that does not pass through 0 is a pole: no line there
        local function pole(a, b)
          local za, zb = Z[a], Z[b]
          if not (za and zb) or (za >= 0) == (zb >= 0) then return false end
          local t = za / (za - zb)
          local v = f(X[a] + t * (X[b] - X[a]), Y[a] + t * (Y[b] - Y[a]))
          evals = evals + 1
          local aa, ab = math.abs(za), math.abs(zb)
          return not (finite(v) and math.abs(v) <= 0.5 * math.min(aa, ab) + 1e-4 * (aa + ab))
        end
        for i = 0, n - 1 do
          for j = 0, n - 1 do
            local idx = i * n + j + 1
            if i < n - 1 then bi[idx] = pole(idx, idx + n) end
            if j < n - 1 then bj[idx] = pole(idx, idx + 1) end
          end
        end
      else
        anyuv = true
        for i = 0, n - 1 do
          local u = w.umin + (w.umax - w.umin) * i / (n - 1)
          for j = 0, n - 1 do
            local v = w.vmin + (w.vmax - w.vmin) * j / (n - 1)
            local idx = i * n + j + 1
            local x, y, z = s.fx(u, v), s.fy(u, v), s.fz(u, v)
            evals = evals + 3
            if finite(x) and finite(y) and finite(z) then
              X[idx], Y[idx], Z[idx] = x, y, z
              seen(1, x); seen(2, y); seen(3, z)
            else
              X[idx], Y[idx], Z[idx] = false, false, false
            end
          end
        end
      end
      surf[k] = { n = n, form = s.form, X = X, Y = Y, Z = Z, bi = bi, bj = bj }
    end
  end

  -- the box: X and Y from the window when a z = f(X, Y) is on, else from the values; Z set or Auto
  local function span(a, d0, d1)
    if lo[a] > hi[a] then return d0, d1 end
    if lo[a] == hi[a] then return lo[a] - 1, hi[a] + 1 end
    return lo[a], hi[a]
  end
  local box = {}
  if anyz then box.x0, box.x1, box.y0, box.y1 = w.xmin, w.xmax, w.ymin, w.ymax
  else
    box.x0, box.x1 = span(1, -1, 1)
    box.y0, box.y1 = span(2, -1, 1)
  end
  if w.zmin then box.z0, box.z1 = w.zmin, w.zmax else box.z0, box.z1 = span(3, -1, 1) end
  if anyuv and not anyz and not w.zmin then
    -- only parametric surfaces: one scale for the three axes, so a sphere stays round
    local half = math.max(box.x1 - box.x0, box.y1 - box.y0, box.z1 - box.z0) / 2
    local mx, my, mz = (box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2, (box.z0 + box.z1) / 2
    box.x0, box.x1, box.y0, box.y1, box.z0, box.z1 = mx - half, mx + half, my - half, my + half, mz - half, mz + half
  end

  -- into the box: -1..1 each way; a point outside it is left out
  local sx, sy, sz = 2 / (box.x1 - box.x0), 2 / (box.y1 - box.y0), 2 / (box.z1 - box.z0)
  local edge = 1 + 1e-6
  for _k, d in pairs(surf) do
    local NX, NY, NZ = {}, {}, {}
    for idx = 1, n * n do
      local x, y, z = d.X[idx], d.Y[idx], d.Z[idx]
      local a, b, c = false, false, false
      if x and y and z then
        a, b, c = (x - box.x0) * sx - 1, (y - box.y0) * sy - 1, (z - box.z0) * sz - 1
        if math.abs(a) > edge or math.abs(b) > edge or math.abs(c) > edge then a, b, c = false, false, false end
      end
      NX[idx], NY[idx], NZ[idx] = a, b, c
    end
    d.NX, d.NY, d.NZ = NX, NY, NZ
    if d.form == 'uv' then
      -- a jump of more than half the box between neighbours (a pole of x, y or z): no line
      local function jump(p, q)
        if not (NX[p] and NX[q]) then return false end
        local dx, dy, dz = NX[q] - NX[p], NY[q] - NY[p], NZ[q] - NZ[p]
        return dx * dx + dy * dy + dz * dz > 1
      end
      for i = 0, n - 1 do
        for j = 0, n - 1 do
          local idx = i * n + j + 1
          if i < n - 1 then d.bi[idx] = jump(idx, idx + n) end
          if j < n - 1 then d.bj[idx] = jump(idx, idx + 1) end
        end
      end
    end
  end
  return { surf = surf, box = box, evals = evals }
end

-- the view: turn about the vertical axis, then tilt; screen x right, screen y down
--   x' = x cos(turn) - y sin(turn),  y' = x sin(turn) + y cos(turn)
--   sx = cx + s x',  sy = cy - s (z cos(tilt) + y' sin(tilt))
local function projector(view, cx, cy, s)
  local t, p = math.rad(view.turn), math.rad(view.tilt)
  local ct, st, cp, sp = math.cos(t), math.sin(t), math.cos(p), math.sin(p)
  return function(x, y, z)
    return cx + s * (x * ct - y * st), cy - s * (z * cp + (x * st + y * ct) * sp)
  end
end

-- the wireframes as flat pixel lists, inside rect = { x0, y0, x1, y1 }; at most `total` polylines
-- in all, shared fairly: the surfaces with the fewest pieces first, each at most an equal part of
-- what is left (a surface broken by poles or a set Z range has more pieces than its 2N lines), a
-- surface over its part thinned (every second or third line ...), never left out
function M.project(data, view, cx, cy, s, rect, total)
  local proj = projector(view, cx, cy, s)
  local function lines_of(d, SX, SY, stride)
    local n = d.n
    local lines = {}
    local function run(first, step, brk)
      local cur = nil
      for m = 0, n - 1 do
        local idx = first + m * step
        if SX[idx] then
          if cur and brk[idx - step] then cur = nil end
          if not cur then
            cur = {}
            lines[#lines + 1] = cur
          end
          cur[#cur + 1] = SX[idx]
          cur[#cur + 1] = SY[idx]
        else
          cur = nil
        end
      end
    end
    for i = 0, n - 1, stride do run(i * n + 1, 1, d.bj) end      -- i fixed, along j
    for j = 0, n - 1, stride do run(j + 1, n, d.bi) end          -- j fixed, along i
    local kept = {}
    for _i, l in ipairs(lines) do if #l >= 4 then kept[#kept + 1] = l end end
    return kept
  end
  local list, out = {}, {}
  for k = 1, 4 do
    local d = data.surf[k]
    if d then
      local SX, SY = {}, {}
      for idx = 1, d.n * d.n do
        local x = d.NX[idx]
        if x then
          local px, py = proj(x, d.NY[idx], d.NZ[idx])
          if px >= rect[1] and px <= rect[3] and py >= rect[2] and py <= rect[4] then
            SX[idx], SY[idx] = round(px), round(py)
          end
        end
      end
      list[#list + 1] = { k = k, d = d, SX = SX, SY = SY, lines = lines_of(d, SX, SY, 1) }
    end
  end
  table.sort(list, function(a, b) return #a.lines < #b.lines end)
  local left = total
  for i, e in ipairs(list) do
    local share = left // (#list - i + 1)
    local lines, stride = e.lines, 1
    while #lines > share and stride < e.d.n - 1 do
      stride = stride + 1
      lines = lines_of(e.d, e.SX, e.SY, stride)
    end
    if #lines > share then
      local cut = {}
      for j = 1, share do cut[j] = lines[j] end
      lines = cut
    end
    out[e.k] = lines
    left = left - #lines
  end
  return out
end

-- the box's 12 edges as dashes (at most 24 an edge, inside rect) and where the x, y, z labels go
function M.box(view, cx, cy, s, rect)
  local proj = projector(view, cx, cy, s)
  local dashes, labels = {}, {}
  local function inside(x, y) return x >= rect[1] and x <= rect[3] and y >= rect[2] and y <= rect[4] end
  local function edge(a, b)
    local x0, y0 = proj(a[1], a[2], a[3])
    local x1, y1 = proj(b[1], b[2], b[3])
    local len = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
    local period = math.max(14, len / 24)
    local m = 0
    while m * period < len do
      local t0, t1 = m * period / len, math.min(1, (m * period + period * 0.55) / len)
      local ax, ay = x0 + (x1 - x0) * t0, y0 + (y1 - y0) * t0
      local bx, by = x0 + (x1 - x0) * t1, y0 + (y1 - y0) * t1
      if inside(ax, ay) and inside(bx, by) then dashes[#dashes + 1] = { round(ax), round(ay), round(bx), round(by) } end
      m = m + 1
    end
  end
  for _i, a in ipairs({ -1, 1 }) do
    for _j, b in ipairs({ -1, 1 }) do
      edge({ -1, a, b }, { 1, a, b })
      edge({ a, -1, b }, { a, 1, b })
      edge({ a, b, -1 }, { a, b, 1 })
    end
  end
  -- labels just past the positive ends of the three edges from the corner (-1, -1, -1)
  for _i, l in ipairs({ { 'x', 1.18, -1, -1 }, { 'y', -1, 1.18, -1 }, { 'z', -1, -1, 1.18 } }) do
    local x, y = proj(l[2], l[3], l[4])
    if inside(x - 5, y - 10) and inside(x + 5, y + 10) then labels[#labels + 1] = { l[1], round(x - 5), round(y - 10) } end
  end
  return dashes, labels
end

return M
