-- Links in articles (RSS, Hacker News): the text carries "[[url:N]]" right after a link's text
-- (the rss-opds Worker with links=1, or the apps' own HTML conversion) and links = { {t, u} }.
-- prepare() shows each marker as a word "[URL]" and gives the highlights a copy of the text with
-- those words blanked (same byte offsets, so a highlight never contains them). A wrapper tags the
-- line holding such a word (ln.lk = { {a = byte in ln.s, link} }); draw_line draws it in a smaller
-- font inside the slot the line's font gives it (so the other words stay where highlights expect
-- them); hit finds a tapped mark; the box shows the link with Open / QR code / Close.
--
--   local LK = require('links')
--   LK.accept(href, base) -> url | nil     http(s) only, made absolute against base
--   LK.prepare(text, links) -> shown, hl, at   at[byte of "[URL]" in shown] = link
--   LK.word(at, off) -> link | nil
--   LK.hash(s) -> 8 hex digits (a document key for a page opened from a link)
--   local B = LK.new(E)   E: font(k), small, measure(k, s), line_h(k), dims(), qr(url), refresh(),
--                         links (optional, true: a Links button too, Web)
--   B.draw_line(gg, ln, x, y); B.hit(rows, x, y) -> link
--   B.open(link), B.close(), B.is_open(), B.qr_open(), B.draw(gg), B.tap(x, y) -> 'open'|'links'|'close'|nil,
--   B.key(k) -> 'close'|nil, B.link() -> the open link
local M = {}

local MARK = '[URL]'

