"""Highlights in a reading app (tools/gamekit/highlights.lua): each app's test calls
run(globals(), '<menu label>', '<app>'[, open_fn]) near its end, with its own harness (L, g, tap,
key, row_y); the first article of that list (or the one open_fn(ns) opens) must run over three
pages or more.

Checks: a long press on a word, a drag and a lift save a highlight (highlights.txt), append the
Kindle entry to Public/MyClippings.txt and underline the words; after the text size changes the
same words are underlined; lifting on the page's last word goes on over the next page (banner),
a tap there ends it; Back while going ends it on the previous page; a long press on a highlight
opens Remove highlight / Close (and the two Ask AI buttons with AI on: the passage only, or with the article), and removing it leaves MyClippings.txt as it
was; the manifest asks for API 2.33 and "folders". The app is started again with its config as
it was at the end.
"""
import json
import os
import re


def run(ns, menu_label, app, open_fn=None):
    L = ns['L']
    tap, key, row_y = ns['tap'], ns['key'], ns['row_y']
    here = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'apps', app)
    man = json.load(open(os.path.join(here, 'manifest.json'), encoding='utf-8'))
    assert man['api'] == '2.33' and 'folders' in man['permissions'], man
    src = os.path.join(here, 'index.lua').replace(os.sep, '/')
    L.execute("""
      hpublic = {}
      hfolder = {
        append = function(self, n, d) hpublic[n] = (hpublic[n] or '') .. d; return true end,
        write = function(self, n, d) error('MyClippings.txt must never be rewritten') end,
        remove = function(self, n) error('MyClippings.txt must never be removed') end,
      }
      hclock = { year = 2026, month = 11, day = 28, hour = 14, minute = 16, second = 7, weekday = 5, epoch_sec = 1795875360, valid = true }
      local hmt = { __index = function(_, k) return function(_, ...)
        local a = { ... }
        if k == 'text' then hdrawn[#hdrawn + 1] = { k = 'text', s = a[3], x = a[1], y = a[2] }
        elseif k == 'rect' then hdrawn[#hdrawn + 1] = { k = 'rect', x = a[1], y = a[2], w = a[3], h = a[4], fill = type(a[5]) == 'table' and a[5].fill or false } end
      end end }
      hcanvas = setmetatable({}, hmt)
      function hdraw() hdrawn = {}; on_draw(ctx, hcanvas); return hdrawn end
      function hptr(phase, x, y, gesture) on_input(ctx, { type = 'pointer', phase = phase, x = x, y = y, gesture = gesture }) end
      function hsetup()
        ctx.files = ctx.files or {}
        ctx.files.folder = function(self, name) if name == 'Public' then return hfolder end return nil, 'invalid_argument' end
        local c = ctx.clock or {}
        c.now = function(self) return hclock end
        ctx.clock = c
        if ctx.screen and ctx.screen.set_orientation then ctx.screen:set_orientation('portrait') end
        ctx.input = ctx.input or {}
        ctx.input.keyboard_h = 300
        ctx.input.edit = function(self, opts) hedit = opts; return { close = function() hedit_closed = true end } end
        hpublic_size = function() return hpublic['MyClippings.txt'] and #hpublic['MyClippings.txt'] or 0 end
        hfolder.size = function(self, n) if hpublic[n] then return #hpublic[n] end return nil, 'not_found' end
      end
    """)
    base = str(ns['g'].store['config.txt'])

    def restart(cfg):
        L.globals().store['config.txt'] = cfg
        L.execute(f"dofile([[{src}]])")
        L.execute('hsetup()')
        g = L.globals()
        g.pending = L.table()
        g.on_load(g.ctx)
        g.flush()
        ns['g'] = g
        return g

    def items():
        return list(L.globals().hdraw().values())

    def texts():
        return [str(v.s) for v in items() if v.k == 'text']

    def body_lines():
        """drawn text lines of the article below the bar, top to bottom: (text, x, y)"""
        h = int(L.eval('ctx.screen and ctx.screen.height or 800'))
        out = [(str(v.s), int(v.x), int(v.y)) for v in items() if v.k == 'text' and 56 <= int(v.y) < h - 60 and int(v.x) <= 40]
        return sorted(out, key=lambda t: t[2])

    def word_xy(line, k):
        """the middle of the k-th word of a drawn line (k may be negative)"""
        s, x, y = line
        ws = s.split(' ')
        k = k % len(ws)
        i = len(' '.join(ws[:k])) + (1 if k else 0)
        return x + i * 10 + len(ws[k]) * 5, y + 5

    def store(name):
        v = L.globals().store[name]
        return str(v) if v is not None else ''

    def clips():
        v = L.globals().hpublic['MyClippings.txt']
        return str(v) if v is not None else ''

    def underlines():
        return [v for v in items() if v.k == 'rect' and v.fill and int(v.h) <= 3]

    def page_label():
        return next((t for t in texts() if re.match(r'^\d+/\d+$', t)), '')

    def open_article():
        if open_fn:
            open_fn(ns)
            return
        for _ in range(4):
            key('back')
        r = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
        assert menu_label in r, (menu_label, list(r))
        x, y = r[menu_label]
        tap(x + 5, y + 5)
        ns['g'].flush()
        tap(100, row_y(0))
        ns['g'].flush()

    cfg = re.sub(r'aion=1', 'aion=0', base)
    g = restart(cfg)
    open_article()
    lines = [ln for ln in body_lines() if len(ln[0].split()) >= 4]
    assert lines, body_lines()
    target = lines[len(lines) // 2]
    w = target[0].split()
    x1, y1 = word_xy(target, 1)
    x2, y2 = word_xy(target, 2)
    L.globals().hptr('down', x1, y1)
    L.globals().hptr('hold', x1, y1)
    assert any(v.k == 'rect' and not v.fill for v in items()), 'the start word is framed'
    L.globals().hptr('move', x2, y2)
    L.globals().hptr('up', x2, y2, 'long')
    saved = w[1] + ' ' + w[2]
    assert ('\t' + saved + '\t') in store('highlights.txt'), store('highlights.txt')
    c = clips()
    assert c.count('==========') == 1 and '- Your Highlight at ' in c and '| Added on Friday, 28 November 2026 14:16:07\n\n' + saved + '\n==========\n' in c, c
    ul = underlines()
    assert ul and any(abs(int(u.x) - (target[1] + (' '.join(w[:1]) + ' ').__len__() * 10)) <= 1 for u in ul), [(int(u.x), int(u.y)) for u in ul]
    assert 'Highlighted' in texts(), texts()

    # the same words after the text size changes
    g = restart(re.sub(r'size=[^\r\n]*', 'size=large', cfg) if 'size=' in cfg else cfg + '\nsize=large')
    open_article()
    seen = False
    for _ in range(6):
        if underlines():
            seen = True
            break
        key('right')
    assert seen, 'the highlight is underlined again after the text size changed'
    g = restart(cfg)
    open_article()

    # across pages: lift on the page's last word, tap where it ends on the next page
    page1 = page_label()
    last = body_lines()[-1]
    lx, ly = word_xy(last, -1)
    L.globals().hptr('down', lx, ly)
    L.globals().hptr('hold', lx, ly)
    L.globals().hptr('up', lx, ly, 'long')
    assert page_label() != page1, (page1, page_label())
    assert any('The highlight goes on' in t for t in texts()), texts()
    first = [ln for ln in body_lines() if len(ln[0].split()) >= 2][0]
    fx, fy = word_xy(first, 1)
    tap(fx, fy)
    got = store('highlights.txt').split('\n')[-1].split('\t')[4]
    assert got.startswith(last[0].split()[-1]) and got.endswith(' '.join(first[0].split()[:2])), (last, first, got)
    entry = clips().split('==========\n')[-2]
    assert entry.rstrip('\n').endswith(' '.join(first[0].split()[:2])) and '\\n' not in entry, entry
    assert not any('The highlight goes on' in t for t in texts()), texts()
    assert clips().count('==========') == 2

    # Back while going: it ends on the previous page, the article stays open
    last = body_lines()[-1]
    lx, ly = word_xy(last, -1)
    L.globals().hptr('down', lx, ly)
    L.globals().hptr('hold', lx, ly)
    L.globals().hptr('up', lx, ly, 'long')
    assert any('The highlight goes on' in t for t in texts())
    key('back')
    assert clips().count('==========') == 3 and store('highlights.txt').split('\n')[-1].split('\t')[4] == last[0].split()[-1], store('highlights.txt')[-120:]
    assert page_label() != '', 'still in the article'

    # a long press on a highlight: the box; Remove takes it out of the article, not the file
    g = restart(cfg)
    open_article()
    L.globals().hptr('down', x1, y1)
    L.globals().hptr('hold', x1, y1)
    L.globals().hptr('up', x1, y1, 'long')
    t = texts()
    assert 'Remove highlight' in t and 'Close' in t and not any(x.startswith('Ask AI') for x in t), t
    before, n = clips(), store('highlights.txt').count('\n')
    r = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(r['Remove highlight'][0] + 5, r['Remove highlight'][1] + 5)
    r = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(r['Tap again: remove'][0] + 5, r['Tap again: remove'][1] + 5)
    assert store('highlights.txt').count('\n') == n - 1 and clips() == before, store('highlights.txt')
    assert 'Remove highlight' not in texts()
    # a note: Add note in the box, the note screen, the clipping entry, the mark in the article
    for ph, x in (('down', x1), ('hold', x1), ('move', x2), ('up', x2)):
        L.globals().hptr(ph, x, y1, 'long' if ph == 'up' else None)
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, x1, y1, 'long' if ph == 'up' else None)
    r = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(r['Add note'][0] + 5, r['Add note'][1] + 5)
    assert 'Add note' in texts() and L.globals().hedit is not None, texts()
    tap(240, 120)                                        # a tap outside the text area does nothing
    assert 'Add note' in texts()
    L.globals().hedit.on_end(None, 'A note on this.', 'enter')
    assert clips().endswith('\n\nA note on this.\n==========\n') and '- Your Note at ' in clips(), clips()[-200:]
    assert any(v.k == 'rect' and v.fill and int(v.w) == 6 and int(v.h) == 6 for v in items()), 'the note mark'
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, x1, y1, 'long' if ph == 'up' else None)
    t = texts()
    assert 'Edit note' in t and any(s.startswith('Note: A note on this.') for s in t), t
    key('back')
    assert 'Edit note' not in texts()

    # with AI set up: Ask AI in the box opens the questions about the passage
    g = restart(cfg + '\naion=1\naiprov=deepseek\naikey=sk-test-1234567890')
    open_article()
    for ph in ('down', 'hold', 'up'):                    # the highlight noted above, after a restart
        L.globals().hptr(ph, x1, y1, 'long' if ph == 'up' else None)
    r = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    assert 'Ask AI: passage only' in r and 'Ask AI: with the article' in r and 'Remove highlight' in r and 'Edit note' in r, list(r)
    # the requests: the passage alone, or with the article's text
    L.execute("hreq = {}; if not hwrapped then hwrapped = true; local nr = ctx.net.request; "
              "ctx.net.request = function(self, opts, fn) hreq[#hreq + 1] = tostring(opts.body or ''); return nr(self, opts, fn) end end")
    tap(r['Ask AI: passage only'][0] + 5, r['Ask AI: passage only'][1] + 5)
    assert any(t.startswith('About: "') for t in texts()), texts()
    rr = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(rr['Summarize'][0] + 5, rr['Summarize'][1] + 5)
    ns['g'].flush()
    body = str(L.eval('(function() for i = #hreq, 1, -1 do if hreq[i]:find("messages", 1, true) then return hreq[i] end end return "" end)()'))
    assert saved.split()[0] in body and 'Title: ' in body and 'a passage of' in body, ('passage only, with the title', body[:400])
    passage_body = body
    for _ in range(3):
        key('back')
        if any(v.k == 'text' and str(v.s) == page_label() for v in items()) or page_label():
            break
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, x1, y1, 'long' if ph == 'up' else None)
    r = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(r['Ask AI: with the article'][0] + 5, r['Ask AI: with the article'][1] + 5)
    rr = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(rr['Summarize'][0] + 5, rr['Summarize'][1] + 5)
    ns['g'].flush()
    body = str(L.eval('(function() for i = #hreq, 1, -1 do if hreq[i]:find("messages", 1, true) then return hreq[i] end end return "" end)()'))
    assert saved.split()[0] in body and len(body) > len(passage_body) + 300, ('the article goes along', len(body), len(passage_body))

    # a highlight in the AI answer: MyClippings.txt gets it, highlights.txt does not (kept while
    # the app runs), its box has no Send or Ask AI
    answer = 'The article makes three clear points about the highlighted passage and its wider context today.'
    L.globals().hai_body = json.dumps({'choices': [{'message': {'content': answer}}]})
    L.execute("if not haiwrapped then haiwrapped = true; local nr = ctx.net.request; "
              "ctx.net.request = function(self, opts, fn) "
              "  if hai_body and tostring(opts.url):find('https://api.deepseek.com/', 1, true) == 1 then "
              "    local b = hai_body; pending[#pending + 1] = function() fn(ctx, { ok = true, status = 200, body = b, headers = {}, bytes = #b }) end; "
              "    return { cancel = function() end } end "
              "  return nr(self, opts, fn) end end")
    rr = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(rr['More'][0] + 5, rr['More'][1] + 5) if 'More' in rr else None
    rr = {str(v.s): (int(v.x), int(v.y)) for v in items() if v.k == 'text'}
    tap(rr['Summarize'][0] + 5, rr['Summarize'][1] + 5)
    ns['g'].flush()
    L.globals().hai_body = None
    alines = [ln for ln in body_lines() if ln[0].startswith('The article makes')]
    assert alines, body_lines()
    idx_before, n_clips = store('highlights.txt'), clips().count('==========')
    ax1, ay1 = word_xy(alines[0], 1)
    ax2, ay2 = word_xy(alines[0], 3)
    L.globals().hptr('down', ax1, ay1)
    L.globals().hptr('hold', ax1, ay1)
    L.globals().hptr('move', ax2, ay2)
    L.globals().hptr('up', ax2, ay2, 'long')
    entry = clips().split('==========\n')[-2]
    assert clips().count('==========') == n_clips + 1 and ' (AI answer)\n- Your Highlight on an AI answer | Added on ' in entry \
        and entry.endswith('\n\narticle makes three\n'), entry
    assert store('highlights.txt') == idx_before, 'an AI answer\'s highlight is not stored'
    assert underlines(), 'underlined in the answer'
    for ph in ('down', 'hold', 'up'):
        L.globals().hptr(ph, ax1, ay1, 'long' if ph == 'up' else None)
    t = texts()
    assert 'Remove highlight' in t and 'Add note' in t and not any(s.startswith(('Ask AI', 'Send to', 'Sent to')) for s in t), t
    key('back')
    assert 'Remove highlight' not in texts() and any(s.startswith('The article makes') for s in texts()), texts()
    print(app + ': highlights OK')
    restart(base)
