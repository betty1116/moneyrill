// Package rehearsal is the release dress rehearsal for a Go server image: on a
// throwaway COPY of production (scripts/rehearse-migrations.sh) it applies pending migrations, twice, and proves
// nothing was lost: no table changes its row count, the overview lists every account, and recomputing the daily totals
// reproduces the stored latest net worth.
package rehearsal

import (
	"context"
	"fmt"
	"reflect"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/overview"
)

var tables = []string{"accounts", "balance_snapshots", "balance_observations", "holding_snapshots", "securities",
	"connections", "daily_net_worth", "benchmark_observations", "sync_runs", "settings"}

// Result is what scripts/rehearse-migrations.sh reads.
type Result struct {
	Result        string           `json:"result"`
	Reason        string           `json:"reason,omitempty"`
	NewMigrations []string         `json:"newMigrations,omitempty"`
	Rows          map[string]int64 `json:"rows,omitempty"`
}

func counts(ctx context.Context, d *db.DB) (map[string]int64, error) {
	out := map[string]int64{}
	for _, t := range tables {
		var n int64
		if err := d.QueryRow(ctx, "SELECT count(*) FROM "+db.Ident(t)).Scan(&n); err != nil {
			return nil, err
		}
		out[t] = n
	}
	return out, nil
}

func applied(ctx context.Context, d *db.DB) ([]string, error) {
	if exists, err := db.TableExists(ctx, d, "schema_migrations"); err != nil || !exists {
		return nil, err
	}
	rows, err := d.Query(ctx, "SELECT version FROM schema_migrations ORDER BY version")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	versions := []string{}
	for rows.Next() {
		var v string
		if err := rows.Scan(&v); err != nil {
			return nil, err
		}
		versions = append(versions, v)
	}
	return versions, rows.Err()
}

func latestNetWorth(ctx context.Context, d *db.DB) ([2]string, error) {
	var v [2]string
	err := d.QueryRow(ctx, "SELECT CAST(date AS text), CAST(net_worth AS text) FROM daily_net_worth ORDER BY date DESC LIMIT 1").Scan(&v[0], &v[1])
	if err == db.ErrNoRows {
		return v, nil
	}
	return v, err
}

// Check runs the rehearsal. A failure is a Result with Result "FAIL" and the reason.
func Check(ctx context.Context, d *db.DB, cfg *config.Config) Result {
	fail := func(format string, a ...any) Result { return Result{Result: "FAIL", Reason: fmt.Sprintf(format, a...)} }
	before, err := counts(ctx, d)
	if err != nil {
		return fail("%v", err)
	}
	versionsBefore, err := applied(ctx, d)
	if err != nil {
		return fail("%v", err)
	}
	netBefore, err := latestNetWorth(ctx, d)
	if err != nil {
		return fail("%v", err)
	}
	for i := 0; i < 2; i++ { // a second run must change nothing
		if err := migrate.Run(ctx, d, cfg.PlaidEnv, cfg.Production); err != nil {
			return fail("migrations: %v", err)
		}
	}
	after, err := counts(ctx, d)
	if err != nil {
		return fail("%v", err)
	}
	for _, t := range tables {
		if after[t] != before[t] {
			return fail("table %s changed row count: %d -> %d", t, before[t], after[t])
		}
	}
	data, err := overview.Build(ctx, d, cfg)
	if err != nil {
		return fail("overview: %v", err)
	}
	if int64(len(data.Accounts)) != before["accounts"] {
		return fail("overview lost accounts")
	}
	if err := d.Tx(ctx, func(tx *db.Tx) error { return ledger.Recompute(ctx, tx) }); err != nil {
		return fail("recompute: %v", err)
	}
	netAfter, err := latestNetWorth(ctx, d)
	if err != nil {
		return fail("%v", err)
	}
	if !reflect.DeepEqual(netAfter, netBefore) {
		return fail("latest net worth differs after recompute")
	}
	versionsAfter, err := applied(ctx, d)
	if err != nil {
		return fail("%v", err)
	}
	seen := map[string]bool{}
	for _, v := range versionsBefore {
		seen[v] = true
	}
	var added []string
	for _, v := range versionsAfter {
		if !seen[v] {
			added = append(added, v)
		}
	}
	return Result{Result: "PASS", NewMigrations: added, Rows: after}
}
