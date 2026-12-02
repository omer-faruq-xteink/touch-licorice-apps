-- LangSearch (api.langsearch.com/v1/web-search): POST JSON, Bearer key; free plan with a daily
-- allowance. No offset: page n asks for 10 * n results (at most 50) and keeps the new ones.
local U = require('engines').U
local M = { id = 'langsearch', label = 'LangSearch' }

M.options = {
  { 'key', 'API key', text = true },
  { 'freshness', 'How recent', choices = { 'any', 'oneDay', 'oneWeek', 'oneMonth', 'oneYear' },
    names = { any = 'any time', oneDay = 'a day', oneWeek = 'a week', oneMonth = 'a month', oneYear = 'a year' } },
  { 'include_domains', 'Only these sites (a.com, b.org)', text = true },
  { 'exclude_domains', 'Not these sites', text = true },
}
M.defaults = { key = '', freshness = 'any', include_domains = '', exclude_domains = '' }
M.MAX = 50

function M.request(c, query, page)
  local body = { query = query, count = math.min(10 * page, M.MAX), freshness = U.set(c.freshness),
                 includeDomains = U.list(c.include_domains), excludeDomains = U.list(c.exclude_domains),
                 contents = { text = { maxCharacters = 1500 } } }   -- page text: the long press box
  return { url = 'https://api.langsearch.com/v1/web-search', method = 'POST', body = U.json(body),
           headers = { ['Content-Type'] = 'application/json', ['Accept'] = 'application/json',
                       ['Authorization'] = 'Bearer ' .. U.str(c.key) } }
end

function M.parse(data, page)
  -- an error can come inside an HTTP 200 answer: { code = 401, msg = ... }
  local code = type(data) == 'table' and tonumber(data.code) or nil
  if code and code ~= 200 then return {}, false, U.error(M.label, code) end
  local d =type(data) == 'table' and type(data.data) == 'table' and data.data or {}
  local wp = type(d.webPages) == 'table' and d.webPages or {}
  local list = type(wp.value) == 'table' and wp.value or {}
  local out = U.slice(list, page, function(r)
    if type(r) ~= 'table' then return nil end
    local sn = U.str(r.snippet) ~= '' and r.snippet or r.text      -- text mode: the snippet is left out
    return U.item(r.name, r.url, r.displayUrl, sn, U.str(r.text) ~= '' and r.text or r.snippet, r.datePublished)
  end)
  return out, #list >= 10 * page and 10 * page < M.MAX
end

function M.parse_error(status, body) return U.error(M.label, status, body) end

return M
