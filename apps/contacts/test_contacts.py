"""Offline test of Contacts (gamekit harness, lupa): the vCard and CSV readers, column guessing,
encodings, the address book storage, and the screens (import, CSV check, search, QR, edit, delete).

  python -I apps/contacts/test_contacts.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'gamekit'))
from harness import Game  # noqa: E402

fails = []
sys.stdout.reconfigure(encoding="utf-8", errors="replace")


def check(cond, name):
    print(('ok    ' if cond else 'FAIL  ') + name)
    if not cond:
        fails.append(name)


STUBS = r'''
files_store = {}
timers = {}
qr_max = 1024
qr_calls = {}
images_alive = 0
dark = false
ctx.budget = { extend = function(self) return true end }
ctx.after = function(self, ms, fn)
  if math.type(ms) ~= 'integer' or ms < 1 then return nil, 'invalid_argument' end
  timers[#timers + 1] = fn; return {} end
ctx.files = {
  path = '/AppFiles/contacts',
  list = function(self) local t = {}; for n, b in pairs(files_store) do t[#t + 1] = { name = n, size = #b } end
    table.sort(t, function(a, b) return a.name < b.name end); return t end,
  read = function(self, n, off, len)
    off = off or 0; len = len or 65536
    assert(len <= 65536, 'a read of more than 65536 bytes')
    local b = files_store[n]; if not b then return nil, 'not_found' end
    return b:sub(off + 1, off + len)
  end,
  write = function(self, n, d) assert(#d <= 262144, 'write over 256 KB'); files_store[n] = d; return true end,
  append = function(self, n, d) assert(#d <= 262144, 'append over 256 KB'); files_store[n] = (files_store[n] or '') .. d; return true end,
}
ctx.storage.remove = function(self, n) store[n] = nil; return true end
ctx.qr = { encode = function(self, s, o)
  qr_calls[#qr_calls + 1] = { s = s, ecc = o and o.ecc }
  if #s > qr_max then return nil, 'limit_exceeded' end
  images_alive = images_alive + 1
  local im = { width = 400, height = 400 }
  im.release = function(x) assert(not x.released, 'released twice'); x.released = true; images_alive = images_alive - 1 end
  return im
end }
ctx.device = { display = function(self) return { dark = dark } end }
lock_default, lock_asks, lock_clears = false, 0, 0
ctx.lockscreen = { is_default = function(self) return lock_default end,
  set_default = function(self) lock_asks = lock_asks + 1 end,
  clear_default = function(self) lock_clears = lock_clears + 1; lock_default = false end }
ctx.screen = { width = 480, height = 800 }
images = {}
gg.image = function(self, im, x, y, o) commands = commands + 1; images[#images + 1] = { im = im, x = x, y = y, invert = o and o.invert } end
gg.clear = function(self) end
function run_timers()
  local n = 0
  while #timers > 0 and n < 10000 do
    local t = table.remove(timers, 1); fake_ms = fake_ms + 10; t(ctx); n = n + 1
  end
  return n
end
'''


def lua_str(s):
    """a Python str as a Lua long string (bytes kept as latin-1 code points by the harness encoding)"""
    eq = '=' * 3
    return f'[{eq}[' + s + f']{eq}]'


g = Game(HERE, stubs=STUBS, encoding='latin-1')
L = g.L
A = g.api


def put_file(name, data: bytes):
    g.g.files_store[name] = data.decode('latin-1')


def u(s):
    """a Lua (latin-1 bytes) string back to text"""
    return str(s).encode('latin-1').decode('utf-8')


def fields(c):
    return [(str(f.k), str(f.t or ''), u(f.v)) for f in c.fields.values()]


def state():
    return g.api.state()      # g.api: the running copy (a restart loads a new one)


def texts():
    return [u(t) for t in g.texts()]


def tap_text(label):
    for t, (x, y) in g.recs().items():
        if u(t) == label:
            g.tap(x + 3, y + 5)
            return
    raise AssertionError((label, [u(t) for t in g.recs()]))


def answer(s):
    fn = list(g.g.inputs.values())[-1]
    fn(g.g.ctx, s.encode('utf-8').decode('latin-1') if s is not None else None)


V = A.vcard
CSV = A.csv
T = A.text
B = A.book

# ------------------------------------------------------------------ vCard reading
VCF3 = ('BEGIN:VCARD\r\nVERSION:3.0\r\nN:Yılmaz;Ahmet;;;\r\nFN:Ahmet Yılmaz\r\nORG:Parge;Sales\r\n'
        'TITLE:Manager\r\nTEL;TYPE=CELL,VOICE:+90 532 111 22 33\r\nitem1.TEL;type=WORK:0212 555 44 33\r\n'
        'EMAIL;TYPE=INTERNET,WORK:ahmet@example.com\r\nADR;TYPE=HOME:;;Bağdat Cd. 10;İstanbul;;34000;Türkiye\r\n'
        'NOTE:line one\\nline two\\, with comma\r\nPHOTO;ENCODING=b;TYPE=JPEG:' + 'A' * 70 + '\r\n ' + 'B' * 70 + '\r\n '
        + 'C' * 70 + '\r\nURL:https://example.com\r\nEND:VCARD\r\n'
        'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Long Folded\r\n Name\r\nTEL:123\r\nEND:VCARD\r\n')
cs = V.parse(VCF3.encode('utf-8').decode('latin-1'))
check(len(cs) == 2, 'vcard: two contacts')
f1 = fields(cs[1])
check(('fn', '', 'Ahmet Yılmaz') in f1 and ('given', '', 'Ahmet') in f1 and ('family', '', 'Yılmaz') in f1, 'vcard: FN and N')
check(('org', '', 'Parge, Sales') in f1 and ('title', '', 'Manager') in f1, 'vcard: ORG parts and TITLE')
check(('tel', 'cell', '+90 532 111 22 33') in f1 and ('tel', 'work', '0212 555 44 33') in f1, 'vcard: TEL types, item1. group')
check(('email', 'work', 'ahmet@example.com') in f1, 'vcard: EMAIL type')
check(('adr', 'home', 'Bağdat Cd. 10, İstanbul, 34000, Türkiye') in f1, 'vcard: ADR parts joined')
check(('note', '', 'line one\nline two, with comma') in f1, 'vcard: escapes in NOTE')
check(('url', '', 'https://example.com') in f1 and not any(k == 'PHOTO' for k, _, _ in f1), 'vcard: PHOTO skipped, URL after it read')
check(('fn', '', 'Long FoldedName') in fields(cs[2]), 'vcard: folded line joined')

VCF21 = ('BEGIN:VCARD\nVERSION:2.1\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=C3=96zt=C3=BCrk;Ay=\nşe;;;\n'
         'TEL;CELL:05321234567\nTEL;HOME;VOICE:0216 1\nEMAIL;HOME:a@b.c\nEND:VCARD\n')
c21 = fields(V.parse(VCF21.encode('utf-8').decode('latin-1'))[1])
check(('family', '', 'Öztürk') in c21 and ('given', '', 'Ayşe') in c21, 'vcard 2.1: quoted-printable with a soft break')
check(('tel', 'cell', '05321234567') in c21 and ('tel', 'home', '0216 1') in c21 and ('email', 'home', 'a@b.c') in c21, 'vcard 2.1: bare types')
c40 = fields(V.parse('BEGIN:VCARD\nVERSION:4.0\nFN:X\nTEL;VALUE=uri;TYPE="cell,voice":tel:+1-555\nEND:VCARD\n')[1])
check(('tel', 'cell', '+1-555') in c40, 'vcard 4.0: tel: uri and quoted types')

# chunk boundaries anywhere give the same contacts
raw = VCF3.encode('utf-8').decode('latin-1')
L.execute('chunked = {}')
rd = V.reader(L.eval('function(c) chunked[#chunked + 1] = c end'))
for i in range(0, len(raw), 7):
    rd.feed(rd, raw[i:i + 7])
rd.finish(rd)
ch = list(g.g.chunked.values())
check(len(ch) == 2 and fields(ch[0]) == f1, 'vcard: read in 7-byte chunks, same result')

# ------------------------------------------------------------------ vCard writing
enc = u(V.encode(cs[1], 'Ahmet Yılmaz'.encode('utf-8').decode('latin-1')))
check(enc.startswith('BEGIN:VCARD\r\nVERSION:3.0\r\nN:Yılmaz;Ahmet;;;\r\nFN:Ahmet Yılmaz\r\n'), 'encode: header, N, FN')
check('TEL;TYPE=CELL:+90 532 111 22 33' in enc and 'EMAIL;TYPE=INTERNET,WORK:ahmet@example.com' in enc, 'encode: TEL and EMAIL')
check('ORG:Parge\\, Sales' in enc and 'NOTE:line one\\nline two\\, with comma' in enc, 'encode: escapes')
back = fields(V.parse(V.encode(cs[1], 'Ahmet Yılmaz'.encode('utf-8').decode('latin-1')))[1])
check(set(back) >= {x for x in f1 if x[0] != 'adr'}, 'encode: reads back the same')
leave = L.eval('{ note = true }')
check('NOTE' not in u(V.encode(cs[1], 'A', leave)), 'encode: a kind left out')

# ------------------------------------------------------------------ CSV reading
rows = CSV.parse('a,"b, with comma","c ""quoted"""\r\n1,"multi\nline",3\r\n\r\nx,y\n'.encode().decode('latin-1'), ',')
rv = [list(r.values()) for r in rows.values()]
check(rv == [['a', 'b, with comma', 'c "quoted"'], ['1', 'multi\nline', '3'], ['x', 'y']], 'csv: quotes, commas, newlines, CRLF, blank line')
src = 'Name;Phone\r\n"Ali ""A"" Veli";"0532"\r\nAyşe;0216\r\n'.encode().decode('latin-1')
L.execute('crows = {}')
rd = CSV.reader(';', L.eval('function(r) crows[#crows + 1] = r end'))
for i in range(0, len(src)):
    rd.feed(rd, src[i])
