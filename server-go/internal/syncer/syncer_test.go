package syncer

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/server-go/internal/apierr"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/migrate"
	"github.com/betty1116/moneyrill/server-go/internal/plaid"
)

func sp(s string) *string { return &s }

func TestCron(t *testing.T) {
	at := func(s string) time.Time { v, _ := time.Parse("2006-01-02 15:04", s); return v }
	for _, c := range []struct {
		expr string
		when string
		want bool
	}{
		{"0 13 * * *", "2026-03-04 13:00", true}, {"0 13 * * *", "2026-03-04 13:01", false},
		{"30 6 */3 * *", "2026-03-04 06:30", true}, {"30 6 */3 * *", "2026-03-05 06:30", false}, // days 1,4,7... match
		{"15 */6 * * *", "2026-03-04 12:15", true}, {"15 */6 * * *", "2026-03-04 13:15", false},
		{"0 13 * * 5", "2026-03-06 13:00", true}, {"0 13 * * 5", "2026-03-07 13:00", false}, // a Friday
		{"0 13 * * 7", "2026-03-08 13:00", true}, {"5 7 15 * *", "2026-03-15 07:05", true},
		{"0 9 1,15 * 1", "2026-03-02 09:00", true}, // day 1 or 15, or a Monday: the 2nd is a Monday
		{"0 9 1-5/2 * *", "2026-03-03 09:00", true}, {"0 9 1-5/2 * *", "2026-03-04 09:00", false},
	} {
		cr, err := ParseCron(c.expr)
		if err != nil || cr.Matches(at(c.when)) != c.want {
			t.Errorf("%s at %s: %v %v", c.expr, c.when, cr.Matches(at(c.when)), err)
		}
	}
	for _, bad := range []string{"", "* * * *", "60 * * * *", "* 24 * * *", "*/0 * * * *", "a * * * *", "* * 0 * *"} {
		if _, err := ParseCron(bad); err == nil {
			t.Errorf("%q should not parse", bad)
		}
	}
}

func TestCategoryMapping(t *testing.T) {
	if mapProviderCategory(sp("FOOD_AND_DRINK"), sp("FOOD_AND_DRINK_COFFEE"), "x") != "coffee_shops" ||
		mapProviderCategory(sp("FOOD_AND_DRINK"), sp("FOOD_AND_DRINK_FAST_FOOD"), "x") != "restaurants" ||
		mapProviderCategory(sp("TRANSFER_IN"), nil, "AUTOPAY PAYMENT") != "credit_card_payment" ||
		mapProviderCategory(nil, nil, "x") != "uncategorized" || mapProviderCategory(sp("NOPE"), sp("NOPE_X"), "x") != "uncategorized" {
		t.Error("mapping")
	}
}

func TestPlanTransactionChanges(t *testing.T) {
	tx := func(id, account string, amount float64, pending bool, pendingID string) plaid.Transaction {
		t := plaid.Transaction{TransactionID: id, AccountID: account, Amount: amount, Date: "2026-01-02", Name: sp("  Shop  "), Pending: pending}
		if pendingID != "" {
			t.PendingTransactionID = &pendingID
		}
		return t
	}
	removed := func(id string) struct {
		TransactionID string `json:"transaction_id"`
	} {
		return struct {
			TransactionID string `json:"transaction_id"`
		}{id}
	}
	pages := []plaid.SyncPage{
		{Added: []plaid.Transaction{tx("a", "p1", 12.5, false, ""), tx("other", "elsewhere", 1, false, "")}, Modified: []plaid.Transaction{tx("post", "p1", 3, false, "pend")}},
		{Added: []plaid.Transaction{tx("b", "p1", 100, false, "")}, Removed: append([]struct {
			TransactionID string `json:"transaction_id"`
		}{}, removed("b"), removed("gone"))},
	}
	got := planTransactionChanges("c1", pages, map[string]string{"p1": "acct1"}, "plaid_sandbox")
	ids := []string{}
	for _, u := range got.upserts {
		ids = append(ids, u.ID)
	}
	if !reflect.DeepEqual(ids, []string{"c1:a", "c1:post", "c1:b"}) || got.skipped != 1 {
		t.Fatalf("%v %d", ids, got.skipped)
	}
	// "b" is removed and re-added in one pass: it stays; the pending row is replaced; "gone" is removed.
	if !reflect.DeepEqual(got.removeID, []string{"c1:pend", "c1:gone"}) || !reflect.DeepEqual(got.carry, []carry{{"c1:pend", "c1:post"}}) {
		t.Errorf("%v %v", got.removeID, got.carry)
	}
	if got.upserts[0].Name != "Shop" || got.upserts[0].Amount != "12.5" || got.upserts[0].Currency != "USD" || got.upserts[0].AutoCategoryKey != "uncategorized" {
		t.Errorf("%+v", got.upserts[0])
	}
}

