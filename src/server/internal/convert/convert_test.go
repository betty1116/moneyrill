package convert

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
)

// hard holds the values most likely to change on the way. All made up.
const hard = `
SET timezone='America/New_York';
INSERT INTO connections(id,institution,token,products,environment,created_at,last_synced) VALUES
 ('hard','Bänk "Ünï" 🏦','not-a-token','["transactions", "ünï"]','sandbox','2025-03-09 01:59:59.999999-05','1969-12-31 23:59:59.000001+00');
INSERT INTO accounts(id,name,institution,kind,source,holdings_as_of) VALUES
 ('Z-hard',E'line\none\ttab ''quote'' \\ back','','cash','manual',NULL),('a-hard','','x','loan','manual','1969-02-28'),('é-hard','NULL','x','loan','manual','2024-02-29');
INSERT INTO balance_snapshots(account_id,date,observed_at,current_balance,provenance,holdings_adjustment) VALUES
 ('Z-hard','2024-02-29','2025-11-02 01:30:00.5-04',-9999999999999999.99999999,'p',0.00000001),
 ('Z-hard','2024-03-01','2025-11-02 01:30:00.5-05',NULL,'p',-0.1),('a-hard','0001-01-01','0001-01-01 00:00:00+00',0,'',0);
UPDATE balance_snapshots SET current_balance=0.3 WHERE account_id='a-hard';
INSERT INTO settings(key,value) VALUES('hard','{"z": {"k": "\u00e9\"\\"}, "a": 0.10, "n": 1e-7, "l": [null, true, 12345678901234567890]}'),('hard-null','null');
INSERT INTO categories(name,group_name) VALUES('Last one','Other');
DELETE FROM categories WHERE name='Last one';
DELETE FROM categories WHERE key='rsu';
UPDATE categories SET name='Éclairs 🥐', emoji='' WHERE key='coffee_shops';
-- What pg-boss leaves in a database that the Node server's worker ran on.
CREATE SCHEMA pgboss;
CREATE TYPE pgboss.job_state AS ENUM ('created','completed');
CREATE TABLE pgboss.job(id uuid NOT NULL, name text NOT NULL, state pgboss.job_state) PARTITION BY LIST (name);
CREATE TABLE pgboss.schedule(name text PRIMARY KEY, cron text);
INSERT INTO pgboss.schedule VALUES('production-sync','0 13 * * *');
RESET timezone;`

func source(t *testing.T) *db.DB {
	t.Helper()
	d := dbtest.Postgres(t)
	enginetest.Fill(t, d)
	if _, err := d.Exec(context.Background(), hard); err != nil {
		t.Fatal(err)
	}
	return d
}

func files(t *testing.T, dir string) (names []string) {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		names = append(names, e.Name())
	}
	return names
}

