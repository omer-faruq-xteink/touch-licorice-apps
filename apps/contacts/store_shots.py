"""Store screenshots of Contacts, drawn from the offline harness with made-up people (real QR codes
from the qrcode package): the list, a contact with its QR code, the CSV check page and the sleep
screen. Writes dist/store/contacts/contacts-screenshot-0N-480x800.png.

  python -I apps/contacts/store_shots.py
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'gamekit'))
import qrcode  # noqa: E402
from lupa import lua54  # noqa: E402
import harness  # noqa: E402
import render  # noqa: E402
from harness import Game  # noqa: E402

OUT = os.path.join(ROOT, 'dist', 'store', 'contacts')
os.makedirs(OUT, exist_ok=True)

src = open(os.path.join(HERE, 'test_contacts.py'), encoding='utf-8').read()
a = src.index("STUBS = r'''") + 12
STUBS = src[a:src.index("'''", a)]
# every QR image carries its text as the key; render paints it from a real code
STUBS = STUBS.replace("local im = { width = 400, height = 400 }", "local im = { width = 390, height = 390, key = 'qr:' .. s }")


class QrImages(dict):
    def get(self, key, default=None):
        if key.startswith('qr:') and key not in self:
            q = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, border=4, box_size=1)
            q.add_data(key[3:].encode('utf-8'))
            q.make(fit=True)
            self[key] = q.make_image().get_image().convert('L').resize((390, 390), 0)
        return super().get(key, default)


render._images = QrImages(render._images)

PEOPLE = [('Mara Ellison', '+44 7700 900123', 'Northwind Studio', 'Designer'), ('Jonas Berg', '+49 151 2345 6789', '', ''),
          ('Leyla Kaya', '+90 532 000 11 22', 'Kaya Hukuk', 'Lawyer'), ('Tomás Rivera', '+34 612 345 678', 'Rivera & Sons', ''),
          ('Hana Sato', '+81 90 1234 5678', '', ''), ('Elif Demir', '+90 533 444 55 66', 'Demir Mimarlık', 'Architect'),
          ('Noah Fischer', '+41 79 123 45 67', 'Alpine Books', ''), ('Priya Nair', '+91 98765 43210', '', ''),
          ('Sam Okafor', '+234 803 123 4567', 'Lagos Print', 'Owner'), ('Ines Moreau', '+33 6 12 34 56 78', '', '')]


def vcard(n, t, o, ti):
    s = f'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:{n}\r\nTEL;TYPE=CELL:{t}\r\n'
    if o: s += f'ORG:{o}\r\n'
    if ti: s += f'TITLE:{ti}\r\n'
    s += f'EMAIL;TYPE=INTERNET:{n.split()[0].lower()}@example.com\r\nEND:VCARD\r\n'
    return s


g = Game(HERE, stubs=STUBS, encoding='utf-8', before_load=render.before)


def tap_text(label):
    for t, (x, y) in g.recs().items():
        if str(t) == label:
            g.tap(x + 3, y + 5)
            return
    raise AssertionError((label, list(g.recs())))


def run(): g.L.eval('run_timers')()


g.g.files_store['contacts.vcf'] = ''.join(vcard(*p) for p in PEOPLE)
g.g.files_store['outlook.csv'] = ('First Name,Last Name,Job Title,Company,Mobile Phone,E-mail Address,Business Street,Business City,Notes\r\n'
                                  'Olivia,Hart,Editor,Paper Lane Press,+1 555 0142,olivia@example.com,12 Elm St,Portland,Met at the book fair\r\n'
                                  'Ravi,Menon,,,+1 555 0199,ravi@example.com,,,\r\n')
tap_text('Import')
tap_text('contacts.vcf')
run()
tap_text('Import 10')
g.L.execute('fake_ms = fake_ms + 10000')      # the message has gone
render.shot(g, os.path.join(OUT, 'contacts-screenshot-01-480x800.png'))
tap_text('Mara Ellison')
render.shot(g, os.path.join(OUT, 'contacts-screenshot-02-480x800.png'))
tap_text('Back')
tap_text('Import')
tap_text('outlook.csv')
run()
render.shot(g, os.path.join(OUT, 'contacts-screenshot-03-480x800.png'))

# the sleep screen: lockscreen.lua in its own runtime, with the card the app writes
tap_text('Cancel')
g.key('back')
tap_text('Leyla Kaya')
tap_text('Sleep screen')
card = g.store['lock.txt']
LK = lua54.LuaRuntime(unpack_returned_tuples=True, encoding='utf-8')
LK.execute(harness.STUBS)
LK.execute(STUBS)
LK.globals().store['lock.txt'] = card
LK.globals().py_measure = render.measure
LK.execute(render.RECORDER)
LK.execute(f"dofile([[{os.path.join(HERE, 'lockscreen.lua').replace(os.sep, '/')}]])")


class Lock:
    L = LK
    draw = staticmethod(lambda: LK.eval('function() on_load(ctx); on_draw(ctx, gg) end')())


render.paint(render._calls(Lock)).save(os.path.join(OUT, 'contacts-screenshot-04-480x800.png'))
print('4 shots in', OUT)
