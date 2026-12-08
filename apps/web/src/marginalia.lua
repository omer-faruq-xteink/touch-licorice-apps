-- Marginalia Search (api2.marginalia-search.com): GET, API-Key header; a free non-commercial key
-- by email, or the shared key "public" (often rate-limited). Results are CC-BY-NC-SA 4.0: credited.
local U = require('engines').U
local M = { id = 'marginalia', label = 'Marginalia',
            credit = 'Results: Marginalia Search (CC-BY-NC-SA 4.0)', no_key = '(shared key: public)' }

M.options = {
  { 'key', 'API key', text = true },
  { 'dc', 'Results per site', choices = { 'any', '1', '2', '3', '5' } },
  { 'nsfw', 'Safe filter', choices = { '0', '1' }, names = { ['0'] = 'off', ['1'] = 'on' } },
}
M.defaults = { key = '', dc = 'any', nsfw = '0' }

local function key_of(c) local k = U.str(c and c.key); return k ~= '' and k or 'public' end

function M.request(c, query, page)
  local url = 'https://api2.marginalia-search.com/search' .. U.query({
    { 'query', query }, { 'count', '10' }, { 'page', tostring(page) },
    { 'dc', U.set(c.dc) }, { 'nsfw', U.str(c.nsfw) == '1' and '1' or nil },
  })
  return { url = url, method = 'GET', headers = { ['Accept'] = 'application/json', ['API-Key'] = key_of(c) } }
end

function M.parse(data, _page)
  local out = {}
  local list = type(data) == 'table' and type(data.results) == 'table' and data.results or {}
  for _, r in ipairs(list) do
    if type(r) == 'table' then
      local it = U.item(r.title, r.url, nil, r.description)
      if it.url ~= '' then out[#out + 1] = it end
    end
  end
  return out, #list >= 10
end

function M.parse_error(status, body, c)
  status = tonumber(status) or 0
  if (status == 503 or status == 429) and key_of(c) == 'public' then
    return 'Marginalia: the shared key is busy; ask for your own free key'
  end
  return U.error(M.label, status, body)
end

return M