func TestEveryValueComesAcross(t *testing.T) {
	ctx := context.Background()
	src := source(t)
	before := enginetest.Tables(t, src)
	path := filepath.Join(t.TempDir(), "new.db")
	counts, err := ToSQLite(ctx, src, path, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(counts) != 20 || counts["transactions"] == 0 || counts["balance_observations"] <= counts["balance_snapshots"] {
		t.Fatalf("counts: %v", counts)
	}
	if got := files(t, filepath.Dir(path)); len(got) != 1 {
		t.Fatalf("one file: %v", got)
	}
	if fi, _ := os.Stat(path); fi.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v", fi.Mode())
	}
	// A second opinion, by other code than the converter's; and the source is as it was.
	d := dbtest.OpenURL(t, "sqlite:"+path)
	if enginetest.Tables(t, src) != before {
		t.Error("the source changed")
	}
	want, got := strings.Split(before, "\n"), strings.Split(enginetest.Tables(t, d), "\n")
	for i := range min(len(want), len(got)) {
		if want[i] != got[i] {
			t.Errorf("line %d\n  PostgreSQL %s\n  SQLite     %s", i, want[i], got[i])
		}
	}
	if len(want) != len(got) {
		t.Errorf("%d and %d lines", len(want), len(got))
	}
	for sql, want := range map[string]string{
		"SELECT current_balance FROM balance_snapshots WHERE account_id='Z-hard' AND date='2024-02-29'":     "-9999999999999999.99999999",
		"SELECT holdings_adjustment FROM balance_snapshots WHERE account_id='Z-hard' AND date='2024-02-29'": "0.00000001",
		"SELECT observed_at FROM balance_snapshots WHERE account_id='Z-hard' AND date='2024-02-29'":         "2025-11-02T05:30:00.500000Z",
		"SELECT observed_at FROM balance_snapshots WHERE account_id='Z-hard' AND date='2024-03-01'":         "2025-11-02T06:30:00.500000Z",
		"SELECT created_at FROM connections WHERE id='hard'":                                                "2025-03-09T06:59:59.999999Z",
		"SELECT last_synced FROM connections WHERE id='hard'":                                               "1969-12-31T23:59:59.000001Z",
		"SELECT name FROM accounts WHERE id='Z-hard'":                                                       "line\none\ttab 'quote' \\ back",
		"SELECT value FROM settings WHERE key='hard-null'":                                                  "null",
	} {
		var got string
		if err := d.QueryRow(ctx, sql).Scan(&got); err != nil || got != want {
			t.Errorf("%s: %q, want %q %v", sql, got, want, err)
		}
	}
	// The server starts on it, the triggers work again, and the id of the deleted category is not given out again.
	if err := migrate.Run(ctx, d, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	next := func(q *db.DB) (id int64) {
		if err := q.QueryRow(ctx, "INSERT INTO categories(name) VALUES('New') RETURNING id").Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	if a, b := next(src), next(d); a != b {
		t.Errorf("the next category is %d in PostgreSQL and %d in SQLite", a, b)
	}
	var n int64
	if _, err := d.Exec(ctx, "UPDATE balance_snapshots SET current_balance='1.00000000' WHERE account_id='a-hard'"); err != nil {
		t.Fatal(err)
	}
	if err := d.QueryRow(ctx, "SELECT count(*) FROM balance_observations").Scan(&n); err != nil || n != counts["balance_observations"]+1 {
		t.Errorf("%d observations, %v", n, err)
	}
	d.Close()
	if _, err := ToSQLite(ctx, src, path, nil); err == nil || !strings.Contains(err.Error(), "never overwrites") {
		t.Errorf("an existing file: %v", err)
	}
}

// Whatever the converter does not know, or SQLite cannot hold, stops it: it is never left out in silence.
func TestUnknownDataStopsTheConversion(t *testing.T) {
	ctx := context.Background()
	src := source(t)
	for name, c := range map[string]struct{ do, undo, says string }{
		"table":        {"CREATE TABLE extra(id int)", "DROP TABLE extra", "extra"},
		"view":         {"CREATE VIEW seen AS SELECT 1 AS one", "DROP VIEW seen", "seen"},
		"other schema": {"CREATE SCHEMA other; CREATE TABLE other.accounts(id int)", "DROP SCHEMA other CASCADE", "other.accounts"},
		"like a queue": {"CREATE SCHEMA pgboss2; CREATE TABLE pgboss2.job(id int)", "DROP SCHEMA pgboss2 CASCADE", "pgboss2.job"},
		"column":       {"ALTER TABLE accounts ADD COLUMN extra text", "ALTER TABLE accounts DROP COLUMN extra", "accounts.extra"},
		"type":         {"ALTER TABLE accounts ALTER COLUMN mask TYPE varchar", "ALTER TABLE accounts ALTER COLUMN mask TYPE text", "varchar"},
		"less columns": {"ALTER TABLE accounts RENAME COLUMN mask TO mask2", "ALTER TABLE accounts RENAME COLUMN mask2 TO mask", "mask2"},
		"less tables":  {"ALTER TABLE rules RENAME TO rules2", "ALTER TABLE rules2 RENAME TO rules", "rules2"},
		"NaN":          {"UPDATE balance_snapshots SET current_balance='NaN' WHERE account_id='a-hard'", "UPDATE balance_snapshots SET current_balance=0 WHERE account_id='a-hard'; DELETE FROM balance_observations WHERE current_balance='NaN'", "balance"},
		"no such date": {"UPDATE accounts SET holdings_as_of='infinity' WHERE id='a-hard'", "UPDATE accounts SET holdings_as_of=NULL WHERE id='a-hard'", "accounts"},
		"BC":           {"UPDATE accounts SET holdings_as_of='0044-03-15 BC' WHERE id='a-hard'", "UPDATE accounts SET holdings_as_of=NULL WHERE id='a-hard'", "accounts"},
		"no such time": {"UPDATE accounts SET last_synced='infinity' WHERE id='a-hard'", "UPDATE accounts SET last_synced=NULL WHERE id='a-hard'", "accounts"},
		"BC time":      {"UPDATE accounts SET last_synced='0044-03-15 BC' WHERE id='a-hard'", "UPDATE accounts SET last_synced=NULL WHERE id='a-hard'", "accounts"},
		"migration":    {"INSERT INTO schema_migrations(version,checksum) VALUES('017_x.sql','x')", "DELETE FROM schema_migrations WHERE version='017_x.sql'", "17 migrations"},
		"checksum":     {"UPDATE schema_migrations SET checksum=checksum||'x'", "UPDATE schema_migrations SET checksum=rtrim(checksum,'x')", "migrations"},
	} {
		if _, err := src.Exec(ctx, c.do); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		dir := t.TempDir()
		_, err := ToSQLite(ctx, src, filepath.Join(dir, "new.db"), nil)
		if err == nil || !strings.Contains(err.Error(), c.says) {
			t.Errorf("%s: want an error about %q, got %v", name, c.says, err)
		}
		if got := files(t, dir); len(got) != 0 {
			t.Errorf("%s: files were left: %v", name, got)
		}
		if _, err := src.Exec(ctx, c.undo); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
	}
	if _, err := ToSQLite(ctx, src, filepath.Join(t.TempDir(), "new.db"), nil); err != nil {
		t.Fatalf("with everything undone it must work: %v", err)
	}
}

// One wrong value of any kind, a missing row or one too many in the new file is found, and the error shows no value.
func TestTheComparisonFindsEveryDifference(t *testing.T) {
	ctx := context.Background()
	src := source(t)
	path := filepath.Join(t.TempDir(), "new.db")
	if _, err := ToSQLite(ctx, src, path, nil); err != nil {
		t.Fatal(err)
	}
	d := dbtest.OpenURL(t, "sqlite:"+path)
	tables, err := plan(ctx, src, d)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := compare(ctx, src, d, tables); err != nil {
		t.Fatal(err)
	}
	tried := map[string]bool{}
	differs := func(name, sql, says string) {
		t.Helper()
		undo := context.Canceled
		if err := d.Tx(ctx, func(tx *db.Tx) error {
			if n, err := tx.Exec(ctx, sql); err != nil || n == 0 {
				t.Errorf("%s: %d rows changed, %v", name, n, err)
				return undo
			}
			if _, err := compare(ctx, src, tx, tables); err == nil || !strings.Contains(err.Error(), says) {
				t.Errorf("%s was not found: %v", name, err)
			}
			return undo
		}); err != undo {
			t.Fatal(err)
		}
	}
	change := map[string]string{
		"text": "%s||' '", "int4": "%s+1", "int8": "%s+1", "bool": "1-%s", "jsonb": "'{\"x\":1}'", "date": "date(%s,'+1 day')",
		"numeric": "substr(%[1]s,1,length(%[1]s)-1)||((substr(%[1]s,-1)+1)%%10)", // the last decimal
		// one microsecond
		"timestamptz": "substr(%[1]s,1,25)||((substr(%[1]s,26,1)+1)%%10)||'Z'",
	}
	if _, err := d.Exec(ctx, "PRAGMA foreign_keys=OFF; DROP TRIGGER balance_observed_insert; DROP TRIGGER balance_observed_update"); err != nil {
		t.Fatal(err)
	}
	for _, tb := range tables {
		for _, c := range tb.columns {
			if c.name == "environment" || c.name == "kind" || c.name == "type" && tb.name == "category_groups" { // a CHECK allows a few words
				continue
			}
			var row *int64
			if err := d.QueryRow(ctx, "SELECT max(rowid) FROM "+db.Ident(tb.name)+" WHERE "+db.Ident(c.name)+" IS NOT NULL").Scan(&row); err != nil {
				t.Fatal(err)
			}
			if row == nil {
				continue
			}
			tried[c.typ] = true
			q := db.Ident(c.name)
			where := " WHERE rowid=(SELECT max(rowid) FROM " + db.Ident(tb.name) + " WHERE " + q + " IS NOT NULL)"
			differs(tb.name+"."+c.name, "UPDATE "+db.Ident(tb.name)+" SET "+q+"="+strings.NewReplacer("%[1]s", q, "%s", q, "%%", "%").Replace(change[c.typ])+where, "comparing "+tb.name)
		}
	}
	if len(tried) != len(kinds) {
		t.Errorf("only these types were tried: %v", tried)
	}
	differs("a missing row", "DELETE FROM security_prices WHERE rowid=(SELECT max(rowid) FROM security_prices)", "security_prices")
	differs("a row too many", "INSERT INTO securities(id,name,asset_class) VALUES('zzzz','x','y')", "securities")
	differs("nothing for an empty text", "UPDATE accounts SET mask='' WHERE id='a-hard'", "column mask")
}
