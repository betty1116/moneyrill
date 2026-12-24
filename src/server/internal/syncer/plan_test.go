package syncer

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/apierr"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/plaid"
)

func decode[T any](t *testing.T, text string) T {
	t.Helper()
	var v T
	if err := json.Unmarshal([]byte(text), &v); err != nil {
		t.Fatalf("%v in %s", err, text)
	}
	return v
}

func TestDetailedProviderCategoryWinsOverThePrimaryOne(t *testing.T) {
	for _, c := range [][3]string{
		{"FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES", "groceries"},
		{"TRANSPORTATION", "TRANSPORTATION_GAS", "gas_ev"},
		{"TRANSPORTATION", "TRANSPORTATION_TOLLS", "parking_tolls"},
		{"TRANSPORTATION", "TRANSPORTATION_BIKES_AND_SCOOTERS", "transportation"},
		{"RENT_AND_UTILITIES", "RENT_AND_UTILITIES_TELEPHONE", "phone"},
		{"TRANSFER_OUT", "TRANSFER_OUT_ACCOUNT_TRANSFER", "transfer"},
		{"INCOME", "INCOME_WAGES", "paychecks"},
	} {
		if got := mapProviderCategory(&c[0], &c[1], ""); got != c[2] {
			t.Errorf("%s: %s, want %s", c[1], got, c[2])
		}
	}
	// Card autopay lines are card payments even when labelled as income.
	if mapProviderCategory(sp("INCOME"), sp("INCOME_SALARY"), "AUTOMATIC PAYMENT - THANK") != "credit_card_payment" ||
		mapProviderCategory(sp("LOAN_PAYMENTS"), nil, "CAPITAL ONE AUTOPAY PYMT") != "credit_card_payment" {
		t.Error("autopay")
	}
}

func planPages(t *testing.T, pages string) changes {
	return planTransactionChanges("conn", decode[[]plaid.SyncPage](t, pages), map[string]string{"acct-1": "conn:acct-1"}, "plaid_test")
}

const coffee = `"account_id":"acct-1","amount":12.5,"date":"2026-10-01","name":"COFFEE SHOP","merchant_name":"Coffee Shop"`

func TestProviderRowsKeepTheBankFields(t *testing.T) {
	r := planPages(t, `[{"added":[{"transaction_id":"a","account_id":"acct-1","amount":-3200,"date":"2026-10-01","name":"PAY",
		"personal_finance_category":{"primary":"INCOME","detailed":"INCOME_WAGES"}}],
		"modified":[{"transaction_id":"b","pending":true,"authorized_date":"2026-09-30",`+coffee+`}]}]`)
	if len(r.upserts) != 2 {
		t.Fatalf("%+v", r.upserts)
	}
	a, b := r.upserts[0], r.upserts[1]
	if a.ID != "conn:a" || a.AccountID != "conn:acct-1" || a.Amount != "-3200" || a.AutoCategoryKey != "paychecks" || a.Provenance != "plaid_test" {
		t.Errorf("%+v", a)
	}
	if b.ID != "conn:b" || !b.Pending || b.AuthorizedDate == nil || *b.AuthorizedDate != "2026-09-30" || b.Currency != "USD" {
		t.Errorf("%+v", b)
	}
}

func TestPendingRowIsReplacedByItsPostedRow(t *testing.T) {
	posted := `{"transaction_id":"posted","pending_transaction_id":"pend",` + coffee + `}`
	for name, pages := range map[string]string{
		"listed as removed":          `[{"added":[` + posted + `],"removed":[{"transaction_id":"pend"}]}]`,
		"the bank forgot to list it": `[{"added":[` + posted + `]}]`,
	} {
		r := planPages(t, pages)
		if !reflect.DeepEqual(r.carry, []carry{{"conn:pend", "conn:posted"}}) || !reflect.DeepEqual(r.removeID, []string{"conn:pend"}) {
			t.Errorf("%s: %+v %v", name, r.carry, r.removeID)
		}
	}
}

