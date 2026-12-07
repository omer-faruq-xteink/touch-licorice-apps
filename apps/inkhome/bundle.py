"""Bundle Reading Home into index.lua (tools/gamekit/gamekit.lua + src/*.lua), and write
data/icons.txt: our apps' icons at 48 px as base64 1-bit PNGs ("app_id \t display name \t png"),
so the home screen draws a pinned app's icon from its own package (a few ms) instead of asking the
host (about 230 ms an icon on the reader, 2026-12-07).

  python apps/inkhome/bundle.py
"""
import base64, io, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
APPS = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(os.path.dirname(APPS), 'tools', 'gamekit'))
import bundle  # noqa: E402

SIZE = 48


def icons():
    from PIL import Image
    rows = []
    for app in sorted(os.listdir(APPS)):
        d = os.path.join(APPS, app)
        icon, man = os.path.join(d, 'icon.png'), os.path.join(d, 'manifest.json')
        if app == 'inkhome' or not (os.path.isfile(icon) and os.path.isfile(man)):
            continue
        m = json.load(open(man, encoding='utf-8'))
        img = Image.open(icon).convert('L').resize((SIZE, SIZE), Image.LANCZOS)
        img = img.point(lambda v: 0 if v < 160 else 255).convert('1')
        buf = io.BytesIO()
        img.save(buf, 'PNG', optimize=True)
        name = str(m.get('display_name', app)).replace('\t', ' ')
        rows.append(f"{m.get('app_id', app)}\t{name}\t{base64.b64encode(buf.getvalue()).decode('ascii')}")
    os.makedirs(os.path.join(HERE, 'data'), exist_ok=True)
    out = os.path.join(HERE, 'data', 'icons.txt')
    text = '\n'.join(rows) + '\n'
    old = open(out, encoding='utf-8').read() if os.path.exists(out) else None
    if text != old:
        open(out, 'w', encoding='utf-8', newline='\n').write(text)
    print(f'inkhome: data/icons.txt {len(rows)} icons, {len(text)} B ({"updated" if text != old else "unchanged"})')


if __name__ == '__main__':
    icons()
    bundle.bundle(HERE)
