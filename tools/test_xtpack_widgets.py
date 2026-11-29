"""xtpack.py and the manifest's "widgets" (API 2.25, section 33): a layout file is checked (a JSON
object of at most 8192 bytes and 48 nodes) and packed into the data section under its name; a
bad declaration is refused.

  python -I tools/test_xtpack_widgets.py
"""
import json, os, shutil, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
import xtpack  # noqa: E402

captured = {}
real = xtpack.build_container


def spy(man, pubkey, code_files, data_files, icons=None):
    captured['data'] = [n for n, _ in data_files]
    return real(man, pubkey, code_files, data_files, icons)


xtpack.build_container = spy


def make(nodes=2, layout_name='quote_2x2.json', widget_id='quote'):
    d = tempfile.mkdtemp()
    man = {'app_id': 'wtest', 'display_name': 'W', 'version': '1.0.0', 'entry': 'index.lua', 'api': '2.33',
           'permissions': [], 'widgets': [{'id': widget_id, 'name': 'Quote', 'layouts': {'2x2': layout_name}}]}
    json.dump(man, open(os.path.join(d, 'manifest.json'), 'w'))
    open(os.path.join(d, 'index.lua'), 'w').write('function on_load() end\n')
    layout = {'nodes': [{'type': 'text', 'x': 10, 'y': 10 + i, 'w': 100, 'h': 20, 'field': 'text'} for i in range(nodes)]}
    json.dump(layout, open(os.path.join(d, layout_name.replace('/', '_')), 'w'))
    return d


d = make()
try:
    xtpack.pack(d, os.path.join(d, 'out.xtapp'))
    assert 'quote_2x2.json' in captured['data'], captured
finally:
    shutil.rmtree(d)

for kw, why in (({'nodes': 49}, '49 nodes'), ({'widget_id': 'Bad-Id'}, 'a bad id'), ({'layout_name': 'sub/q.json'}, 'a path with a folder')):
    d = make(**kw)
    try:
        try:
            xtpack.pack(d, os.path.join(d, 'out.xtapp'))
            raise AssertionError('accepted ' + why)
        except SystemExit:
            pass
    finally:
        shutil.rmtree(d)
print('xtpack: widgets OK')