func TestRemovedReaddedAndLatestCopy(t *testing.T) {
	r := planPages(t, `[{"removed":[{"transaction_id":"gone"},{"transaction_id":"back"}]},{"added":[{"transaction_id":"back",`+coffee+`}]}]`)
	if !reflect.DeepEqual(r.removeID, []string{"conn:gone"}) || len(r.upserts) != 1 || r.upserts[0].ID != "conn:back" {
		t.Errorf("%v %+v", r.removeID, r.upserts)
	}
	r = planPages(t, `[{"added":[{"transaction_id":"a","account_id":"acct-1","amount":1,"date":"2026-10-01","name":"x"}]},
		{"modified":[{"transaction_id":"a","account_id":"acct-1","amount":2,"date":"2026-10-01","name":"x"}]}]`)
	if len(r.upserts) != 1 || r.upserts[0].Amount != "2" {
		t.Errorf("%+v", r.upserts)
	}
}

func TestMissingNamesFallBack(t *testing.T) {
	r := planPages(t, `[{"added":[{"transaction_id":"a","account_id":"acct-1","amount":1,"date":"2026-10-01","name":"","merchant_name":"Shop"},
		{"transaction_id":"b","account_id":"acct-1","amount":1,"date":"2026-10-01","name":null,"merchant_name":null}]}]`)
	if r.upserts[0].Name != "Shop" || r.upserts[1].Name != "Unnamed transaction" {
		t.Errorf("%+v", r.upserts)
	}
}

func TestResentTransactions(t *testing.T) {
	const acc = "c:acc"
	saved := func(id string) savedRow { return savedRow{id, acc, "2026-09-08", "4.33", "Coffee"} }
	in := func(id string, change ...func(*providerRow)) providerRow {
		r := providerRow{ID: id, AccountID: acc, Date: "2026-09-08", Amount: "4.33", Name: "Coffee"}
		for _, f := range change {
			f(&r)
		}
		return r
	}
	on := func(d string) func(*providerRow) { return func(r *providerRow) { r.Date = d } }
	cutoffs := map[string]string{acc: "2026-10-05"}
	for _, c := range []struct {
		name    string
		in      []providerRow
		saved   []savedRow
		cutoffs map[string]string
		carried map[string]bool
		want    int
	}{
		{"sent again under a new id", []providerRow{in("c:new")}, []savedRow{saved("c:old")}, cutoffs, nil, 1},
		{"two identical coffees pair one to one", []providerRow{in("c:n1"), in("c:n2")}, []savedRow{saved("c:o1"), saved("c:o2")}, cutoffs, nil, 2},
		{"only one of two is sent again", []providerRow{in("c:n1")}, []savedRow{saved("c:o1"), saved("c:o2")}, cutoffs, nil, 1},
		{"a second coffee without a partner is new", []providerRow{in("c:n1"), in("c:n2")}, []savedRow{saved("c:o1")}, cutoffs, nil, 1},
		{"dated on the previous sync", []providerRow{in("c:n", on("2026-10-05"))}, []savedRow{{"c:o", acc, "2026-10-05", "4.33", "Coffee"}}, cutoffs, nil, 0},
		{"dated after it", []providerRow{in("c:n", on("2026-10-06"))}, []savedRow{{"c:o", acc, "2026-10-06", "4.33", "Coffee"}}, cutoffs, nil, 0},
		{"dated the day before it", []providerRow{in("c:n", on("2026-10-04"))}, []savedRow{{"c:o", acc, "2026-10-04", "4.33", "Coffee"}}, cutoffs, nil, 1},
		{"another date", []providerRow{in("c:n", on("2026-09-09"))}, []savedRow{saved("c:o")}, cutoffs, nil, 0},
		{"another amount", []providerRow{in("c:n", func(r *providerRow) { r.Amount = "4.34" })}, []savedRow{saved("c:o")}, cutoffs, nil, 0},
		{"another name", []providerRow{in("c:n", func(r *providerRow) { r.Name = "Tea" })}, []savedRow{saved("c:o")}, cutoffs, nil, 0},
		{"another account", []providerRow{in("c:n", func(r *providerRow) { r.AccountID = "c:other" })}, []savedRow{saved("c:o")}, map[string]string{acc: "2026-10-05", "c:other": "2026-10-05"}, nil, 0},
		{"amounts compare as numbers", []providerRow{in("c:n", func(r *providerRow) { r.Amount = "4.3300" })}, []savedRow{saved("c:o")}, cutoffs, nil, 1},
		{"an update to a saved row", []providerRow{in("c:o")}, []savedRow{saved("c:o")}, cutoffs, nil, 0},
		{"pending", []providerRow{in("c:n", func(r *providerRow) { r.Pending = true })}, []savedRow{saved("c:o")}, cutoffs, nil, 0},
		{"already carried from a pending row", []providerRow{in("c:n")}, []savedRow{saved("c:o")}, cutoffs, map[string]bool{"c:n": true}, 0},
		{"an account that was not re-matched", []providerRow{in("c:n")}, []savedRow{saved("c:o")}, nil, nil, 0},
	} {
		carries, remove := matchResentTransactions(c.in, c.saved, c.cutoffs, c.carried)
		from := map[string]bool{}
		for i, x := range carries {
			from[x.fromID] = true
			if remove[i] != x.fromID {
				t.Errorf("%s: %v removed for %v", c.name, remove, carries)
			}
		}
		if len(carries) != c.want || len(from) != c.want || len(remove) != c.want {
			t.Errorf("%s: %v %v, want %d", c.name, carries, remove, c.want)
		}
	}
}

