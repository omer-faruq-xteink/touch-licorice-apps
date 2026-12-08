"""The search engines of Web (src/engines.lua and one module per engine) under Lua 5.4 (lupa): the
requests they build, the results they read from recorded answers, their error texts.

  python -I apps/web/test_engines.py
"""
import json, os
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, 'src')
L = lua54.LuaRuntime(unpack_returned_tuples=True)
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


def to_py(v):
    if L.eval('function(t) return type(t) end')(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
        return [to_py(v[k]) for k in sorted(keys)]
    if not keys:
        return []
    return {str(k): to_py(v[k]) for k in keys}


g = L.globals()
g.py_encode = lambda t: json.dumps(to_py(t), ensure_ascii=False)
g.py_decode = lambda s: L.table_from(json.loads(s), recursive=True)
L.execute('''
ctx = { json = {} }
function ctx.json:encode(t) return py_encode(t) end
function ctx.json:decode(s) return py_decode(s) end
__mods, __loaded = {}, {}
function require(n)
  if __loaded[n] ~= nil then return __loaded[n] end
  local v = __mods[n](); if v == nil then v = true end
  __loaded[n] = v; return v
end
''')
for n in ('engines', 'brave', 'tavily', 'exa', 'langsearch', 'marginalia', 'keenable'):
    g.__mods[n] = L.eval('function(src, name) return function() return assert(load(src, "@" .. name))() end end')(
        open(os.path.join(SRC, n + '.lua'), encoding='utf-8').read(), n + '.lua')
Eng = L.eval('require')('engines')
dec = lambda s: L.eval('function(s) return ctx.json:decode(s) end')(s)
Q = 'çay & "kahve"'


def eng(i):
    return Eng.get(i)


def req(i, c, page=2):
    o = eng(i).request(L.table_from(c), Q, page)
    return o, (json.loads(o.body) if o.body else None)


def items(i, sample, page=1):
    its, more = eng(i).parse(dec(json.dumps(sample)), page)
    return [dict(title=it.title, url=it.url, site=it.site, snippet=it.snippet) for it in its.values()], more


check('engine order: free ones first', list(Eng.ids.values()) == ['langsearch', 'marginalia', 'brave', 'tavily', 'exa', 'keenable'], list(Eng.ids.values()))
for i in Eng.ids.values():
    o = list(eng(i).options.values())
    check(f'{i}: first option is the key', o[0][1] == 'key' and o[0][2] == 'API key' and o[0].text, o[0][1])

# ---- Brave
o, _ = req('brave', {'key': 'K', 'country': 'tr', 'search_lang': '', 'safesearch': 'strict'})
check('brave: GET with the query encoded', o.method == 'GET' and 'q=%C3%A7ay%20%26%20%22kahve%22' in o.url and 'offset=1' in o.url and 'count=10' in o.url, o.url)
check('brave: options set, empty left out', 'country=tr' in o.url and 'safesearch=strict' in o.url and 'search_lang' not in o.url, o.url)
check('brave: key header', o.headers['X-Subscription-Token'] == 'K' and o.headers['Accept'] == 'application/json')
BRAVE = {'query': {'more_results_available': True}, 'web': {'results': [
    {'title': 'Tea - Wikipedia', 'url': 'https://en.wikipedia.org/wiki/Tea', 'description': 'A <strong>tea</strong> drink', 'meta_url': {'hostname': 'en.wikipedia.org'}},
    {'title': 'Two', 'url': 'https://b.example/x', 'description': 'second'}]}}
its, more = items('brave', BRAVE)
check('brave: items', its[0] == dict(title='Tea - Wikipedia', url='https://en.wikipedia.org/wiki/Tea', site='en.wikipedia.org', snippet='A tea drink') and its[1]['site'] == 'b.example', its)
check('brave: has_more', more is True)
check('brave: errors', eng('brave').parse_error(401, '') == 'Brave: key refused' and eng('brave').parse_error(500, '') == 'Brave: HTTP 500')

# ---- Tavily
o, body = req('tavily', {'key': 'T', 'search_depth': 'advanced', 'topic': 'news', 'time_range': 'any', 'include_domains': 'a.com, b.org', 'exclude_domains': ''})
check('tavily: POST with bearer', o.method == 'POST' and o.url == 'https://api.tavily.com/search' and o.headers['Authorization'] == 'Bearer T', o.url)
check('tavily: body', body.get('query') == Q and body.get('max_results') == 20 and body.get('search_depth') == 'advanced' and body.get('topic') == 'news'
      and body.get('include_domains') == ['a.com', 'b.org'] and 'exclude_domains' not in body and 'time_range' not in body, body)
TAV = {'results': [{'title': f'R{n}', 'url': f'https://t{n}.example/', 'content': f'c{n}'} for n in range(1, 21)]}
its, more = items('tavily', TAV, 2)
check('tavily: page 2 = results 11..20', [x['title'] for x in its] == [f'R{n}' for n in range(11, 21)], [x['title'] for x in its])
check('tavily: no more after 20', more is False)
its, more = items('tavily', {'results': TAV['results'][:10]}, 1)
check('tavily: more after a full first page', more is True and its[0]['snippet'] == 'c1' and its[0]['site'] == 't1.example')
check('tavily: quota', eng('tavily').parse_error(429, '') == 'Tavily: quota used up')

# ---- Exa
o, body = req('exa', {'key': 'E', 'type': 'neural', 'category': 'any'})
check('exa: POST with x-api-key', o.url == 'https://api.exa.ai/search' and o.headers['x-api-key'] == 'E')
check('exa: body', body.get('query') == Q and body.get('numResults') == 20 and body.get('type') == 'neural' and 'category' not in body
      and body.get('contents', {}).get('highlights', {}).get('numSentences') == 2, body)
EXA = {'results': [{'title': 'X1', 'url': 'https://x.example/1', 'highlights': ['first hl']}, {'title': 'X2', 'url': 'https://x.example/2', 'text': 'body text'}]}
its, more = items('exa', EXA)
check('exa: snippets from highlights, else text', its[0]['snippet'] == 'first hl' and its[1]['snippet'] == 'body text' and more is False, its)

# ---- LangSearch
o, body = req('langsearch', {'key': 'L', 'freshness': 'oneWeek', 'include_domains': '', 'exclude_domains': 'x.com'})
check('langsearch: POST with bearer', o.url == 'https://api.langsearch.com/v1/web-search' and o.headers['Authorization'] == 'Bearer L')
check('langsearch: page 2 asks for 20', body.get('query') == Q and body.get('count') == 20 and body.get('freshness') == 'oneWeek'
      and body.get('excludeDomains') == ['x.com'] and 'includeDomains' not in body, body)
_, body = req('langsearch', {'key': 'L', 'freshness': 'any'}, 1)
check('langsearch: any freshness left out', 'freshness' not in body and body.get('count') == 10, body)
LS = {'code': 200, 'data': {'webPages': {'value': [{'name': f'L{n}', 'url': f'https://l{n}.example/p', 'snippet': f's{n}', 'displayUrl': f'l{n}.example/p'} for n in range(1, 21)]}}}
its, more = items('langsearch', LS, 2)
check('langsearch: page 2 = items 11..20', [x['title'] for x in its] == [f'L{n}' for n in range(11, 21)] and its[0]['snippet'] == 's11' and its[0]['site'] == 'l11.example', its[:1])
check('langsearch: more until 50', more is True)

# ---- Marginalia
o, _ = req('marginalia', {'key': '', 'dc': 'any', 'nsfw': '0'})
check('marginalia: GET, public key when empty', o.method == 'GET' and o.headers['API-Key'] == 'public' and o.url.startswith('https://api2.marginalia-search.com/search?query=%C3%A7ay')
      and 'page=2' in o.url and 'count=10' in o.url and 'dc=' not in o.url, o.url)
o, _ = req('marginalia', {'key': 'M', 'dc': '2', 'nsfw': '1'})
check('marginalia: own key and options', o.headers['API-Key'] == 'M' and 'dc=2' in o.url and 'nsfw=1' in o.url, o.url)
MG = {'query': 'x', 'license': 'CC-BY-NC-SA 4.0', 'results': [{'url': 'https://m.example/a', 'title': 'M1', 'description': 'd1'}]}
its, more = items('marginalia', MG)
check('marginalia: items', its == [dict(title='M1', url='https://m.example/a', site='m.example', snippet='d1')] and more is False, its)
check('marginalia: credit', 'Marginalia Search' in (eng('marginalia').credit or ''))
check('marginalia: busy shared key', 'own free key' in eng('marginalia').parse_error(503, '', L.table_from({'key': ''})), eng('marginalia').parse_error(503, '', L.table_from({'key': ''})))
check('no credit for the others', eng('brave').credit is None)
# ---- Keenable
o, body = req('keenable', {'key': '', 'mode': 'pro'})
check('keenable: keyless POST, title header, no key header', o.method == 'POST' and o.url == 'https://api.keenable.ai/v1/search/public'
      and o.headers['X-Keenable-Title'] == 'Web (touch-licorice-apps)' and o.headers['X-API-Key'] is None, o.url)
check('keenable: body, page 2 asks for 20', body.get('query') == Q and body.get('max_results') == 20 and body.get('snippet_max_length') == 300
      and body.get('disable_cards') is True and body.get('mode') == 'pro', body)
o, body = req('keenable', {'key': 'KN', 'mode': 'realtime'}, 1)
check('keenable: own key, same title header', o.url == 'https://api.keenable.ai/v1/search' and o.headers['X-API-Key'] == 'KN'
      and o.headers['X-Keenable-Title'] == 'Web (touch-licorice-apps)' and body.get('max_results') == 10 and body.get('mode') == 'realtime', o.url)
_, body = req('keenable', {'key': ''}, 9)
check('keenable: at most 50', body.get('max_results') == 50, body)
KN = {'results': [{'title': f'K{n}', 'url': f'https://k{n}.example/p', 'snippet': f's{n}', 'published_at': '2026-10-23T15:25:41Z'} for n in range(1, 21)]}
its, more = items('keenable', KN, 2)
check('keenable: page 2 = results 11..20', [x['title'] for x in its] == [f'K{n}' for n in range(11, 21)] and its[0]['snippet'] == 's11' and its[0]['site'] == 'k11.example', its[:1])
check('keenable: more until 50', more is True)
_, more = items('keenable', {'results': KN['results'][:7]}, 1)
check('keenable: no more after a short page', more is False)
MD = {'results': [{'title': '**Çay** demleme', 'url': 'https://cay.example/', 'description': '',
                   'snippet': '### Su\n- **Taze** suyla ![demlik](https://i.example/d.png) [demlenen](https://cay.example/x) çay | 91 derece |\n* `ince` belli [bardak](https://c'}]}
its, _ = items('keenable', MD)
check('keenable: markdown taken out', its[0]['title'] == 'Çay demleme' and its[0]['snippet'] == 'Su Taze suyla demlenen çay 91 derece ince belli bardak', its)
its, _ = items('keenable', {'results': [{'title': 'United States Weather Radar | AccuWeather', 'url': 'https://a.example/',
                                         'snippet': 'comprehensions](https://docs.python.org/3/x#y) are for loops | done'}]})
check('keenable: a title keeps its "|" before the site name', its[0]['title'] == 'United States Weather Radar | AccuWeather', its[0]['title'])
check('keenable: a link cut at the snippet start keeps its text', its[0]['snippet'] == 'comprehensions are for loops done', its[0]['snippet'])
check('keenable: every title and url kept', [(x['title'], x['url']) for x in items('keenable', KN)[0]] == [(f'K{n}', f'https://k{n}.example/p') for n in range(1, 21)])
its, _ = items('keenable', {'results': [{'title': 'D', 'url': 'https://d.example/', 'snippet': '', 'description': 'from the description'}, {'title': 'no url'}]})
check('keenable: description when no snippet, no url left out', len(its) == 1 and its[0]['snippet'] == 'from the description', its)
r = eng('keenable').parse(dec(json.dumps({'query': 'x', 'mode': 'pro'})), 1)
check('keenable: an answer without results is an error', len(list(r[0].values())) == 0 and r[1] is False and r[2] == 'Keenable: no results in the answer', r[2])
d = eng('keenable').parse(dec(json.dumps(KN)), 1)[0][1]
check('keenable: date', d.date == '2026-10-23', d.date)
check('keenable: keyless limit', 'free key' in eng('keenable').parse_error(429, '', L.table_from({'key': ''}))
      and eng('keenable').parse_error(429, '', L.table_from({'key': 'KN'})) == 'Keenable: quota used up'
      and eng('keenable').parse_error(401, '', L.table_from({'key': 'KN'})) == 'Keenable: key refused')
check('keenable: no credit', eng('keenable').credit is None)
check('keyless engines name it on the key option', eng('keenable').no_key and eng('marginalia').no_key and eng('tavily').no_key is None)
# ---- details for the preview: the longest text an engine gives, and a date
its, _ = items('exa', {'results': [{'title': 'X', 'url': 'https://x.example/', 'highlights': ['one.', 'two.'], 'publishedDate': '2026-11-02T10:00:00.000Z'}]})
d = eng('exa').parse(dec(json.dumps({'results': [{'title': 'X', 'url': 'https://x.example/', 'highlights': ['one.', 'two.'], 'publishedDate': '2026-11-02T10:00:00.000Z'}]})), 1)[0][1]
check('exa: detail = all highlights, date', d.detail == 'one. two.' and d.date == '2026-11-02', (d.detail, d.date))
d = eng('tavily').parse(dec(json.dumps({'results': [{'title': 'T', 'url': 'https://t.example/', 'content': 'long ' * 100, 'published_date': '2026-10-01'}]})), 1)[0][1]
check('tavily: snippet short, detail whole', len(d.snippet) <= 300 and len(d.detail) > 400 and d.date == '2026-10-01', (len(d.snippet), len(d.detail)))
_, body = req('langsearch', {'key': 'L'}, 1)
check('langsearch: asks for page text', body.get('contents', {}).get('text', {}).get('maxCharacters') == 1500, body)
d = eng('langsearch').parse(dec(json.dumps({'data': {'webPages': {'value': [{'name': 'N', 'url': 'https://n.example/', 'text': 'word ' * 200, 'datePublished': '2026-09-09T00:00:00Z'}]}}})), 1)[0][1]
check('langsearch: text as detail, start as snippet', len(d.snippet) <= 300 and len(d.detail) > 900 and d.date == '2026-09-09', (len(d.snippet), d.date))
d = eng('brave').parse(dec(json.dumps({'web': {'results': [{'title': 'B', 'url': 'https://b.example/', 'description': 'desc', 'extra_snippets': ['more one', 'more two'], 'page_age': '2026-08-08T00:00:00'}]}})), 1)[0][1]
check('brave: extra snippets in the detail', d.detail == 'desc more one more two' and d.date == '2026-08-08', (d.detail, d.date))
o, _ = req('brave', {'key': 'K'})
check('brave: asks for extra snippets', 'extra_snippets=true' in o.url, o.url)
d = eng('marginalia').parse(dec(json.dumps(MG)), 1)[0][1]
check('marginalia: detail = description', d.detail == 'd1' and d.date == '', (d.detail, d.date))
# ---- review fixes
_, more = eng('brave').parse(dec(json.dumps({'query': {'more_results_available': True}, 'web': {'results': brave_one}})), 10) if (brave_one := [{'title': 'B', 'url': 'https://b.example/'}]) else (None, None)
check('brave: no more past offset 9', more is False)
check('entities decoded', Eng.U.text('It&#x27;s&nbsp;a &hellip; &#8217;x&#39;') == "It's a … ’x'", Eng.U.text('It&#x27;s&nbsp;a &hellip; &#8217;x&#39;'))
r = eng('langsearch').parse(dec(json.dumps({'code': 401, 'msg': 'Invalid API key', 'data': None})), 1)
check('langsearch: an error inside a 200 answer', len(list(r[0].values())) == 0 and r[2] == 'LangSearch: key refused', r[2] if len(r) > 2 else None)
check('snippet text keeps letters with byte 0xA0 (à)', Eng.U.text('  thé  à la   carte ') == 'thé à la carte', Eng.U.text('  thé  à la   carte '))

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
