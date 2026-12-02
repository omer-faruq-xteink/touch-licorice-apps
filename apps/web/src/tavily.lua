-- Tavily (api.tavily.com/search): POST JSON, Bearer key; no offset, at most 20 results.
local U = require('engines').U
local M = { id = 'tavily', label = 'Tavily' }

M.options = {
  { 'key', 'API key', text = true },
  { 'search_depth', 'Search depth', choices = { 'basic', 'advanced' } },
  { 'topic', 'Topic', choices = { 'general', 'news' } },
  { 'time_range', 'Time range', choices = { 'any', 'day', 'week', 'month', 'year' } },
  { 'include_domains', 'Only these sites (a.com, b.org)', text = true },
  { 'exclude_domains', 'Not these sites', text = true },
}
M.defaults = { key = '', search_depth = 'basic', topic = 'general', time_range = 'any', include_domains = '', exclude_domains = '' }
M.MAX = 20

function M.request(c, query, page)
  local body = { query = query, max_results = math.min(10 * page, M.MAX),
                 search_depth = U.set(c.search_depth) or 'basic', topic = U.set(c.topic) or 'general',
                 time_range = U.set(c.time_range), include_domains = U.list(c.include_domains),
                 exclude_domains = U.list(c.exclude_domains) }
  return { url = 'https://api.tavily.com/search', method = 'POST', body = U.json(body),
           headers = { ['Content-Type'] = 'application/json', ['Accept'] = 'application/json',
                       ['Authorization'] = 'Bearer ' .. U.str(c.key) } }
end

function M.parse(data, page)
  local list = type(data) == 'table' and type(data.results) == 'table' and data.results or {}
  local out = U.slice(list, page, function(r)
    return type(r) == 'table' and U.item(r.title, r.url, nil, r.content, r.content, r.published_date) or nil
  end)
  return out, page == 1 and #list >= 10
end

function M.parse_error(status, body) return U.error(M.label, status, body) end

return M