func TestReturnedAccounts(t *testing.T) {
	known := func(id, name, mask string) knownAccount {
		return knownAccount{"c:" + id, id, name, &mask, "investment", "USD"}
	}
	back := func(id, name, mask string) returnedAccount {
		return returnedAccount{id, name, &mask, "investment", "USD"}
	}
	cash, euro := back("x", "Plaid IRA", "5555"), back("x", "Plaid IRA", "5555")
	cash.Kind, euro.Currency = "cash", "EUR"
	noMask := back("n", "IRA", "")
	noMask.Mask = nil
	noMaskSaved := known("old", "IRA", "")
	noMaskSaved.Mask = nil
	ira := []knownAccount{known("old", "Plaid IRA", "5555")}
	for _, c := range []struct {
		name  string
		known []knownAccount
		back  []returnedAccount
		want  []rematch
	}{
		{"added back with a new id", append([]knownAccount{known("hsa", "Plaid HSA", "9001")}, ira...), []returnedAccount{back("new", "Plaid IRA", "5555"), back("hsa", "Plaid HSA", "9001")}, []rematch{{"new", "c:old"}}},
		{"still under the same id", []knownAccount{known("a", "IRA", "5555")}, []returnedAccount{back("a", "IRA", "5555")}, nil},
		{"another name", ira, []returnedAccount{back("x", "Plaid Roth", "5555")}, nil},
		{"other digits", ira, []returnedAccount{back("x", "Plaid IRA", "6666")}, nil},
		{"another type", ira, []returnedAccount{cash}, nil},
		{"another currency", ira, []returnedAccount{euro}, nil},
		{"case and spaces do not matter", ira, []returnedAccount{back("n", " plaid ira ", "5555")}, []rematch{{"n", "c:old"}}},
		{"no digits", []knownAccount{noMaskSaved}, []returnedAccount{noMask}, nil},
		{"empty digits", []knownAccount{known("old", "IRA", "")}, []returnedAccount{back("n", "IRA", "")}, nil},
		{"two saved accounts fit", []knownAccount{known("o1", "S", "1111"), known("o2", "S", "1111")}, []returnedAccount{back("n", "S", "1111")}, nil},
		{"two new accounts fit", []knownAccount{known("o", "S", "1111")}, []returnedAccount{back("n1", "S", "1111"), back("n2", "S", "1111")}, nil},
		{"the saved one is still returned", []knownAccount{known("keep", "IRA", "5555")}, []returnedAccount{back("keep", "IRA", "5555"), back("n", "IRA", "5555")}, nil},
		{"several at once", []knownAccount{known("o1", "IRA", "5555"), known("o2", "HSA", "9001")}, []returnedAccount{back("n1", "IRA", "5555"), back("n2", "HSA", "9001")}, []rematch{{"n1", "c:o1"}, {"n2", "c:o2"}}},
	} {
		if got := matchReturnedAccounts(c.known, c.back); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: %v, want %v", c.name, got, c.want)
		}
	}
}

