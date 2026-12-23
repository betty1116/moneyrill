# What one copy of an installation has that another lacks, for two SQLite databases that began as the same data:
#   python3 scripts/compare-copies.py FIRST.db SECOND.db
# Counts and names only, never a value. Give it copies: SQLite may tidy up the files next to a database it opens. Exit 0: SECOND holds everything FIRST does;
# 3: FIRST has something of its own (rows, or something the owner typed). Used by scripts/docker-to-mac.sh.
import sqlite3, sys
from urllib.parse import quote

def rows(db, sql):
    return [dict(r) for r in db.execute(sql)]

def read(path):
    db = sqlite3.connect(f'file:{quote(path)}?mode=rw', uri=True)
    db.row_factory = sqlite3.Row
    db.execute('PRAGMA query_only=ON') # mode=ro cannot open a closed database that keeps a write-ahead log
    # Ids that a server made up itself can differ between the copies: a bank transaction is known by the bank's id.
    category = {r['id']: r['key'] or r['name'] for r in rows(db, 'SELECT id,key,name FROM categories')}
    tx, passing = {}, set() # passing: pending, or taken back by the bank, so one copy may rightly not have it
    for r in rows(db, 'SELECT id,provider_id,pending,removed_at FROM transactions'):
        tx[r['id']] = r['provider_id'] or r['id']
        if r['pending'] or r['removed_at']: passing.add(tx[r['id']])
    def typed(table): # everything in a table that only the owner fills
        out = []
        for r in rows(db, f'SELECT * FROM {table}'):
            r = {k: v for k, v in r.items() if k not in ('id', 'created_at', 'updated_at', 'group_id', 'last_applied_at', 'last_applied_count')}
            for k in r:
                if k == 'category_id': r[k] = category.get(r[k])
                if k == 'transaction_id': r[k] = tx.get(r[k])
            out.append(tuple(sorted((k, str(v)) for k, v in r.items())))
        return out
    edits = {}
    for r in rows(db, 'SELECT id,user_date,category_id,notes FROM transactions'):
        edits[tx[r['id']]] = (r['user_date'], category.get(r['category_id']), r['notes'])
    for r in rows(db, 'SELECT provider_id,category_id,notes FROM investment_transactions'):
        edits['investment', r['provider_id']] = (None, category.get(r['category_id']), r['notes'])
    out = {
        'rows': {
            'accounts': [r['id'] for r in rows(db, 'SELECT id FROM accounts')],
            'connections': [r['id'] for r in rows(db, 'SELECT id FROM connections')],
            'transactions': [t for t in tx.values() if t not in passing],
            'investment transactions': [r['k'] for r in rows(db, 'SELECT provider_id AS k FROM investment_transactions WHERE removed_at IS NULL')],
            'balances (account and day)': [(r['account_id'], r['date']) for r in rows(db, 'SELECT account_id,date FROM balance_snapshots')],
            'holdings (account, security and day)': [(r['account_id'], r['security_id'], r['date']) for r in rows(db, 'SELECT account_id,security_id,date FROM holding_snapshots')],
            'imported net worth days': [r['date'] for r in rows(db, 'SELECT date FROM imported_net_worth')],
        },
        'typed': {**{t: typed(t) for t in ('manual_holdings', 'categories', 'category_groups', 'rules', 'transaction_splits')},
                  'balances you typed': [tuple(r.values()) for r in rows(db, "SELECT account_id,date,current_balance FROM balance_snapshots WHERE provenance='manual'")]},
        'passing': passing,
        'included': {r['id']: (r['included'], r['name']) for r in rows(db, 'SELECT id,included,name FROM accounts')},
        'edits': edits,
        'last': (rows(db, 'SELECT max(started_at) AS t FROM sync_runs')[0]['t'] or 'never')[:16],
    }
    db.close()
    return out

a, b = read(sys.argv[1]), read(sys.argv[2])
print(f'  last sync: first copy {a["last"]}, second copy {b["last"]} (UTC)')
own = 0
for kind in ('rows', 'typed'):
    for name in a[kind]:
        x, y = a[kind][name], b[kind][name]
        y_all = set(y) | (b['passing'] if name == 'transactions' else set())
        missing = len([r for r in set(x) if r not in y_all])
        extra = len([r for r in set(y) if r not in set(x)])
        own += missing
        if missing or extra:
            print(f'  {name}: {missing} only in the first copy, {extra} only in the second')
changed = [k for k in a['edits'] if a['edits'][k] != b['edits'].get(k, (None, None, ''))]
# Which edit is the later one cannot be told (a sync touches updated_at too): any note, category or date the first has counts.
own_edits = [k for k in changed if any(a['edits'][k])]
settings = [k for k in a['included'] if k in b['included'] and a['included'][k] != b['included'][k]]
if changed: print(f'  transactions whose note, category or date you set differently: {len(changed)}, {len(own_edits)} of them with one in the first copy')
if settings: print(f'  accounts with another name or included setting: {len(settings)}')
own += len(own_edits) + len(settings)
print('  The first copy has something of its own (see above).' if own else '  The second copy holds everything the first one does.')
sys.exit(3 if own else 0)
