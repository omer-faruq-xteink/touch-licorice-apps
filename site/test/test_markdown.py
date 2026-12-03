"""The app pages' Markdown (tools/site_catalog.py render): tables as HTML tables, the rest as before.

  python -I site/test/test_markdown.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools'))
import site_catalog as S  # noqa: E402

fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)[:300]))
    if not cond:
        fails.append(name)


md = """Settings, Search engine: tap an engine.

| engine | key | options |
|---|---|---|
| **LangSearch** (the default) | free: [langsearch.com](https://langsearch.com) | how recent |
| **Marginalia** | none needed | results per site |

After the table.""".split('\n')
h = S.render(md)
check('a table becomes an HTML table in the scrolling box', '<div class="table-scroll"><table>' in h and '</table></div>' in h, h)
check('the header row as th', '<tr><th>engine</th><th>key</th><th>options</th></tr>' in h, h)
check('the --- row is left out', '---' not in h, h)
check('cells keep their markdown (bold, links)', '<td><strong>LangSearch</strong> (the default)</td>' in h and '<a href="https://langsearch.com">langsearch.com</a>' in h, h)
check('two body rows', h.count('<tr><td>') == 2, h)
check('the paragraphs around it stay paragraphs', '<p>Settings, Search engine: tap an engine.</p>' in h and '<p>After the table.</p>' in h and '|' not in h.replace('<table>', ''), h)
check('a line with a | inside a paragraph is not a table', S.render(['Use a | b here.']) == '<p>Use a | b here.</p>', S.render(['Use a | b here.']))
check('lists still work', S.render(['- one', '- two']) == '<ul><li>one</li><li>two</li></ul>')

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
