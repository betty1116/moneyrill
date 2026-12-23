// Package rehearsal is the release dress rehearsal for a Go server image, the port of tests/rehearsal-check.ts: on a
// throwaway COPY of production (scripts/rehearse-migrations.sh) it applies pending migrations, twice, and proves
// nothing was lost: no table changes its row count, the overview lists every account, and recomputing the daily totals
// reproduces the stored latest net worth.
package rehearsal

import (
	"context"
	"fmt"
	"reflect"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/ledger"
	"github.com/betty1116/moneyrill/server-go/internal/migrate"
	"github.com/betty1116/moneyrill/server-go/internal/overview"
)

var tables = []string{"accounts", "balance_snapshots", "balance_observations", "holding_snapshots", "securities",
	"connections", "daily_net_worth", "benchmark_observations", "sync_runs", "settings"}

// Result is what scripts/rehearse-migrations.sh reads (the same shape as the Node check's).
type Result struct {
	Result        string           `json:"result"`
	Reason        string           `json:"reason,omitempty"`
	NewMigrations []string         `json:"newMigrations,omitempty"`
	Rows          map[string]int64 `json:"rows,omitempty"`
}

func counts(ctx context.Context, pool *pgxpool.Pool) (map[string]int64, error) {
	out := map[string]int64{}
	for _, t := range tables {
		var n int64
		if err := pool.QueryRow(ctx, "SELECT count(*) FROM "+pgx.Identifier{t}.Sanitize()).Scan(&n); err != nil {
			return nil, err
		}
		out[t] = n
	}
	return out, nil
}

func applied(ctx context.Context, pool *pgxpool.Pool) ([]string, error) {
	var exists bool
	if err := pool.QueryRow(ctx, "SELECT to_regclass('public.schema_migrations') IS NOT NULL").Scan(&exists); err != nil || !exists {
		return nil, err
	}
	rows, err := pool.Query(ctx, "SELECT version FROM schema_migrations ORDER BY version")
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[string])
}

func latestNetWorth(ctx context.Context, pool *pgxpool.Pool) ([2]string, error) {
	var v [2]string
	err := pool.QueryRow(ctx, "SELECT date::text, net_worth::text FROM daily_net_worth ORDER BY date DESC LIMIT 1").Scan(&v[0], &v[1])
	if err == pgx.ErrNoRows {
		return v, nil
	}
	return v, err
}

// Check runs the rehearsal. A failure is a Result with Result "FAIL" and the reason.
func Check(ctx context.Context, pool *pgxpool.Pool, cfg *config.Config) Result {
	fail := func(format string, a ...any) Result { return Result{Result: "FAIL", Reason: fmt.Sprintf(format, a...)} }
	before, err := counts(ctx, pool)
	if err != nil {
		return fail("%v", err)
	}
	versionsBefore, err := applied(ctx, pool)
	if err != nil {
		return fail("%v", err)
	}
	netBefore, err := latestNetWorth(ctx, pool)
	if err != nil {
		return fail("%v", err)
	}
	for i := 0; i < 2; i++ { // a second run must change nothing
		if err := migrate.Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", cfg.PlaidEnv, cfg.Production); err != nil {
			return fail("migrations: %v", err)
		}
	}
	after, err := counts(ctx, pool)
	if err != nil {
		return fail("%v", err)
	}
	for _, t := range tables {
		if after[t] != before[t] {
			return fail("table %s changed row count: %d -> %d", t, before[t], after[t])
		}
	}
	data, err := overview.Build(ctx, pool, cfg)
	if err != nil {
		return fail("overview: %v", err)
	}
	if int64(len(data.Accounts)) != before["accounts"] {
		return fail("overview lost accounts")
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return fail("%v", err)
	}
	if err := ledger.Recompute(ctx, tx); err != nil {
		_ = tx.Rollback(ctx)
		return fail("recompute: %v", err)
	}
	if err := tx.Commit(ctx); err != nil {
		return fail("%v", err)
	}
	netAfter, err := latestNetWorth(ctx, pool)
	if err != nil {
		return fail("%v", err)
	}
	if !reflect.DeepEqual(netAfter, netBefore) {
		return fail("latest net worth differs after recompute")
	}
	versionsAfter, err := applied(ctx, pool)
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
