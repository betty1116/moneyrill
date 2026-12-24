package writeapi

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// Every edit, on both engines: the same answer, and after each one the same rows in every table.
func TestSQLiteStoresAsPostgres(t *testing.T) {
	enginetest.Same(t, func(t *testing.T, d *db.DB) map[string]string {
		ctx, answers := context.Background(), map[string]string{}
		a := API{DB: d, Cfg: &config.Config{}}
		step := 0
		do := func(want int, name string, fn func(ctx context.Context, body any) (any, error), body string) map[string]any {
			t.Helper()
			step++
			var in, out any
			if body != "" {
				if err := json.Unmarshal([]byte(body), &in); err != nil {
					t.Fatal(name, err)
				}
			}
			v, err := fn(ctx, in)
			b := []byte(fmt.Sprint(err))
			if err == nil {
				if b, err = pgjson.Marshal(v); err != nil {
					t.Fatal(name, err)
				}
				_ = json.Unmarshal(b, &out)
				if want != 200 {
					t.Errorf("%s: accepted", name)
				}
			} else if want == 200 {
				t.Errorf("%s: %v", name, err)
			}
			key := fmt.Sprintf("%02d %s", step, name)
			answers[key] = enginetest.Steady(string(b))
			answers[key+", stored"] = enginetest.Tables(t, d)
			m, _ := out.(map[string]any)
			return m
		}
		on := func(id string, fn func(context.Context, string, any) (any, error)) func(context.Context, any) (any, error) {
			return func(ctx context.Context, body any) (any, error) { return fn(ctx, id, body) }
		}
		onN := func(id any, fn func(context.Context, int64, any) (any, error)) func(context.Context, any) (any, error) {
			n, _ := id.(float64)
			if s, ok := id.(string); ok {
				fmt.Sscan(s, &n)
			}
			return func(ctx context.Context, body any) (any, error) { return fn(ctx, int64(n), body) }
		}
		noBody := func(fn func(context.Context, string) (any, error)) func(context.Context, string, any) (any, error) {
			return func(ctx context.Context, id string, _ any) (any, error) { return fn(ctx, id) }
		}

		// Accounts and typed-in holdings.
		made := do(200, "new account", a.CreateAccount, `{"name":" Jar ","kind":"cash","balance":"1234567.123456789"}`)
		acct := made["id"].(string)
		do(200, "new loan", a.CreateAccount, `{"name":"Loan","institution":"Bänk","kind":"loan","balance":-0.1}`)
		do(200, "balance", on(acct, a.UpdateAccount), `{"balance":1e3}`)
		do(200, "leave out", on(acct, a.UpdateAccount), `{"included":false}`)
		do(400, "balance of a bank account", on("demo-checking", a.UpdateAccount), `{"balance":"1"}`)
		do(400, "no such account", on("nope", a.UpdateAccount), `{"included":false}`)
		do(400, "a balance too large", on(acct, a.UpdateAccount), `{"included":true,"balance":"1e16"}`)
		do(400, "a blank balance", on(acct, a.UpdateAccount), `{"balance":" "}`)
		ira := do(200, "new investment account", a.CreateAccount, `{"name":"401k","kind":"investment","balance":"0"}`)["id"].(string)
		do(200, "holdings", on(ira, a.SetManualHoldings), `{"holdings":[{"symbol":" vti ","name":"Total market","asset_class":"Equities","quantity":"1.12345678","price":286.42},{"symbol":"","name":"Cash","asset_class":"Cash","quantity":3,"price":"0"}]}`)
		do(200, "other holdings", on(ira, a.SetManualHoldings), `{"holdings":[{"symbol":"BND","name":"Bonds","asset_class":"Bonds","quantity":"0.00000001","price":"70.5"}]}`)
		do(400, "holdings the bank gives", on("demo-ira", a.SetManualHoldings), `{"holdings":[]}`)

		// Transactions.
		id := do(200, "new transaction", a.CreateTransaction, `{"account_id":"`+acct+`","date":"2026-01-03","amount":"12.30","direction":"in","name":"  Café  ","category_id":6,"notes":"ä"}`)["id"].(string)
		do(200, "new transaction in euro", a.CreateTransaction, `{"account_id":"x-eur","date":"2026-01-03","amount":7,"direction":"out","name":"Bäcker"}`)
		do(200, "direction", on(id, a.UpdateTransaction), `{"direction":"out"}`)
		do(200, "amount", on(id, a.UpdateTransaction), `{"amount":"999999999999.99"}`)
		do(200, "everything", on(id, a.UpdateTransaction), `{"date":"2026-01-04","category_id":null,"notes":"","name":"X","amount":0.1,"direction":"in","account_id":"demo-checking"}`)
		do(200, "own date, category and notes", on("x:accent", a.UpdateTransaction), `{"date":"2026-01-01","category_id":9,"notes":"mine"}`)
		do(200, "back to the bank's", on("x:accent", a.UpdateTransaction), `{"date":null,"category_id":null}`)
		do(400, "amount of a bank transaction", on("x:accent", a.UpdateTransaction), `{"amount":"1"}`)
		do(400, "no such category", on("x:accent", a.UpdateTransaction), `{"category_id":12345}`)
		do(409, "a pending transaction", on("x:pending", a.UpdateTransaction), `{"notes":"x"}`)
		do(404, "no such transaction", on("nope", a.UpdateTransaction), `{"notes":"x"}`)
		do(200, "activity", on("demo-activity:2", a.UpdateTransaction), `{"category_id":38,"notes":"Dividende"}`)
		do(409, "amount of activity", on("demo-activity:2", a.UpdateTransaction), `{"amount":"1"}`)
		do(200, "split", on("x:Moved", a.SetSplits), `{"splits":[{"amount":"100","category_id":6,"date":"2026-01-01"},{"amount":0.1,"category_id":null,"notes":"rest"}]}`)
		do(200, "split again", on("x:Moved", a.SetSplits), `{"splits":[{"amount":"50.05","category_id":7},{"amount":"50.05","category_id":8}]}`)
		do(400, "split that does not add up", on("x:Moved", a.SetSplits), `{"splits":[{"amount":"50.05","category_id":7},{"amount":"50.04","category_id":8}]}`)
		do(400, "split with no such category", on("x:Moved", a.SetSplits), `{"splits":[{"amount":"50.05","category_id":7},{"amount":"50.05","category_id":12345}]}`)
		do(200, "no split", on("x:split", noBody(a.RemoveSplits)), "")
		do(400, "delete a bank transaction", on("x:accent", noBody(a.DeleteTransaction)), "")
		do(200, "delete", on(id, noBody(a.DeleteTransaction)), "")

		// Categories and groups.
		group := do(200, "new group", a.CreateGroup, `{"name":"Größe","type":"expense"}`)["id"]
		n, _ := json.Marshal(group)
		gid := strings.Trim(string(n), `"`)
		cat := do(200, "new category", a.CreateCategory, `{"name":"Übung","group_id":`+gid+`,"emoji":"🥐"}`)["id"]
		do(200, "rename category", onN(cat, a.UpdateCategory), `{"name":"ÜBUNG","group_id":6}`)
		do(200, "move category", onN(cat, a.UpdateCategory), `{"group_id":`+gid+`}`)
		do(200, "rename group", onN(group, a.UpdateGroup), `{"name":"GRÖSSE"}`)
		do(200, "same name, other type", a.CreateGroup, `{"name":"größe","type":"income"}`)
		do(400, "delete a group in use", onN(group, func(ctx context.Context, id int64, _ any) (any, error) { return a.DeleteGroup(ctx, id) }), "")
		do(404, "no such category", onN(99999.0, a.UpdateCategory), `{"name":"Groceries"}`)

		// Rules.
		do(200, "preview", a.PreviewRule, `{"conditions":{"merchant":{"op":"contains","values":["CAFÉ","shop"]}},"category_id":7}`)
		do(200, "preview by amount", a.PreviewRule, `{"conditions":{"amount":{"direction":"debit","op":"between","value":"5.55","value2":"70"},"accounts":["demo-checking","demo-card"]},"category_id":8}`)
		rule := do(200, "new rule, applied", a.CreateRule, `{"conditions":{"statement":{"op":"contains","values":["ünal"]},"amount":{"direction":"debit","op":"lt","value":"100"}},"category_id":6,"apply":true}`)["rule"].(map[string]any)["id"]
		do(200, "new rule for activity", a.CreateRule, `{"conditions":{"merchant":{"op":"contains","values":["dividend"]}},"category_id":38,"apply":true}`)
		do(200, "change rule", onN(rule, a.UpdateRule), `{"conditions":{"categories":[6,7]},"category_id":14,"apply":true}`)
		do(200, "preview the change", a.PreviewRule, `{"conditions":{"categories":[6]},"category_id":14,"rule_id":`+strings.Trim(fmt.Sprint(rule), `"`)+`}`)
		do(200, "apply", onN(rule, func(ctx context.Context, id int64, _ any) (any, error) { return a.ApplyRule(ctx, id) }), "")
		var ids []string
		rows, err := d.Query(ctx, `SELECT CAST(id AS text) FROM rules ORDER BY id DESC`)
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var s string
			_ = rows.Scan(&s)
			ids = append(ids, s)
		}
		rows.Close()
		do(200, "order", a.ReorderRules, `{"ids":[`+strings.Join(ids, ",")+`]}`)
		do(400, "order without one", a.ReorderRules, `{"ids":[`+strings.Join(ids[1:], ",")+`]}`)
		do(400, "delete a category with a rule", onN(14.0, func(ctx context.Context, id int64, _ any) (any, error) { return a.DeleteCategory(ctx, id) }), "")
		do(200, "delete rule, put back", onN(rule, func(ctx context.Context, id int64, _ any) (any, error) { return a.DeleteRule(ctx, id, true) }), "")
		do(200, "delete rule, keep", onN(901.0, func(ctx context.Context, id int64, _ any) (any, error) { return a.DeleteRule(ctx, id, false) }), "")
		do(404, "delete it again", onN(rule, func(ctx context.Context, id int64, _ any) (any, error) { return a.DeleteRule(ctx, id, true) }), "")
		do(200, "delete a category in use", onN(6.0, func(ctx context.Context, id int64, _ any) (any, error) { return a.DeleteCategory(ctx, id) }), "")

		// Settings.
		do(200, "schedule", a.SetSyncSchedule, `{"enabled":true,"frequency":"weekly","weekday":5,"time":"06:30","timezone":"Europe/Berlin"}`)
		do(200, "schedule reset", a.SetSyncSchedule, `{"reset":true}`)
		do(200, "cash flows from", a.SetCashFlowsFrom, `{"date":"2025-03-01"}`)
		do(200, "cash flows from another day", a.SetCashFlowsFrom, `{"date":"2025-04-01"}`)
		do(200, "cash flows, automatic", a.SetCashFlowsFrom, `{"date":null}`)

		// The export goes back in, twice, and a bad one changes nothing.
		v, err := a.reader().Export(ctx)
		if err != nil {
			t.Fatal(err)
		}
		b, _ := pgjson.Marshal(v)
		do(200, "import the export", a.ImportArchive, string(b))
		do(200, "import it again", a.ImportArchive, string(b))
		do(200, "numbers of any form", a.ImportArchive, `{"version":1,"tables":{"accounts":[{"id":"n","name":"N","kind":"investment","institution":"I","currency":"USD"}],"securities":[{"id":"s","symbol":null,"name":"S","asset_class":"Other"}],
		  "balance_snapshots":[{"account_id":"n","date":"2025-01-01","current_balance":-1.5e2},{"account_id":"n","date":"2025-01-02","current_balance":null}],
		  "holding_snapshots":[{"account_id":"n","security_id":"s","date":"2025-01-01","quantity":"0.123456789012","price":1,"value":null,"cost_basis":"7"}],"benchmark_observations":[{"symbol":"Z","date":"2025-01-01","level":1.23456789012,"provenance":"p"}]}}`)
		do(400, "a bad row after good ones", a.ImportArchive, `{"version":1,"tables":{"accounts":[{"id":"g","name":"G","kind":"cash","institution":"I","currency":"USD"}],"balance_snapshots":[{"account_id":"g","date":"2025-01-01","current_balance":1},{"account_id":"g","date":"2025-02-30","current_balance":1}]}}`)
		if n := strings.Count(answers[fmt.Sprintf("%02d import it again, stored", step-2)], "import:"); n < 5000 {
			t.Errorf("only %d imported rows", n)
		}

		// Refused by a unique name, in any alphabet. Last: PostgreSQL uses up a number for each.
		do(400, "category taken", a.CreateCategory, `{"name":"übung","group_id":7}`)
		do(400, "category taken by renaming", onN(7.0, a.UpdateCategory), `{"name":"éclairs"}`)
		do(400, "category taken, plain letters", a.CreateCategory, `{"name":"RENT","group_id":7}`)
		do(400, "group taken", a.CreateGroup, `{"name":"grösse","type":"expense"}`)
		do(400, "group taken by renaming", onN(7.0, a.UpdateGroup), `{"name":"grösse"}`)
		return answers
	})
}