func TestResentAndRematch(t *testing.T) {
	up := []providerRow{{ID: "n1", AccountID: "a", Date: "2026-01-01", Amount: "5.00", Name: "x"}, {ID: "n2", AccountID: "a", Date: "2026-01-01", Amount: "5", Name: "x"},
		{ID: "late", AccountID: "a", Date: "2026-03-01", Amount: "9", Name: "y"}, {ID: "pend", AccountID: "a", Date: "2026-01-01", Amount: "7", Name: "z", Pending: true}}
	saved := []savedRow{{"o1", "a", "2026-01-01", "5.000", "x"}, {"o2", "a", "2026-03-01", "9", "y"}, {"o3", "a", "2026-01-01", "7", "z"}}
	carries, remove := matchResentTransactions(up, saved, map[string]string{"a": "2026-02-01"}, map[string]bool{})
	if !reflect.DeepEqual(carries, []carry{{"o1", "n1"}}) || !reflect.DeepEqual(remove, []string{"o1"}) {
		t.Errorf("%v %v", carries, remove)
	}
	m := func(s string) *string { return &s }
	known := []knownAccount{{"loc1", "old1", "Checking", m("0001"), "cash", "USD"}, {"loc2", "old2", "Card", nil, "credit", "USD"}}
	ret := []returnedAccount{{"new1", "checking ", m("0001"), "cash", "USD"}, {"new2", "Card", nil, "credit", "USD"}}
	if got := matchReturnedAccounts(known, ret); !reflect.DeepEqual(got, []rematch{{"new1", "loc1"}}) {
		t.Errorf("%v", got) // an account without last digits is never matched
	}
	ret = append(ret, returnedAccount{"new3", "Checking", m("0001"), "cash", "USD"})
	if got := matchReturnedAccounts(known, ret); len(got) != 0 {
		t.Errorf("two candidates must not match: %v", got)
	}
}

func TestYahooSeries(t *testing.T) {
	body := map[string]any{"chart": map[string]any{"result": []any{map[string]any{
		"meta":       map[string]any{"gmtoffset": -18000.0, "regularMarketPrice": 101.5, "regularMarketTime": 1767374400.0},
		"timestamp":  []any{1767114000.0, 1767200400.0, 1767286800.0, 1767286801.0},
		"indicators": map[string]any{"quote": []any{map[string]any{"close": []any{10.0, nil, 12.0, 13.0}}}},
	}}}}
	pts, err := yahooDailySeries(body, "X", closeSeries)
	if err != nil || len(pts) != 3 || pts[0].Date != "2025-12-30" || pts[0].Value != 10 || pts[1].Value != 13 || pts[2].Date != "2026-01-02" || pts[2].Value != 101.5 {
		t.Errorf("%+v %v", pts, err)
	}
	if _, err := yahooDailySeries(map[string]any{}, "X", closeSeries); err == nil || err.Error() != "No chart data for X" {
		t.Error(err)
	}
	if YahooSymbol(" brk.b ") != "BRK-B" || YahooSymbol("bad symbol") != "" || YahooSymbol("") != "" {
		t.Error("symbol")
	}
}

