"""Web: the cases the review found (gamekit harness as test_web_page.py): More results after a page
was opened while it loaded, a past search not changing the engine, Back after more than 5 links,
where Back goes from the engine page and from results opened in History, the saved page's place
kept when the app is left, Back cancelling the page it leaves, a request that never answers, a
link without a title, the key check on Again.

  python -I apps/web/test_web_fixes.py
"""
import json, os, urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'test_web_page.py'), encoding='utf-8').read()
exec(_src.split("search('tea'); answer_one()")[0])


def open_result(k):
    g.tap(200, A().row_y(k) + 20)


# ---- 1: More results after a page was opened while the next page loaded
search('tea'); answer_one()
g.tap_label('Next')                                      # offset=1 asked, not answered yet
check('more asked', 'offset=1' in requests[-1]['url'])
open_result(1)                                           # drops the request
answer_all()
g.key('back')
n = len(requests)
g.tap_label('Next')
check('More results still works after that', len(requests) == n + 1 and 'offset=1' in requests[-1]['url'], (len(requests) - n, requests[-1]['url']))
answer_one()
g.key('back')

# ---- 2: a past search from History keeps the chosen engine
L.execute("store['search.txt'] = 'engine=marginalia\\nkeep=10\\nbrave.key=BK\\n'")
g.restart()
g.tap_label('History'); g.tap_label('Searches')
L.execute("store['saved.txt'] = ''")                    # its list gone: it searches again with its own engine
g.restart()
g.tap_label('History'); g.tap_label('Searches')
g.tap_label('tea')
check('the search went to its own engine', 'api.search.brave.com' in requests[-1]['url'], requests[-1]['url'])
answer_one()
check('the chosen engine is unchanged', str(A().sc().engine) == 'marginalia', str(A().sc().engine))

# ---- 6: Back from results opened in History goes back to the list
g.key('back')
check('Back from those results: the list', screen() == 'list', screen())
g.key('back')

# ---- 3: Back after more than 5 links ends at the results (each linked page links on)
_answer3 = answer


def answer(opts):                                          # noqa: F811
    u = urllib.parse.urlsplit(opts['url'])
    q = dict(urllib.parse.parse_qsl(u.query))
    if u.netloc == 'w.example' and q.get('url', '').startswith('https://hist.example/'):
        n = int(q['url'].rstrip('/').split('/')[-1] or 0) if q['url'].rstrip('/').split('/')[-1].isdigit() else 0
        return {'status': 200, 'body': json.dumps({'url': q['url'], 'text': f'Linked page {n} with more[[url:1]].',
                                                   'links': [{'t': 'more', 'u': f'https://hist.example/{n + 1}'}]})}
    return _answer3(opts)



L.execute("store['search.txt'] = 'engine=brave\\nkeep=10\\nbrave.key=BK\\n'")
g.restart()
search('tea'); answer_one()
open_result(1); answer_all()
for _ in range(6):
    ms = marks()
    g.tap(ms[0][0] + 10, ms[0][1] + 6)
    p = where('Open'); g.tap(p[0] + 5, p[1] + 5)
    answer_all()
for _ in range(7):
    if screen() != 'page':
        break
    g.key('back')
check('after 6 links Back ends at the results', screen() == 'results', screen())

# ---- Back is instant: the last 2 pages behind keep their laid-out lines; older ones are laid out again
L.execute("store['search.txt'] = 'engine=brave\\nkeep=10\\nbrave.key=BK\\n'")
g.restart()
search('tea'); answer_one()
open_result(1); answer_all()
for _ in range(3):                                          # three link pages deep
    ms = marks()
    g.tap(ms[0][0] + 10, ms[0][1] + 6)
    p = where('Open'); g.tap(p[0] + 5, p[1] + 5)
    answer_all()
st = L.eval("function() local t = {}; for i, pg in ipairs(__TEST.api.stack()) do t[i] = pg.lines ~= nil end; return t end")()
check('the 2 pages just behind keep their lines, older ones not', list(st.values()) == [False, True, True], list(st.values()))
b0 = int(A().builds())
g.key('back')
check('Back to the page just behind: no new layout', int(A().builds()) == b0 and A().PG().lines is not None, (int(A().builds()) - b0))
g.key('back'); g.key('back')
check('further back: laid out again', int(A().builds()) > b0, int(A().builds()) - b0)
g.key('back')

# ---- 8: Back drops the request of the page it leaves
open_result(1); answer_all()
ms = marks()
g.tap(ms[0][0] + 10, ms[0][1] + 6)
p = where('Open'); g.tap(p[0] + 5, p[1] + 5)        # the linked page's read is in flight
g.key('back')
check('Back cancels the left page\'s request', A().busy() is None, A().busy())
answer_all()
g.key('back')

# ---- 9: a request that never answers
open_result(2)
g.advance(80000)
g.tap(240, 400)                                          # any input runs the queue's timeout check
t = texts()
check('no answer: an error, not "Getting the page" forever', not any('Getting the page' in x for x in t) and any('No page text' in x for x in t), t[:8])
g.key('back')
L.execute('pending_fn = nil')

# ---- 5: Back from the engine page goes back where it was opened
g.key('back')
g.tap(W - 40 if (W := 480) else 440, 20)                 # the engine label on Home
check('engine page from Home', screen() == 'engine', screen())
g.key('back')
check('Back: Home', screen() == 'home', screen())

# ---- RF2: Again on a list whose engine has no key any more
search('tea'); answer_one()
L.execute("store['search.txt'] = 'engine=brave\\nkeep=10\\n'")
L.execute("__TEST.api.reload_search()")
n = len(requests)
g.tap_label('Again')
check('Again with no key: the engine page, nothing sent', screen() == 'engine' and len(requests) == n, (screen(), len(requests) - n))
g.key('back')

# ---- 7: the place in a saved page is kept when the app is left
L.execute("store['search.txt'] = 'engine=brave\\nkeep=10\\nbrave.key=BK\\n'")
g.restart()
search('tea'); answer_one()
open_result(1); answer_all()
g.tap_label('Menu'); g.tap_label('Save offline')
g.tap(400, 500); g.tap(400, 500)                         # page 3
L.execute('on_leave()')
check('place kept on leaving', g.store['pages.txt'].split('\n')[0].endswith('\t3'), g.store['pages.txt'])

# ---- 12: a link whose title is JSON null
title = L.eval("function() return __TEST.api.link_title({ t = ctx.json.null or {}, u = 'https://x.example/' }) end")()
check('a null link title: the address', title == 'https://x.example/', title)

g.no_err()
print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
