package ledger

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
)

func TestNetWorthFromBalances(t *testing.T) {
	dbtest.Each(t, func(t *testing.T, d *db.DB) {
		ctx := context.Background()
		if err := migrate.Run(ctx, d, "sandbox", false); err != nil {
			t.Fatal(err)
		}
		dbtest.RolledBack(t, d, func(tx *db.Tx) { netWorthCases(ctx, t, tx) })
	})
}

func netWorthCases(ctx context.Context, t *testing.T, tx *db.Tx) {
	exec := func(sql string, args ...any) {
		t.Helper()
		if _, err := tx.Exec(ctx, sql, args...); err != nil {
			t.Fatal(err)
		}
	}
	// day checks one day of daily_net_worth: "assets|liabilities|net worth|missing accounts".
	day := func(name, date, want string) {
		t.Helper()
		if err := Recompute(ctx, tx); err != nil {
			t.Fatal(err)
		}
		var v [3]string
		var missing int
		if err := tx.QueryRow(ctx, `SELECT CAST(assets AS text),CAST(liabilities AS text),CAST(net_worth AS text),missing_accounts FROM daily_net_worth WHERE date=$1`, date).Scan(&v[0], &v[1], &v[2], &missing); err != nil {
			t.Fatal(err)
		}
		if got := fmt.Sprintf("%s|%s|%s|%d", v[0], v[1], v[2], missing); got != want {
			t.Errorf("%s: %s, want %s", name, got, want)
		}
	}
	today := time.Now().UTC().Format(time.DateOnly)
	before := time.Now().UTC().AddDate(0, 0, -2).Format(time.DateOnly)
	for _, a := range []struct {
		id, kind string
		balance  any
		currency string
		included bool
	}{
		{"test-cash", "cash", "1000.00000000", "USD", true}, {"test-investment", "investment", "5000.00000000", "USD", true},
		{"test-debt", "credit", "200.00000000", "USD", true}, {"test-credit", "credit", "-25.00000000", "USD", true}, // a card in credit adds to net worth
		{"test-missing", "cash", nil, "USD", true}, {"test-fx", "cash", "100.00000000", "EUR", true}, {"test-excluded", "cash", "999.00000000", "USD", false},
	} {
		exec("INSERT INTO accounts(id,name,institution,kind,currency,included,source) VALUES($1,$1,'Test',$2,$3,$4,'manual')", a.id, a.kind, a.currency, a.included)
		exec("INSERT INTO balance_snapshots(account_id,date,current_balance,provenance) VALUES($1,$2,$3,'manual')", a.id, today, a.balance)
	}
	day("signed credits, a missing balance and a foreign currency", today, "6000.00000000|175.00000000|5825.00000000|2")
	exec("UPDATE balance_snapshots SET current_balance='1100.00000000',observed_at=now() WHERE account_id='test-cash'")
	day("a changed balance", today, "6100.00000000|175.00000000|5925.00000000|2")
	var seen int
	if err := tx.QueryRow(ctx, "SELECT count(*) FROM balance_observations WHERE account_id='test-cash'").Scan(&seen); err != nil || seen != 2 {
		t.Errorf("both observations of the day are kept: %d %v", seen, err)
	}
	// Imported totals fill the days before every included account has live data, then yield to the live totals.
	exec("INSERT INTO imported_net_worth(date,assets,liabilities,net_worth,source) VALUES($1,$3,$4,$5,'test'),($2,$3,$4,$5,'test')", before, today, "900.00000000", "100.00000000", "800.00000000")
	exec("UPDATE balance_snapshots SET provenance='imported',date=$1 WHERE account_id='test-cash'", before)
	day("the imported total before live data", before, "900.00000000|100.00000000|800.00000000|0")
	day("the live total wins from the cutover day", today, "6100.00000000|175.00000000|5925.00000000|2")
}
