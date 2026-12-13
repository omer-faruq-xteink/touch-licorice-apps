"""Offline tests of tools/filebridge_server.py: a real server on a free port, driven like the reader
drives it (X-PIN header, Range, offset pieces, long poll). Nothing leaves this machine.

  python3 -I tools/test_filebridge_server.py
"""
import http.client
import json
import os
import shutil
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import filebridge_server as fb  # noqa: E402

PIN = '123456'


class ServerCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='fbtest_')
        self.outbox = os.path.join(self.tmp, 'outbox')
        self.inbox = os.path.join(self.tmp, 'inbox')
        self.bridge = fb.Bridge(self.outbox, self.inbox, PIN)
        self.httpd = fb.serve(self.bridge, '127.0.0.1', 0)
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def req(self, method, path, body=None, headers=None, pin=PIN):
        conn = http.client.HTTPConnection('127.0.0.1', self.port, timeout=30)
        h = {}
        if pin is not None:
            h['X-PIN'] = pin
        h.update(headers or {})
        conn.request(method, path, body=body, headers=h)
        r = conn.getresponse()
        data = r.read()
        conn.close()
        return r.status, dict(r.getheaders()), data

    def jreq(self, method, path, body=None, headers=None):
        status, hdrs, data = self.req(method, path, body, headers)
        return status, (json.loads(data) if data else None), hdrs

    def put_outbox(self, name, data):
        with open(os.path.join(self.outbox, name), 'wb') as f:
            f.write(data)

    def outbox_id(self, name):
        return fb.hashlib.sha256(name.encode('utf-8')).hexdigest()[:16]


class TestAuth(ServerCase):
    def test_pin_required(self):
        self.assertEqual(self.req('GET', '/hello', pin=None)[0], 401)
        self.assertEqual(self.req('GET', '/hello', pin='000000')[0], 401)
        status, _, data = self.req('GET', '/hello')
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data)['version'], fb.VERSION)

    def test_put_patch_delete_refused(self):
        for m in ('PUT', 'PATCH', 'DELETE'):
            self.assertEqual(self.req(m, '/outbox')[0], 405, m)


class TestOutbox(ServerCase):
    def test_lists_files_only_and_hides_dot_and_part(self):
        self.put_outbox('a.epub', b'x' * 10)
        self.put_outbox('.hidden', b'x')
        self.put_outbox('b.txt.part', b'x')
        os.mkdir(os.path.join(self.outbox, 'folder'))
        status, entries, _ = self.jreq('GET', '/outbox')
        self.assertEqual(status, 200)
        self.assertEqual([e['name'] for e in entries], ['a.epub'])
        self.assertEqual(entries[0]['size'], 10)
        self.assertEqual(entries[0]['id'], self.outbox_id('a.epub'))
        self.assertFalse(entries[0]['sent'])

    def test_full_and_range_downloads(self):
        data = bytes(range(256)) * 4            # 1024 bytes, every value
        self.put_outbox('c.bin', data)
        fid = self.outbox_id('c.bin')
        status, hdrs, body = self.req('GET', '/file/' + fid)
        self.assertEqual((status, body), (200, data))
        status, hdrs, body = self.req('GET', '/file/' + fid, headers={'Range': 'bytes=100-199'})
        self.assertEqual(status, 206)
        self.assertEqual(body, data[100:200])
        self.assertEqual(hdrs['Content-Range'], 'bytes 100-199/1024')
        status, hdrs, body = self.req('GET', '/file/' + fid, headers={'Range': 'bytes=1000-'})
        self.assertEqual((status, body), (206, data[1000:]))
        status, hdrs, _ = self.req('GET', '/file/' + fid, headers={'Range': 'bytes=2000-3000'})
        self.assertEqual(status, 416)
        self.assertEqual(self.req('GET', '/file/nosuchid')[0], 404)

    def test_ack_marks_sent(self):
        self.put_outbox('d.txt', b'hello')
        fid = self.outbox_id('d.txt')
        self.assertEqual(self.jreq('POST', '/outbox/%s/ack' % fid)[0], 200)
        _, entries, _ = self.jreq('GET', '/outbox')
        self.assertTrue(entries[0]['sent'])
        self.assertEqual(self.jreq('POST', '/outbox/nosuchid/ack')[0], 404)