const activitySecurities = `"securities":[{"security_id":"sec","ticker_symbol":"VOO","name":"Index fund","type":"etf"}]`

func activity(id, extra string) string {
	base := map[string]any{"investment_transaction_id": id, "account_id": "acct", "security_id": "sec", "date": "2026-10-01", "name": "BUY VOO",
		"quantity": 10, "amount": 5000, "price": 500, "fees": 0, "type": "buy", "subtype": "buy", "iso_currency_code": "USD"}
	var over map[string]any
	if extra != "" {
		if err := json.Unmarshal([]byte("{"+extra+"}"), &over); err != nil {
			panic(err)
		}
	}
	for k, v := range over {
		base[k] = v
	}
	b, _ := json.Marshal(base)
	return string(b)
}

func planActivity(t *testing.T, complete bool, saved []savedRow, rows ...string) investmentChanges {
	pages := decode[[]plaid.InvestmentPage](t, `[{"investment_transactions":[`+strings.Join(rows, ",")+`],`+activitySecurities+`}]`)
	return planInvestmentChanges("c1", pages, map[string]string{"acct": "local-acct"}, "plaid_sandbox", "2026-09-01", "2026-10-20", complete, saved)
}

func TestPlanInvestmentRows(t *testing.T) {
	r := planActivity(t, true, nil, activity("t1", ""), activity("t2", `"type":"cash","subtype":"dividend","amount":-42.5,"quantity":0`))
	a, b := r.upserts[0], r.upserts[1]
	if a.ID != "c1:t1" || a.AccountID != "local-acct" || *a.SecurityID != "c1:sec" || a.Amount != "5000" || b.Amount != "-42.5" {
		t.Errorf("%+v %+v", a, b)
	}
	if len(r.securities) != 1 || r.securities[0].ID != "c1:sec" || *r.securities[0].Symbol != "VOO" || r.securities[0].AssetClass != "etf" {
		t.Errorf("%+v", r.securities)
	}
	r = planActivity(t, true, nil, activity("a", `"iso_currency_code":null,"unofficial_currency_code":"XYZ"`),
		activity("b", `"iso_currency_code":null,"name":"  ","security_id":null`))
	if r.upserts[0].Currency != "XYZ" || r.upserts[1].Currency != "USD" || r.upserts[1].Name != "Unnamed activity" || r.upserts[1].SecurityID != nil {
		t.Errorf("fallbacks: %+v", r.upserts)
	}
	r = planActivity(t, true, nil, activity("t1", ""), activity("t2", `"account_id":"other"`))
	if len(r.upserts) != 1 || r.skipped != 1 {
		t.Errorf("an account we do not track is skipped and counted: %+v", r)
	}
	r = planActivity(t, true, nil, activity("t1", `"type":"transfer","subtype":"transfer","amount":0,"quantity":12`))
	if r.upserts[0].Amount != "0" || r.upserts[0].Quantity != "12" {
		t.Errorf("a zero-amount share move is kept: %+v", r.upserts)
	}
	pages := decode[[]plaid.InvestmentPage](t, `[{"investment_transactions":[`+activity("t1", `"name":"old"`)+`],`+activitySecurities+`},{"investment_transactions":[`+activity("t1", `"name":"new"`)+`]}]`)
	r = planInvestmentChanges("c1", pages, map[string]string{"acct": "local-acct"}, "p", "2026-09-01", "2026-10-20", true, nil)
	if len(r.upserts) != 1 || r.upserts[0].Name != "new" {
		t.Errorf("the latest copy wins: %+v", r.upserts)
	}
}

func TestInvestmentRowsAreRemovedOnlyInsideACompleteWindow(t *testing.T) {
	saved := []savedRow{{ID: "c1:t1", Date: "2026-10-01"}, {ID: "c1:gone", Date: "2026-09-15"}, {ID: "c1:old", Date: "2026-01-01"}}
	if r := planActivity(t, true, saved, activity("t1", "")); !reflect.DeepEqual(r.removeIDs, []string{"c1:gone"}) {
		t.Errorf("complete: %v", r.removeIDs)
	}
	if r := planActivity(t, false, saved, activity("t1", "")); len(r.removeIDs) != 0 {
		t.Errorf("not fully read: %v", r.removeIDs)
	}
	if r := planActivity(t, true, saved, activity("t1", ""), activity("gone", `"date":"2026-09-15"`)); len(r.removeIDs) != 0 {
		t.Errorf("returned again: %v", r.removeIDs)
	}
}

