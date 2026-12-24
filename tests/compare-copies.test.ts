import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// scripts/compare-copies.py says whether the Mac app's earlier data holds anything Docker's does not, before it is set
// aside: it must never call a copy complete that lacks something.
const base = `
INSERT INTO accounts(id,name,institution,kind,source) VALUES('a','Everyday','Made-up Bank','cash','plaid');
INSERT INTO categories(id,name,key) VALUES(901,'Snacks',NULL);
INSERT INTO balance_snapshots(account_id,date,current_balance,provenance) VALUES('a','2026-01-01','1.00000000','plaid');
INSERT INTO transactions(id,account_id,provider_id,date,amount,name,provenance) VALUES('t1','a','p1','2026-01-01','1.00000000','Made up','plaid');`;

function compare(first: string, second: string) {
  const dir = mkdtempSync(join(tmpdir(), 'compare-copies-'));
  try {
    const make =
      'import sqlite3,sys\nc=sqlite3.connect(sys.argv[1]);c.executescript(open("src/server/migrations-sqlite/001_schema.sql").read());c.executescript(sys.argv[2]);c.close()';
    for (const [name, sql] of [
      ['first', first],
      ['second', second],
    ]) {
      const made = spawnSync('python3', ['-c', make, join(dir, `${name}.db`), base + sql], {
        encoding: 'utf8',
      });
      assert.equal(made.status, 0, made.stderr);
    }
    const r = spawnSync(
      'python3',
      ['scripts/compare-copies.py', join(dir, 'first.db'), join(dir, 'second.db')],
      {
        encoding: 'utf8',
      },
    );
    assert.equal(r.stderr, '');
    return r;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const newer = `INSERT INTO transactions(id,account_id,provider_id,date,amount,name,provenance) VALUES('t2','a','p2','2026-01-02','1.00000000','Made up','plaid');`;

test('a copy that only went on holds everything', () => {
  assert.equal(compare('', '').status, 0);
  assert.equal(compare('', newer).status, 0);
});

test('a bank transaction is the same one under another id, and a pending one may be gone', () => {
  assert.equal(compare(newer, newer.replace("'t2'", "'other'")).status, 0);
  const pending = newer
    .replace('provenance)', 'provenance,pending)')
    .replace("'plaid')", "'plaid',1)");
  assert.equal(compare(pending, '').status, 0);
});

for (const [what, sql] of [
  ['a transaction', newer],
  ['a note', "UPDATE transactions SET notes='mine';"],
  ['a category', 'UPDATE transactions SET category_id=901;'],
  ['a date', "UPDATE transactions SET user_date='2026-01-05';"],
  [
    'an account',
    "INSERT INTO accounts(id,name,institution,kind,source) VALUES('b','Jar','Home','cash','manual');",
  ],
  ['an account that does not count', 'UPDATE accounts SET included=0;'],
  ['a day of balances', "UPDATE balance_snapshots SET date='2026-01-02';"],
  ['a typed balance', "UPDATE balance_snapshots SET provenance='manual';"],
  ['a rule', `INSERT INTO rules(conditions,category_id) VALUES('{}',901);`],
  [
    'a split',
    "INSERT INTO transaction_splits(transaction_id,category_id,amount) VALUES('t1',901,'1.00000000');",
  ],
] as const) {
  test(`${what} only in the first copy is found`, () => {
    const r = compare(sql, '');
    assert.equal(r.status, 3, r.stdout);
    assert.match(r.stdout, /something of its own/);
  });
}
