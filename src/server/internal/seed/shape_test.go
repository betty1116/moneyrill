package seed

import (
	"context"
	"reflect"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/syncer"
)

var today = time.Date(2026, 10, 3, 12, 0, 0, 0, time.UTC)

func TestDemoTransactionsAreDeterministicAndRecent(t *testing.T) {
	rows := demoTransactions(today)
	if !reflect.DeepEqual(rows, demoTransactions(today)) {
		t.Error("not deterministic")
	}
	ids, pending, moneyIn := map[string]bool{}, false, false
	for _, r := range rows {
		ids[r.ID] = true
		pending, moneyIn = pending || r.Pending, moneyIn || r.Amount < 0
		if r.Date > "2026-10-03" || r.Date < "2026-06-01" {
			t.Errorf("%s on %s", r.ID, r.Date)
		}
	}
	if len(ids) != len(rows) || len(rows) <= 100 || len(rows) > 160 || !pending || !moneyIn {
		t.Errorf("%d rows, %d ids, pending %v, money in %v", len(rows), len(ids), pending, moneyIn)
	}
}

func TestDemoHistoryShape(t *testing.T) {
	rows, splits := demoHistory(today)
	again, _ := demoHistory(today)
	if !reflect.DeepEqual(rows, again) {
		t.Error("not deterministic")
	}
	recent := "9999"
	for _, r := range demoTransactions(today) {
		recent = min(recent, r.Date)
	}
	ids, keys, first, last, refund := map[string]demoTx{}, map[string]bool{}, "9999", "", false
	for _, r := range rows {
		ids[r.ID], keys[r.Key] = r, true
		first, last = min(first, r.Date), max(last, r.Date)
		refund = refund || r.Amount < 0 && r.Key == "shopping"
	}
	if len(ids) != len(rows) || len(rows) <= 600 || len(rows) >= 1000 || !refund {
		t.Errorf("%d rows, %d ids, refund %v", len(rows), len(ids), refund)
	}
	if last >= recent || first > "2024-09-30" || first < "2024-08-01" {
		t.Errorf("%s to %s must be about two years, ending before %s", first, last, recent)
	}
	for _, k := range []string{"paychecks", "credit_card_payment", "transfer", "uncategorized", "other_income"} {
		if !keys[k] {
			t.Errorf("no %s", k)
		}
	}
	// The split adds up to its parent and one part falls in the next month.
	parent, sum, moved := ids[splits[0].Txn], 0.0, false
	for _, s := range splits {
		sum += s.Amount
		moved = moved || s.Date != nil && (*s.Date)[:7] != parent.Date[:7]
	}
	if sum != parent.Amount || !moved {
		t.Errorf("split %v of %v, next month %v", sum, parent.Amount, moved)
	}
}

func TestDemoActivityUsesTheProviderSign(t *testing.T) {
	rows := demoActivity(today)
	ids, moved := map[string]bool{}, 0.0
	for _, r := range rows {
		ids[r.ID] = true
		if r.Date > "2026-10-03" || r.Date < "2026-07-01" || r.Type == "buy" && (r.Amount <= 0 || r.Quantity <= 0) || r.Subtype == "dividend" && r.Amount >= 0 {
			t.Errorf("%+v", r)
		}
		if r.Type == "transfer" {
			moved += r.Quantity
		}
	}
	if len(ids) != len(rows) || !reflect.DeepEqual(rows, demoActivity(today)) || moved != 0 {
		t.Errorf("%d rows, %d ids, shares moved %v", len(rows), len(ids), moved)
	}
}

// Needs TEST_DATABASE_URL: the demo rows carry the category a sync would give them, so the start-up remap has nothing
// to correct; a stale one is corrected once, and a category you chose stays.
func TestDemoCategoriesAgreeWithTheRemap(t *testing.T) {
	ctx := context.Background()
	pool := dbtest.Open(t)
	if err := migrate.Run(ctx, pool, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	clean := func() { // the other tests share this database
		for _, sql := range []string{"DELETE FROM accounts", "DELETE FROM securities", "DELETE FROM benchmark_observations", "DELETE FROM daily_net_worth", "DELETE FROM settings WHERE key LIKE 'seeded%'"} {
			if _, err := pool.Exec(ctx, sql); err != nil {
				t.Fatal(err)
			}
		}
	}
	clean()
	defer clean()
	if err := Run(ctx, pool, time.Now()); err != nil {
		t.Fatal(err)
	}
	s := syncer.New(pool, &config.Config{PlaidEnv: "sandbox"})
	remap := func(want int) {
		t.Helper()
		if n, err := s.RemapAutoCategories(ctx); err != nil || n != want {
			t.Errorf("remapped %d %v, want %d", n, err, want)
		}
	}
	remap(0)
	if _, err := pool.Exec(ctx, `UPDATE transactions SET auto_category_key='uncategorized',category_id=(SELECT id FROM categories WHERE key='rent') WHERE id='demo-txn-001'`); err != nil {
		t.Fatal(err)
	}
	remap(1)
	remap(0)
	var auto, chosen string
	if err := pool.QueryRow(ctx, `SELECT t.auto_category_key,c.key FROM transactions t JOIN categories c ON c.id=t.category_id WHERE t.id='demo-txn-001'`).Scan(&auto, &chosen); err != nil || auto != "paychecks" || chosen != "rent" {
		t.Errorf("%s %s %v", auto, chosen, err)
	}
}
