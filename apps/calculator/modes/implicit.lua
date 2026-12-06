-- Implicit curves for Graph (loaded with require only when an Implicit graph is drawn): the points
-- where F(x, y) = Left - Right is 0, found on a grid of 4-pixel cells by marching squares with
-- linear interpolation along the cell edges, and joined into polylines.
--
-- A pole or a jump changes the sign of F too, without passing through 0. Two checks keep such a
-- cell out: |F| at the cell's centre far larger than at its corners, and F at an edge's
-- interpolated crossing about as large as at the edge's ends (on a curve it is near 0 there).
--
-- Cost: F is worked out once a grid corner (115 x 111 on the 456 x 440 plot, about 12800), then
-- once more a cell the curve passes through (the centre) and once an edge it crosses.
-- require('modes.implicit') -> M;  M.contour(f, grid) -> polylines, evaluations

local M = {}

local function finite(v) return v == v and v ~= math.huge and v ~= -math.huge end
local function round(v) return math.floor(v + 0.5) end

-- f(x, y) -> float; grid = { px, py, w, h, cell, wx = fn(pixel x) -> x, wy = fn(pixel y) -> y }
-- returns a list of flat pixel lists { x1, y1, x2, y2, ... } and the number of calls of f
function M.contour(f, grid)
  local cell = grid.cell or 4
  local nx = math.ceil((grid.w - 1) / cell)
  local ny = math.ceil((grid.h - 1) / cell)
  local evals = 0
  local function F(x, y) evals = evals + 1; return f(x, y) end
  local cx, wx, cy, wy = {}, {}, {}, {}
  for i = 0, nx do cx[i] = grid.px + math.min(i * cell, grid.w - 1); wx[i] = grid.wx(cx[i]) end
  for j = 0, ny do cy[j] = grid.py + math.min(j * cell, grid.h - 1); wy[j] = grid.wy(cy[j]) end
  local stride = nx + 1

  -- an edge's crossing, once: { pixel x, pixel y } or false (a pole or a jump, not a curve)
  local pt = {}
  local function crossing(id, a, b, x0, y0, x1, y1, px0, py0, px1, py1)
    local p = pt[id]
    if p ~= nil then return p end
    local t = a / (a - b)
    local v = F(x0 + t * (x1 - x0), y0 + t * (y1 - y0))
    local aa, ab = math.abs(a), math.abs(b)
    if finite(v) and math.abs(v) <= 0.5 * math.min(aa, ab) + 1e-4 * (aa + ab) then
      p = { px0 + t * (px1 - px0), py0 + t * (py1 - py0) }
    else
      p = false
    end
    pt[id] = p
    return p
  end
  local function hedge(i, j, a, b)            -- along corner row j, from column i to i + 1
    return crossing((j * stride + i) * 2, a, b, wx[i], wy[j], wx[i + 1], wy[j], cx[i], cy[j], cx[i + 1], cy[j]), (j * stride + i) * 2
  end
  local function vedge(i, j, a, b)            -- down corner column i, from row j to j + 1
    return crossing((j * stride + i) * 2 + 1, a, b, wx[i], wy[j], wx[i], wy[j + 1], cx[i], cy[j], cx[i], cy[j + 1]), (j * stride + i) * 2 + 1
  end

  -- segments as links between edge ids (an edge touches at most two segments)
  local l1, l2, order = {}, {}, {}
  local function link(p, q)
    if l1[p] == nil then l1[p] = q; order[#order + 1] = p else l2[p] = q end
    if l1[q] == nil then l1[q] = p; order[#order + 1] = q else l2[q] = p end
  end

  local top = {}
  for i = 0, nx do top[i] = F(wx[i], wy[0]) end
  for j = 0, ny - 1 do
    local bot = {}
    for i = 0, nx do bot[i] = F(wx[i], wy[j + 1]) end
    for i = 0, nx - 1 do
      local tl, tr, br, bl = top[i], top[i + 1], bot[i + 1], bot[i]
      if finite(tl) and finite(tr) and finite(br) and finite(bl) then
        local stl, str, sbr, sbl = tl >= 0, tr >= 0, br >= 0, bl >= 0
        if not (stl == str and str == sbr and sbr == sbl) then
          local fc = F((wx[i] + wx[i + 1]) / 2, (wy[j] + wy[j + 1]) / 2)
          local big = math.max(math.abs(tl), math.abs(tr), math.abs(br), math.abs(bl))
          if finite(fc) and math.abs(fc) <= 8 * big then
            local ok = true
            local et, er, eb, el            -- edge ids of the crossed edges: top, right, bottom, left
            local p, id
            if stl ~= str then p, id = hedge(i, j, tl, tr); ok = ok and p; et = id end
            if str ~= sbr then p, id = vedge(i + 1, j, tr, br); ok = ok and p; er = id end
            if sbr ~= sbl then p, id = hedge(i, j + 1, bl, br); ok = ok and p; eb = id end
            if sbl ~= stl then p, id = vedge(i, j, tl, bl); ok = ok and p; el = id end
            if ok then
              if et and er and eb and el then
                -- a saddle: the centre's sign says which corners the curve cuts off
                if (fc >= 0) == stl then link(et, er); link(eb, el) else link(el, et); link(er, eb) end
              else
                link(et or er or eb, el or eb or er)
              end
            end
          end
        end
      end
    end
    top = bot
  end

  -- walk the links into polylines: open ends first, then the closed loops
  local seen, lines = {}, {}
  local function walk(start)
    local out = {}
    local prev, cur = nil, start
    local lx, ly = nil, nil
    while cur ~= nil do
      local p = pt[cur]
      local x, y = round(p[1]), round(p[2])
      if x ~= lx or y ~= ly then out[#out + 1] = x; out[#out + 1] = y; lx, ly = x, y end
      seen[cur] = true
      local nxt = l1[cur]
      if nxt == prev or seen[nxt] then nxt = l2[cur] end
      if nxt ~= nil and seen[nxt] then
        if nxt == start then
          local q = pt[start]
          out[#out + 1] = round(q[1]); out[#out + 1] = round(q[2])
        end
        nxt = nil
      end
      prev, cur = cur, nxt
    end
    if #out >= 4 then lines[#lines + 1] = out end
  end
  for _k, id in ipairs(order) do
    if not seen[id] and l2[id] == nil then walk(id) end
  end
  for _k, id in ipairs(order) do
    if not seen[id] then walk(id) end
  end
  return lines, evals
end

-- a point near the curve moved onto it: a few Newton steps along the gradient of f (steps hx, hy
-- for the differences); the point itself when that does not settle within a few pixels
function M.refine(f, x, y, hx, hy)
  local x0, y0 = x, y
  for _i = 1, 6 do
    local v = f(x, y)
    if not finite(v) then return x0, y0 end
    if v == 0 then break end
    local gx = (f(x + hx, y) - f(x - hx, y)) / (2 * hx)
    local gy = (f(x, y + hy) - f(x, y - hy)) / (2 * hy)
    local g2 = gx * gx + gy * gy
    if not finite(g2) or g2 == 0 then return x0, y0 end
    x, y = x - v * gx / g2, y - v * gy / g2
  end
  if math.abs(x - x0) > 4 * hx or math.abs(y - y0) > 4 * hy or not finite(f(x, y)) then return x0, y0 end
  return x, y
end

return M
