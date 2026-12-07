"""Store screenshots of AI Chat, drawn from the offline harness with made-up answers: a chat, the
list of chats, Ask AI on a passage (the ready questions) and its answer. Writes
dist/store/aichat/aichat-screenshot-0N-480x800.png.

  python -I apps/aichat/store_shots.py
"""
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'gamekit'))
from harness import Game  # noqa: E402
from lupa import lua54  # noqa: E402
import render  # noqa: E402

OUT = os.path.join(ROOT, 'dist', 'store', 'aichat')
os.makedirs(OUT, exist_ok=True)

ANSWERS = [
    'Start with The Hobbit: it is short and light, and it sets up Middle-earth, Bilbo and the Ring.\n\n'
    'Then read The Lord of the Rings in order: The Fellowship of the Ring, The Two Towers and The Return '
    'of the King. The appendices at the end are optional, but they answer many questions about the history '
    'behind the story.\n\n'
    'Leave The Silmarillion for later. It covers the ages before The Hobbit and reads more like a book of '
    'legends than a novel, so it is easier once you know the world. Unfinished Tales and The Children of '
    'Hurin can follow if you want more.',
    'An e-ink screen reflects light like paper instead of shining it at you, so it is easier on the eyes '
    'and readable in sunlight. It only uses power when the picture changes, which is why a charge lasts weeks.',
    'A short sourdough schedule: feed the starter in the morning, mix the dough in the afternoon, fold it '
    'every 30 minutes for two hours, shape it, and let it rise in the fridge overnight. Bake at 250 C.',
    'Ishmael is saying that he goes to sea whenever he feels low: "a damp, drizzly November in my soul".\n\n'
    'The images are gloomy on purpose: a grim mouth, rainy weather, a season of endings. Instead of giving '
    'in to that mood, he treats the ocean as his cure, almost like medicine.\n\n'
    'It also sets the tone of the whole book: a narrator who is restless and a little wry about himself, '
    'and a pull towards the sea that he cannot quite explain. Many readers see it as the first sign of the '
    'book\'s larger questions about why people are drawn to danger.',
]
sent = []


def to_py(v):
    if lua54.lua_type(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [to_py(v[k]) for k in sorted(keys)]
    return {k: to_py(v[k]) for k in keys}


def py_request(url, body):
    sent.append(json.loads(str(body)))
    text = ANSWERS[min(len(sent), len(ANSWERS)) - 1]
    return 200, json.dumps({'content': [{'type': 'text', 'text': text}], 'stop_reason': 'end_turn'})


STUBS = r'''
files = {}
ctx.files = {
  path = '/AppFiles/aichat',
  read = function(self, n, off, len) local d = files[n]; if not d then return nil, 'not_found' end; off, len = off or 0, len or 65536; return d:sub(off + 1, off + len) end,
  write = function(self, n, d) files[n] = d; return true end,
  remove = function(self, n) files[n] = nil; return true end,
  exists = function(self, n) return files[n] ~= nil end,
}
ctx.json = { null = {}, encode = function(self, v) return py_encode(v) end, decode = function(self, s) return py_decode(s) end }
ctx.net = {
  keep_wifi = function() end,
  request = function(self, opts, fn) local st, body = py_request(opts.url, opts.body); fn(ctx, { status = st, body = body }); return { cancel = function() end } end,
}
timers = {}
ctx.after = function(self, ms, fn) timers[#timers + 1] = fn; return true end
ctx.clock.now = function(self) return { valid = true, year = 2026, month = 12, day = 6, hour = 21, minute = 15 } end
ctx.input.keyboard_h = 300
edits = {}
ctx.input.edit = function(self, opts) edits[#edits + 1] = opts; return { close = function() end } end
function ask(s) local o = table.remove(edits); assert(o, 'no keyboard'); o.on_end(ctx, s, 'enter') end
ctx.quit = function(self) end
ctx.inbox = { list = function() return { { seq = 7 } } end, ack = function() return true end, count = function() return 1 end }
'''


def before(g):
    G = g.L.globals()
    G.py_request = py_request
    G.py_encode = lambda t: json.dumps(to_py(t), ensure_ascii=False)
    G.py_decode = lambda s: g.L.table_from(json.loads(str(s)), recursive=True)
    g.L.execute(STUBS)
    G.store['config.txt'] = 'aiprov=claude\naikey=sk-placeholder\naimodel=claude-opus-5-5'
    render.before(g)


g = Game(HERE, before_load=before)
L = g.L
back = L.eval("function() return on_input(ctx, { type = 'key', key = 'back', phase = 'up' }) end")
name = lambda n: os.path.join(OUT, f'aichat-screenshot-0{n}-480x800.png')
for q in ('In what order should I read Tolkien?', 'Why is an e-ink screen easy on the eyes?', 'A simple sourdough schedule?'):
    g.tap_label('New chat')
    L.eval('ask')(q)
    back()
g.tap_label(next(x for x in g.texts() if x.startswith('In what order')))
print(render.shot(g, name(1)))
back()
L.execute("""ctx.launch = { source = 'reader', action = 'ask', item = { seq = 7, kind = 'text',
  text = 'Whenever I find myself growing grim about the mouth; whenever it is a damp, drizzly November in my soul ... then, I account it high time to get to sea as soon as I can.',
  truncated = false, headword = '', definition = '', context = '', book_id = 'b1', book_title = 'Moby-Dick', lang = 'en', at = 0 } }""")
g.restart()
print(render.shot(g, name(3)))
g.tap_label('Explain')
print(render.shot(g, name(4)))
L.execute('ctx.launch = nil')
g.restart()
print(render.shot(g, name(2)))
