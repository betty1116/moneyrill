package migrate

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"testing"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
)

func TestOrderNumberedWithoutGaps(t *testing.T) {
	got, err := Order([]string{"002_b.sql", "001_a.sql", "README.md"})
	if err != nil || strings.Join(got, ",") != "001_a.sql,002_b.sql" {
		t.Fatalf("%v %v", got, err)
	}
	if got, err := Order([]string{"README.md"}); err != nil || len(got) != 0 {
		t.Fatalf("%v %v", got, err)
	}
	for _, bad := range [][]string{{"001_a.sql", "003_c.sql"}, {"002_a.sql"}, {"001_A.sql"}, {"1_a.sql"}, {"001_a.sql", "001_b.sql"}} {
		if _, err := Order(bad); err == nil {
			t.Errorf("%v should fail", bad)
		}
	}
}

func TestChecksumIsSha256Hex(t *testing.T) {
	// echo -n x | shasum -a 256
	if got := Checksum("x"); got != "2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881" {
		t.Fatal(got)
	}
}

// The embedded folder is the repository's own src/server/migrations.
func TestEmbeddedMigrationsAreValid(t *testing.T) {
	for dir, least := range map[string]int{"src/server/migrations": 16, "src/server/migrations-sqlite": 1} {
		entries, err := moneyrill.Migrations.ReadDir(dir)
		if err != nil {
			t.Fatal(err)
		}
		var names []string
		for _, e := range entries {
			names = append(names, e.Name())
		}
		files, err := Order(names)
		if err != nil || len(files) < least {
			t.Fatalf("%s: %d files, %v", dir, len(files), err)
		}
	}
}

// Every table, column and "may be empty" of the PostgreSQL schema is in the SQLite one, and nothing else.
func TestBothSchemasHaveTheSameColumns(t *testing.T) {
	ctx := context.Background()
	columns := func(d *db.DB, sql string) (all []string) {
		if err := Run(ctx, d, "sandbox", false); err != nil {
			t.Fatal(err)
		}
		rows, err := d.Query(ctx, sql)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		for rows.Next() {
			var table, column string
			var required bool
			if err := rows.Scan(&table, &column, &required); err != nil {
				t.Fatal(err)
			}
			all = append(all, fmt.Sprint(table, ".", column, " required=", required))
		}
		slices.Sort(all)
		return all
	}
	postgres := columns(dbtest.Postgres(t), `SELECT table_name,column_name,is_nullable='NO' FROM information_schema.columns WHERE table_schema='public'`)
	sqlite := columns(dbtest.SQLite(t), `SELECT m.name,c.name,c."notnull" OR c.pk>0 FROM sqlite_schema m, pragma_table_info(m.name) c WHERE m.type='table' AND m.name NOT LIKE 'sqlite_%'`)
	if len(postgres) < 150 || !slices.Equal(postgres, sqlite) {
		for _, c := range postgres {
			if !slices.Contains(sqlite, c) {
				t.Error("only in PostgreSQL:", c)
			}
		}
		for _, c := range sqlite {
			if !slices.Contains(postgres, c) {
				t.Error("only in SQLite:", c)
			}
		}
		t.Errorf("%d and %d columns", len(postgres), len(sqlite))
	}
}

func TestRunOnAnEmptyDatabase(t *testing.T) { dbtest.Each(t, runOnAnEmptyDatabase) }

func runOnAnEmptyDatabase(t *testing.T, pool *db.DB) {
	ctx := context.Background()
	first := db.Pick(pool, "001_baseline.sql", "001_schema.sql")
	run := func(env string, prod bool) error {
		return Run(ctx, pool, env, prod)
	}
	if err := run("sandbox", false); err != nil {
		t.Fatal(err)
	}
	if err := run("sandbox", false); err != nil { // second run: nothing to apply
		t.Fatal(err)
	}
	var n int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM schema_migrations").Scan(&n); err != nil || n < 1 {
		t.Fatalf("applied %d, %v", n, err)
	}
	// The tables, the environment, and the default categories, added once.
	for _, table := range []string{"accounts", "balance_snapshots", "balance_observations", "holding_snapshots", "connections", "daily_net_worth", "settings",
		"sync_runs", "securities", "benchmark_observations", "categories", "category_groups", "transactions", "transaction_splits"} {
		if found, err := db.TableExists(ctx, pool, table); err != nil || !found {
			t.Errorf("missing table %s (%v)", table, err)
		}
	}
	var environment string
	if err := pool.QueryRow(ctx, "SELECT CAST(value AS text) FROM settings WHERE key='environment'").Scan(&environment); err != nil || environment != `"sandbox"` {
		t.Errorf("environment %q %v", environment, err)
	}
	var keys, distinct, known int
	if err := pool.QueryRow(ctx, `SELECT count(key),count(DISTINCT key),count(*) FILTER(WHERE key IN ('groceries','transfer','paychecks','uncategorized')) FROM categories`).Scan(&keys, &distinct, &known); err != nil || keys != 38 || distinct != 38 || known != 4 {
		t.Errorf("default categories: %d, %d distinct, %d known, %v", keys, distinct, known, err)
	}
	dbtest.RolledBack(t, pool, func(tx *db.Tx) {
		var notes string
		var left int
		for _, sql := range []string{
			`INSERT INTO accounts(id,name,institution,kind,source) VALUES('m','m','m','cash','manual')`,
			`INSERT INTO transactions(id,account_id,date,amount,name,provenance) VALUES('m:1','m','2026-10-01','5.00000000','x','test')`,
		} {
			if _, err := tx.Exec(ctx, sql); err != nil {
				t.Fatal(err)
			}
		}
		if err := tx.QueryRow(ctx, "SELECT notes FROM transactions WHERE id='m:1'").Scan(&notes); err != nil || notes != "" {
			t.Errorf("notes start empty: %q %v", notes, err)
		}
		if _, err := tx.Exec(ctx, "DELETE FROM accounts WHERE id='m'"); err != nil {
			t.Fatal(err)
		}
		if err := tx.QueryRow(ctx, "SELECT count(*) FROM transactions WHERE id='m:1'").Scan(&left); err != nil || left != 0 {
			t.Errorf("transactions go with their account: %d %v", left, err)
		}
	})
	if err := run("production", true); err == nil {
		t.Fatal("a sandbox database must refuse production")
	}
	if _, err := pool.Exec(ctx, "UPDATE schema_migrations SET checksum='0' WHERE version=$1", first); err != nil {
		t.Fatal(err)
	}
	err := run("sandbox", false)
	if err == nil || !strings.Contains(err.Error(), "changed after it was applied") {
		t.Fatalf("an edited migration must be refused: %v", err)
	}
}
