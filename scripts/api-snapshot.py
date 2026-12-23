# Regression snapshot of the HTTP API (read-only calls plus rejected requests; never creates data).
# Before a refactor:  python3 scripts/api-snapshot.py 3002 baseline
# After deploying:    python3 scripts/api-snapshot.py 3002 compare   (3003 = production)
# Hashes stand in for financial data, so the saved file holds no balances, and a comparison prints only hashes.
# Signed in (sign-in is always required, so without it every data call is a 401): add --passphrase-stdin and give the
# passphrase on stdin, e.g. from a password manager; it is never an argument or in the environment.
#   python3 scripts/api-snapshot.py 3002 baseline --passphrase-stdin
# --same-data, for two servers on copies of the same database: ids and times count too. The order of rows does not where
# the older version never promised one (the export, rows of the same day in the overview, and accounts with the same kind and name in the CSV).
import csv,json,sys,hashlib,urllib.request,urllib.error,urllib.parse,os
port=sys.argv[1];mode=sys.argv[2]
base=f'http://localhost:{port}'
cookie=None
VOLATILE={'last_synced','provider_as_of','observed_at','started_at','finished_at','computed_at','exportedAt','id'}
SAME_DATA='--same-data' in sys.argv[3:]
if SAME_DATA: VOLATILE={'computed_at','updated_at','exportedAt'} # at start each server works out the net worth and the automatic categories itself
def call(path,method='GET',body=None,headers=None):
    hs={'Content-Type':'application/json',**({'Cookie':cookie} if cookie else {}),**(headers or {})}
    req=urllib.request.Request(base+path,data=None if body is None else json.dumps(body).encode(),method=method,headers=hs)
    try:
        r=urllib.request.urlopen(req,timeout=40);return r.status,{k.lower():v for k,v in r.headers.items()},r.read() # header names: Node sends them in lower case
    except urllib.error.HTTPError as e:
        return e.code,{k.lower():v for k,v in e.headers.items()},e.read()
def strip(o,top=True):
    if isinstance(o,dict): return {k:strip(v,False) for k,v in o.items() if k not in VOLATILE or (k=='id' and top is False and False)}
    if isinstance(o,list): return [strip(x,False) for x in o]
    return o
snap={}
if '--passphrase-stdin' in sys.argv[3:]:
    s,hd,b=call('/api/auth/login','POST',{'passphrase':sys.stdin.readline().rstrip('\n')})
    if s!=200: sys.exit(f'sign-in failed ({s})')
    cookie=hd.get('set-cookie','').split(';')[0]
    if not cookie: sys.exit('sign-in answered without a session cookie')
    snap['signed-in']=True
def h(x): return hashlib.sha256(json.dumps(x,sort_keys=True).encode()).hexdigest()[:12]
def rows(x):
    if not SAME_DATA or not isinstance(x,list) or not all(isinstance(r,dict) for r in x): return x
    return [[r.get('date') for r in x],sorted(x,key=lambda r:json.dumps(r,sort_keys=True))]
def csv_hash(b):
    if not SAME_DATA: return hashlib.sha256(b).hexdigest()[:12]
    # Sorted by kind and name; the older version left accounts that share both in any order. So: that order, and every whole line.
    head,*lines=b.decode().split('\n');cells=list(csv.reader(lines))
    return h([head,[[c[2],c[0]] for c in cells],sorted(lines)])
s,hd,b=call('/api/health');d=json.loads(b);d.pop('version',None);snap['health']=[s,d] # the build's commit always differs
s,hd,b=call('/api/overview');d=json.loads(b)
if s==401: sys.exit('Signed out: every data call answers 401. Add --passphrase-stdin and give the passphrase on stdin.')
snap['overview.status']=s
for k,v in d.items():
    if k=='runs': snap['overview.runs.len']=min(len(v),8);continue
    snap['overview.'+k]=h(rows(strip(v))) if isinstance(v,(list,dict)) else v
    if isinstance(v,list): snap['overview.'+k+'.len']=len(v)
s,hd,b=call('/api/export');d=json.loads(b);snap['export']=[s,d['version'],d['environment'],{t:h(rows(strip(x))[1] if SAME_DATA and x else strip(x)) for t,x in d['tables'].items()},hd.get('content-disposition')]
s,hd,b=call('/api/export.csv');snap['csv']=[s,hd.get('content-type'),hd.get('content-disposition'),csv_hash(b)]
# Every other read route, hashed: the whole transactions list (page by page) and each report's default view.
for route in ['/api/categories','/api/rules','/api/sync/schedule','/api/investments/cash-flows','/api/reports/cash-flow',
              '/api/reports/categories','/api/reports/categories?type=income','/api/reports/cash-flow?interval=year']:
    s,hd,b=call(route);snap['get '+route]=[s,h(strip(json.loads(b)))]
cursor=None;pages=[]
for _ in range(200):
    s,hd,b=call('/api/transactions'+(f'?cursor={urllib.parse.quote(cursor)}' if cursor else ''))
    d=json.loads(b);pages.append([s,h(strip(d.get('transactions',d)))]);cursor=d.get('nextCursor')
    if not cursor: break
snap['transactions.pages']=len(pages);snap['transactions']=h(pages)
s,hd,b=call('/api/nope');snap['404']=[s,b.decode()]
s,hd,b=call('/api/overview',headers={'Origin':'https://example.com'});snap['cross-origin']=[s,b.decode()]
s,hd,b=call('/api/overview',headers={'Host':'evil.example'});snap['bad-host']=[s,b.decode()]
s,hd,b=call('/api/accounts','POST',{'name':'','kind':'cash','balance':'1'});snap['bad-account']=[s,b.decode()]
s,hd,b=call('/api/accounts/does-not-exist','PATCH',{'included':False});snap['patch-missing']=[s,b.decode()]
s,hd,b=call('/api/import','POST',{'version':2});snap['bad-import']=[s,b.decode()]
s,hd,b=call('/api/exchange','POST',{'public_token':'public-sandbox-bad' if port=='3003' else 'public-production-bad'});snap['bad-exchange']=[s,b.decode()]
s,hd,b=call('/api/connections/nope/disconnect','POST',{});snap['disconnect-missing']=[s,b.decode()]
s,hd,b=call('/');snap['index']=[s,hd.get('content-type')]
if port=='3003':
    s,hd,b=call('/api/sandbox-samples','POST',{});snap['samples']=[s,b.decode()]
f=f'.api-snapshot-{port}.json'
if mode=='baseline':
    json.dump(snap,open(f,'w'),indent=1,sort_keys=True);print('saved',len(snap),'checks')
else:
    base_=json.load(open(f));diffs=[k for k in set(base_)|set(snap) if base_.get(k)!=snap.get(k)]
    print(json.dumps({'checks':len(snap),'differences':len(diffs),'diff':{k:{'before':h(base_.get(k)),'after':h(snap.get(k))} for k in sorted(diffs)[:20]}},indent=1))
