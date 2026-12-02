-- Exa (api.exa.ai/search): POST JSON, x-api-key; no offset, up to 100 results; highlights as snippets.
local U = require('engines').U
local M = { id = 'exa', label = 'Exa' }

M.options = {
  { 'key', 'API key', text = true },
  { 'type', 'Search type', choices = { 'auto', 'neural', 'fast', 'keyword' } },
  { 'category', 'Category', choices = { 'any', 'news', 'research paper', 'company', 'pdf', 'github', 'personal site' } },
}
M.defaults = { key = '', type = 'auto', category = 'any' }
M.MAX = 100

function M.request(c, query, page)
  local body = { query = query, numResults = math.min(10 * page, M.MAX), type = U.set(c.type) or 'auto',
                 category = U.set(c.category), contents = { highlights = { numSentences = 2 } } }
  return { url = 'https://api.exa.ai/search', method = 'POST', body = U.json(body),
           headers = { ['Content-Type'] = 'application/json', ['Accept'] = 'application/json', ['x-api-key'] = U.str(c.key) } }
end

function M.parse(data, page)
  local list = type(data) == 'table' and type(data.results) == 'table' and data.results or {}
  local out = U.slice(list, page, function(r)
    if type(r) ~= 'table' then return nil end
    local hls = {}
    for _, h in ipairs(type(r.highlights) == 'table' and r.highlights or {}) do hls[#hls + 1] = U.str(h) end
    local hl = hls[1] or ''
    return U.item(r.title, r.url, nil, hl ~= '' and hl or r.text, #hls > 0 and table.concat(hls, ' ') or r.text, r.publishedDate)
  end)
  return out, #list >= 10 * page and 10 * page < M.MAX
end

function M.parse_error(status, body) return U.error(M.label, status, body) end

return M