class TestInbox(ServerCase):
    def upload(self, name, offset, total, data):
        return self.jreq('POST', '/inbox/%s?offset=%d&total=%d' % (name, offset, total), body=data)

    def test_pieces_then_done(self):
        data = os.urandom(1000)
        total = len(data)
        s, b, _ = self.upload('book.epub', 0, total, data[:400])
        self.assertEqual((s, b['size']), (200, 400))
        s, b, _ = self.upload('book.epub', 400, total, data[400:800])
        self.assertEqual(s, 200)
        # a wrong offset is refused and the reader is told where to resume
        s, b, _ = self.upload('book.epub', 100, total, data[100:200])
        self.assertEqual((s, b['offset']), (409, 800))
        s, b, _ = self.upload('book.epub', 800, total, data[800:])
        self.assertEqual(s, 200)
        s, b, _ = self.jreq('POST', '/inbox/book.epub/done?total=%d' % total)
        self.assertEqual((s, b['ok']), (200, True))
        with open(os.path.join(self.inbox, 'book.epub'), 'rb') as f:
            self.assertEqual(f.read(), data)
        self.assertFalse(os.path.exists(os.path.join(self.inbox, 'book.epub.part')))

    def test_done_checks_size_and_clash(self):
        self.upload('x.txt', 0, 5, b'hello')
        s, b, _ = self.jreq('POST', '/inbox/x.txt/done?total=9')
        self.assertEqual((s, b['error']), (409, 'size'))
        s, _, _ = self.jreq('POST', '/inbox/x.txt/done?total=5')
        self.assertEqual(s, 200)
        self.upload('x.txt', 0, 5, b'again')
        s, b, _ = self.jreq('POST', '/inbox/x.txt/done?total=5')
        self.assertEqual((s, b['error']), (409, 'exists'))

    def test_name_is_sanitised(self):
        # the reader percent-encodes the name in the URL; the server sanitises what it decodes
        import urllib.parse
        quoted = urllib.parse.quote('a:b?.txt', safe='')
        s, b, _ = self.jreq('POST', '/inbox/%s?offset=0&total=2' % quoted, body=b'hi')
        self.assertEqual(s, 200)
        s, _, _ = self.jreq('POST', '/inbox/%s/done?total=2' % quoted)
        self.assertEqual(s, 200)
        self.assertTrue(os.path.exists(os.path.join(self.inbox, 'a_b_.txt')))

    def test_piece_too_large(self):
        old = fb.MAX_BODY
        fb.MAX_BODY = 16
        try:
            s, b, _ = self.upload('big.bin', 0, 100, b'x' * 100)
            self.assertEqual(s, 413)
        finally:
            fb.MAX_BODY = old


class TestSafeName(unittest.TestCase):
    def test_rules(self):
        self.assertEqual(fb.safe_name('a/b\\c.txt'), 'a_b_c.txt')
        self.assertEqual(fb.safe_name('.hidden'), 'hidden')
        self.assertEqual(fb.safe_name('trailing. '), 'trailing')
        self.assertEqual(fb.safe_name('CON.txt'), '_CON.txt')
        self.assertEqual(fb.safe_name('COM1'), '_COM1')
        long = 'Á' * 100                       # 2 bytes each in UTF-8
        cut = fb.safe_name(long, 120)
        self.assertLessEqual(len(cut.encode('utf-8')), 120)
        cut.encode('utf-8').decode('utf-8')   # cut on a character boundary


class TestWait(ServerCase):
    def test_timeout_then_change(self):
        s, b, _ = self.jreq('GET', '/wait?since=0&timeout=1')
        self.assertEqual(s, 200)
        self.assertTrue(b['changed'] or b['ts'] >= 1)
        ts = b['ts']
        s, b, _ = self.jreq('GET', '/wait?since=%d&timeout=1' % ts)
        self.assertFalse(b['changed'])
        self.assertEqual(b['ts'], ts)

        def later():
            time.sleep(0.3)
            self.put_outbox('new.txt', b'new')
        threading.Thread(target=later, daemon=True).start()
        s, b, _ = self.jreq('GET', '/wait?since=%d&timeout=5' % ts)
        self.assertTrue(b['changed'])
        self.assertEqual([e['name'] for e in b['outbox']], ['new.txt'])


