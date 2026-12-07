"""Store screenshots from the offline harness: record every draw call of an on_draw and paint it with
PIL at 480x800, with real proportional fonts (the stub fonts then measure with them too, so the app
lays out its text as it would on the reader). Pictures the stubs make are painted from PIL images
by key.

    from harness import Game
    import render
    g = Game('apps/x', before_load=render.before)      # or call render.before(g) from your own before_load
    render.image_for('cover-b1', pil_image)            # what a stub image { key = 'cover-b1' } shows
    render.shot(g, 'dist/store/x/x-screenshot-01-480x800.png')
"""
from PIL import Image, ImageDraw, ImageFont

W, H = 480, 800
FONT_DIR = 'C:/Windows/Fonts/'
SIZES = {'small': 17, 'medium': 20, 'large': 26}
_fonts, _images = {}, {}


def font(px, bold=False):
    k = (px, bold)
    if k not in _fonts:
        _fonts[k] = ImageFont.truetype(FONT_DIR + ('segoeuib.ttf' if bold else 'segoeui.ttf'), px)
    return _fonts[k]


def measure(px, s):
    return int(round(font(int(px)).getlength(str(s))))


def image_for(key, im):
    _images[key] = im


RECORDER = r'''
rec = {}
local inner = gg
gg = setmetatable({}, { __index = function(_, k)
  return function(self, ...) rec[#rec + 1] = table.pack(k, ...); return inner[k](inner, ...) end
end })
local function rfont(name, px, lh)
  local f = { px = px, line_height = lh }
  f.measure = function(self, s) return py_measure(px, s) end
  return f
end
ctx.fonts = { small = rfont('small', %(small)d, 20), medium = rfont('medium', %(medium)d, 24), large = rfont('large', %(large)d, 30) }
ctx.fonts.size = function(self, n) return rfont('size', math.floor(n * 0.8), n) end
''' % SIZES


def before(g):
    g.L.globals().py_measure = measure
    g.L.execute(RECORDER)


def _calls(g):
    g.L.execute('rec = {}')
    g.draw()
    out = []
    for c in g.L.globals().rec.values():
        n = int(c['n'])
        out.append([c[i] for i in range(1, n + 1)])
    return out


def _opt(o, k, d=None):
    if o is None or not hasattr(o, '__getitem__') or isinstance(o, (int, float, str)):
        return d
    try:
        v = o[k]
    except Exception:
        return d
    return d if v is None else v


def paint(calls):
    im = Image.new('L', (W, H), 255)
    d = ImageDraw.Draw(im)
    for c in calls:
        k, a = str(c[0]), c[1:]
        o = a[-1] if a and not isinstance(a[-1], (int, float, str)) else None
        col = 255 if _opt(o, 'color') in (0, 'white') else 0
        lw = int(_opt(o, 'line_width', 1))
        if k == 'clear':
            d.rectangle((0, 0, W, H), fill=255)
        elif k == 'text':
            x, y, s = a[0], a[1], str(a[2])
            f = _opt(o, 'font')
            px = int(_opt(f, 'px', SIZES['medium'])) if f is not None else SIZES['medium']
            # Segoe UI has more room above its letters than the reader's fonts: lift it a little
            d.text((x, y - round(px * 0.12)), s, font=font(px, bool(_opt(o, 'bold', False))), fill=col)
        elif k == 'rect':
            x, y, w, h = a[0:4]
            box = (x, y, x + w - 1, y + h - 1)
            r = int(_opt(o, 'radius', 0))
            if _opt(o, 'fill', False):
                d.rounded_rectangle(box, radius=r, fill=col)
            else:
                d.rounded_rectangle(box, radius=r, outline=col, width=lw)
        elif k == 'circle':
            x, y, r = a[0:3]
            if _opt(o, 'fill', False):
                d.ellipse((x - r, y - r, x + r, y + r), fill=col)
            else:
                d.ellipse((x - r, y - r, x + r, y + r), outline=col, width=lw)
        elif k == 'arc':
            x, y, r, a0, a1 = a[0:5]
            d.arc((x - r, y - r, x + r, y + r), a0, a1, fill=col, width=lw)
        elif k == 'line':
            d.line(a[0:4], fill=col, width=lw)
        elif k in ('polygon', 'polyline'):
            t = a[0]
            pts = [t[i] for i in range(1, len(t) + 1)]
            xy = list(zip(pts[0::2], pts[1::2]))
            if k == 'polygon' and _opt(o, 'fill', False):
                d.polygon(xy, fill=col)
            elif k == 'polygon':
                d.polygon(xy, outline=col, width=lw)
            else:
                d.line(xy, fill=col, width=lw)
        elif k == 'pattern':
            x, y, w, h = a[0:4]
            step = 4 if int(_opt(o, 'density', 20)) <= 25 else 3
            for yy in range(int(y) + 1, int(y + h), step):
                for xx in range(int(x) + 1 + (yy // step) % 2 * (step // 2), int(x + w), step):
                    d.point((xx, yy), fill=0)
        elif k == 'image':
            m, x, y = a[0], a[1], a[2]
            w = int(_opt(o, 'w', _opt(m, 'width', 48)))
            h = int(_opt(o, 'h', _opt(m, 'height', 48)))
            key = str(_opt(m, 'key', ''))
            src = _images.get(key)
            if src is None and key.startswith('b64:'):
                import base64, io
                src = _images[key] = Image.open(io.BytesIO(base64.b64decode(key[4:])))
            if src is None:
                d.rectangle((x, y, x + w - 1, y + h - 1), outline=0, width=2)
            else:
                im.paste(src.convert('L').resize((w, h), Image.LANCZOS), (int(x), int(y)))
    return im


def shot(g, path, scale=1):
    im = paint(_calls(g))
    if scale != 1:
        im = im.resize((W * scale, H * scale), Image.NEAREST)
    im.save(path)
    return path