rd.finish(rd)
cr = [list(r.values()) for r in g.g.crows.values()]
check(cr == [['Name', 'Phone'], ['Ali "A" Veli', '0532'], ['Ayşe'.encode().decode('latin-1'), '0216']], 'csv: fed a byte at a time')
check(CSV.sniff('a;b;c\n') == ';' and CSV.sniff('a\tb\n') == '\t' and CSV.sniff('"x;y",b,c\n') == ',', 'csv: separator sniffed')
pk = CSV.pack(L.eval("{'a', '', 'b', '', ''}"))
check(list(CSV.unpack(pk).values()) == ['a', '', 'b'], 'csv: rows packed into one string')


def guess(headers):
    hs = L.table_from([h.encode('utf-8').decode('latin-1') for h in headers])
    return [str(m.id) for m in CSV.guess(hs).values()]


GOOGLE = ['First Name', 'Middle Name', 'Last Name', 'Phonetic First Name', 'Nickname', 'File As', 'Organization Name',
          'Organization Title', 'Organization Department', 'Birthday', 'Notes', 'Photo', 'Labels', 'E-mail 1 - Label',
          'E-mail 1 - Value', 'Phone 1 - Label', 'Phone 1 - Value', 'Phone 2 - Label', 'Phone 2 - Value',
          'Address 1 - Label', 'Address 1 - Formatted', 'Address 1 - Street', 'Address 1 - City', 'Website 1 - Value']
