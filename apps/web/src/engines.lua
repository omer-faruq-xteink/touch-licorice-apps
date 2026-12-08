-- The search engines of Web, one module each (brave, tavily, exa, langsearch, marginalia, keenable), all with
-- the same shape:
--
--   id, label                 'brave', 'Brave'
--   credit                    nil, or a line the results list shows under the results
--   no_key                    nil (a key is needed), or what the key option shows when it is empty
--                             (the engine then searches without one)
--   options                   { {key, label, choices = {...}} | {key, label, text = true} }, the key first
--   defaults                  option values when search.txt has none
--   request(c, query, page)   the ctx.net:request options (url, method, headers, body); c is the
--                             engine's settings, page starts at 1, ten results a page
--   parse(data, page)         items {title, url, site, snippet, detail, date} of that page, has_more,
--                             and an error text when the answer carries one (else nil)
--   parse_error(status, body, c)   a short text for the results screen
--
-- Eng.U has the helpers the engines share.

local Eng = {}
Eng.ids = { 'langsearch', 'marginalia', 'brave', 'tavily', 'exa', 'keenable' }   -- the free ones first; Keenable is opt-in, last
Eng.PER_PAGE = 10

function Eng.get(id)
  for _, i in ipairs(Eng.ids) do if i == id then return require(id) end end
  return nil
end

local U = {}
Eng.U = U

-- a string field of decoded JSON (null comes as ctx.json.null, not nil)
function U.str(v) return type(v) == 'string' and v or '' end

-- percent-encoding of the UTF-8 bytes (space as %20)
function U.enc(s)
  -- ASCII classes spelled out: %w may match bytes above 127 under some C locales
  return (tostring(s or ''):gsub('[^A-Za-z0-9%-%._~]', function(ch) return string.format('%%%02X', ch:byte()) end))
end

function U.host(url)
  local h = U.str(url):match('^%a[%w+.-]*://([^/?#]+)') or ''
  return (h:gsub('^www%.', ''):gsub(':%d+$', ''))
end

-- text of a snippet: tags dropped, the common entities, spaces collapsed
local ENT = { quot = '"', apos = "'", lt = '<', gt = '>', nbsp = ' ', hellip = '…', mdash = '—', ndash = '–',
              lsquo = '‘', rsquo = '’', ldquo = '“', rdquo = '”', laquo = '«', raquo = '»', middot = '·', copy = '©' }
local function codepoint(n)
  n = tonumber(n)
  if not n or n <= 0 or n > 0x10FFFF then return '' end
  if n == 160 then return ' ' end
  return utf8.char(n)
end
function U.text(s)
  s = U.str(s):gsub('<[^>]*>', '')
  s = s:gsub('&#[xX](%x+);', function(h) return codepoint(tonumber(h, 16)) end)
  s = s:gsub('&#(%d+);', codepoint)
  s = s:gsub('&(%a+);', function(name) return ENT[name] end)       -- unknown names stay as written
  s = s:gsub('&amp;', '&')
  return (s:gsub('[ \t\r\n]+', ' '):gsub('^ ', ''):gsub(' $', ''))   -- not %s: it may match 0xA0 inside à
end

-- "a.com, b.org" -> { 'a.com', 'b.org' }, or nil when empty
function U.list(s)
  local t = {}
  for d in U.str(s):gmatch('[^, \t\r\n]+') do t[#t + 1] = d end
  return #t > 0 and t or nil
end

-- a value that is set (not empty, not 'any')
function U.set(v) return type(v) == 'string' and v ~= '' and v ~= 'any' and v or nil end

-- '?a=1&b=2' from ordered pairs, skipping unset values
function U.query(pairs_)
  local out = {}
  for _, p in ipairs(pairs_) do
    if p[2] ~= nil and p[2] ~= '' then out[#out + 1] = p[1] .. '=' .. U.enc(p[2]) end
  end
  return '?' .. table.concat(out, '&')
end

-- s cut to at most n bytes at a space (whole UTF-8 characters), with "..." when cut
function U.cut(s, n)
  if #s <= n then return s end
  local t = s:sub(1, n)
  t = t:match('^(.*) [^ ]*$') or t
  while #t > 0 and t:byte(#t) >= 128 and not utf8.len(t) do t = t:sub(1, -2) end
  return t .. '...'
end
U.SNIPPET, U.DETAIL = 280, 2000

-- '2026-11-02T10:00:00Z' -> '2026-11-02'
function U.day(v) return U.str(v):match('^(%d%d%d%d%-%d%d%-%d%d)') or '' end

-- a result: snippet (the list row) and detail (the long press box: the longest text the engine gave)
function U.item(title, url, site, snippet, detail, date)
  url = U.str(url)
  local s = U.str(site):match('^([^/]+)') or ''
  s = s:gsub('^www%.', '')
  local sn = U.text(snippet)
  local dt = U.text(detail)
  if dt == '' then dt = sn end
  if sn == '' then sn = dt end
  return { title = U.text(title) ~= '' and U.text(title) or url, url = url, site = s ~= '' and s or U.host(url),
           snippet = U.cut(sn, U.SNIPPET), detail = U.cut(dt, U.DETAIL), date = U.day(date) }
end

-- the items of page `page` out of a list that holds pages 1..page (engines without an offset)
function U.slice(list, page, make)
  local out, from = {}, (page - 1) * Eng.PER_PAGE + 1
  for i = from, #list do
    local it = make(list[i])
    if it and it.url ~= '' then out[#out + 1] = it end
  end
  return out
end

function U.error(label, status, body)
  status = tonumber(status) or 0
  if status == 401 or status == 403 then return label .. ': key refused' end
  if status == 429 then return label .. ': quota used up' end
  if status == 0 then return label .. ': no answer' end
  return label .. ': HTTP ' .. status
end

function U.json(t) return ctx.json:encode(t) end

return Eng
