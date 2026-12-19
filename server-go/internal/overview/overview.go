// Package overview builds GET /api/overview: everything the UI needs on load. Same queries and the same JSON as
// server/db/queries.ts (overview()).
package overview

import (
	"context"
	"io"

	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/sync/errgroup"

	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

const (
	AccountsSQL = `SELECT a.*,a.holdings_as_of::text,b.current_balance AS balance,b.holdings_adjustment AS balance_adjustment,b.date::text AS balance_date,b.provenance FROM accounts a LEFT JOIN LATERAL (SELECT * FROM balance_snapshots WHERE account_id=a.id ORDER BY date DESC LIMIT 1)b ON true ORDER BY a.kind,a.name`
	balancesSQL = `SELECT account_id,date::text,current_balance,provenance FROM balance_snapshots ORDER BY date`
	holdingsSQL = `SELECT h.*,h.date::text,s.symbol,s.name,s.asset_class FROM holding_snapshots h JOIN securities s ON s.id=h.security_id ORDER BY h.date`
	// Typed in by hand: shown only while the provider has no holdings for the account at its latest date.
	manualHoldingsSQL = `SELECT m.account_id,'manual:'||m.id AS security_id,COALESCE(a.holdings_as_of,CURRENT_DATE)::text AS date,m.quantity,m.price,m.quantity*m.price AS value,NULL::numeric AS cost_basis,m.symbol,m.name,m.asset_class,'manual' AS provenance
         FROM manual_holdings m JOIN accounts a ON a.id=m.account_id
         WHERE a.source='manual' OR NOT EXISTS (SELECT 1 FROM holding_snapshots h WHERE h.account_id=a.id AND h.date=COALESCE(a.holdings_as_of,(SELECT max(date) FROM holding_snapshots WHERE account_id=a.id)))`
	pricesSQL = `SELECT symbol,date::text,close FROM security_prices ORDER BY date`
	// Only the span the charts can show: from a week before the first balance.
	benchmarksSQL  = `SELECT symbol,date::text,level,provenance FROM benchmark_observations WHERE date >= (SELECT min(date) - 7 FROM balance_snapshots) ORDER BY date`
	runsSQL        = `SELECT * FROM sync_runs ORDER BY id DESC LIMIT 8`
	connectionsSQL = `SELECT id,institution,products,environment,disconnected_at,last_synced,last_error,consent_expires_at,created_at FROM connections ORDER BY created_at`
	// Only when totals were imported from another tracker; otherwise the client derives history itself.
	netWorthSQL = `SELECT date::text,net_worth FROM daily_net_worth WHERE EXISTS (SELECT 1 FROM imported_net_worth) ORDER BY date`
)

// Result is the overview, ready to write as JSON.
type Result struct {
	Accounts, Balances, Holdings, Prices, Benchmarks, Runs, Connections, NetWorth pgjson.Rows
	Mode, Environment                                                             string
	HasKeys                                                                       bool
}

// Build runs the nine queries at once, as the Node server does.
func Build(ctx context.Context, pool *pgxpool.Pool, cfg *config.Config) (*Result, error) {
	r := &Result{Mode: cfg.PlaidEnv, Environment: cfg.AppEnv, HasKeys: cfg.HasKeys}
	var manual pgjson.Rows
	g, ctx := errgroup.WithContext(ctx)
	for _, q := range []struct {
		sql string
		dst *pgjson.Rows
	}{
		{AccountsSQL, &r.Accounts}, {balancesSQL, &r.Balances}, {holdingsSQL, &r.Holdings}, {manualHoldingsSQL, &manual},
		{pricesSQL, &r.Prices}, {benchmarksSQL, &r.Benchmarks}, {runsSQL, &r.Runs},
		{connectionsSQL, &r.Connections}, {netWorthSQL, &r.NetWorth},
	} {
		g.Go(func() (err error) {
			*q.dst, err = pgjson.Query(ctx, pool, q.sql)
			return err
		})
	}
	if err := g.Wait(); err != nil {
		return nil, err
	}
	r.Holdings = append(r.Holdings, manual...)
	return r, nil
}

// WriteJSON streams the object in the key order the Node server uses.
func (r *Result) WriteJSON(w io.Writer) error {
	parts := []struct {
		key  string
		rows pgjson.Rows
	}{
		{"accounts", r.Accounts}, {"balances", r.Balances}, {"holdings", r.Holdings}, {"prices", r.Prices},
		{"benchmarks", r.Benchmarks}, {"runs", r.Runs}, {"connections", r.Connections}, {"netWorth", r.NetWorth},
	}
	io.WriteString(w, "{") //nolint:errcheck
	for _, p := range parts {
		io.WriteString(w, `"`+p.key+`":`) //nolint:errcheck
		rows := p.rows
		if rows == nil {
			rows = pgjson.Rows{}
		}
		if err := rows.WriteJSON(w); err != nil {
			return err
		}
		io.WriteString(w, ",") //nolint:errcheck
	}
	b := func(v bool) string {
		if v {
			return "true"
		}
		return "false"
	}
	_, err := io.WriteString(w, `"mode":"`+r.Mode+`","environment":"`+r.Environment+`","hasSandboxKeys":`+b(r.HasKeys)+`,"hasPlaidKeys":`+b(r.HasKeys)+"}")
	return err
}
