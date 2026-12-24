package syncer

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/plaid"
)

// fakeBank answers as Plaid and as Yahoo Finance, from the texts of the moment.
type fakeBank map[string]string

func (f fakeBank) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	path := r.URL.Path
	if symbol, ok := strings.CutPrefix(path, "/v8/finance/chart/"); ok {
		if f[symbol] == "" {
			w.WriteHeader(404)
			return
		}
		// 30 days of closes, rising by 0.1 a day to the price of the symbol today.
		var price float64
		fmt.Sscan(f[symbol], &price)
		var at []int64
		var closes []float64
		for i := 30; i >= 0; i-- {
			at = append(at, time.Now().Unix()-int64(i)*dayUnix)
			closes = append(closes, price-float64(i)/10)
		}
		json.NewEncoder(w).Encode(map[string]any{"chart": map[string]any{"result": []any{map[string]any{"meta": map[string]any{"gmtoffset": 0}, "timestamp": at,
			"indicators": map[string]any{"quote": []any{map[string]any{"close": closes}}, "adjclose": []any{map[string]any{"adjclose": closes}}}}}}})
		return
	}
	body := f[path]
	if body == "" {
		w.WriteHeader(400)
		body = `{"error_code":"UNEXPECTED"}`
	}
	fmt.Fprint(w, strings.ReplaceAll(body, "TODAY", day(0)))
}

