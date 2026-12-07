-- What an app has for today, for Reading Home (apps/inkhome, "From your apps"): written to
-- Public/Reading Home/<file>.txt (permission folders, api 2.31 or later) when the app's data
-- changes, never in on_leave (1 s there, not extendable).
--
--   app      Anki                    the name shown
--   id       u-1a2b3c4d              this app's id (from ctx.files.path), to open it
--   updated  2026-12-07
--   then the schedule rows the app gives, e.g. "due <date> <n>", "task <date|-> <text>",
--   "event <date> <HH:MM|all-day> <text>" (tab separated)
--
-- A schedule rather than a count, so Reading Home can work out today without the app running.

local T = {}

-- days since 1970-01-01 (a local day number) to "YYYY-MM-DD" (H. Hinnant's civil_from_days)
function T.ymd(z)
  z = z + 719468
  local era = (z >= 0 and z or z - 146096) // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return string.format('%04d-%02d-%02d', yoe + era * 400 + (m <= 2 and 1 or 0), m, d)
end

-- a text for one tab-separated field
function T.clean(s) return (tostring(s or ''):gsub('[\t\r\n]+', ' '):gsub('^%s+', ''):gsub('%s+$', '')) end

-- write the file; rows are tab-separated lines. True when written
function T.write(file, app, rows)
  local ok, done = pcall(function()
    if not (ctx.files and ctx.files.folder) then return false end
    local pub = ctx.files:folder('Public')
    if not pub then return false end
    local id = tostring(ctx.files.path or ''):match('([^/]+)$') or file
    local upd = ''
    pcall(function()
      local n = ctx.clock:now()
      if n and n.valid and n.year then upd = string.format('%04d-%02d-%02d', n.year, n.month, n.day) end
    end)
    local text = 'app\t' .. app .. '\nid\t' .. id .. '\nupdated\t' .. upd .. '\n'
      .. table.concat(rows, '\n') .. (#rows > 0 and '\n' or '')
    pcall(function() pub:mkdir('Reading Home') end)
    local r = pub:write('Reading Home/' .. file .. '.txt', text)
    return r ~= nil and r ~= false
  end)
  return ok and done
end

return T