gg_ = guess(GOOGLE)
check(gg_ == ['given', 'skip', 'family', 'skip', 'skip', 'skip', 'org', 'title', 'skip', 'bday', 'note', 'skip', 'skip', 'skip',
              'email', 'skip', 'tel', 'skip', 'tel', 'skip', 'adr', 'skip', 'skip', 'url'], f'guess: Google CSV {gg_}')
OUTLOOK = ['Title', 'First Name', 'Last Name', 'E-mail Address', 'Mobile Phone', 'Business Phone', 'Home Phone',
           'Business Fax', 'Company', 'Job Title', 'Home Street', 'Home City', "Manager's Name", 'Web Page']
og = guess(OUTLOOK)
check(og == ['skip', 'given', 'family', 'email', 'cell', 'tel_work', 'tel_home', 'skip', 'org', 'title', 'adr', 'adr', 'skip', 'url'],
      f'guess: Outlook CSV {og}')
TR = ['Ad Soyad', 'Cep Telefonu', 'İş Telefonu', 'E-posta', 'Şirket', 'Adres', 'Doğum Tarihi', 'Not', 'Ad', 'Soyad']
tg = guess(TR)
check(tg == ['name', 'cell', 'tel_work', 'email', 'org', 'adr', 'bday', 'note', 'given', 'family'], f'guess: Turkish headers {tg}')
check(guess(['Name', 'Phone', 'Email', 'Something']) == ['name', 'tel', 'email', 'skip'], 'guess: simple headers')

