"""Offline test of AI Chat (gamekit harness; the app folder, the network, ctx.json, the clock, the
docked keyboard, the inbox and ctx.launch stood in): the chat file format, a free chat asked and
answered then saved and reopened, the 51st chat deleting the oldest, a chat's oldest messages
dropped past 100, Rename / Delete / Clear all, Ask AI from a passage and from a word (the book in
the system text, ready questions, Back returns to the book), not set up yet, draw commands.

  python -I apps/aichat/test_aichat.py
"""
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
from harness import Game  # noqa: E402
from lupa import lua54  # noqa: E402

sys.stdout.reconfigure(encoding='utf-8')
fails = []


def check(ok, what):
    print(('ok    ' if ok else 'FAIL  ') + what)
    if not ok:
        fails.append(what)


sent = []


def to_py(v):
    if lua54.lua_type(v) != 'table':
        return v
    keys = list(v.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [to_py(v[k]) for k in sorted(keys)]
    return {k: to_py(v[k]) for k in keys}


def py_request(url, body):
    sent.append((str(url), json.loads(str(body))))
    n = len(sent)
    return 200, json.dumps({'content': [{'type': 'text', 'text': f'Answer {n}.'}], 'stop_reason': 'end_turn'})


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
net_wait = false
pending = {}
ctx.net = {
  keep_wifi = function() end,
  request = function(self, opts, fn)
    local st, body = py_request(opts.url, opts.body)
    local resp = { status = st, body = body }
    if net_wait then pending[#pending + 1] = function() fn(ctx, resp) end else fn(ctx, resp) end
    return { cancel = function() end }
  end,
}
timers = {}
ctx.after = function(self, ms, fn) timers[#timers + 1] = fn; return true end
ctx.clock.now = function(self) return { valid = true, year = 2026, month = 12, day = 7, hour = 21, minute = 15 } end
ctx.input.keyboard_h = 300
edits = {}
ctx.input.edit = function(self, opts) edits[#edits + 1] = opts; return { close = function() end } end
function ask(s) local o = table.remove(edits); assert(o, 'no keyboard'); o.on_end(ctx, s, 'enter') end
quits = 0
ctx.quit = function(self) quits = quits + 1 end
'''


def before(g):
    g.L.globals().py_request = py_request
    g.L.globals().py_encode = lambda t: json.dumps(to_py(t), ensure_ascii=False)
    g.L.globals().py_decode = lambda s: g.L.table_from(json.loads(str(s)), recursive=True)
    g.L.execute(STUBS)
    g.L.globals().store['config.txt'] = 'aiprov=claude\naikey=sk-test-0000\naimodel=claude-opus-5-5'


g = Game(HERE, before_load=before)
L = g.L
A = lambda: g.api
S = g.api.S
back = L.eval("function() return on_input(ctx, { type = 'key', key = 'back', phase = 'up' }) end")


def files():
    return {str(k): str(v) for k, v in L.eval('files').items()}


def texts():
    return g.texts()


# ---------------------------------------------------------------- the file format
c = L.eval('''function() return { title = 'T', kind = 'text', book = 'Dune', lang = 'en', created = '2026-12-07 21:00',
  context = '"Fear is the\\nmind-killer."', msgs = { { role = 'user', label = 'Explain', text = 'Explain this passage.' },
  { role = 'assistant', text = 'It is about fear.\\n=== not a separator' } } } end''')()
enc = str(S.encode(c))
d = S.decode(enc)
check(str(d.title) == 'T' and str(d.kind) == 'text' and str(d.book) == 'Dune' and str(d.context) == '"Fear is the\nmind-killer."',
      'a chat file: title, kind, book, context (line breaks kept)')
check(len(d.msgs) == 2 and str(d.msgs[1].label) == 'Explain' and str(d.msgs[1].text) == 'Explain this passage.'
      and str(d.msgs[2].text) == 'It is about fear.\n === not a separator', 'its messages, a separator-like line kept as text')

# ---------------------------------------------------------------- a free chat
check('AI Chat' in texts() and 'No chats yet: tap New chat.' in texts(), 'the list, empty')
g.tap_label('New chat')
check(A().screen() == 'aiask', 'New chat opens the keyboard for the question')
L.eval('ask')('What is the capital of Turkey?')
check(len(sent) == 1 and sent[0][0] == 'https://api.anthropic.com/v1/messages', 'asked the service directly (no Worker)')
body = sent[0][1]
check('helpful assistant' in body['system'] and body['messages'][-1]['content'] == 'What is the capital of Turkey?', 'a free chat\'s system text and question')
check(A().screen() == 'chat' and any('Answer 1.' in t for t in texts()), 'the answer shows')
fs = files()
check('chat-1.txt' in fs and 'title: What is the capital of Turkey?' in fs['chat-1.txt'] and 'Answer 1.' in fs['chat-1.txt'],
      'saved as chat-1.txt, named by its first question')
back()
check(A().screen() == 'list' and len(A().chats()) == 1 and any('capital of Turkey' in t for t in texts()), 'Back: the list has it')

# reopen it and ask more: the earlier messages go along
g.tap(100, 100 + 20)
check(A().screen() == 'chat' and any('Answer 1.' in t for t in texts()), 'a tap reopens the chat')
L.execute("ui_more = true")
A().ui().ask_own()
L.eval('ask')('And its population?')
check(len(sent[-1][1]['messages']) == 3, 'a follow-up sends the conversation so far')
check(files()['chat-1.txt'].count('=== AI ===') == 2, 'and is saved to the same file')
back()

# ---------------------------------------------------------------- limits
L.execute("for i = 1, 60 do end")
for i in range(52):
    cc = L.eval(f"function() return {{ title = 'c{i}', kind = 'free', book = '', lang = '', context = '', created = '', msgs = {{ {{ role = 'user', text = 'q' }}, {{ role = 'assistant', text = 'a' }} }} }} end")()
    S.save(cc, '2026-12-07 21:%02d' % (i % 60))
idx = [int(e.id) for e in S.load_index().values()]
fs = files()
check(len(idx) == 50 and 'chat-3.txt' not in fs and 'chat-4.txt' in fs and len([f for f in fs if f.startswith('chat-')]) == 50,
      f'50 chats kept: the oldest deleted as new ones come ({len(idx)} in the index)')
msgs = L.eval("function() local t = {} for i = 1, 106 do t[i] = { role = i % 2 == 1 and 'user' or 'assistant', text = 'm' .. i } end return t end")()
cc = L.eval("function(m) return { title = 'long', kind = 'free', book = '', lang = '', context = '', created = '', msgs = m } end")(msgs)
S.save(cc, 'x')
check(len(cc.msgs) == 100 and str(cc.msgs[1].text) == 'm7' and str(cc.msgs[1].role) == 'user', 'past 100 messages the oldest go, a question first')
g.restart()

# rename, delete, clear all
first = list(A().chats().values())[0]
g.tap(440, 100 + 30)
g.tap_label('Rename')
L.eval('inputs[#inputs]')(L.eval('ctx'), 'Renamed chat')
check(str(list(A().chats().values())[0].title) == 'Renamed chat' and 'title: Renamed chat' in files()[f'chat-{int(first.id)}.txt'], 'Edit > Rename')
g.tap(440, 100 + 30)
g.tap_label('Delete')
check(len(A().chats()) == 49 and f'chat-{int(first.id)}.txt' not in files(), 'Edit > Delete')
g.tap_label('Settings')
check(any(t.startswith('Clear all chats (49)') for t in texts()) and any('newest 50 chats' in t for t in texts()), 'Settings: Clear all and the limits')
g.tap_label('Clear all chats (49)')
g.tap_label('Delete all')
check(len(A().chats()) == 0 and not [f for f in files() if f.startswith('chat-')], 'Clear all deletes every chat')
back()

# ---------------------------------------------------------------- Ask AI from the reader
sent.clear()
L.execute("""ctx.inbox = { list = function() return { { seq = 7 } } end, ack = function(self, s) acked = s; return true end, count = function() return 1 end }
ctx.launch = { source = 'reader', action = 'ask', item = { seq = 7, kind = 'text', text = 'Fear is the mind-killer.', truncated = false,
  headword = '', definition = '', context = '', book_id = 'b1', book_title = 'Dune', lang = 'en', at = 0 } }""")
g.restart()
check(A().screen() == 'aimenu' and int(L.globals().acked) == 7, 'Ask AI on a passage: the ready questions open, the inbox emptied')
t = texts()
check('Explain' in t and 'Summarize' in t and 'Who or what?' in t, f'passage questions: {[x for x in t if len(x) < 20]}')
g.tap_label('Explain')
sysm = sent[-1][1]['system']
check('"Dune"' in sysm and 'Fear is the mind-killer.' in sysm and 'later in the book' in sysm, 'the book and the passage in the system text')
check('title: Dune' in files().get('chat-53.txt', '') or any('title: Dune' in v for v in files().values()), 'saved as a chat named after the book')
check(back() is True and int(L.globals().quits) == 1, 'Back from that chat returns to the book')

L.execute("""ctx.launch = { source = 'reader', action = 'ask', item = { seq = 8, kind = 'word', text = 'Ephemeral', truncated = false,
  headword = 'ephemeral', definition = 'lasting a very short time', context = 'Fame is ephemeral.', book_id = 'b1', book_title = 'Dune', lang = 'en', at = 0 } }""")
g.restart()
t = texts()
check('Examples' in t and 'Origin' in t, 'Ask AI on a word: word questions')
g.tap_label('Examples')
sysm = sent[-1][1]['system']
check('Word: ephemeral' in sysm and 'lasting a very short time' in sysm and 'Fame is ephemeral.' in sysm, 'the word, its definition and sentence in the system text')
check('"ephemeral"' in sent[-1][1]['messages'][-1]['content'], 'the ready question names the word')
L.execute('ctx.launch = nil')

# not set up: the list says so, New chat does not open
L.globals().store['config.txt'] = ''
g.restart()
check(any('Set up the AI in Settings' in t for t in texts()), 'not set up: the list says where')
g.tap_label('New chat')
check(A().screen() == 'list' and 'set up the AI' in str(A().status()), 'New chat asks to set it up first')
g.tap_label('Settings')
g.tap_label('AI service: not set up yet')
check(A().screen() == 'aiset' and not any(x.startswith('AI') and x in ('AI',) for x in texts()), 'the AI page, without an on / off switch')

n = g.commands()
check(n < 400, f'draw commands: {n}')
print('\n' + ('all passed' if not fails else f'{len(fails)} FAILED'))
sys.exit(1 if fails else 0)
