// Package overview builds GET /api/overview: everything the UI needs on load.
package overview

import (
	"context"
	"io"

	"golang.org/x/sync/errgroup"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

const (
	AccountsSQL = `SELECT a.id,a.connection_id,a.provider_id,a.name,a.institution,a.kind,a.currency,a.mask,a.included AS "included:bool",a.source,
         a.last_synced AS "last_synced:time",a.last_error,a.provider_as_of AS "provider_as_of:time",CAST(a.holdings_as_of AS text) AS holdings_as_of,
         b.current_balance AS balance,b.holdings_adjustment AS balance_adjustment,CAST(b.date AS text) AS balance_date,b.provenance
         FROM accounts a LEFT JOIN balance_snapshots b ON b.account_id=a.id AND b.date=(SELECT max(date) FROM balance_snapshots WHERE account_id=a.id)
         ORDER BY a.kind,a.name,a.id`
	balancesSQL = `SELECT account_id,CAST(date AS text) AS date,current_balance,provenance FROM balance_snapshots b ORDER BY b.date,b.id`
	holdingsSQL = `SELECT h.account_id,h.security_id,CAST(h.date AS text) AS date,h.quantity,h.price,h.value,h.cost_basis,h.provenance,s.symbol,s.name,s.asset_class
         FROM holding_snapshots h JOIN securities s ON s.id=h.security_id ORDER BY h.date,h.account_id,h.security_id`
	// Typed in by hand: shown only while the provider has no holdings for the account at its latest date. Build fills in the value.
	manualHoldingsSQL = `SELECT m.account_id,'manual:'||m.id AS security_id,CAST(COALESCE(a.holdings_as_of,CURRENT_DATE) AS text) AS date,m.quantity,m.price,NULL AS value,NULL AS cost_basis,m.symbol,m.name,m.asset_class,'manual' AS provenance
         FROM manual_holdings m JOIN accounts a ON a.id=m.account_id
         WHERE a.source='manual' OR NOT EXISTS (SELECT 1 FROM holding_snapshots h WHERE h.account_id=a.id AND h.date=COALESCE(a.holdings_as_of,(SELECT max(date) FROM holding_snapshots WHERE account_id=a.id)))
         ORDER BY m.id`
	pricesSQL      = `SELECT symbol,CAST(date AS text) AS date,close FROM security_prices p ORDER BY p.date,p.symbol`
	runsSQL        = `SELECT r.id AS "id:id",r.started_at AS "started_at:time",r.finished_at AS "finished_at:time",r.status,r.message FROM sync_runs r ORDER BY r.id DESC LIMIT 8`
	connectionsSQL = `SELECT c.id,c.institution,c.products AS "products:json",c.environment,c.disconnected_at AS "disconnected_at:time",c.last_synced AS "last_synced:time",
         c.last_error,c.consent_expires_at AS "consent_expires_at:time",c.created_at AS "created_at:time" FROM connections c ORDER BY c.created_at,c.id`
	// Only when totals were imported from another tracker; otherwise the client derives history itself.
	netWorthSQL = `SELECT CAST(date AS text) AS date,net_worth FROM daily_net_worth d WHERE EXISTS (SELECT 1 FROM imported_net_worth) ORDER BY d.date`
	// Only the span the charts can show: from a week before the first balance.
	benchmarksPostgres = `SELECT symbol,date::text,level,provenance FROM benchmark_observations b WHERE date >= (SELECT min(date) - 7 FROM balance_snapshots) ORDER BY b.date,b.symbol`
	benchmarksSQLite   = `SELECT symbol,date,level,provenance FROM benchmark_observations WHERE date >= (SELECT date(min(date),'-7 days') FROM balance_snapshots) ORDER BY date,symbol`
)

// Result is the overview, ready to write as JSON.
type Result struct {
	Accounts, Balances, Holdings, Prices, Benchmarks, Runs, Connections, NetWorth pgjson.Rows
	Mode, Environment                                                             string
	HasKeys                                                                       bool
}

// Build runs the nine queries at once.
func Build(ctx context.Context, pool *db.DB, cfg *config.Config) (*Result, error) {
	r := &Result{Mode: cfg.PlaidEnv, Environment: cfg.AppEnv, HasKeys: cfg.HasKeys}
	var manual pgjson.Rows
	g, ctx := errgroup.WithContext(ctx)
	for _, q := range []struct {
		sql string
		dst *pgjson.Rows
	}{
		{AccountsSQL, &r.Accounts}, {balancesSQL, &r.Balances}, {holdingsSQL, &r.Holdings}, {manualHoldingsSQL, &manual},
		{pricesSQL, &r.Prices}, {db.Pick(pool, benchmarksPostgres, benchmarksSQLite), &r.Benchmarks}, {runsSQL, &r.Runs},
		{connectionsSQL, &r.Connections}, {netWorthSQL, &r.NetWorth},
	} {
		g.Go(func() (err error) {
			*q.dst, err = db.QueryJSON(ctx, pool, q.sql)
			return err
		})
	}
	if err := g.Wait(); err != nil {
		return nil, err
	}
	for i := range manual {
		quantity, err := money.Parse(manual[i].Get("quantity").(string))
		if err != nil {
			return nil, err
		}
		price, err := money.Parse(manual[i].Get("price").(string))
		if err != nil {
			return nil, err
		}
		manual[i].Set("value", quantity.Mul(price).StringFixed(16)) // exact: 8 decimals each
	}
	r.Holdings = append(r.Holdings, manual...)
	return r, nil
}

// WriteJSON streams the object in a fixed key order.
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