# a Google row: the phone label sets the type, ::: splits two numbers
hs = ['Name', 'Phone 1 - Label', 'Phone 1 - Value', 'E-mail 1 - Value', 'Address 1 - Formatted', 'Address 1 - City']
maps = CSV.guess(L.table_from(hs))
row = L.table_from(['Zeynep', 'Mobile', '0532 1 ::: 0533 2', 'z@x.y', 'Moda Cd. 1, İstanbul'.encode().decode('latin-1'), 'İstanbul'.encode().decode('latin-1')])
zc = fields(CSV.to_contact(row, maps, 'utf8'))
check(('tel', 'cell', '0532 1') in zc and ('tel', 'cell', '0533 2') in zc, 'to_contact: label column, ::: split')
check([x for x in zc if x[0] == 'adr'] == [('adr', '', 'Moda Cd. 1, İstanbul')], 'to_contact: formatted address, city not repeated')
check(CSV.to_contact(L.table_from(['', '', '', '', '', '']), maps, 'utf8') is None, 'to_contact: an empty row is nothing')

# ------------------------------------------------------------------ encodings
check(T.detect('\xef\xbb\xbfa') == 'utf8bom' and T.detect('\xff\xfea\x00') == 'utf16le', 'detect: BOMs')
check(T.detect('Ay\xfee \xddzmir') == 'cp1254' and T.detect('Caf\xe9') == 'cp1252', 'detect: Turkish vs Western code page')
check(u(T.convert('\xdd\xfe \xf0', 'cp1254')) == 'İş ğ' and u(T.convert('\x80 \xe9', 'cp1252')) == '€ é', 'convert: code pages')
check(T.valid_utf8('ab\xc3'), 'valid_utf8: a cut character at the end is fine')
s16, rest = T.utf16('A\x00\x3d\xd8\x00\xde', False)
check(u(s16) == 'A\U0001F600' and rest == '', 'utf16: surrogate pair')
s16, rest = T.utf16('A\x00\x3d\xd8', False)
check(u(s16) == 'A' and rest == '\x3d\xd8', 'utf16: half a pair waits for the next chunk')

# ------------------------------------------------------------------ book storage
e = B.entry(cs[1])
back = B.from_line(e.line)
check(fields(back) == f1, 'book: a line reads back the same (tabs and newlines escaped)')
check(u(e.name) == 'Ahmet Yılmaz' and '+90 532' in u(e.sub), 'book: name and sub line')

# ------------------------------------------------------------------ screens
t = texts()
check(state().screen == 'list' and 'No contacts yet.' in t, 'start: empty list explains import')
check(any('AppFiles/contacts/' in x for x in t), 'start: names the folder')