func TestAssetClasses(t *testing.T) {
	for in, want := range map[string]string{
		`{"is_cash_equivalent":true,"type":"equity"}`: "Cash", `{"type":"fixed income"}`: "Bonds", `{"type":"equity"}`: "Equities", `{"type":"etf"}`: "etf", `{}`: "Other",
	} {
		if got := AssetClassOf(decode[plaid.Security](t, in)); got != want {
			t.Errorf("%s: %s, want %s", in, got, want)
		}
	}
}

func TestYahooSymbols(t *testing.T) {
	for in, want := range map[string]string{"voo": "VOO", " BRK.B ": "BRK-B", "FDRXX": "FDRXX", "": "", "   ": "", "CUR:USD": "", "NOT A TICKER": "", "TOOLONGSYMBOLX": "", "$VOO": "", "../x": ""} {
		if got := YahooSymbol(in); got != want {
			t.Errorf("%q: %q, want %q", in, got, want)
		}
	}
}

// One trading day in New York in winter (UTC-5), with made-up prices: Thursday 2026-12-17 opens at 14:30 UTC and closes
// at 21:00 UTC; the UTC date moves on at 19:00 New York time.
func TestDailyClosesThroughTheDay(t *testing.T) {
	const ny = -18000
	at := func(s string) float64 {
		v, err := time.Parse(time.RFC3339, s)
		if err != nil {
			t.Fatal(err)
		}
		return float64(v.Unix())
	}
	openWed, openThu := at("2026-12-16T14:30:00Z"), at("2026-12-17T14:30:00Z")
	closeWed, closeThu := at("2026-12-16T21:00:00Z"), at("2026-12-17T21:00:00Z")
	noon := at("2026-12-17T17:00:00Z")
	for when, want := range map[float64]string{closeThu: "2026-12-17", at("2026-12-18T04:59:59Z"): "2026-12-17", at("2026-12-18T05:00:00Z"): "2026-12-18"} {
		if got := exchangeDate(when, ny); got != want {
			t.Errorf("exchange day: %s, want %s", got, want)
		}
	}
	wed := func(v float64) point { return point{"2026-12-16", v} }
	thu := func(v float64) point { return point{"2026-12-17", v} }
	for _, c := range []struct {
		name   string
		times  []any
		closes []any
		meta   map[string]any
		want   []point
	}{
		{"before the open: yesterday is the official close, an empty bar adds no day", []any{openWed, openThu}, []any{50.1, nil}, map[string]any{"regularMarketPrice": 50.25, "regularMarketTime": closeWed}, []point{wed(50.25)}},
		{"during the session: the live price, also over a separate live bar", []any{openWed, openThu, noon - 60}, []any{50.25, 51.0, 51.2}, map[string]any{"regularMarketPrice": 51.4, "regularMarketTime": noon}, []point{wed(50.25), thu(51.4)}},
		{"just after the close: the official close, not the last print", []any{openWed, openThu}, []any{50.25, 51.9}, map[string]any{"regularMarketPrice": 52.0, "regularMarketTime": closeThu}, []point{wed(50.25), thu(52)}},
		{"after midnight UTC: a missing bar is filled from the close", []any{openWed}, []any{50.25}, map[string]any{"regularMarketPrice": 52.0, "regularMarketTime": closeThu}, []point{wed(50.25), thu(52)}},
		{"never rewrites an older day", []any{openWed, openThu}, []any{50.25, 52.0}, map[string]any{"regularMarketPrice": 49.0, "regularMarketTime": closeWed}, []point{wed(50.25), thu(52)}},
		{"no price", []any{openWed}, []any{50.25}, nil, []point{wed(50.25)}},
		{"a zero price", []any{openWed}, []any{50.25}, map[string]any{"regularMarketPrice": 0.0, "regularMarketTime": closeThu}, []point{wed(50.25)}},
		{"a price without a time", []any{openWed}, []any{50.25}, map[string]any{"regularMarketPrice": 52.0}, []point{wed(50.25)}},
		{"a price that is text", []any{openWed}, []any{50.25}, map[string]any{"regularMarketPrice": "52", "regularMarketTime": closeThu}, []point{wed(50.25)}},
		{"closes that are not positive are skipped, and days are sorted", []any{openThu, openWed, noon}, []any{101.0, 0.0, -3.0}, nil, []point{thu(101)}},
	} {
		meta := map[string]any{"gmtoffset": float64(ny)}
		for k, v := range c.meta {
			meta[k] = v
		}
		// The adjusted series is there too, with other numbers: closeSeries must not read it.
		adjusted := make([]any, len(c.closes))
		for i := range adjusted {
			adjusted[i] = 1.0
		}
		body := map[string]any{"chart": map[string]any{"result": []any{map[string]any{"meta": meta, "timestamp": c.times,
			"indicators": map[string]any{"quote": []any{map[string]any{"close": c.closes}}, "adjclose": []any{map[string]any{"adjclose": adjusted}}}}}}}
		if got, err := yahooDailySeries(body, "X", closeSeries); err != nil || !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: %v %v, want %v", c.name, got, err, c.want)
		}
	}
	odd := decode[map[string]any](t, `{"chart":{"result":[{"timestamp":[1],"indicators":{"quote":[{}]}}]}}`)
	if _, err := yahooDailySeries(odd, "ZZZ", closeSeries); err == nil || err.Error() != "Unexpected chart format for ZZZ" {
		t.Error(err)
	}
	if _, err := yahooDailySeries(decode[map[string]any](t, `{"chart":{"result":null}}`), "ZZZ", adjSeries); err == nil || err.Error() != "No chart data for ZZZ" {
		t.Error(err)
	}
	adj := decode[map[string]any](t, `{"chart":{"result":[{"timestamp":[86400,172800],"indicators":{"adjclose":[{"adjclose":[764.1,null]}]}}]}}`)
	if got, err := yahooDailySeries(adj, "SPY", adjSeries); err != nil || !reflect.DeepEqual(got, []point{{"1970-01-02", 764.1}}) {
		t.Errorf("benchmarks read the adjusted close: %v %v", got, err)
	}
}

