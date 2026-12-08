-- Keenable (api.keenable.ai): POST JSON; works without a key (the keyless endpoint, per IP address),
-- or with your own key in X-API-Key (limits per organization). X-Keenable-Title names the app on every
-- request. No offset: page n asks for 10 * n results (at most 50) and keeps the new ones. Queries are
-- logged by Keenable, with or without a key.
local U = require('engines').U
local M = { id = 'keenable', label = 'Keenable', no_key = '(none: keyless)' }

M.options = {
  { 'key', 'API key', text = true },
  { 'mode', 'Mode', choices = { 'pro', 'realtime' } },
}
M.defaults = { key = '', mode = 'pro' }
M.MAX = 50
M.TITLE = 'Web (touch-licorice-apps)'
M.SNIPPET = 300

function M.request(c, query, page)
  local key = U.str(c.key)
  local body = { query = query, max_results = math.min(10 * page, M.MAX), mode = U.set(c.mode),
                 snippet_max_length = M.SNIPPET, disable_cards = true }
  local headers = { ['Content-Type'] = 'application/json', ['Accept'] = 'application/json',
                    ['X-Keenable-Title'] = M.TITLE }
  local url = 'https://api.keenable.ai/v1/search/public'
  if key ~= '' then url, headers['X-API-Key'] = 'https://api.keenable.ai/v1/search', key end
  return { url = url, method = 'POST', body = U.json(body), headers = headers }
end

-- snippets come as Markdown: pictures dropped, links as their text, emphasis, headings, list marks
-- and table bars taken out; a title keeps its bars ("Weather Radar | AccuWeather")
function M.plain(s, title)
  s = U.str(s)
  s = s:gsub('!%[[^%]]*%]%([^)]*%)', ' ')          -- ![alt](src)
  s = s:gsub('!%[[^%]]*%]', ' ')                   -- ![alt] (cut before its address)
  s = s:gsub('%[([^%]]*)%]%([^)]*%)', '%1')        -- [text](url)
  s = s:gsub('%[([^%]]*)%]%([^)]*$', '%1')         -- [text](url... cut at the snippet's end
  s = s:gsub('^([^%[%]]*)%]%([^)]*%)', '%1')       -- text](url) cut at the snippet's start
  s = s:gsub('%*%*', ''):gsub('__', ''):gsub('`', '')
  s = s:gsub('\n%s*#+%s*', '\n'):gsub('^%s*#+%s*', '')
  s = s:gsub('\n%s*[-*+]%s+', '\n'):gsub('^%s*[-*+]%s+', '')
  if not title then s = s:gsub('%s*|%s*', ' ') end
  return s
end

function M.parse(data, page)
  if type(data) ~= 'table' or type(data.results) ~= 'table' then
    return {}, false, M.label .. ': no results in the answer'
  end
  local list = data.results
  local out = U.slice(list, page, function(r)
    if type(r) ~= 'table' then return nil end
    local sn = U.str(r.snippet) ~= '' and r.snippet or r.description
    return U.item(M.plain(r.title, true), r.url, nil, M.plain(sn), M.plain(sn), r.published_at)
  end)
  return out, #list >= 10 * page and 10 * page < M.MAX
end

function M.parse_error(status, body, c)
  status = tonumber(status) or 0
  if status == 429 and U.str(c and c.key) == '' then
    return 'Keenable: the keyless limit is used up for now; a free key raises it'
  end
  return U.error(M.label, status, body)
end

return M