class TestSums(ServerCase):
    def test_sums_of_complete_pieces_and_truncate(self):
        import hashlib
        data = os.urandom(fb.PIECE * 2 + 500)
        with open(os.path.join(self.inbox, 'p.bin.part'), 'wb') as f:
            f.write(data)
        s, b, _ = self.jreq('GET', '/inbox/p.bin/sums')
        self.assertEqual(s, 200)
        self.assertEqual(b['size'], len(data))
        self.assertEqual(b['piece'], fb.PIECE)
        # only complete pieces are summed; the 500-byte tail is not
        want = [hashlib.sha256(data[i * fb.PIECE:(i + 1) * fb.PIECE]).hexdigest() for i in range(2)]
        self.assertEqual(b['sums'], want)
        s, b, _ = self.jreq('POST', '/inbox/p.bin/truncate?size=%d' % fb.PIECE)
        self.assertEqual((s, b['size']), (200, fb.PIECE))
        with open(os.path.join(self.inbox, 'p.bin.part'), 'rb') as f:
            self.assertEqual(f.read(), data[:fb.PIECE])
        s, b, _ = self.jreq('POST', '/inbox/p.bin/truncate?size=%d' % (fb.PIECE * 10))
        self.assertEqual((s, b['error']), (409, 'size'))

    def test_no_part_gives_empty_sums(self):
        s, b, _ = self.jreq('GET', '/inbox/none.bin/sums')
        self.assertEqual((s, b['size'], b['sums']), (200, 0, []))
        self.assertEqual(self.jreq('POST', '/inbox/none.bin/truncate?size=0')[0], 404)


class TestDoneClash(ServerCase):
    def test_identical_leftover_part_is_dropped(self):
        data = os.urandom(1000)
        with open(os.path.join(self.inbox, 'c.bin'), 'wb') as f:
            f.write(data)
        with open(os.path.join(self.inbox, 'c.bin.part'), 'wb') as f:
            f.write(data)
        s, b, _ = self.jreq('POST', '/inbox/c.bin/done?total=1000')
        self.assertEqual((s, b['error'], b.get('same')), (409, 'exists', True))
        self.assertFalse(os.path.exists(os.path.join(self.inbox, 'c.bin.part')))
        with open(os.path.join(self.inbox, 'c.bin'), 'rb') as f:
            self.assertEqual(f.read(), data)

    def test_different_part_is_kept(self):
        with open(os.path.join(self.inbox, 'd.bin'), 'wb') as f:
            f.write(b'a' * 1000)
        with open(os.path.join(self.inbox, 'd.bin.part'), 'wb') as f:
            f.write(b'b' * 1000)
        s, b, _ = self.jreq('POST', '/inbox/d.bin/done?total=1000')
        self.assertEqual((s, b.get('same')), (409, False))
        self.assertTrue(os.path.exists(os.path.join(self.inbox, 'd.bin.part')))


class TestSumsFinal(ServerCase):
    def test_final_file_sums_include_the_short_tail(self):
        import hashlib
        data = os.urandom(fb.PIECE + 100)
        with open(os.path.join(self.inbox, 'f.bin'), 'wb') as f:
            f.write(data)
        s, b, _ = self.jreq('GET', '/inbox/f.bin/sums')
        self.assertEqual(s, 200)
        self.assertEqual(b['final']['size'], len(data))
        self.assertEqual(b['final']['sums'], [hashlib.sha256(data[:fb.PIECE]).hexdigest(),
                                              hashlib.sha256(data[fb.PIECE:]).hexdigest()])
        s, b, _ = self.jreq('GET', '/inbox/none.bin/sums')
        self.assertIsNone(b['final'])


if __name__ == '__main__':
    unittest.main(verbosity=2)
