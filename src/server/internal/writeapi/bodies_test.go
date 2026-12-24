package writeapi

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/apierr"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
)

// closedAPI has a database that refuses every query, so a body that gets past its checks fails with something other
// than a 400, and one that is refused never reaches the database at all.
func closedAPI(t *testing.T) API {
	t.Helper()
	pool, err := db.Open(context.Background(), "postgres://nobody@127.0.0.1:1/none")
	if err != nil {
		t.Fatal(err)
	}
	pool.Close()
	return API{DB: pool, Cfg: &config.Config{}}
}

type writeRoute func(ctx context.Context, body any) (any, error)

// bodies checks which JSON bodies a route takes. Each text is merged over base ("" is base itself).
func bodies(t *testing.T, name string, fn writeRoute, base string, ok, bad []string) {
	t.Helper()
	refused := func(change string) bool {
		var body map[string]any
		if err := json.Unmarshal([]byte(base), &body); err != nil {
			t.Fatal(err)
		}
		if change != "" {
			if err := json.Unmarshal([]byte(change), &body); err != nil {
				t.Fatalf("%v in %s", err, change)
			}
		}
		for k, v := range body {
			if v == "<absent>" {
				delete(body, k)
			}
		}
		_, err := fn(context.Background(), body)
		var known *apierr.Error
		if err == nil {
			t.Fatalf("%s: a closed database cannot succeed", name)
		}
		return errors.As(err, &known) && known.Status == 400
	}
	for _, c := range ok {
		if refused(c) {
			t.Errorf("%s: %s should be accepted", name, c)
		}
	}
	for _, c := range bad {
		if !refused(c) {
			t.Errorf("%s: %s should be refused", name, c)
		}
	}
}

func quoted(n int) string { return `"` + strings.Repeat("x", n) + `"` }

func TestAccountBodies(t *testing.T) {
	a := closedAPI(t)
	bodies(t, "account", a.CreateAccount, `{"name":"Savings","kind":"cash","balance":"12.50"}`,
		[]string{"", `{"name":" Card ","kind":"credit","balance":0,"institution":"Bank"}`, `{"kind":"loan","balance":-5,"institution":null}`},
		[]string{`{"name":"   "}`, `{"kind":"crypto"}`, `{"balance":""}`, `{"balance":"abc"}`, `{"balance":null}`, `{"balance":true}`, `{"balance":"<absent>"}`, `{"name":"<absent>"}`})
	holdings := func(ctx context.Context, line any) (any, error) {
		return a.SetManualHoldings(ctx, "a", obj{"holdings": []any{line}})
	}
	bodies(t, "holding", holdings, `{"symbol":" voo ","name":" Index ","asset_class":"Equities","quantity":"2.5","price":100}`,
		[]string{"", `{"price":"0"}`},
		[]string{`{"quantity":"0"}`, `{"quantity":"-1"}`, `{"quantity":"abc"}`, `{"price":"-1"}`, `{"price":""}`, `{"name":"  "}`, `{"symbol":"TOOLONGSYMBOLS"}`,
			`{"asset_class":"Crypto"}`, `{"extra":1}`, `{"quantity":"1.123456789"}`})
	list := func(ctx context.Context, body any) (any, error) { return a.SetManualHoldings(ctx, "a", body) }
	line := `{"symbol":"V","name":"n","asset_class":"Bonds","quantity":"1","price":"1"}`
	bodies(t, "holdings", list, `{}`, []string{`{"holdings":[]}`}, []string{"", `{"holdings":[` + strings.Repeat(line+",", 100) + line + `]}`})
}

func TestTransactionBodies(t *testing.T) {
	a := closedAPI(t)
	bodies(t, "create", a.CreateTransaction, `{"account_id":"a1","date":"2026-09-15","amount":"12500.00","direction":"in","name":"RSU vest"}`,
		[]string{"", `{"amount":40.5,"direction":"out","category_id":3,"notes":"x"}`, `{"category_id":null}`, `{"amount":"1"}`, `{"amount":"0.01"}`, `{"amount":"999999999999.99"}`, `{"amount":5}`},
		[]string{`{"account_id":""}`, `{"account_id":"<absent>"}`, `{"date":"2026-02-30"}`, `{"date":"2999-01-01"}`, `{"name":"   "}`, `{"name":` + quoted(201) + `}`, `{"amount":"0"}`, `{"amount":0}`,
			`{"amount":"-1"}`, `{"amount":"1.234"}`, `{"amount":"1,000"}`, `{"amount":"1e3"}`, `{"amount":"1000000000000"}`, `{"amount":""}`, `{"direction":"both"}`, `{"direction":"<absent>"}`,
			`{"category_id":"3"}`, `{"notes":` + quoted(2001) + `}`, `{"pending":true}`, `{"source":"plaid"}`})
}

func TestCategoryAndGroupBodies(t *testing.T) {
	a := closedAPI(t)
	bodies(t, "category", a.CreateCategory, `{"name":"  Pets ","group_id":3}`,
		[]string{"", `{"emoji":"🧑‍💻"}`},
		[]string{`{"group_id":"<absent>"}`, `{"name":"   "}`, `{"name":` + quoted(61) + `}`, `{"group_id":"3"}`, `{"group_name":"Other"}`, `{"emoji":` + quoted(17) + `}`})
	bodies(t, "edit category", func(ctx context.Context, b any) (any, error) { return a.UpdateCategory(ctx, 1, b) }, `{}`,
		[]string{`{"emoji":"🐶"}`, `{"group_id":2}`, `{"name":"x"}`}, []string{"", `{"name":""}`, `{"key":"x"}`})
	bodies(t, "group", a.CreateGroup, `{"name":"Pets","type":"expense"}`, []string{""}, []string{`{"type":"other"}`, `{"name":""}`, `{"type":"<absent>"}`, `{"name":` + quoted(41) + `}`})
	bodies(t, "edit group", func(ctx context.Context, b any) (any, error) { return a.UpdateGroup(ctx, 1, b) }, `{"name":" Fun "}`, []string{""}, []string{`{"name":" "}`, `{"type":"income"}`})
}

