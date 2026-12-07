-- Lock-screen entry: one frame per session, woken every 15 minutes (the manifest's interval_sec):
-- the sky now while it is dark, tonight's sky by day.

local view
local load_err = nil
DEBUG_FILE = 'debug_lock.txt'

-- the faint stars stop when the drawing time runs short: 1.5 s of the old 2 s lock session; firmware
-- from 2.36.3 gives on_load and on_draw 15 s together (no minor of its own: 2.37 came after it)
function lock_budget()
  local ok, minor = pcall(function() return ctx.api.minor end)
  return (ok and tonumber(minor) or 0) >= 37 and 12000 or 1500
end

function on_load(c)
  local ok, ms = pcall(function() return ctx.clock:millis() end)
  local start = (ok and type(ms) == 'number') and ms or nil
  local okl, e = xpcall(function()
    set_lang()
    dbg('lock start: lang ' .. LANG)
    local t = clock_now()
    if not t then return end
    local place = load_place(t.offset_minutes)
    local s, label = default_view(t, place)
    view = { s = s, label = label, place = place, off = t.offset_minutes * 60, hour12 = t.hour12,
             start_ms = start, budget_ms = start and lock_budget() or nil }
    dbg('lock view: ' .. tostring(place and place.name) .. ' ' .. tostring(s) .. ' ' .. tostring(label))
  end, trace)
  if not okl then load_err = tostring(e); dbg('LOCK ERROR ' .. load_err) end
end

function on_draw(c, g)
  if not g then return end
  local ok, e = xpcall(function()
    g:clear(0)
    if load_err then draw_error(g, 'Ink Sky lock screen error:', load_err, 80); return end
    if not view then
      g:text(W // 2, H // 2, 'Ink Sky: ' .. word('no_clock'), { font = font_px(24), align = 'center' })
      return
    end
    draw_sky(g, view, H)
  end, trace)
  if not ok then
    dbg('LOCK DRAW ERROR ' .. tostring(e))
    g:clear(0)
    draw_error(g, 'Ink Sky lock screen error:', tostring(e), 80)
  else dbg('lock draw done') end
end
