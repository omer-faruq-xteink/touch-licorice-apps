"""The Xteink store's install codes on the app pages (tools/site_catalog.py): read from the store's
listing API when the site is built, shown with a Copy button; an app without a live listing, or a
store that does not answer, gets no box.

  python -I site/test/test_install_code.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', '..', 'tools'))
import site_catalog as S  # noqa: E402

fails = []


def check(ok, what):
    print(('ok    ' if ok else 'FAIL  ') + what)
    if not ok:
        fails.append(what)


LISTED = {
    'aichat': {'listing_id': 'u_a', 'status': 'published', 'live_version': '1.0.0'},
    'inkhome': {'listing_id': 'u_b', 'status': 'published', 'live_version': '1.0.0'},
    'tbr': {'listing_id': 'u_c', 'status': 'in_review'},                 # not live yet
    'notes': {'status': 'published', 'live_version': '1.0.0'},           # no listing id
    'odd': {'listing_id': 'u_d', 'status': 'published', 'live_version': '1.0.0'},
    'down': {'listing_id': 'u_e', 'status': 'published', 'live_version': '1.0.0'},
}
asked = []


def fetch(listing_id):
    asked.append(listing_id)
    if listing_id == 'u_e':
        raise OSError('the store did not answer')
    return {'u_a': {'installCode': '265914'}, 'u_b': {'installCode': 364525}, 'u_d': {'installCode': 'abc'}}[listing_id]


codes = S.install_codes(LISTED, fetch)
check(codes == {'aichat': '265914', 'inkhome': '364525'}, f'codes of the live listings, six digits only: {codes}')
check(sorted(asked) == ['u_a', 'u_b', 'u_d', 'u_e'], f'only live listings asked: {sorted(asked)}')
check(S.install_codes(LISTED, lambda i: (_ for _ in ()).throw(OSError('offline'))) == {}, 'no store: no codes, no error')
check(S.install_codes({}, fetch) == {}, 'no store file: no codes')

E = {'id': 'aichat', 'app_id': 'aichat', 'name': 'AI Chat', 'version': '1.0.0', 'api': '2.39', 'firmware': None,
     'summary': 'Chat.', 'plain': 'Chat.', 'category': 'tools', 'category_name': 'Tools', 'file': 'aichat.xtapp',
     'size': 1000, 'size_text': '1 KB', 'shots': [], 'store': True, 'devices': ['X4 Pro'], 'badge': None,
     'install_code': '265914'}
page = S.app_page(E, '')
check('265914' in page and 'class="storecode"' in page, 'the code on the page, in its box')
check('data-code="265914"' in page and 'Copy' in page, 'a Copy button with the code')
check('the grid button at the top right' in page, 'where to enter it on the reader')
check(page.count('265914') <= 3, f'the code shown once (button and text): {page.count("265914")}')
page = S.app_page(dict(E, install_code=None), '')
check('class="storecode"' not in page, 'no code: no box')

print('\n' + ('all passed' if not fails else f'{len(fails)} FAILED'))
sys.exit(1 if fails else 0)
