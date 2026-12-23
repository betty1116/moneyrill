# Where two servers' exports differ, by name only: which tables, rows and fields (JSON) and which columns (CSV) differ,
# never a value. Used by scripts/rehearse-sqlite.sh on copies of production.
#   python3 scripts/compare-export.py PORT_A PORT_B   (passphrase on stdin, the same for both)
import csv, io, json, sys, urllib.request

def session(port, passphrase):
    req = urllib.request.Request(f'http://localhost:{port}/api/auth/login', data=json.dumps({'passphrase': passphrase}).encode(),
                                 method='POST', headers={'Content-Type': 'application/json'})
    r = urllib.request.urlopen(req, timeout=30)
    return next(v for k, v in r.headers.items() if k.lower() == 'set-cookie').split(';')[0]

def get(port, cookie, path):
    r = urllib.request.urlopen(urllib.request.Request(f'http://localhost:{port}{path}', headers={'Cookie': cookie}), timeout=60)
    return dict((k.lower(), v) for k, v in r.headers.items()), r.read()

a, b = sys.argv[1], sys.argv[2]
p = sys.stdin.readline().rstrip('\n')
ca, cb = session(a, p), session(b, p)
for path in ['/api/export', '/api/export.csv']:
    (ha, ba), (hb, bb) = get(a, ca, path), get(b, cb, path)
    for h in ['content-type', 'content-disposition']:
        if ha.get(h) != hb.get(h):
            print(f'{path}: header {h} differs: {ha.get(h)!r} vs {hb.get(h)!r}')
    if path.endswith('.csv'):
        ra, rb = list(csv.reader(io.StringIO(ba.decode()))), list(csv.reader(io.StringIO(bb.decode())))
        print(f'{path}: {len(ra)} vs {len(rb)} lines; header {"same" if ra[:1] == rb[:1] else "differs"}')
        ra, rb = (r[:1] + sorted(r[1:], key=lambda c: (c[2], c[0], c)) for r in (ra, rb)) # accounts that share a kind and a name have no promised order
        cols = {}
        for x, y in zip(ra[1:], rb[1:]):
            for i, (u, v) in enumerate(zip(x, y)):
                if u != v:
                    cols[ra[0][i]] = cols.get(ra[0][i], 0) + 1
        print(f'{path}: differing cells by column: {cols or "none"}')
        if ba != bb and not cols and len(ra) == len(rb):
            crlf = b'\r\n'
            print(f'{path}: same cells; the bytes differ (order of accounts that share a name, line endings or quoting): CRLF in a: {crlf in ba}, in b: {crlf in bb}; '
                  f'a ends {ba[-2:]!r}, b ends {bb[-2:]!r}')
    else:
        ja, jb = json.loads(ba), json.loads(bb)
        for k in sorted(set(ja) | set(jb)):
            if k != 'tables' and ja.get(k) != jb.get(k) and k != 'exportedAt':
                print(f'{path}: top-level {k} differs')
        ta, tb = ja.get('tables', {}), jb.get('tables', {})
        for t in sorted(set(ta) | set(tb)):
            x, y = ta.get(t, []), tb.get(t, [])
            if x == y:
                continue
            x, y = (sorted(z, key=lambda r: json.dumps([r.get('id'), r], sort_keys=True)) for z in (x, y)) # today's version promises no order
            fields = {}
            for r1, r2 in zip(x, y):
                for f in set(r1) | set(r2):
                    if r1.get(f) != r2.get(f):
                        kind = 'type' if type(r1.get(f)) != type(r2.get(f)) else 'value'
                        fields[f'{f} ({kind})'] = fields.get(f'{f} ({kind})', 0) + 1
            print(f'{path}: table {t}: {len(x)} vs {len(y)} rows; differing fields: {fields or "row order only"}')

# Headers carry no amounts: show them where they differ, and the page and health answers.
for path in ['/api/export', '/api/export.csv']:
    (ha, _), (hb, _) = get(a, ca, path), get(b, cb, path)
    print(f'{path}: content-disposition {ha.get("content-disposition")!r} vs {hb.get("content-disposition")!r}')
for path in ['/', '/api/health']:
    ra = urllib.request.urlopen(f'http://localhost:{a}{path}', timeout=10)
    rb = urllib.request.urlopen(f'http://localhost:{b}{path}', timeout=10)
    xa, xb = ra.read(), rb.read()
    print(f'{path}: status {ra.status} vs {rb.status}; content-type {ra.headers.get("Content-Type")!r} vs {rb.headers.get("Content-Type")!r}; '
          f'body {"same" if xa == xb else "differs"}' + (f': {xa[:90]!r} vs {xb[:90]!r}' if path.endswith('health') else ''))
