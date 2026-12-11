-- The links file (links.txt in the app folder): one link per line as "service = Title | link".
-- Also read: several entries on one line separated by commas, "@" instead of "|", and no
-- "service =" when the link's host tells the service. Lines are kept as written; the app adds and
-- removes lines and leaves every other line alone.
local L = {}

local HOSTS = {
  { pat = '^disk%.yandex%.[%a%.]+$', service = 'yandex' },
  { pat = '^yadi%.sk$', service = 'yandex' },
  { pat = '^drive%.google%.com$', service = 'gdrive' },
}

local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

-- the service a link belongs to, from its host; nil when unknown
function L.service_of(url)
  local host = tostring(url or ''):match('^%a[%w+.-]*://([^/?#:]+)')
  if not host then return nil end
  host = host:lower()
  for _, h in ipairs(HOSTS) do
    if host:find(h.pat) then return h.service end
  end
  return nil
end

-- the login after a link: "user;password" (split at the first ;) or "user=NAME | pass=PW"
local function login(tail)
  local user, password
  for raw in (tail .. '|'):gmatch('([^|]*)|') do
    local part = trim(raw)
    if part ~= '' then
      local k, v = part:match('^(%a+)%s*=%s*(.*)$')
      if k == 'user' then user = v
      elseif k == 'pass' or k == 'password' then password = v
      elseif not user and not password then
        local a, b = part:match('^([^;]*);(.*)$')
        if a then user, password = a, b else user = part end
      end
    end
  end
  return user, password
end

-- one "service = Title | link [| login]" (or "Title@link", "Title | link") -> service, title, url, user, password
local function entry(s)
  s = trim(s)
  local service, rest = s:match('^([%a][%w_-]*)%s*=%s*(.*)$')
  if not service then rest = s end
  local head, url, tail = rest:match('^(.-)%s*(%a[%w+.-]*://[^%s|]+)(.*)$')
  if not url then return nil end
  local title = trim(head):gsub('[|@]$', '')
  title = trim(title)
  if title == '' then return nil end
  service = service and service:lower() or L.service_of(url)
  if not service then return nil end
  local user, password
  tail = trim(tail or '')
  if tail:sub(1, 1) == '|' then user, password = login(tail:sub(2)) end
  return service, title, url, user, password
end

function L.parse(text)
  text = tostring(text or ''):gsub('^\239\187\191', '')
  local out = { entries = {}, errors = {}, lines = {}, trail = text:sub(-1) == '\n' }
  local body = out.trail and text:sub(1, -2) or text
  local n = 0
  for ln in (body .. '\n'):gmatch('(.-)\n') do
    local raw = ln:gsub('\r$', '')
    n = n + 1
    out.lines[n] = raw
    local t = trim(raw)
    if t ~= '' and t:sub(1, 1) ~= '#' then
      -- commas split entries, but a piece without a link belongs to the next one (a title with a comma);
      -- a line with a login is one entry (a password may hold commas)
      local found, acc = 0, nil
      local pieces = {}
      if t:match('^webdav%s*=') or t:match('://[^%s|]+%s*|') then pieces[1] = t
      else for piece in (t .. ','):gmatch('(.-),') do pieces[#pieces + 1] = piece end end
      for _, piece in ipairs(pieces) do
        acc = acc and (acc .. ',' .. piece) or piece
        if acc:find('://', 1, true) then
          local service, title, url, user, password = entry(acc)
          if service then
            out.entries[#out.entries + 1] = { service = service, title = title, url = url, line = n,
              user = user, password = password }
            found = found + 1
          end
          acc = nil
        end
      end
      if found == 0 then out.errors[#out.errors + 1] = { line = n, text = t } end
    end
  end
  if body == '' and not out.trail then out.lines = {} end
  return out
end

local function line_of(service, title, url, user, password)
  local s = service .. ' = ' .. title .. ' | ' .. url
  if user and user ~= '' then s = s .. ' | ' .. user .. ';' .. (password or '') end
  return s
end

local function join(lines, trail)
  local s = table.concat(lines, '\n')
  if trail or #lines > 0 then s = s .. '\n' end
  return s
end

-- the whole file text with a new entry at the end
function L.add(parsed, service, title, url, user, password)
  local lines = {}
  for i, l in ipairs(parsed.lines) do lines[i] = l end
  lines[#lines + 1] = line_of(service, title, url, user, password)
  return join(lines, true)
end

-- the whole file text without entry number `index` (of parsed.entries); other entries of the same
-- line stay, one per line
function L.remove(parsed, index)
  local e = parsed.entries[index]
  local lines = {}
  for i, l in ipairs(parsed.lines) do
    if e and i == e.line then
      for j, o in ipairs(parsed.entries) do
        if o.line == i and j ~= index then lines[#lines + 1] = line_of(o.service, o.title, o.url, o.user, o.password) end
      end
    else
      lines[#lines + 1] = l
    end
  end
  return join(lines, parsed.trail)
end

-- "txt, .EPUB,,pdf" -> the normal form "txt,epub,pdf" and the set { txt = true, ... }; nil, '' when empty
function L.types(s)
  local list, set = {}, {}
  for part in (tostring(s or '') .. ','):gmatch('([^,]*),') do
    local e = part:gsub('%s', ''):gsub('^%.+', ''):lower()
    if e ~= '' and not set[e] then set[e] = true; list[#list + 1] = e end
  end
  if #list == 0 then return nil, '' end
  return set, table.concat(list, ',')
end

return L
