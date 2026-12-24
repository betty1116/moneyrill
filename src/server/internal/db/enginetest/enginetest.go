// Package enginetest checks that SQLite answers exactly what PostgreSQL answers, on the same data.
package enginetest

import (
	"context"
	_ "embed"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/seed"
)

//go:embed extra.sql
var extra string

// Now is the day the demo data of Fill ends.
var Now = time.Date(2026, 1, 8, 15, 0, 0, 0, time.UTC)

// Fill puts the demo data and extra.sql into an empty database.
func Fill(t testing.TB, d *db.DB) {
	t.Helper()
	ctx := context.Background()
	for _, step := range []func() error{
		func() error { return migrate.Run(ctx, d, "sandbox", false) },
		func() error { return seed.Run(ctx, d, Now) },
		func() error { _, err := d.Exec(ctx, extra); return err },
		func() error { // extra.sql chooses ids, and only SQLite then goes on after the largest
			_, err := d.Exec(ctx, db.Pick(d, `SELECT setval(pg_get_serial_sequence('rules','id'),(SELECT max(id) FROM rules));
				SELECT setval(pg_get_serial_sequence('categories','id'),(SELECT max(id) FROM categories))`, "SELECT 1"))
			return err
		},
		func() error { return d.Tx(ctx, func(tx *db.Tx) error { return ledger.Recompute(ctx, tx) }) },
	} {
		if err := step(); err != nil {
			t.Fatal(err)
		}
	}
}

// Same runs answers on a filled database of each engine and compares them by name. Without TEST_DATABASE_URL only
// SQLite runs, and the test ends as skipped.
func Same(t *testing.T, answers func(t *testing.T, d *db.DB) map[string]string) {
	t.Helper()
	of := func(d *db.DB) map[string]string {
		Fill(t, d)
		return answers(t, d)
	}
	lite := of(dbtest.SQLite(t))
	postgres := of(dbtest.Postgres(t))
	if len(lite) == 0 || len(lite) != len(postgres) {
		t.Errorf("%d and %d answers", len(postgres), len(lite))
	}
	for name, want := range postgres {
		if got := lite[name]; want == "" || got != want {
			t.Errorf("%s: %s", name, difference(want, got))
		}
	}
}

func difference(postgres, sqlite string) string {
	lines := func(s string) []string { return strings.Split(strings.ReplaceAll(s, "},{", "}\n{"), "\n") }
	p, s := lines(postgres), lines(sqlite)
	for i := range min(len(p), len(s)) {
		if p[i] != s[i] {
			return fmt.Sprintf("line %d\n  PostgreSQL %.700s\n  SQLite     %.700s", i, p[i], s[i])
		}
	}
	return fmt.Sprintf("%d and %d lines", len(p), len(s))
}
