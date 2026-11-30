"""Folder names shown to the user: a copy installed from the Xteink store has a store-issued app_id
(u-xxxxxxxx), so its folders are AppFiles/u-xxxxxxxx and XTApps/u-xxxxxxxx/files, not the app's
own name. kit.files_dir / kit.storage_dir give the real ones (from ctx.files.path), and no app
writes "AppFiles/<name>" or "XTApps/<name>" in a string except as their fallback.

  python -I tools/gamekit/test_folders.py
"""
import glob, os, re
from lupa import lua54

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
fails = []


def check(name, cond, info=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


def kit_with(files):
    L = lua54.LuaRuntime(unpack_returned_tuples=True)
    L.execute('ctx = {}')
    if files is not None:
        L.globals().ctx.files = L.table_from(files)
    kit = L.execute(open(os.path.join(HERE, 'gamekit.lua'), encoding='utf-8').read())
    return kit


k = kit_with({'path': '/AppFiles/u-85cf001e'})
check('store copy: files dir', k.files_dir('AppFiles/calendar') == 'AppFiles/u-85cf001e', k.files_dir('AppFiles/calendar'))
check('store copy: storage dir', k.storage_dir('XTApps/calendar/files') == 'XTApps/u-85cf001e/files',
      k.storage_dir('XTApps/calendar/files'))
k = kit_with({'path': '/AppFiles/calendar'})
check('own id: files dir', k.files_dir('x') == 'AppFiles/calendar')
check('own id: storage dir', k.storage_dir('x') == 'XTApps/calendar/files')
k = kit_with(None)
check('no ctx.files: fallbacks', k.files_dir('AppFiles/tasks') == 'AppFiles/tasks' and k.storage_dir('XTApps/tasks/files') == 'XTApps/tasks/files')
k = kit_with({'path': ''})
check('empty path: fallbacks', k.files_dir('A') == 'A' and k.storage_dir('B') == 'B')

# no hand-written folder names in the apps' strings (comments and the helpers' fallbacks aside)
FALLBACK = re.compile(r"(files_dir|storage_dir)\(\s*'[^']*'\s*\)")
bad = []
for p in sorted(glob.glob(os.path.join(ROOT, 'apps', '*', 'src', '*.lua'))):
    for n, line in enumerate(open(p, encoding='utf-8'), 1):
        code = re.sub(r'--.*$', '', line) if not re.search(r"['\"][^'\"]*--", line) else line
        code = FALLBACK.sub('', code)
        if re.search(r'\bF?\.?path\b.*\bor\b|folder = ', code):   # already a fallback of ctx.files.path
            continue
        if re.search(r"['\"][^'\"\n]*(AppFiles/|XTApps/)", code):
            bad.append(f'{os.path.relpath(p, ROOT)}:{n}: {line.strip()[:90]}')
check('no fixed AppFiles/XTApps names in app strings', not bad, '\n  ' + '\n  '.join(bad))

print('\n' + ('ALL PASS' if not fails else f'{len(fails)} FAILED: ' + ', '.join(fails)))
raise SystemExit(1 if fails else 0)
