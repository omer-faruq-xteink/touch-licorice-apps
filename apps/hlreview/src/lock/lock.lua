-- Highlight Review's lock screen (bundled with tools/gamekit as `kit` into lockscreen.lua): one
-- quote a session from lock.txt, which the app writes ("due \t day", then "title \t source \t
-- text" lines); the hour picks the line, so it changes every hour. Reads one small file and
-- draws: a lock-screen session has 2000 ms in all.

local W, H = 480, 800
local snap = nil

function on_load(c)
  -- passages sent with the reader's Export highlight go to MyClippings.txt now (acknowledged later by the app)
  pcall(X.run, false)
  local ok, s = pcall(function() return ctx.storage:read('lock.txt') end)
  if not ok or type(s) ~= 'string' then return end
  local head, rest = s:match('^([^\n]*)\n?(.*)$')
  local quotes = {}
  for line in (rest or ''):gmatch('[^\n]+') do
    local t, src, text = line:match('^([^\t]*)\t([^\t]*)\t(.*)$')
    if t then quotes[#quotes + 1] = { title = t, source = src, text = text } end
  end
  if #quotes == 0 then return end
  local hour, day = 0, nil
  pcall(function()
    local n = ctx.clock:now()
    if n and n.valid then hour = tonumber(n.hour) or 0; day = n.local_sec and (n.local_sec // 86400) end
  end)
  local due, wrote = (head or ''):match('^(%d+)\t?(%-?%d*)')
  -- written on another day: its count is old (the app was not opened today)
  local stale = day ~= nil and tonumber(wrote) ~= nil and tonumber(wrote) ~= day
  snap = { due = tonumber(due) or 0, stale = stale, q = quotes[hour % #quotes + 1] }
end

-- wrapped lines from y up to ymax; the last line that fits ends with an ellipsis when cut
local function lines(gg, s, fname, y, ymax)
  local lh, w = kit.line_h(fname) + 6, W - 64
  local out = kit.wrap(s, fname, w)
  local fit = math.max(1, (ymax - y) // lh)
  if #out > fit then
    local last = out[fit]
    while #last > 0 and kit.width(kit.font(fname), last .. ' \226\128\166') > w do last = kit.drop_last(last) end
    out[fit] = last .. ' \226\128\166'
    for i = #out, fit + 1, -1 do out[i] = nil end
  end
  for _, ln in ipairs(out) do gg:text(32, y, ln, { font = kit.font(fname) }); y = y + lh end
  return y
end

function on_draw(c, gg)
  pcall(function()
    gg:text(32, 40, 'Highlight Review', { font = kit.font('small') })
    gg:line(32, 72, W - 32, 72)
    if not snap then
      lines(gg, 'Open Highlight Review to import your highlights.', 'medium', 330, 500)
      return
    end
    local y = lines(gg, '\226\128\156' .. snap.q.text .. '\226\128\157', 'large', 130, 600)
    y = lines(gg, snap.q.title, 'medium', y + 24, 700)
    if snap.q.source ~= '' then gg:text(32, y + 4, kit.short(snap.q.source, 40), { font = kit.font('small') }) end
    gg:line(32, H - 90, W - 32, H - 90)
    local foot = snap.stale and "Open the app for today's review"
      or (snap.due > 0 and (snap.due .. ' to review today') or 'Nothing to review today')
    gg:text(32, H - 70, foot, { font = kit.font('small') })
  end)
end