tap_text('Import')
check(state().screen == 'files' and any('No .vcf or .csv' in x for x in texts()), 'files: none yet')
put_file('phone.vcf', VCF3.encode('utf-8') + b'BEGIN:VCARD\nVERSION:3.0\nFN:Cem Kaya\nTEL;TYPE=CELL:0555 999\nEND:VCARD\n')
put_file('notes.txt', b'x')
tap_text('Look again')
t = texts()
check('phone.vcf' in t and 'notes.txt' not in t, 'files: lists .vcf only')
tap_text('phone.vcf')
check(state().screen == 'read', 'read: progress screen')
g.L.eval('run_timers')()
check(state().screen == 'vcf' and '3 contacts in the file.' in texts(), 'vcf: count shown')
check('Contact 1 of 3' in texts(), 'vcf: preview of the first')
tap_text('Import 3')
check(state().screen == 'list' and state().n == 3, 'vcf: imported')
t = texts()
check(t.index('Ahmet Yılmaz') < t.index('Cem Kaya') < t.index('Long FoldedName'), 'list: sorted by name')
check(any(x.startswith('Added 3 contacts') for x in texts()), 'list: message')

# importing the same file again: all already here
tap_text('Import')
tap_text('phone.vcf')
g.L.eval('run_timers')()
check('3 of them are already here (same name and phone).' in texts(), 'vcf: duplicates counted')
tap_text('Add 0 new')
check(state().n == 3, 'vcf: no duplicates added')

# search
tap_text('Search')
answer('yilmaz')
check(state().shown == 1 and 'Ahmet Yılmaz' in texts() and 'Cem Kaya' not in texts(), 'search: accents folded')
tap_text('Search')
answer('999')
check(state().shown == 1 and 'Cem Kaya' in texts(), 'search: by phone digits')
tap_text('Show all')
check(state().shown is None, 'search: show all')

# the contact page and its QR code
tap_text('Ahmet Yılmaz')
check(state().screen == 'contact', 'contact: opened')
qs = list(g.g.qr_calls.values())
check(u(qs[-1].s).startswith('BEGIN:VCARD') and 'FN:Ahmet Yılmaz' in u(qs[-1].s), 'contact: QR holds the vCard')
g.draw()
imgs = list(g.g.images.values())
check(len(imgs) == 1 and imgs[0].invert is False, 'contact: QR drawn, not inverted in light mode')
L.execute('dark = true')
g.draw()
check(list(g.g.images.values())[-1].invert is True, 'contact: QR inverted in dark mode')
L.execute('dark = false')
check('Mobile: +90 532 111 22 33' in texts(), 'contact: fields listed')
# a long card leaves out the note
g.key('back')
full = len(V.encode(cs[1], 'Ahmet Yılmaz'.encode().decode('latin-1')))
no_note = len(V.encode(cs[1], 'Ahmet Yılmaz'.encode().decode('latin-1'), L.eval('{ note = true }')))
L.execute(f'qr_max = {no_note}')
check(no_note < full, 'encode: no note is shorter')
tap_text('Ahmet Yılmaz')
check(state().qr_left == 'Note' and any('left out: Note' in x for x in texts()), 'contact: too long, the note left out')
check(int(g.g.images_alive) == 1, 'contact: one QR image alive')
L.execute('qr_max = 1024')
g.key('back')
check(int(g.g.images_alive) == 0, 'contact: QR released on Back')

# side keys: next contact
tap_text('Ahmet Yılmaz')
g.key('right')
check(state().cur == 'Cem Kaya', 'contact: right key opens the next contact')

# edit: change a field, change its kind, add one
tap_text('Edit')
check(state().screen == 'edit', 'edit: opened')
tap_text('0555 999')
check(state().modal is not None, 'edit: field menu')
tap_text('Change')
answer('0555 000')
check(any(u(f.v) == '0555 000' for f in g.api.fields().values()), 'edit: value changed')
tap_text('0555 000')
tap_text('Change kind')
tap_text('Work phone')
check(any(str(f.t) == 'work' and u(f.v) == '0555 000' for f in g.api.fields().values()), 'edit: kind changed')
tap_text('Add field')
tap_text('Email')
answer('cem@kaya.tr')
check(any(str(f.k) == 'email' for f in g.api.fields().values()), 'edit: field added')
tap_text('Done')
check(state().screen == 'contact' and 'Work phone: 0555 000' in texts(), 'edit: done shows the contact')
g.key('back')