// fakePlaid answers like Plaid for one Item, with state the test changes between syncs.
type fakePlaid struct {
	accountID string
	pending   bool
	fail      string // error code for /accounts/get
	txFail    string // error code for /transactions/sync
	brokerage bool   // also an investment account, at a bank without the investments product
	calls     map[string]int
}

func (f *fakePlaid) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.calls[r.URL.Path]++
	w.Header().Set("Content-Type", "application/json")
	fail := func(status int, code string) {
		w.WriteHeader(status)
		json.NewEncoder(w).Encode(map[string]any{"error_code": code})
	}
	switch r.URL.Path {
	case "/accounts/get":
		if f.fail != "" {
			fail(400, f.fail)
			return
		}
		accounts := []any{map[string]any{"account_id": f.accountID, "type": "depository", "name": "Checking", "mask": "0001",
			"balances": map[string]any{"current": 123.45, "iso_currency_code": "USD", "last_updated_datetime": nil}}}
		if f.brokerage {
			accounts = append(accounts, map[string]any{"account_id": "ira", "type": "investment", "name": "IRA", "mask": "0002",
				"balances": map[string]any{"current": 320.76, "iso_currency_code": "USD", "last_updated_datetime": nil}})
		}
		json.NewEncoder(w).Encode(map[string]any{"accounts": accounts})
	case "/investments/holdings/get", "/investments/transactions/get":
		fail(400, "PRODUCTS_NOT_SUPPORTED")
	case "/transactions/sync":
		if f.txFail != "" {
			fail(400, f.txFail)
			return
		}
		tx := map[string]any{"transaction_id": "t-post", "account_id": f.accountID, "amount": 12.34, "date": "2026-01-02", "name": "Coffee", "pending": false,
			"personal_finance_category": map[string]any{"primary": "FOOD_AND_DRINK", "detailed": "FOOD_AND_DRINK_COFFEE"}}
		if f.pending {
			tx = map[string]any{"transaction_id": "t-pend", "account_id": f.accountID, "amount": 12.34, "date": "2026-01-02", "name": "Coffee", "pending": true}
		} else {
			tx["pending_transaction_id"] = "t-pend"
		}
		json.NewEncoder(w).Encode(map[string]any{"added": []any{tx}, "modified": []any{}, "removed": []any{}, "next_cursor": "cur-" + map[bool]string{true: "1", false: "2"}[f.pending], "has_more": false})
	case "/item/get":
		json.NewEncoder(w).Encode(map[string]any{"item": map[string]any{"item_id": "item1", "billed_products": []string{"transactions"}}})
	default:
		fail(404, "UNEXPECTED")
	}
}

