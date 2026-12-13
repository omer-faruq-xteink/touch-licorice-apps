"""Offline test of the File Bridge send side (tab Gửi) against the real tools/filebridge_server.py.
The source is a folder in memory on the card; the send only reads it. Run it after
test_filebridge.py.

  python3 -I apps/filebridge/test_filebridge_send.py
"""
import hashlib
import os
import shutil
import socket
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
sys.path.insert(0, HERE)
import filebridge_server as fb  # noqa: E402
import test_filebridge as tf  # noqa: E402

PIN = '123456'
fails = []


def check(cond, name, info=''):
    print(('ok    ' if cond else 'FAIL  ') + name + ('' if cond else '  ' + str(info)))
    if not cond:
        fails.append(name)


def serve(bridge):
    httpd = fb.serve(bridge, '127.0.0.1', 0)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd


def main():
    tmp = tempfile.mkdtemp(prefix='fbsend_')
    inbox = os.path.join(tmp, 'inbox')
    outbox = os.path.join(tmp, 'outbox')
    bridge = fb.Bridge(outbox, inbox, PIN)
    httpd = serve(bridge)
    port = httpd.server_address[1]
    try:
        # 1. a 300 KB file from Public: identical on the Mac, 5 pieces and done
        data = os.urandom(300 * 1024)
        log = []
        L = tf.run_probe(port, log, target_files={'src.bin': data})
        L.execute("send_entry('Public', 'src.bin', nil)")
        got = open(os.path.join(inbox, 'src.bin'), 'rb').read() if os.path.exists(os.path.join(inbox, 'src.bin')) else None
        check(got == data, 'send 300 KB: the Mac has the identical file', len(got or b''))
        posts = [x for x in log if x[0] == 'POST' and x[1].startswith('/inbox/src.bin?')]
        check(len(posts) == 5 and all(x[2] == 200 for x in posts), 'send 300 KB: 5 pieces, all 200', posts)
        done = [x for x in log if x[1].startswith('/inbox/src.bin/done')]
        check(len(done) == 1 and done[0][2] == 200, 'send 300 KB: done answered 200', done)
        check(L.eval('card.Public.data["src.bin"]') == data, 'send: the card file is only read, not changed')

        # 2. a broken send: the Mac holds 100 KB of the same file in its .part; sending from 0
        #    gets 409 with offset 102400 and continues from there
        data2 = os.urandom(200 * 1024)
        with open(os.path.join(inbox, 'resume.bin.part'), 'wb') as f:
            f.write(data2[:100 * 1024])
        log2 = []
        L2 = tf.run_probe(port, log2, target_files={'resume.bin': data2})
        L2.execute("send_entry('Public', 'resume.bin', nil)")
        got2 = open(os.path.join(inbox, 'resume.bin'), 'rb').read() if os.path.exists(os.path.join(inbox, 'resume.bin')) else None
        check(got2 == data2, 'resume: the Mac has the identical file', len(got2 or b''))
        trunc = [x for x in log2 if x[1].startswith('/inbox/resume.bin/truncate') and x[2] == 200]
        check(len(trunc) == 1, 'resume: the Mac copy is cut back to the matching piece (64 KB)', trunc)
        r200 = [x for x in log2 if x[1].startswith('/inbox/resume.bin?') and x[2] == 200]
        check(len(r200) == 3, 'resume: 3 pieces after 64 KB (64 + 64 + 11 KB)', r200)
        check(not [x for x in log2 if x[1].startswith('/inbox/resume.bin?') and x[2] == 409], 'resume: no 409 needed')

        # 2b. a stale partial copy of ANOTHER file with the same name: piece 1 differs, the Mac
        #     copy is cut to 0 and the whole file is sent
        other = os.urandom(100 * 1024)
        with open(os.path.join(inbox, 'stale.bin.part'), 'wb') as f:
            f.write(other)
        data2b = os.urandom(200 * 1024)
        log2b = []
        L2b = tf.run_probe(port, log2b, target_files={'stale.bin': data2b})
        L2b.execute("send_entry('Public', 'stale.bin', nil)")
        got2b = open(os.path.join(inbox, 'stale.bin'), 'rb').read() if os.path.exists(os.path.join(inbox, 'stale.bin')) else None
        check(got2b == data2b, 'stale part of another file: the Mac ends with the card file', len(got2b or b''))
        t0 = [x for x in log2b if x[1].startswith('/inbox/stale.bin/truncate') and x[2] == 200]
        check(len(t0) == 1, 'stale part: cut back to 0', t0)

        # 2c. the same file again: the Mac already has it, so nothing is sent
        log_again = []
        L_again = tf.run_probe(port, log_again, target_files={'src.bin': data})
        L_again.execute("send_entry('Public', 'src.bin', nil)")
        posts_again = [x for x in log_again if x[0] == 'POST']
        check(not posts_again, 'already on the Mac: no piece is sent', posts_again)
        check(L_again.eval('sending') is None, 'already on the Mac: the send ends')

        # 2d. same name, same size, different content: not the same file, so it is sent and
        #     refused at done (409 exists); the Mac's file is untouched
        other_same_size = os.urandom(300 * 1024)
        log_diff = []
        L_diff = tf.run_probe(port, log_diff, target_files={'src.bin': other_same_size})
        L_diff.execute("send_entry('Public', 'src.bin', nil)")
        dd = [x for x in log_diff if x[1].startswith('/inbox/src.bin/done')]
        check(dd and dd[0][2] == 409, 'same size, other content: refused at done (409)', dd)
        check(open(os.path.join(inbox, 'src.bin'), 'rb').read() == data, 'same size, other content: Mac file untouched')

        # 3. a name the Mac already has: done answers 409 exists; the Mac's file is untouched
        existing = b'the Mac already has this'
        with open(os.path.join(inbox, 'dup.bin'), 'wb') as f:
            f.write(existing)
        log3 = []
        L3 = tf.run_probe(port, log3, target_files={'dup.bin': b'card copy'})
        L3.execute("send_entry('Public', 'dup.bin', nil)")
        d = [x for x in log3 if x[1].startswith('/inbox/dup.bin/done')]
        check(d and d[0][2] == 409, 'exists: done answered 409', d)
        check(open(os.path.join(inbox, 'dup.bin'), 'rb').read() == existing, 'exists: the Mac file is untouched')

        # 4. a name with an apostrophe goes through the URL encoded and arrives as itself
        data4 = b'apostrophe test'
        log4 = []
        L4 = tf.run_probe(port, log4, target_files={"Aesop's Fables.epub": data4})
        L4.execute("send_entry('Public', \"Aesop's Fables.epub\", nil)")
        check(os.path.exists(os.path.join(inbox, "Aesop's Fables.epub")), 'apostrophe name arrives on the Mac')

        # 5. no answer from the Mac: the send stops, nothing is written, the card is untouched
        s = socket.socket()
        s.bind(('127.0.0.1', 0))
        dead_port = s.getsockname()[1]
        s.close()
        data5 = os.urandom(70 * 1024)
        log5 = []
        L5 = tf.run_probe(dead_port, log5, target_files={'lost.bin': data5})
        L5.execute("send_entry('Public', 'lost.bin', nil)")
        check(not os.path.exists(os.path.join(inbox, 'lost.bin')), 'no answer: nothing reaches the Mac')
        check(L5.eval('card.Public.data["lost.bin"]') == data5, 'no answer: the card file is untouched')

        # 6. an empty or missing file is refused before anything is sent
        log6 = []
        L6 = tf.run_probe(port, log6)
        L6.execute("send_entry('Public', 'missing.bin', nil)")
        check(not log6 or all(x[0] == 'GET' for x in log6), 'missing file: no POST is sent', log6)
    finally:
        httpd.shutdown()
        httpd.server_close()
        shutil.rmtree(tmp, ignore_errors=True)
    print()
    print('FAILED: %d' % len(fails) if fails else 'all checks passed')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