function M.accept(href, base)
  href = tostring(href or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if href == '' or href:sub(1, 1) == '#' then return nil end
  if href:match('^[Hh][Tt][Tt][Pp][Ss]?://[^/%s]') then return href end
  if href:match('^[%a][%w+.-]*:') then return nil end       -- mailto:, javascript:, ftp:, ...
  base = type(base) == 'string' and base or ''
  local scheme, host = base:match('^([Hh][Tt][Tt][Pp][Ss]?)://([^/?#]+)')
  if not scheme then return nil end
  if href:sub(1, 2) == '//' then return scheme .. ':' .. href end
  if href:sub(1, 1) == '/' then return scheme .. '://' .. host .. href end
  local dir = base:match('^[^?#]*/') or (scheme .. '://' .. host .. '/')
  if dir:match('^[Hh][Tt][Tt][Pp][Ss]?://$') then dir = scheme .. '://' .. host .. '/' end
  return dir .. href
end

function M.prepare(text, links)
  -- a marker cut at the end of the text (also before the "..." a cut text ends with)
  text = tostring(text or ''):gsub('%[%[[a-z]*:?%d*%]?(\226?\128?\166?)$', '%1')
  local list = type(links) == 'table' and links or {}
  local at, shown, hl, n = {}, {}, {}, 0
  local i = 1
  while true do
    local a, b, num = text:find('%[%[url:(%d+)%]%]', i)
    if not a then break end
    local before = text:sub(i, a - 1)
    shown[#shown + 1], hl[#hl + 1] = before, before
    n = n + #before
    local link = list[tonumber(num)]
    if type(link) == 'table' and type(link.u) == 'string' and link.u ~= '' then
      shown[#shown + 1], hl[#hl + 1] = ' ' .. MARK, string.rep(' ', #MARK + 1)
      at[n + 2] = link
      n = n + #MARK + 1
    end
    i = b + 1
  end
  local rest = text:sub(i)
  shown[#shown + 1], hl[#hl + 1] = rest, rest
  return table.concat(shown), table.concat(hl), at
end

function M.word(at, off) return at and off and at[off] or nil end

-- two small sums kept under 2^17, so the device's 32-bit integers never overflow
function M.hash(s)
  local a, b = 1, 0
  s = tostring(s or '')
  for i = 1, #s do local c = s:byte(i); a = (a * 31 + c) % 65521; b = (b * 37 + c + a) % 65519 end
  return string.format('%04x%04x', a, b)
end

function M.new(E)
  local B = {}
  local box = nil              -- { link, qr = true while the QR shows, img, failed }
  local hits = {}              -- the box's buttons as drawn: { x, y, w, h, act }

  local function m(k, s) return E.measure(k, s) end

  -- a line's marks measured once (kept on the line; a new layout makes new lines): slots
  -- { a, x0, x1, link } relative to the line's x, and the pieces to draw { x, text, small }
  local function laid(ln)
    local d = ln.lkd
    if d then return d end
    local s = ln.s or ''
    local sw = m(E.small, MARK)
    local dy = math.max(0, (E.line_h(ln.f) or 24) - (E.line_h(E.small) or 20))
    d = { slots = {}, parts = {} }
    local pos = 1
    for _, mk in ipairs(ln.lk) do
      local x0 = m(ln.f, s:sub(1, mk.a - 1))
      local x1 = x0 + m(ln.f, MARK)
      d.slots[#d.slots + 1] = { a = mk.a, x0 = x0, x1 = x1, link = mk.link }
      if mk.a > pos then d.parts[#d.parts + 1] = { x = m(ln.f, s:sub(1, pos - 1)), y = 0, t = s:sub(pos, mk.a - 1) } end
      d.parts[#d.parts + 1] = { x = x0 + (x1 - x0 - sw) // 2, y = dy, t = MARK, small = true }
      pos = mk.a + #MARK
    end
    if pos <= #s then d.parts[#d.parts + 1] = { x = m(ln.f, s:sub(1, pos - 1)), y = 0, t = s:sub(pos) } end
    ln.lkd = d
    return d
  end

  function B.draw_line(gg, ln, x, y)
    if not ln.lk or #ln.lk == 0 then gg:text(x, y, ln.s or '', { font = E.font(ln.f) }); return end
    local f, sf = E.font(ln.f), E.font(E.small)
    for _, p in ipairs(laid(ln).parts) do gg:text(x + p.x, y + p.y, p.t, { font = p.small and sf or f }) end
  end

  function B.hit(rows, x, y)
    for _, r in ipairs(rows or {}) do
      local ln = r.ln
      if ln and ln.lk and y >= r.y - 4 and y < r.y + (ln.h or 24) + 4 then
        for _, sl in ipairs(laid(ln).slots) do
          if x >= r.x + sl.x0 - 8 and x < r.x + sl.x1 + 8 then return sl.link end
        end
      end
    end
    return nil
  end

  local function release()
    if box and box.img then pcall(function() box.img:release() end) end
    if box then box.img = nil end
  end

  function B.open(link) release(); box = { link = link } end
  function B.close() release(); box = nil end
  function B.is_open() return box ~= nil end
  function B.qr_open() return box ~= nil and box.qr == true end
  function B.link() return box and box.link end

  -- words of s in lines no wider than w (a word too wide is cut by characters), at most max
  local function wrap(s, k, w, max)
    local out, line = {}, ''
    local function push(t) if #out < max then out[#out + 1] = t end end
    for word in tostring(s):gmatch('%S+') do
      local cand = line == '' and word or (line .. ' ' .. word)
      if m(k, cand) <= w then line = cand
      else
        if line ~= '' then push(line) end
        line = word
        while m(k, line) > w do
          local cut = 0
          for at in line:gmatch('()[%z\1-\127\194-\244][\128-\191]*') do
            if at > 1 and m(k, line:sub(1, at - 1)) > w then break end
            cut = at - 1
          end
          cut = math.max(1, cut)
          push(line:sub(1, cut))
          line = line:sub(cut + 1)
        end
      end
    end
    if line ~= '' then push(line) end
    return out
  end

  local function draw_qr(gg, W, H)
    gg:rect(0, 0, W, H, { fill = true, color = 0 })
    local l = box.link
    if not box.img and not box.failed then
      local ok, img = pcall(function() return E.qr(l.u) end)
      if ok and img then box.img = img else box.failed = true end
    end
    local y = 40
    if box.img then
      local ok = pcall(function()
        local qw = tonumber(box.img.width) or 0
        local room = math.min(W, H) - 80
        local size = qw > 0 and qw * math.max(1, room // qw) or room
        gg:image(box.img, (W - size) // 2, y, { w = size, h = size })
        y = y + size + 16
      end)
      if not ok then box.failed = true end
    end
    if box.failed then
      gg:text(24, y, 'Address too long for a QR code', { font = E.font('medium') }); y = y + 36
    end
    for _, t in ipairs(wrap(l.u, 'small', W - 48, 6)) do gg:text(24, y, t, { font = E.font('small') }); y = y + 22 end
    gg:text(24, H - 40, 'Tap to go back', { font = E.font('small') })
  end

  function B.draw(gg)
    if not box then return end
    local W, H = E.dims()
    if box.qr then draw_qr(gg, W, H); return end
    local l = box.link
    local px, pw = 16, W - 32
    local tl = wrap(l.t or '', 'medium', pw - 32, 3)
    local al = wrap(l.u or '', 'small', pw - 32, 5)
    local th, ah = E.line_h('medium') or 24, E.line_h('small') or 20
    -- E.links (Web): Open | Links above QR code | Close; otherwise one row of three
    local rows_ = E.links and { { { 'Open', 'open' }, { 'Links', 'links' } }, { { 'QR code', 'qr' }, { 'Close', 'close' } } }
      or { { { 'Open', 'open' }, { 'QR code', 'qr' }, { 'Close', 'close' } } }
    local ph = 20 + #tl * (th + 4) + 8 + #al * (ah + 2) + 20 + #rows_ * 68 - 12 + 20
    local py = math.max(8, (H - ph) // 2)
    gg:rect(px, py, pw, ph, { fill = true, color = 0 })
    gg:rect(px, py, pw, ph)
    gg:rect(px + 2, py + 2, pw - 4, ph - 4)
    local y = py + 20
    for _, t in ipairs(tl) do gg:text(px + 16, y, t, { font = E.font('medium') }); y = y + th + 4 end
    y = y + 8
    for _, t in ipairs(al) do gg:text(px + 16, y, t, { font = E.font('small') }); y = y + ah + 2 end
    y = y + 20
    hits = {}
    for _, labels in ipairs(rows_) do
      local bw = (pw - 32 - (#labels - 1) * 12) // #labels
      for i, b in ipairs(labels) do
        local bx = px + 16 + (i - 1) * (bw + 12)
        gg:rect(bx, y, bw, 56)
        local lw = m('medium', b[1])
        gg:text(bx + math.max(4, (bw - lw) // 2), y + (56 - th) // 2, b[1], { font = E.font('medium') })
        hits[#hits + 1] = { x = bx, y = y, w = bw, h = 56, act = b[2] }
      end
      y = y + 68
    end
  end

  function B.tap(x, y)
    if not box then return nil end
    if box.qr then release(); box.qr, box.failed = nil, nil; E.refresh(); return nil end
    for _, h in ipairs(hits) do
      if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then
        if h.act == 'qr' then box.qr = true; E.refresh(); return nil end
        if h.act == 'close' then B.close(); E.refresh(); return 'close' end
        return h.act                                  -- 'open', or 'links' (E.links)
      end
    end
    return nil
  end

  function B.key(k)
    if not box then return nil end
    if k == 'back' then
      if box.qr then release(); box.qr, box.failed = nil, nil; E.refresh(); return nil end
      B.close(); E.refresh(); return 'close'
    end
    return nil
  end

  return B
end

return M
