"""A store listing cover (1200x675): the app's icon, its name and three short lines on the left, one
of its screenshots in a reader frame on the right. Writes store/covers/<app>-cover-1200x675.png.

  python -I tools/store_cover.py APP SHOT.png "Name" "line 1" "line 2" "line 3"
"""
import os, sys
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
F = 'C:/Windows/Fonts/'


def cover(app, shot, name, lines):
    im = Image.new('RGB', (1200, 675), 'white')
    d = ImageDraw.Draw(im)
    big = os.path.join(ROOT, 'dist', 'store', app, f'{app}-store-icon-512.png')     # from store_export.py
    src = big if os.path.exists(big) else os.path.join(ROOT, 'apps', app, 'icon.png')
    icon = Image.open(src).convert('L').resize((128, 128), Image.LANCZOS)
    im.paste(icon, (120, 170))
    d.text((92, 400), name, font=ImageFont.truetype(F + 'segoeuib.ttf', 66), fill='black')
    sub = ImageFont.truetype(F + 'segoeui.ttf', 33)
    for i, ln in enumerate(lines):
        d.text((95, 488 + i * 46), ln, font=sub, fill=(85, 85, 85))
    d.rounded_rectangle((722, 35, 1102, 663), radius=46, fill='black')
    s = Image.open(shot).convert('L').resize((336, 560), Image.LANCZOS)
    im.paste(s, (744, 57))
    out = os.path.join(ROOT, 'store', 'covers', f'{app}-cover-1200x675.png')
    im.save(out)
    return out


if __name__ == '__main__':
    print(cover(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]))
