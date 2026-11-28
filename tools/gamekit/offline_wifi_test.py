"""Wi-Fi in the offline articles of a reading app: each app's test calls run(globals(), labels,
'<app>') after highlights_reader_test.run (it uses its hdraw), with labels the menu rows to tap
(prefixes) to reach the offline articles list.

Checks: in that list the app does not keep Wi-Fi up: the first input there (or in the menu that
leads to it, RSS's Offline) lets it go once (keep_wifi(1)), later inputs call nothing; back in the menu an input keeps it up again (minutes).
"""


def run(ns, labels, app):
    L = ns['L']
    tap, key = ns['tap'], ns['key']
    L.execute("wkept = {}; if not wsaved then wsaved = ctx.net.keep_wifi end; "
              "ctx.net.keep_wifi = function(self, ms) wkept[#wkept + 1] = ms end")

    def kept():
        t = L.globals().wkept
        return [int(t[i]) for i in range(1, len(t) + 1)]

    def tap_prefix(lab):
        r = {str(v.s): (int(v.x), int(v.y)) for v in L.globals().hdraw().values() if v.k == 'text'}
        k = next((k for k in r if k.startswith(lab)), None)
        assert k, (lab, list(r))
        tap(r[k][0] + 5, r[k][1] + 5)
        ns['g'].flush()

    for _ in range(5):
        key('back')
    n = len(kept())
    for lab in labels:
        tap_prefix(lab)
    for _ in range(3):
        key('right')
        key('left')
    after = kept()[n:]
    assert after.count(1) == 1 and after[-1] == 1, ('let go once, then nothing', after)

    for _ in range(5):
        key('back')
    n = len(kept())
    key('down')
    assert kept()[n:] and kept()[-1] >= 60000, ('kept up again in the menu', kept(), [str(v.s) for v in L.globals().hdraw().values() if v.k == 'text'][:8])
    L.execute("ctx.net.keep_wifi = wsaved")
    print(app + ': Wi-Fi in the offline articles OK')
