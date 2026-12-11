"""Live check of the listing against a real link (read from test/local-link.txt, which is not
committed): pages the whole link with the app's page size and fields, and prints the request count,
the largest answer and the file count. Lists only; downloads nothing.

  python -I apps/docdownloader/test/live_list.py
"""
import json, os, urllib.parse, urllib.request
HERE = os.path.dirname(os.path.abspath(__file__))
LINK = open(os.path.join(HERE, 'local-link.txt'), encoding='utf-8').read().split()[0]
API = 'https://cloud-api.yandex.net/v1/disk/public/resources'
FIELDS = 'type,name,size,_embedded.total,_embedded.items.name,_embedded.items.type,_embedded.items.size,_embedded.items.path'


def get(path, off):
    q = {'public_key': LINK, 'limit': 200, 'offset': off, 'fields': FIELDS}
    if path:
        q['path'] = path
    with urllib.request.urlopen(API + '?' + urllib.parse.urlencode(q), timeout=30) as r:
        b = r.read()
        return json.loads(b), len(b)


stack, files, reqs, big = [None], 0, 0, 0
while stack:
    d, off = stack.pop(), 0
    while True:
        j, n = get(d, off)
        reqs, big = reqs + 1, max(big, n)
        items = j.get('_embedded', {}).get('items', [])
        for i in items:
            if i['type'] == 'dir':
                stack.append(i['path'])
            else:
                files += 1
        off += len(items)
        if not items or off >= j['_embedded']['total']:
            break
print(f'requests {reqs}, largest answer {big} B (limit 131072), files {files}')
