"""Web's storage formats (src/store.lua) under Lua 5.4 (lupa): search.txt, bookmarks / history
lists, the saved result lists of the last N searches, and telling an address from a query.

  python -I apps/web/test_store.py
"""
import os
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
L = lua54.LuaRuntime(unpack_returned_tuples=True)
S = L.execute(open(os.path.join(HERE, 'src', 'store.lua'), encoding='utf-8').read())
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


T = lambda d: L.table_from(d, recursive=True)
vals = lambda t: list(t.values()) if t else []

# ---- search.txt
t = S.parse_search('')
check('search: defaults', t.engine == 'langsearch' and t.keep == 10)
t = S.parse_search('engine=brave\nkeep=4\nbrave.key=abc\ntavily.topic=news\nbad line\nkeep2=x\n')
check('search: parsed', t.engine == 'brave' and t.keep == 4 and t.brave.key == 'abc' and t.tavily.topic == 'news', (t.engine, t.keep))
t2 = S.parse_search(S.search_text(t))
check('search: round trip', t2.engine == 'brave' and t2.keep == 4 and t2.brave.key == 'abc' and t2.tavily.topic == 'news')
check('search: keep clamped 1..30', S.parse_search('keep=99').keep == 30 and S.parse_search('keep=0').keep == 1 and S.parse_search('keep=x').keep == 10)
check('search: newline in a value cannot break the file', S.parse_search(S.search_text(T({'engine': 'exa', 'keep': 10, 'exa': {'key': 'a\nengine=brave'}}))).engine == 'exa')

# ---- lists
items = T([{'url': 'https://a.org/1', 'title': 'One\twith tab', 'day': '2026-12-03'}, {'url': 'https://b.org/', 'title': 'Two\nlines', 'day': '2026-12-02'}])
back = vals(S.parse_list(S.list_text(items)))
check('list: round trip, tabs and newlines become spaces', [(x.url, x.title, x.day) for x in back] == [('https://a.org/1', 'One with tab', '2026-12-03'), ('https://b.org/', 'Two lines', '2026-12-02')], [(x.url, x.title) for x in back])
pushed = vals(S.push(S.parse_list(S.list_text(items)), T({'url': 'https://b.org/', 'title': 'Two again', 'day': '2026-12-04'}), 2))
check('push: newest first, no duplicate', [x.url for x in pushed] == ['https://b.org/', 'https://a.org/1'] and pushed[0].title == 'Two again', [x.url for x in pushed])
pushed = vals(S.push(S.parse_list(S.list_text(items)), T({'url': 'https://c.org/', 'title': 'C', 'day': 'd'}), 2))
check('push: capped', [x.url for x in pushed] == ['https://c.org/', 'https://a.org/1'])
ex = vals(S.parse_list(S.list_text(T([{'url': 'https://a.org/', 'title': 'A', 'day': 'd', 'extra': '3'}]))))
check('list: a 4th field (saved pages: the page reached)', ex[0].extra == '3' and vals(S.parse_list('https://x/\tX\td\n'))[0].extra == '', ex[0].extra)
check('history caps', S.PAGES == 100 and S.SEARCHES == 30)

# ---- saved result lists
r = T({'query': 'green tea', 'engine': 'brave', 'day': '2026-12-03', 'page': 2, 'has_more': True,
       'items': [{'title': 'T1', 'url': 'https://t.org/1', 'site': 't.org', 'snippet': 'one\ttwo'}, {'title': 'T2', 'url': 'https://t.org/2', 'site': 't.org', 'snippet': ''}]})
r2 = S.parse_result(S.result_text(r))
check('result: round trip', r2.query == 'green tea' and r2.engine == 'brave' and r2.page == 2 and r2.has_more is True
      and [x.title for x in vals(r2['items'])] == ['T1', 'T2'] and vals(r2['items'])[0].snippet == 'one two', r2.query)