func TestRuleBodies(t *testing.T) {
	parse := func(text, extra string) (ruleBody, bool) {
		var v any
		if err := json.Unmarshal([]byte(text), &v); err != nil {
			t.Fatal(err)
		}
		return parseRuleBody(v, extra)
	}
	const ok = `"conditions":{"merchant":{"op":"contains","values":["x"]}},"category_id":1`
	if b, good := parse(`{`+ok+`}`, "apply"); !good || b.apply {
		t.Errorf("apply is off unless asked: %+v %v", b, good)
	}
	if b, good := parse(`{`+ok+`,"rule_id":3}`, "rule_id"); !good || *b.ruleID != 3 {
		t.Errorf("%+v %v", b, good)
	}
	for _, c := range []string{`{}`, `{"merchant":{"op":"contains","values":[]}}`, `{"merchant":{"op":"regex","values":["x"]}}`,
		`{"amount":{"direction":"debit","op":"between","value":"1"}}`, `{"amount":{"direction":"debit","op":"gt","value":"1","value2":"2"}}`,
		`{"amount":{"direction":"debit","op":"gt","value":"1.234"}}`, `{"nonsense":true}`} {
		if _, good := parse(`{"conditions":`+c+`,"category_id":1}`, "apply"); good {
			t.Errorf("%s should be refused", c)
		}
	}
}

func TestArchivesAreCheckedFirst(t *testing.T) {
	a := closedAPI(t)
	bodies(t, "archive", a.ImportArchive, `{"version":1,"tables":{"accounts":[]},"environment":"sandbox"}`, []string{""},
		[]string{`{"version":2}`, `{"tables":"<absent>"}`, `{"tables":"x"}`})
	if _, err := a.ImportArchive(context.Background(), nil); err == nil || err.Error() != "Select a Moneyrill version 1 JSON archive" {
		t.Error(err)
	}
	// Production refuses test data, even when it is mislabelled.
	a.Cfg = &config.Config{Production: true}
	bodies(t, "production archive", a.ImportArchive, `{"version":1,"environment":"production","tables":{"accounts":[{"source":"manual"}]}}`, []string{""},
		[]string{`{"environment":"sandbox"}`, `{"tables":{"accounts":[{"source":"simulated"}]}}`, `{"tables":{"accounts":[],"balance_snapshots":[{"provenance":"plaid_sandbox"}]}}`})
}

// These routes look the transaction up first. It does not exist, so an accepted body is a 404.
func TestEditAndSplitBodies(t *testing.T) { dbtest.Each(t, editAndSplitBodies) }

func editAndSplitBodies(t *testing.T, pool *db.DB) {
	ctx := context.Background()
	if err := migrate.Run(ctx, pool, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	a := API{DB: pool, Cfg: &config.Config{}}
	bodies(t, "edit", func(ctx context.Context, b any) (any, error) { return a.UpdateTransaction(ctx, "no-such-id", b) }, `{}`,
		[]string{`{"date":"2026-10-02"}`, `{"date":null}`, `{"category_id":4}`, `{"category_id":null}`, `{"notes":"split with Jim"}`, `{"notes":""}`, `{"name":"New name"}`, `{"amount":"13000"}`,
			`{"amount":12.5,"direction":"out"}`, `{"direction":"in"}`, `{"account_id":"a2"}`, `{"name":"x","amount":"5","direction":"in","account_id":"a2","date":"2026-09-16","notes":"n"}`},
		[]string{"", `{"date":"2026-02-30"}`, `{"date":"10/02/2026"}`, `{"date":"2999-01-01"}`, `{"category_id":"4"}`, `{"category_id":0}`, `{"category_id":1.5}`, `{"notes":` + quoted(2001) + `}`,
			`{"amount":0}`, `{"amount":"-5"}`, `{"amount":"1.234"}`, `{"name":"   "}`, `{"direction":"sideways"}`, `{"account_id":""}`, `{"pending":false}`, `{"source":"manual"}`})
	const part = `{"amount":"5.00","category_id":3,"notes":""}`
	with := func(change string) string {
		var p map[string]any
		_ = json.Unmarshal([]byte(part), &p)
		_ = json.Unmarshal([]byte(change), &p)
		b, _ := json.Marshal(p)
		return `{"splits":[` + part + `,` + string(b) + `]}`
	}
	bodies(t, "splits", func(ctx context.Context, b any) (any, error) { return a.SetSplits(ctx, "no-such-id", b) }, `{}`,
		[]string{with(`{}`), with(`{"category_id":null}`), with(`{"date":"2026-11-02"}`), with(`{"date":null}`), `{"splits":[{"amount":1,"category_id":null},` + part + `]}`},
		[]string{"", `{"splits":[` + part + `]}`, `{"splits":[` + strings.Repeat(part+",", 20) + part + `]}`, with(`{"amount":""}`), with(`{"amount":"abc"}`), with(`{"category_id":"3"}`),
			with(`{"notes":` + quoted(2001) + `}`), with(`{"name":"extra"}`), `{"splits":[` + part + `,` + part + `],"extra":1}`,
			with(`{"date":"2026-02-30"}`), with(`{"date":"11/02/2026"}`), with(`{"date":""}`), with(`{"date":"2999-01-01"}`), with(`{"date":5}`)})
}
