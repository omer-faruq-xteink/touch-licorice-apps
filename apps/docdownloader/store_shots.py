"""Store screenshots of Doc. Downloader from the offline harness (render.py paints the draw calls):
the links screen with its service tabs, a folder with covers, a search, and a file's page. The links
and lists are made up; the titles are public-domain books; the covers are plain drawn cards.

  python -I apps/docdownloader/store_shots.py      -> dist/store/docdownloader/
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'gamekit'))
from harness import Game  # noqa: E402
import render  # noqa: E402
from PIL import Image, ImageDraw, ImageFont  # noqa: E402

OUT = os.path.join(ROOT, 'dist', 'store', 'docdownloader')
os.makedirs(OUT, exist_ok=True)

STUBS = open(os.path.join(HERE, 'test_docdownloader.py'), encoding='utf-8').read().split("STUBS = r'''")[1].split("'''")[0]
# every decoded picture is a cover card; its key names which one
STUBS = STUBS.replace("local img = { width = 60, height = 90 }",
                      "local img = { width = (opts and opts.max_w) or 60, height = (opts and opts.max_h) or 84, key = 'cover-' .. (tostring(data):match('^JPEG(%d)') or '1') .. ((opts and opts.max_w or 60) > 100 and '-L' or '') }")


def card(w, h, title, shade):
    im = Image.new('L', (w, h), shade)
    d = ImageDraw.Draw(im)
    d.rectangle([2, 2, w - 3, h - 3], outline=0, width=max(2, w // 30))
    d.rectangle([w // 8, h // 6, w - w // 8, h // 6 + h // 40], fill=0)
    d.rectangle([w // 8, h - h // 4, w - w // 8, h - h // 4 + h // 60], fill=0)
    f = ImageFont.truetype(render.FONT_DIR + 'segoeuib.ttf', max(9, w // 9))
    y = h // 3
    for word in title.split():
        tw = d.textlength(word, font=f)
        d.text(((w - tw) / 2, y), word, fill=0, font=f)
        y += int(f.size * 1.25)
    return im


TITLES = ['Alice in Wonderland', 'Frankenstein', 'Sherlock Holmes', 'Pride and Prejudice']
for i, t in enumerate(TITLES, 1):
    render.image_for(f'cover-{i}', card(60, 84, t, 200 if i % 2 else 230))
    render.image_for(f'cover-{i}-L', card(300, 420, t, 200 if i % 2 else 230))


def before(g):
    render.before(g)
    import json
    g.L.globals().ctx.json = g.L.table_from({'decode': lambda _s, s: g.L.table_from(json.loads(s))})


g = Game(HERE, stubs=STUBS, before_load=before)
L = g.L
ctx = L.globals().ctx
fs = L.globals().files_store
YLINK = 'https://disk.yandex.com/d/CourseNotes'
fs['links.txt'] = ('yandex = Course notes | ' + YLINK + '\n'
                   'yandex = Reading group | https://yadi.sk/d/ReadingGroup\n'
                   'gdrive = Classics | https://drive.google.com/drive/folders/1Classics\n'
                   'webdav = Koofr books | https://app.koofr.net/dav/Koofr/Books/ | me@example.com;app-password\n')
S = L.eval('__TEST.mods.store')
key = S.key(YLINK)
S.begin(ctx, key)
S.dir(ctx, key, '/')
S.add(ctx, key, '/Reading list.txt', 4200)
S.dir(ctx, key, '/Classics')     # the folder index: each folder's files follow its entry
books = ['Alice in Wonderland - Lewis Carroll.epub', 'Frankenstein - Mary Shelley.epub',
         'The Adventures of Sherlock Holmes - Arthur Conan Doyle.epub', 'Pride and Prejudice - Jane Austen.epub',
         'Moby Dick - Herman Melville.epub', 'Dracula - Bram Stoker.epub']
for i, n in enumerate(books):
    S.add(ctx, key, '/Classics/' + n, 180000 + i * 97000)
for i in range(1, 13):
    S.dir(ctx, key, f'/Week {i:02d}')
    S.add(ctx, key, f'/Week {i:02d}/Lecture notes week {i:02d}.pdf', 420000 + i * 1000)
    S.add(ctx, key, f'/Week {i:02d}/Exercises week {i:02d}.pdf', 120000 + i * 1000)
S.commit(ctx, key)
# the covers of the Classics folder are already on the card
for i, n in enumerate(books[:4], 1):
    fs['cov-' + key + '-' + S.key('/Classics/' + n) + '.jpg'] = f'JPEG{i}'
g.restart()
# the file page asks Yandex for the large cover: a made-up answer and picture (Frankenstein's card)
L.execute('''net_answer = function(opts)
  if opts.url:find('cloud%-api') then
    local size = opts.url:match('preview_size=(%w+)') or 'S'
    return { ok = true, status = 200, body = '{"preview": "https://prev.example/p?size=' .. size .. '"}' }
  end
  if opts.url:find('size=L', 1, true) then return { ok = true, status = 200, body = 'JPEG2' } end
  return { ok = true, status = 404, body = '' }     -- other books: no cover
end''')


def rec(label):
    r = {str(k): v for k, v in g.recs().items()}
    return r[label]


def tap_text(label):
    x, y = rec(label)
    g.tap(x + 3, y + 5)


def shot(n):
    g.draw()                              # covers are asked for while drawing
    L.execute('run_timers()')
    render.shot(g, os.path.join(OUT, f'docdownloader-screenshot-{n:02d}-480x800.png'))


shot(1)                                   # the links: service tabs and titles
tap_text('Course notes')
tap_text('Classics')
shot(2)                                   # a folder with covers
g.tap(240, 52 + 8 + 20)
L.eval("function(s) inputs[#inputs].fn(ctx, s) end")('notes week')
L.execute("__TEST.mods.covers.set_mode('off')")
g.key('back')
g.key('back')
g.tap(240, 52 + 8 + 20)
L.eval("function(s) inputs[#inputs].fn(ctx, s) end")('lecture week 1')
shot(3)                                   # a search across the whole link
g.key('back')
tap_text('Classics')
L.execute("__TEST.mods.covers.set_mode('folders')")
tap_text('Frankenstein - Mary Shelley.epub')
shot(4)                                   # a file's page
print('ok', OUT)