r3 = S.parse_result(S.result_text(T({'query': 'q', 'engine': 'exa', 'day': 'd', 'page': 1, 'has_more': False,
    'items': [{'title': 'T', 'url': 'https://t.org/', 'site': 't.org', 'snippet': 's', 'detail': 'long\ttext', 'date': '2026-11-02'}]})))
check('result: detail and date kept', vals(r3['items'])[0].detail == 'long text' and vals(r3['items'])[0].date == '2026-11-02')
check('result: bad text gives nil', S.parse_result('') is None and S.parse_result('garbage') is None)

idx = S.parse_index('')
files = []
for q in ('a', 'b', 'c'):
    idx, f, dropped = S.keep_result(idx, T({'query': q, 'engine': 'brave', 'day': 'd'}), 3)
    files.append(f)
    check(f'keep {q}: nothing dropped', len(vals(dropped)) == 0)
check('keep: files r1..r3', files == ['r1.txt', 'r2.txt', 'r3.txt'], files)
idx, f, dropped = S.keep_result(idx, T({'query': 'd', 'engine': 'brave', 'day': 'd'}), 3)
check('keep: 4th drops the oldest and reuses its file (not listed for deletion)', vals(dropped) == [] and f == 'r1.txt' and [e.query for e in vals(idx)] == ['d', 'c', 'b'], (vals(dropped), f, [e.query for e in vals(idx)]))
idx, f, dropped = S.keep_result(idx, T({'query': 'b', 'engine': 'brave', 'day': 'd2'}), 3)
check('keep: same query again reuses its file, moves to the top', f == 'r2.txt' and len(vals(dropped)) == 0 and [e.query for e in vals(idx)] == ['b', 'd', 'c'], (f, [e.query for e in vals(idx)]))
idx, f, dropped = S.keep_result(idx, T({'query': 'b', 'engine': 'exa', 'day': 'd'}), 3)
check('keep: same query with another engine is another list', f == 'r3.txt' and vals(dropped) == [] and [(e.query, e.engine) for e in vals(idx)] == [('b', 'exa'), ('b', 'brave'), ('d', 'brave')], (f, vals(dropped)))
idx2 = S.parse_index(S.index_text(idx))
check('index: round trip', [(e.file, e.query, e.engine) for e in vals(idx2)] == [(e.file, e.query, e.engine) for e in vals(idx)])
# N lowered from 5 to 2: three lists go
big = S.parse_index('')
for q in 'abcde':
    big, f, dropped = S.keep_result(big, T({'query': q, 'engine': 'brave', 'day': 'd'}), 5)
big, dropped = S.trim_index(big, 2)
check('lowering N drops the oldest lists', [e.query for e in vals(big)] == ['e', 'd'] and sorted(vals(dropped)) == ['r1.txt', 'r2.txt', 'r3.txt'], ([e.query for e in vals(big)], vals(dropped)))

# ---- address or query
check('address: host/path gets https', S.is_address('en.wikipedia.org/wiki/Tea') == 'https://en.wikipedia.org/wiki/Tea')
check('address: http kept', S.is_address('http://x.org') == 'http://x.org' and S.is_address('  https://x.org/a?b=1 ') == 'https://x.org/a?b=1')
check('address: words are a query', S.is_address('green tea') is None and S.is_address('tea') is None and S.is_address('e.g. tea') is None)
check('address: a bare domain', S.is_address('example.com') == 'https://example.com')
check('address: file names are queries', S.is_address('node.js') is None and S.is_address('README.md') is None and S.is_address('index.html') is None
      and S.is_address('vue.js') is None, (S.is_address('node.js'), S.is_address('README.md')))
check('address: a port', S.is_address('example.com:8080/x') == 'https://example.com:8080/x', S.is_address('example.com:8080/x'))
check('address: version-like text is a query', S.is_address('python 3.12') is None and S.is_address('3.14') is None)

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