# saved and loaded again
g.restart()
check(state().n == 3 and any('cem@kaya.tr' in u(e.line) for e in g.api.all().values()), 'storage: kept after a restart')

# long press on a row: Edit / Delete
r = g.recs()
x, y = next(v for k, v in r.items() if u(k) == 'Long FoldedName')
L.eval('function(x, y) on_input(ctx, {type="pointer", phase="down", x=x, y=y}); on_input(ctx, {type="pointer", phase="hold", x=x, y=y}); on_input(ctx, {type="pointer", phase="up", x=x, y=y}) end')(x + 3, y + 5)
check(state().modal is not None and state().screen == 'list', 'long press: row menu')
tap_text('Delete')
tap_text('Delete')
check(state().n == 2 and 'Long FoldedName' not in texts(), 'long press: deleted')

# export
tap_text('Menu')
tap_text('Export all')
ex = u(g.g.files_store['contacts-export.vcf'])
check(ex.count('BEGIN:VCARD') == 2 and 'FN:Cem Kaya' in ex, 'export: all contacts in a vCard file')

# ------------------------------------------------------------------ the sleep screen
tap_text('Cem Kaya')
tap_text('Sleep screen')
check(int(g.g.lock_asks) == 1, 'sleep: the reader is asked to make it the sleep screen')
lock = u(g.store['lock.txt'])
check(lock.startswith('dup=') and '\nname=Cem Kaya\n' in lock and 'info=0555 000' in lock and 'info=cem@kaya.tr' in lock, 'sleep: lock.txt has the card')
check(lock.count('\n==\nBEGIN:VCARD') == 4, 'sleep: four vCard versions, shorter and shorter')
L.execute('lock_default = true')
g.g.on_resume(g.g.ctx)
check(any(x == 'Sleep screen: Cem Kaya' for x in texts()), 'sleep: confirmed after the reader asked')
check('Sleep: on' in texts(), 'sleep: the button shows it is on')
# editing the card's contact keeps the sleep screen in step
tap_text('Edit')
tap_text('cem@kaya.tr')
tap_text('Change')
answer('cem@new.tr')
check('info=cem@new.tr' in u(g.store['lock.txt']), 'sleep: an edit updates the card')
tap_text('Done')
tap_text('Sleep: on')
tap_text('Stop using')
check(int(g.g.lock_clears) == 1 and g.store['lock.txt'] is None, 'sleep: stop using gives it back')
check('Sleep screen' in texts(), 'sleep: the button is off again')
g.key('back')

# ------------------------------------------------------------------ CSV import with checking
csv_bytes = ('Ad Soyad;Telefon;Ünvan;Boş\r\nMehmet Öz;0532 7;Mühendis;\r\nSelin Ak;0533 8;Avukat;\r\n').encode('cp1254')
put_file('liste.csv', csv_bytes)
tap_text('Import')
tap_text('liste.csv')
g.L.eval('run_timers')()
st = state()
check(st.screen == 'csv', 'csv: check page')
t = texts()
check('Text: Turkish (1254)' in t, 'csv: Turkish code page found')
check('Ad Soyad' in t and 'Mehmet Öz' in t and '> Full name' in t and '> Mobile' not in t, 'csv: header, value, guessed kind')
check(any('(1 empty hidden)' in x for x in t), 'csv: empty column hidden')
check('Row 1 of 2' in t and any(x.startswith('Becomes: Mehmet Öz, 1 phone') for x in t), 'csv: row and what it becomes')
# Telefon guessed as Phone; make it Mobile
tap_text('Telefon')
tap_text('Mobile')
check('> Mobile' in texts(), 'csv: column set to Mobile')
tap_text('>')
check('Row 2 of 2' in texts() and 'Selin Ak' in texts(), 'csv: next row')
tap_text('Names row: yes')
check('Row 3 of 3' in texts() and 'Selin Ak' in texts() and 'Column 1' in texts(), 'csv: no names row: columns numbered, the same row stays')
tap_text('<')
tap_text('<')
check('Row 1 of 3' in texts() and 'Ad Soyad' in texts() and '> Full name' in texts(), 'csv: no names row: the first row is data')
tap_text('Names row: no')
tap_text('Import 2')
g.L.eval('run_timers')()
check(state().screen == 'list' and state().n == 4, 'csv: imported')
alls = {u(e.name): B.from_line(e.line) for e in g.api.all().values()}
check(('tel', 'cell', '0532 7') in fields(alls['Mehmet Öz']), 'csv: the chosen kind used')
check(any(k == 'title' for k, _, _ in fields(alls['Selin Ak'])), 'csv: Ünvan as job title')

