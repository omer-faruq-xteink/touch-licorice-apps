-- Contacts' sleep screen: one contact as a business card, its name, a large QR code a phone camera
-- turns into a new contact, and its job, phone and email. The app writes lock.txt (Sleep screen on a
-- contact's page): dup=, name= and info= lines, then the vCard in shorter and shorter versions, each
-- after a line "==". A lock session cannot extend its time or use timers: one frame and done.

local function read(name)
  local ok, s = pcall(function() return ctx.storage:read(name) end)
  return (ok and type(s) == 'string') and s or nil
end

local function width(f, s)
  local ok, w = pcall(function() return f:measure(s) end)
  return (ok and type(w) == 'number') and w or #s * 11
end

-- cut a text to a width, a whole UTF-8 character at a time
local function fit(f, s, maxw)
  if width(f, s) <= maxw then return s end
  local t = s
  while #t > 0 and width(f, t .. '~') > maxw do t = t:gsub('[%z\1-\127\192-\255][\128-\191]*$', '') end
  return t .. '~'
end

local function centre(g, f, s, y, W)
  s = fit(f, s, W - 40)
  g:text((W - width(f, s)) // 2, y, s, { font = f })
end

local function parse(s)
  local parts = {}
  for p in (s .. '\n==\n'):gmatch('(.-)\n==\n') do parts[#parts + 1] = p end
  local card = { info = {}, codes = {} }
  for l in (parts[1] or ''):gmatch('[^\n]+') do
    local k, v = l:match('^(%a+)=(.*)$')
    if k == 'name' then card.name = v elseif k == 'info' then card.info[#card.info + 1] = v end
  end
  for i = 2, #parts do card.codes[#card.codes + 1] = parts[i] end
  return card
end

local qr = nil   -- kept until the session ends: an image let go right after drawing can come out blank

function on_load() end

function on_draw(_c, g)
  if not g then return end
  local ok, e = pcall(function()
    g:clear(0)
    local W = tonumber(ctx.screen and ctx.screen.width) or 480
    local H = tonumber(ctx.screen and ctx.screen.height) or 800
    local F = ctx.fonts or {}
    local s = read('lock.txt')
    if not s then
      centre(g, F.medium, 'Contacts', H // 2 - 40, W)
      centre(g, F.small, 'Open a contact and tap Sleep screen.', H // 2, W)
      return
    end
    local card = parse(s)
    local size = math.min(W - 60, H - 330)
    for _, code in ipairs(card.codes) do
      local okq, im = pcall(function() return ctx.qr:encode(code, { size = size, ecc = 'medium' }) end)
      if okq and im then qr = im; break end
    end
    local qh = qr and (tonumber(qr.width) or size) or 60
    local total = 50 + qh + 14 + math.min(#card.info, 3) * 32
    local y = math.max(30, (H - 50 - total) // 2)                -- the card in the middle, above the hint
    centre(g, F.large or F.medium, card.name or '', y, W)
    y = y + 50
    if qr then
      local okd, d = pcall(function() return ctx.device:display() end)
      local dark = okd and type(d) == 'table' and d.dark == true
      local w = tonumber(qr.width) or size
      g:image(qr, (W - w) // 2, y, { invert = dark })   -- dark mode inverts the frame: the code stays black on white
      y = y + w + 14
    else
      centre(g, F.small, 'Too long for a QR code', y + 40, W)
      y = y + 100
    end
    for _, l in ipairs(card.info) do
      if y + 30 > H - 40 then break end
      centre(g, F.medium, l, y, W)
      y = y + 32
    end
    centre(g, F.small, 'Scan with a phone camera to add this contact', H - 36, W)
  end)
  if not ok then pcall(function() g:text(8, 8, 'Contacts: ' .. tostring(e):sub(1, 40)) end) end
end
