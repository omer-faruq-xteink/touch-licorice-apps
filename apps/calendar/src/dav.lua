-- Finding the calendars of a CalDAV account (RFC 4791 / 6764), for Add > CalDAV login: the address
-- the user typed (or its /.well-known/caldav), then the account's principal, its calendar home and
-- the calendars in it that hold events. Every step is a PROPFIND; redirects are followed (three at
-- most) and the login goes only to the server's own site (C.request). The app only; the lock screen
-- syncs with C.fetch_cal.

local C = require('cal')
local D = {}

local ASK = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">' ..
  '<d:prop><d:current-user-principal/><d:resourcetype/><d:displayname/><c:calendar-home-set/>' ..
  '<c:supported-calendar-component-set/></d:prop></d:propfind>'

local function origin(u) return u:match('^(%a+://[^/?#]+)') or u end
-- an href from an answer, made absolute against the address that was asked
function D.abs(href, base)
  href = C.xml_text(href):gsub('^%s+', ''):gsub('%s+$', '')
  if href:match('^%a+://') then return href end
  if href:sub(1, 1) == '/' then return origin(base) .. href end
  return (base:gsub('[^/]*$', '')) .. href
end
local function href_in(xml, name)
  local inner = C.xml_all(xml, name, true)
  return inner and C.xml_all(inner, 'href', true)
end
-- the last part of a path, read: "family%20time/" -> "family time"
local function last_part(u)
  local p = u:gsub('[?#].*$', ''):gsub('/+$', ''):match('([^/]+)$') or u
  return (p:gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16)) end))
end

-- a PROPFIND, following redirects; cb(code, xml, url asked last)
local function propfind(login, url, depth, cb, hops)
  hops = hops or 0
  local job, err = ctx.net:request(C.request(url, false, login, 'PROPFIND', ASK, depth), function(cc, resp)
    resp = type(resp) == 'table' and resp or {}
    local code = tonumber(resp.status) or 0
    local to = hops < 3 and C.redirect(resp, url)
    if to then return propfind(login, to, depth, cb, hops + 1) end
    cb(code, code == 207 and (resp.body or '') or '', url)
  end)
  if not job then cb(0, '', url, err) end
end

-- the calendars in a home: those with VEVENT (or no list of what they hold)
local function list_home(login, home, cb)
  propfind(login, home, '1', function(code, xml, url)
    if code == 401 then return cb(nil, 'wrong user name or password') end
    if code ~= 207 then return cb(nil, 'No CalDAV calendars found (HTTP ' .. code .. ').') end
    local out = {}
    for _k, r in ipairs(C.xml_all(xml, 'response')) do
      local rt = C.xml_all(r, 'resourcetype', true) or ''
      local comps = C.xml_all(r, 'supported%-calendar%-component%-set', true)
      local href = C.xml_all(r, 'href', true)
      if href and C.xml_all(rt, 'calendar', true) and (not comps or comps:find('VEVENT', 1, true)) then
        local u = D.abs(href, url)
        local name = C.xml_text(C.xml_all(r, 'displayname', true) or ''):gsub('^%s+', ''):gsub('%s+$', '')
        out[#out + 1] = { url = u, name = name ~= '' and name or last_part(u) }
      end
    end
    if #out == 0 then return cb(nil, 'No CalDAV calendars with events found.') end
    cb(out)
  end)
end

-- cb(list of { url, name }) or cb(nil, why). An address ending in .ics is taken as one iCal file
-- behind the login.
function D.discover(url, user, password, cb)
  local login = { url = url, user = user, password = password }
  if url:gsub('[?#].*$', ''):lower():match('%.ics$') then return cb({ { url = url, name = last_part(url) } }) end
  local well_known = false
  local function try(u)
    propfind(login, u, '0', function(code, xml, asked)
      if code == 401 then return cb(nil, 'wrong user name or password') end
      if code == 207 then
        if C.xml_all(C.xml_all(xml, 'resourcetype', true) or '', 'calendar', true) then   -- a calendar itself
          local name = C.xml_text(C.xml_all(xml, 'displayname', true) or ''):gsub('^%s+', ''):gsub('%s+$', '')
          return cb({ { url = asked, name = name ~= '' and name or last_part(asked) } })
        end
        local home = href_in(xml, 'calendar%-home%-set')
        if home then return list_home(login, D.abs(home, asked), cb) end
        local principal = href_in(xml, 'current%-user%-principal')
        if principal then
          local pu = D.abs(principal, asked)
          return propfind(login, pu, '0', function(code2, xml2, asked2)
            if code2 == 401 then return cb(nil, 'wrong user name or password') end
            local h = code2 == 207 and href_in(xml2, 'calendar%-home%-set')
            if not h then return cb(nil, 'No calendar home on this server (HTTP ' .. code2 .. ').') end
            list_home(login, D.abs(h, asked2), cb)
          end)
        end
        return list_home(login, asked, cb)                 -- perhaps the home itself
      end
      if not well_known then
        well_known = true
        return try(origin(u) .. '/.well-known/caldav')
      end
      cb(nil, 'No CalDAV calendars found (HTTP ' .. code .. ').')
    end)
  end
  try(url)
end

return D