# a UTF-16 CSV (Excel "Unicode text")
put_file('u16.csv', '﻿Name\tPhone\r\nDeniz\t0544\r\n'.encode('utf-16-le'))
tap_text('Import')
tap_text('u16.csv')
g.L.eval('run_timers')()
check(state().screen == 'csv' and 'Deniz' in texts(), 'csv: UTF-16 with tabs read')
g.key('back')
check(state().screen == 'files', 'csv: Back cancels')
g.key('back')
check(state().screen == 'list', 'files: Back to the list')
check(g.L.eval('on_input')(g.g.ctx, L.eval("{type='key', key='back', phase='up'}")) is False, 'list: Back left to the host')

# a big book is saved in several files of at most 200 KB
big = L.eval('function(n) local t = {} for i = 1, n do t[i] = { line = "fn:=Person " .. i .. "\\ttel:cell=" .. string.rep("1", 120), name = "P" } end return t end')(2500)
B.save(big)
check(g.store['book1.txt'] is not None and g.store['book2.txt'] is not None and len(str(g.store['book1.txt'])) <= 200000, 'storage: split into files')
B.save(L.eval('{}'))
check(g.store['book2.txt'] is None, 'storage: old files removed')

# ------------------------------------------------------------------ the lock screen itself
from lupa import lua54
import harness
LK = lua54.LuaRuntime(unpack_returned_tuples=True, encoding='latin-1')
LK.execute(harness.STUBS)
LK.execute(STUBS)
LS = os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')
LK.execute(f'dofile([[{LS}]])')
lk_draw = LK.eval('function() drawn, images = {}, {}; on_load(ctx); on_draw(ctx, gg); return drawn end')
t0 = [u(d.s) for d in lk_draw().values()]
check(any('Open a contact and tap Sleep screen.' in x for x in t0), 'lock screen: a hint without a card')
c = B.from_line(next(e.line for e in g.api.all().values() if u(e.name) == 'Ahmet Yılmaz'))
e0 = B.entry(c)
card = 'dup=x\nname=Ahmet Yılmaz\ninfo=Manager, Parge\ninfo=+90 532\n==\n' + 'BEGIN:VCARD\r\n' + 'N' * 900 + '\r\nEND:VCARD\r\n' + '\n==\nBEGIN:VCARD\r\nFN:Ahmet\r\nEND:VCARD\r\n'
LK.globals().store['lock.txt'] = card.encode('utf-8').decode('latin-1')
LK.execute('qr_max = 400')
t1 = [u(d.s) for d in lk_draw().values()]
imgs = list(LK.globals().images.values())
check('Ahmet Yılmaz' in t1 and 'Manager, Parge' in t1 and '+90 532' in t1, 'lock screen: name and info lines')
check(len(imgs) == 1 and imgs[0].invert is False, 'lock screen: one QR code drawn')
codes = [u(q.s) for q in LK.globals().qr_calls.values()]
check(len(codes) == 2 and codes[1].startswith('BEGIN:VCARD\r\nFN:Ahmet'), 'lock screen: a too-long version falls back to the shorter one')
LK.execute('dark = true')
lk_draw()
check(list(LK.globals().images.values())[-1].invert is True, 'lock screen: inverted in dark mode')

g.no_err()
print('\n' + ('ALL OK' if not fails else f'{len(fails)} FAILED: {fails}'))
sys.exit(1 if fails else 0)
