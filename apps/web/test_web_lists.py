"""Web's lists (gamekit harness as test_web_page.py): the page Menu (Bookmark, Save offline, QR
code, AI), Bookmarks and History (pages, past searches) and the pages saved to read without the
network.

  python -I apps/web/test_web_lists.py
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'test_web_page.py'), encoding='utf-8').read()
exec(_src.split("search('tea'); answer_one()")[0])

down = {'on': False}
_answer2 = answer


def answer(opts):                                          # noqa: F811
    if down['on']:
        return {'status': 503, 'body': '{"error":"down"}'}
    return _answer2(opts)


def menu(label):
    g.tap_label('Menu')
    t = texts()
    assert label in t, (label, t)
    g.tap_label(label)


def open_result(k):
    g.tap(200, A().row_y(k) + 20)
    answer_all()


search('tea'); answer_one()
open_result(1)
check('the page bar has Menu', 'Menu' in texts(), texts()[-5:])
g.tap_label('Menu')
t = texts()
check('Menu: Bookmark, Save offline, QR code, no AI while it is off', all(x in t for x in ('Bookmark', 'Save offline', 'QR code', 'Cancel')) and 'Ask AI' not in t, t)
g.tap_label('Bookmark')
check('bookmarked', str(g.store['bookmarks.txt'] or '').startswith('https://b1.example/\tBrave 1\t2026-12-03'), g.store['bookmarks.txt'])
g.tap_label('Menu')
check('Menu now offers Remove bookmark', 'Remove bookmark' in texts(), texts())
g.tap_label('Cancel')

# Save offline, then a second page
menu('Save offline')
check('saved copy written', 'pages.txt' in g.store and g.store['pages.txt'].startswith('https://b1.example/\tBrave 1'), g.store['pages.txt'] if 'pages.txt' in g.store else None)
g.key('back')
open_result(2)
g.key('back'); g.key('back')
check('Home', screen() == 'home', screen())

# History: pages newest first; Searches
g.tap_label('History')
t = texts()
check('History: pages newest first', screen() == 'list' and t.index('Brave 2') < t.index('Brave 1'), t)
g.tap_label('Searches')
check('History: past searches', 'tea' in texts(), texts())
n = len(requests)
g.tap_label('tea')
check('a past search opens its kept list, no request', screen() == 'results' and len(requests) == n, (screen(), len(requests) - n))
g.key('back')

# Bookmarks: listed, survive a restart, delete
g.restart()
g.tap_label('Bookmarks')
check('Bookmarks list', screen() == 'list' and 'Brave 1' in texts(), texts())
p = where('Brave 1')
hold(p[0] + 5, p[1] + 5)
check('long press: Delete', 'Delete' in texts(), texts())
g.tap_label('Delete')
check('bookmark deleted', 'Brave 1' not in texts() and 'b1.example' not in g.store['bookmarks.txt'], texts())
g.key('back')

# Saved: opens with the network down, no request
down['on'] = True
g.tap_label('Saved')
check('Saved list', 'Brave 1' in texts(), texts())
n = len(requests)
g.tap_label('Brave 1')
t = texts()
check('a saved page opens without the network', screen() == 'page' and len(requests) == n and any(x.startswith('Tea is a drink') for x in t), (len(requests) - n, t[:8]))
g.tap(400, 500)                                         # next page: progress is kept
down['on'] = False
g.tap_label('Menu')
check('a saved page: Links on this page too', 'Links on this page' in texts(), texts())
g.tap_label('Links on this page')
check('it asks the network for the links when tapped', 'linklist=always' in requests[-1]['url'] and len(requests) == n + 1, requests[-1]['url'])
answer_all()
g.key('back')
check('Back: the saved page', screen() == 'page' and any(x.startswith('Tea') or 'tea' in x for x in texts()), texts()[:6])
down['on'] = True
g.key('back')
check('progress kept', '\t2' in g.store['pages.txt'].split('\n')[0], g.store['pages.txt'])
down['on'] = False

# AI on: Menu has Ask AI, and the AI gets the page text without marks
L.execute("__TEST.api.cfg.aion, __TEST.api.cfg.aiprov, __TEST.api.cfg.aikey = true, 'deepseek', 'sk-test'")
g.key('back')
search('tea'); answer_one()
open_result(1)
g.tap_label('Menu')
check('Menu: Ask AI when AI is on', 'Ask AI' in texts(), texts())
g.tap_label('Ask AI')
check('the AI menu', screen() == 'aimenu', screen())
c = L.eval("function() return __TEST.api.AI_content() end")()
check('the AI gets the page as a web page, no marks', 'web page' in str(c.what) and 'Tea is a drink' in str(c.text) and '[[url' not in str(c.text), c and c.text)
# asleep on the AI screens (the session ends, a new one opens): they come back with the conversation
g.store['settings.txt'] = str(g.store['settings.txt'] or '') + '\naion=1\naiprov=deepseek\naikey=sk-test'   # AI on, as saved
L.execute('on_leave()'); g.restart()
check('asleep on the AI menu: the AI menu', screen() == 'aimenu', screen())
g.key('back')
L.execute("local c = __TEST.api.P.test.chat(); c.msgs = { { role = 'user', label = 'Summarize', text = 'Summarize it.' }, "
          "{ role = 'assistant', text = 'Tea is about leaves.' } }")
g.tap_label('Menu'); g.tap_label('Ask AI')
check('the conversation open', screen() == 'chat' and 'Tea is about leaves.' in texts(), (screen(), texts()))
L.execute('on_leave()'); g.restart()
check('asleep on the answer: the answer', screen() == 'chat' and 'Tea is about leaves.' in texts() and '» Summarize' in texts(), (screen(), texts()))
g.key('back')
check('Back from the restored answer: the page', screen() == 'page', screen())
g.store['resume.txt'] = None
g.tap_label('Menu'); g.tap_label('Ask AI')
g.key('back')
check('Back from the AI: the page', screen() == 'page', screen())

g.no_err()
print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