func TestSyncAgainstFakePlaid(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.NewWithConfig(ctx, func() *pgxpool.Config {
		c, _ := pgxpool.ParseConfig(url)
		c.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeSimpleProtocol
		return c
	}())
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := migrate.Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", "sandbox", false); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `DELETE FROM sync_runs; DELETE FROM transaction_splits; DELETE FROM transactions; DELETE FROM balance_snapshots; DELETE FROM accounts; DELETE FROM connections`); err != nil {
		t.Fatal(err)
	}
	keyFile := filepath.Join(t.TempDir(), "key")
	os.WriteFile(keyFile, []byte(strings.Repeat("ab", 32)), 0o600)
	fake := &fakePlaid{accountID: "acc-1", pending: true, calls: map[string]int{}}
	srv := httptest.NewServer(fake)
	defer srv.Close()
	cfg := &config.Config{AppEnv: "staging", PlaidEnv: "sandbox", KeyFile: keyFile, MarketData: false, HasKeys: true}
	s := New(pool, cfg)
	s.Plaid = &plaid.Client{Base: srv.URL, ClientID: "x", Secret: "y", HTTP: srv.Client()}
	if err := s.storeToken(ctx, "item1", "access-sandbox-abc", []string{"transactions"}); err != nil {
		t.Fatal(err)
	}
	// A scheduled sync that never ran is caught up, but only after an earlier run exists (not on a first start).
	due := time.Now().Add(-3 * time.Hour)
	if s.missedSync(ctx, due) {
		t.Fatal("no earlier run: nothing to catch up")
	}
	pool.Exec(ctx, "INSERT INTO sync_runs(status, started_at) VALUES('ok', $1)", due.Add(-24*time.Hour))
	if !s.missedSync(ctx, due) {
		t.Fatal("the run before the due time is old and none since: missed")
	}
	pool.Exec(ctx, "INSERT INTO sync_runs(status, started_at) VALUES('ok', $1)", due.Add(time.Minute))
	if s.missedSync(ctx, due) {
		t.Fatal("a run since the due time: not missed")
	}
	pool.Exec(ctx, "DELETE FROM sync_runs")
	count := func(sql string, args ...any) (n int) {
		if err := pool.QueryRow(ctx, sql, args...).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return
	}
	// 1: a pending transaction.
	res, err := s.SyncAll(ctx)
	if err != nil || res.Status != "success" || res.Message != "1 connections updated" {
		t.Fatalf("%+v %v", res, err)
	}
	if count(`SELECT count(*) FROM accounts WHERE id='item1:acc-1' AND kind='cash' AND mask='0001'`) != 1 || count(`SELECT count(*) FROM transactions WHERE id='item1:t-pend' AND pending`) != 1 {
		t.Fatal("first sync")
	}
	// You note the pending row; then the account comes back under a new id and the transaction posts.
	pool.Exec(ctx, `UPDATE transactions SET notes='mine' WHERE id='item1:t-pend'`)
	fake.accountID, fake.pending = "acc-2", false
	if res, err = s.SyncAll(ctx); err != nil || res.Status != "success" {
		t.Fatalf("%+v %v", res, err)
	}
	if count(`SELECT count(*) FROM accounts WHERE connection_id='item1'`) != 1 || count(`SELECT count(*) FROM accounts WHERE id='item1:acc-1' AND provider_id='acc-2'`) != 1 {
		t.Error("the account must keep its saved id")
	}
	if count(`SELECT count(*) FROM transactions WHERE id='item1:t-post' AND notes='mine' AND auto_category_key='coffee_shops' AND NOT pending`) != 1 ||
		count(`SELECT count(*) FROM transactions WHERE id='item1:t-pend' AND removed_at IS NOT NULL`) != 1 {
		t.Error("the posted row must carry the notes and replace the pending one")
	}
	// A quiet transactions error is not a failure; a login error is, and is recorded on the accounts.
	fake.txFail = "PRODUCT_NOT_READY"
	if res, _ = s.SyncAll(ctx); res.Status != "success" {
		t.Errorf("quiet: %+v", res)
	}
	fake.txFail, fake.fail = "", "ITEM_LOGIN_REQUIRED"
	if res, _ = s.SyncAll(ctx); res.Status != "partial" || res.Message != "0 connections updated; ITEM_LOGIN_REQUIRED" {
		t.Errorf("login: %+v", res)
	}
	if count(`SELECT count(*) FROM accounts WHERE last_error='ITEM_LOGIN_REQUIRED'`) != 1 || count(`SELECT count(*) FROM connections WHERE last_error='ITEM_LOGIN_REQUIRED'`) != 1 {
		t.Error("the error must be saved")
	}
	// Two syncs at once: the second one waits out.
	lock, _ := pool.Acquire(ctx)
	lock.Exec(ctx, `SELECT pg_advisory_lock(931877)`)
	if res, _ = s.SyncAll(ctx); res.Status != "busy" {
		t.Errorf("busy: %+v", res)
	}
	lock.Exec(ctx, `SELECT pg_advisory_unlock(931877)`)
	lock.Release()
	// No Plaid keys: no call to Plaid at all, and the connections keep the state they had.
	before := 0
	for _, n := range fake.calls {
		before += n
	}
	noKeys := New(pool, &config.Config{AppEnv: "staging", PlaidEnv: "sandbox", KeyFile: keyFile, MarketData: false, HasKeys: false})
	noKeys.Plaid = s.Plaid
	if res, _ = noKeys.SyncAll(ctx); !strings.Contains(res.Message, "PLAID_KEYS_MISSING") {
		t.Errorf("no keys: %+v", res)
	}
	after := 0
	for _, n := range fake.calls {
		after += n
	}
	if after != before {
		t.Errorf("no keys: %d calls to Plaid", after-before)
	}
	if count(`SELECT count(*) FROM connections WHERE last_error='ITEM_LOGIN_REQUIRED'`) != 1 {
		t.Error("no keys: the connection's state must not change")
	}
	// A bank that lists an investment account but does not support investments: every balance is saved, nothing fails.
	fake.fail, fake.brokerage = "", true
	pool.Exec(ctx, `UPDATE connections SET products='["transactions","investments"]'`)
	if res, _ = s.SyncAll(ctx); res.Status != "success" {
		t.Errorf("holdings not supported: %+v", res)
	}
	if fake.calls["/investments/holdings/get"] != 1 || count(`SELECT count(*) FROM accounts WHERE id='item1:ira' AND kind='investment' AND last_error IS NULL`) != 1 ||
		count(`SELECT count(*) FROM balance_snapshots WHERE account_id='item1:ira' AND current_balance=320.76`) != 1 {
		t.Error("holdings not supported: the balances must be saved")
	}
	// The token key was replaced: say so, do not retry with Plaid, and still let the connection go.
	fake.fail = ""
	otherKey := filepath.Join(t.TempDir(), "other")
	os.WriteFile(otherKey, []byte(strings.Repeat("cd", 32)), 0o600)
	lost := New(pool, &config.Config{AppEnv: "staging", PlaidEnv: "sandbox", KeyFile: otherKey, MarketData: false, HasKeys: true})
	lost.Plaid = s.Plaid
	if res, _ = lost.SyncAll(ctx); res.Message != "0 connections updated; TOKEN_UNREADABLE" {
		t.Errorf("lost key: %+v", res)
	}
	var known *apierr.Error
	if _, err := lost.CreateLink(ctx, map[string]any{"connectionId": "item1"}); !errors.As(err, &known) || known.Status != 409 {
		t.Errorf("lost key, reconnect: %v", err)
	}
	if _, err := lost.Disconnect(ctx, "item1"); err != nil {
		t.Errorf("lost key, disconnect: %v", err)
	}
	if fake.calls["/item/remove"] != 0 || count(`SELECT count(*) FROM connections WHERE id='item1' AND disconnected_at IS NOT NULL`) != 1 ||
		count(`SELECT count(*) FROM transactions WHERE id='item1:t-post'`) != 1 {
		t.Error("lost key: disconnected here, history kept")
	}
}

func TestLastDueFindsTheMissedMinute(t *testing.T) {
	c, err := ParseCron("0 13 * * *")
	if err != nil {
		t.Fatal(err)
	}
	loc := time.UTC
	now := time.Date(2026, 3, 10, 16, 30, 0, 0, loc)
	due, ok := c.LastDue(now, 36*time.Hour)
	if !ok || !due.Equal(time.Date(2026, 3, 10, 13, 0, 0, 0, loc)) {
		t.Fatalf("got %v %v", due, ok)
	}
	if due, _ := c.LastDue(time.Date(2026, 3, 10, 13, 0, 20, 0, loc), time.Hour); !due.Equal(time.Date(2026, 3, 10, 13, 0, 0, 0, loc)) {
		t.Fatalf("the minute itself is due: %v", due)
	}
	if _, ok := c.LastDue(time.Date(2026, 3, 10, 16, 30, 0, 0, loc), time.Hour); ok {
		t.Fatal("nothing was due in the last hour")
	}
	if _, ok := c.LastDue(now, 36*time.Hour); !ok {
		t.Fatal("expected one in the window")
	}
}