func TestYahooHTTPErrorNamesTheSymbol(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(429) }))
	defer srv.Close()
	s := &Service{HTTP: srv.Client(), YahooURL: srv.URL}
	if _, err := s.yahoo(context.Background(), "SPY", 0); err == nil || err.Error() != "Yahoo returned HTTP 429 for SPY" {
		t.Error(err)
	}
}

// What Link is asked for: a new connection must not require a bank to support Investments.
func TestNewLinkAsksOnlyForTransactions(t *testing.T) {
	var asked map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewDecoder(r.Body).Decode(&asked)
		_, _ = w.Write([]byte(`{"link_token":"link-sandbox-x"}`))
	}))
	defer srv.Close()
	s := &Service{Cfg: &config.Config{AppEnv: "staging", PlaidEnv: "sandbox"}, Plaid: &plaid.Client{Base: srv.URL, HTTP: srv.Client()}}
	if _, err := s.CreateLink(context.Background(), nil); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(asked["products"], []any{"transactions"}) || !reflect.DeepEqual(asked["additional_consented_products"], []any{"investments"}) || asked["update"] != nil {
		t.Errorf("%v", asked)
	}
	var known *apierr.Error
	for _, body := range []any{map[string]any{"connectionId": 5.0}, "x"} {
		_, err := s.CreateLink(context.Background(), body)
		if known, _ = err.(*apierr.Error); known == nil || known.Status != 400 || known.Error() != "Invalid request" {
			t.Errorf("%v: %v", body, err)
		}
	}
	if err := s.assertTokenEnvironment("public-production-not-allowed", "public"); err == nil || err.Error() != "A sandbox token is required" {
		t.Error(err)
	}
}

func TestNumIsJavaScriptsString(t *testing.T) {
	for in, want := range map[float64]string{12.5: "12.5", -3200: "-3200", 0: "0", 0.1: "0.1", 1234567.89: "1234567.89"} {
		if got := num(in); got != want {
			t.Errorf("%s, want %s", got, want)
		}
	}
}