// Whole syncs on both engines: after each the same rows in every table.
func TestSQLiteStoresAsPostgres(t *testing.T) {
	enginetest.Same(t, func(t *testing.T, d *db.DB) map[string]string {
		ctx, answers := context.Background(), map[string]string{}
		keyFile := filepath.Join(t.TempDir(), "key")
		if err := os.WriteFile(keyFile, []byte(strings.Repeat("ab", 32)), 0o600); err != nil {
			t.Fatal(err)
		}
		const (
			checking = `{"account_id":"chk","type":"depository","name":"Checking","mask":"0001","balances":{"current":123.45,"iso_currency_code":"USD","last_updated_datetime":"2026-01-02T03:04:05-08:00"}}`
			ira      = `{"account_id":"ira","type":"investment","name":"IRA","mask":"0002","balances":{"current":1000.1,"iso_currency_code":"USD"}}`
			unknown  = `{"account_id":"odd","type":"other","name":"Odd","balances":{"current":1}}`
		)
		bank := fakeBank{
			"SPY": "600.123456789012", "QQQ": "500", "VTI": "101.25", "BRK-B": "4",
			"/accounts/get":           `{"accounts":[` + checking + `,` + ira + `,` + unknown + `]}`,
			"/item/get":               `{"item":{"item_id":"item1","institution_id":"ins","consent_expiration_time":"2027-01-02T03:04:05Z"}}`,
			"/institutions/get_by_id": `{"institution":{"name":"Bänk"}}`,
			"/investments/holdings/get": `{"accounts":[` + checking + `,` + ira + `],"securities":[{"security_id":"s1","ticker_symbol":"VTI","name":"Total","type":"equity"},{"security_id":"s2","ticker_symbol":"BRK.B","name":"Too far off","type":"equity"},{"security_id":"s3","name":null,"is_cash_equivalent":true}],
			  "holdings":[{"account_id":"ira","security_id":"s1","quantity":1.123456789012,"institution_price":100,"institution_value":112.35,"cost_basis":null},{"account_id":"ira","security_id":"s2","quantity":2,"institution_price":400,"institution_value":800},{"account_id":"ira","security_id":"s3","quantity":87.75,"institution_price":1,"institution_value":87.75,"cost_basis":87.75}]}`,
			"/investments/transactions/get": `{"total_investment_transactions":2,"securities":[{"security_id":"s1","ticker_symbol":"VTI","name":"Total","type":"equity"}],"investment_transactions":[
			  {"investment_transaction_id":"i1","account_id":"ira","security_id":"s1","date":"TODAY","name":"Buy VTI","type":"buy","subtype":"buy","amount":100.123456789,"quantity":0.000000000001,"price":100,"fees":0},
			  {"investment_transaction_id":"i2","account_id":"ira","date":"TODAY","name":" ","type":"cash","amount":-5,"iso_currency_code":"USD"}]}`,
			"/transactions/sync": `{"added":[{"transaction_id":"p1","account_id":"chk","amount":12.34,"date":"2026-01-02","name":"Café Ünal","pending":true},
			  {"transaction_id":"t1","account_id":"chk","amount":-0.1,"date":"2026-01-02","authorized_date":"2026-01-01","name":"Interest","merchant_name":"","pending":false,"personal_finance_category":{"primary":"INCOME","detailed":"INCOME_INTEREST_EARNED"}},
			  {"transaction_id":"t9","account_id":"elsewhere","amount":1,"date":"2026-01-02","name":"Skipped","pending":false}],"modified":[],"removed":[],"next_cursor":"c1","has_more":false}`,
		}
		srv := httptest.NewServer(bank)
		defer srv.Close()
		s := New(d, &config.Config{AppEnv: "staging", PlaidEnv: "production", KeyFile: keyFile, MarketData: true, HasKeys: true})
		s.Plaid, s.YahooURL = &plaid.Client{Base: srv.URL, ClientID: "x", Secret: "y", HTTP: srv.Client()}, srv.URL
		if err := s.storeToken(ctx, "item1", "access-production-abc", requestedAccountProducts); err != nil {
			t.Fatal(err)
		}
		exec := func(sql string, args ...any) {
			t.Helper()
			if _, err := d.Exec(ctx, sql, args...); err != nil {
				t.Fatal(err)
			}
		}
		exec(`INSERT INTO rules(id,sort_order,conditions,category_id) VALUES(910,9,'{"merchant":{"op":"contains","values":["CAFÉ","vti"]}}',7)`)
		step := 0
		stored := func(name string) string {
			step++
			// The token is encrypted differently every time.
			exec(`UPDATE connections SET token='x' WHERE token<>''`)
			key := fmt.Sprintf("%d %s", step, name)
			answers[key] = enginetest.Tables(t, d)
			enc, err := s.encrypt("access-production-abc")
			if err != nil {
				t.Fatal(err)
			}
			exec(`UPDATE connections SET token=$1 WHERE token<>''`, enc)
			return answers[key]
		}
		sync := func(name, want string) string {
			t.Helper()
			r, err := s.SyncAll(ctx)
			if err != nil || r.Status+": "+r.Message != want {
				t.Errorf("%s: %+v %v, want %s", name, r, err, want)
			}
			return stored(name)
		}
		has := func(rows string, want ...string) {
			t.Helper()
			for _, w := range want {
				if !strings.Contains(rows, w) {
					t.Errorf("not stored: %s", w)
				}
			}
		}
		// The IRA is worth the bank's balance and 1.123456789012 x (101.25 - 100); a price 100 times off changes nothing.
		first := sync("first sync", "success: 1 connections updated")
		has(first, "|1001.50432099|", "|1.40432099|", "600.1234567890", "0.000000000001", "Bänk")
		if again := sync("the same again", "success: 1 connections updated"); !strings.Contains(again, "|1001.50432099|") {
			t.Error("a second sync must start from the bank's balance")
		}
		if n := s.ApplyHoldingPrices(ctx); n != 1 {
			t.Errorf("%d accounts priced", n)
		}
		stored("prices applied again")

		// Yours: a note, a split and a category on what then posts, moves or goes away.
		exec(`UPDATE transactions SET notes='mine',category_id=9,user_date='2026-01-01' WHERE id='item1:p1'`)
		exec(`INSERT INTO transaction_splits(transaction_id,amount,category_id,sort_order) VALUES('item1:p1','12.00000000',6,0),('item1:p1','0.34000000',NULL,1)`)
		bank["/transactions/sync"] = `{"added":[{"transaction_id":"t2","account_id":"chk","amount":12.34,"date":"2026-01-03","name":"Café Ünal","pending":false,"pending_transaction_id":"p1"}],
		  "modified":[{"transaction_id":"t1","account_id":"chk","amount":-0.2,"date":"2026-01-02","name":"Interest","pending":false}],"removed":[{"transaction_id":"p1"}],"next_cursor":"c2","has_more":false}`
		bank["/investments/transactions/get"] = `{"total_investment_transactions":0,"securities":[],"investment_transactions":[]}`
		has(sync("posted, changed and removed", "success: 1 connections updated"), "c2")

		// The bank gives the account a new id and sends its history again; the IRA is no longer shared.
		exec(`UPDATE accounts SET last_synced=$1 WHERE id='item1:chk'`, time.Now().Add(-24*time.Hour))
		bank["/accounts/get"] = `{"accounts":[` + strings.Replace(checking, `"chk"`, `"chk2"`, 1) + `]}`
		bank["/transactions/sync"] = `{"added":[{"transaction_id":"n2","account_id":"chk2","amount":12.34,"date":"2026-01-03","name":"Café Ünal","pending":false}],"modified":[],"removed":[],"next_cursor":"c3","has_more":false}`
		has(sync("account under a new id", "success: 1 connections updated"), "ACCOUNT_NOT_RETURNED")

		// Yahoo is down for one index, the bank wants a new sign-in.
		delete(bank, "QQQ")
		delete(bank, "/accounts/get")
		sync("failures", "partial: 0 connections updated; UNEXPECTED, BENCHMARKS_FAILED")

		// Start-up: categories saved under an older mapping.
		exec(`UPDATE transactions SET auto_category_key='shopping' WHERE id IN ('item1:n2','x:in','x:out')`)
		if n, err := s.RemapAutoCategories(ctx); err != nil || n < 3 {
			t.Errorf("%d remapped, %v", n, err)
		}
		if n, err := s.RemapAutoCategories(ctx); err != nil || n != 0 {
			t.Errorf("%d remapped again, %v", n, err)
		}
		stored("remapped")
		bank["/item/remove"] = `{}`
		if _, err := s.Disconnect(ctx, "item1"); err != nil {
			t.Error(err)
		}
		has(stored("disconnected"), "DISCONNECTED")
		return answers
	})
}
