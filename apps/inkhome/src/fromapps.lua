-- Reading Home's "From your apps", worked out for today from the files our apps keep in
-- Public/Reading Home/<app>.txt (tools/gamekit/today.lua): used by the home screen (src/main.lua)
-- and by the sleep screen (src/lock/lock.lua, bundled into lockscreen.lua by bundle.py).
--
-- "due <date> <n>" (Anki, Highlight Review: by today), "task <date> <text>" (Tasks: today, late;
-- "-" undated), "event <date> <HH:MM|all-day> <text>" (Calendar: the next one today, else
-- tomorrow's first).

local M = {}
local FROM = { 'anki', 'tasks', 'calendar', 'hlreview' }
local function try(fn) local ok, r = pcall(fn); if ok then return r end end

-- pub: ctx.files:folder('Public'); today and tomorrow "YYYY-MM-DD", hm "HH:MM" now; returns
-- { { id, text } } for the apps with something today
function M.lines(pub, today, tomorrow, hm)
  local out = {}
  for _, f in ipairs(FROM) do
    local text = try(function() return pub:read('Reading Home/' .. f .. '.txt', 0, 16384) end)
    if type(text) == 'string' then
      local info, rows = {}, {}
      for line in text:gmatch('[^\n]+') do
        local k, a, b = line:match('^(%a+)\t([^\t]*)\t?(.*)$')
        if k == 'app' or k == 'id' or k == 'updated' or k == 'new' then info[k] = a
        elseif k then rows[#rows + 1] = { k, a, b } end
      end
      local line
      if f == 'anki' or f == 'hlreview' then
        local c = 0
        for _, r in ipairs(rows) do if r[1] == 'due' and r[2] <= today then c = c + (tonumber(r[3]) or 0) end end
        if c > 0 then
          line = f == 'anki' and ('Anki: ' .. c .. (c == 1 and ' card due' or ' cards due')) or ('Highlight Review: ' .. c .. ' to review')
        end
      elseif f == 'tasks' then
        local td, late = 0, 0
        for _, r in ipairs(rows) do
          if r[1] == 'task' and r[2] ~= '-' then
            if r[2] == today then td = td + 1 elseif r[2] < today then late = late + 1 end
          end
        end
        local parts = {}
        if td > 0 then parts[#parts + 1] = td .. ' for today' end
        if late > 0 then parts[#parts + 1] = late .. ' late' end
        if #parts > 0 then line = 'Tasks: ' .. table.concat(parts, ', ') end
      elseif f == 'calendar' then
        local now_ev, tom_ev
        for _, r in ipairs(rows) do
          if r[1] == 'event' then
            local d, tm = r[2]:match('^(%S+) (%S+)$')
            local ev = { tm = tm, text = r[3], key = tm == 'all-day' and '00:00' or tm }
            if d == today and (tm == 'all-day' or (tm or '') >= hm) then
              if not now_ev or ev.key < now_ev.key then now_ev = ev end
            elseif d == tomorrow then
              if not tom_ev or ev.key < tom_ev.key then tom_ev = ev end
            end
          end
        end
        if now_ev then line = 'Calendar: ' .. (now_ev.tm == 'all-day' and 'today, ' or (now_ev.tm .. ' ')) .. now_ev.text
        elseif tom_ev then line = 'Calendar: tomorrow' .. (tom_ev.tm == 'all-day' and ', ' or (' ' .. tom_ev.tm .. ' ')) .. tom_ev.text end
      end
      if line then out[#out + 1] = { id = info.id ~= '' and info.id or f, text = line } end
    end
  end
  return out
end

return M
