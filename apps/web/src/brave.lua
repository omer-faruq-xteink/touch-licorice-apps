-- Brave Search API (api.search.brave.com): GET, X-Subscription-Token; paged by offset (0..9).
local U = require('engines').U
local M = { id = 'brave', label = 'Brave' }

M.options = {
  { 'key', 'API key', text = true },
  { 'country', 'Country (e.g. us, tr)', text = true },
  { 'search_lang', 'Language (e.g. en, tr)', text = true },
  { 'safesearch', 'Safe search', choices = { 'moderate', 'strict', 'off' } },
}
M.defaults = { key = '', country = '', search_lang = '', safesearch = 'moderate' }

function M.request(c, query, page)
  local url = 'https://api.search.brave.com/res/v1/web/search' .. U.query({
    { 'q', query }, { 'count', '10' }, { 'offset', tostring(page - 1) }, { 'extra_snippets', 'true' },
    { 'country', U.set(c.country) }, { 'search_lang', U.set(c.search_lang) }, { 'safesearch', U.set(c.safesearch) },
  })
  return { url = url, method = 'GET', headers = { ['Accept'] = 'application/json', ['X-Subscription-Token'] = U.str(c.key) } }
end

function M.parse(data, page)
  local out = {}
  local web = type(data) == 'table' and type(data.web) == 'table' and data.web or {}
  for _, r in ipairs(type(web.results) == 'table' and web.results or {}) do
    if type(r) == 'table' then
      local site = type(r.meta_url) == 'table' and U.str(r.meta_url.hostname) or ''
      local more = { U.str(r.description) }
      for _, e in ipairs(type(r.extra_snippets) == 'table' and r.extra_snippets or {}) do more[#more + 1] = U.str(e) end
      local it = U.item(r.title, r.url, site, r.description, table.concat(more, ' '), r.page_age)
      if it.url ~= '' then out[#out + 1] = it end
    end
  end
  local q = type(data) == 'table' and type(data.query) == 'table' and data.query or {}
  return out, q.more_results_available == true and (page or 1) < 10      -- Brave takes offset 0..9 only
end

function M.parse_error(status, body) return U.error(M.label, status, body) end

return M
