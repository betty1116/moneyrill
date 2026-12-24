package overview

import (
	"bytes"
	"context"
	"slices"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/seed"
)

// SQLite must answer exactly what PostgreSQL answers: every stored value of the demo data, the net worth and the overview.
func TestSQLiteAnswersAsPostgres(t *testing.T) {
	enginetest.Same(t, func(t *testing.T, d *db.DB) map[string]string {
		ctx, answers := context.Background(), map[string]string{}
		if err := seed.Run(ctx, d, enginetest.Now); err != nil { // once only
			t.Fatal(err)
		}
		for from, columns := range map[string]string{
			"accounts":                            "id,name,kind,mask,source,CAST(CAST(included AS int) AS text)",
			"balance_snapshots":                   "account_id,date,current_balance,holdings_adjustment,provenance",
			"balance_observations":                "account_id,date,current_balance,provenance",
			"holding_snapshots":                   "account_id,security_id,date,quantity,price,value,cost_basis,provenance",
			"benchmark_observations":              "symbol,date,level,provenance",
			"daily_net_worth":                     "date,assets,liabilities,net_worth,missing_accounts",
			"transactions":                        "id,account_id,source,date,amount,currency,name,merchant_name,CAST(CAST(pending AS int) AS text),provider_category,provider_category_detailed,auto_category_key,notes",
			"transaction_splits":                  "transaction_id,amount,category_id,notes,sort_order,date",
			"investment_transactions":             "id,account_id,provider_id,security_id,date,name,type,subtype,amount,quantity,price,fees",
			"categories":                          "id,key,name,group_name,emoji,sort_order,group_id",
			"category_groups":                     "id,type,name,sort_order",
			"settings WHERE key <> 'environment'": "key,value",
		} {
			var parts []string
			for _, c := range splitColumns(columns) {
				parts = append(parts, "coalesce(CAST("+c+" AS text),'NULL')")
			}
			rows, err := d.Query(ctx, "SELECT "+strings.Join(parts, "||'|'||")+" FROM "+from)
			if err != nil {
				t.Fatal(from, err)
			}
			answers[from] = sorted(t, rows)
		}
		r, err := Build(ctx, d, &config.Config{PlaidEnv: "sandbox", AppEnv: "staging"})
		if err != nil {
			t.Fatal(err)
		}
		if len(r.Accounts) != 10 || len(r.NetWorth) < 550 || len(r.Holdings) < 5000 || len(r.Benchmarks) < 1500 || len(r.Runs) != 2 || len(r.Connections) != 1 || len(r.Prices) != 2 {
			t.Errorf("accounts %d, net worth %d, holdings %d, benchmarks %d", len(r.Accounts), len(r.NetWorth), len(r.Holdings), len(r.Benchmarks))
		}
		var b bytes.Buffer
		if err := r.WriteJSON(&b); err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(b.String(), `"quantity":"1.12345678","price":"286.42000001","value":"321.7804909388345678"`) {
			t.Error("the value of a typed-in holding is not exact")
		}
		answers["overview"] = b.String()
		return answers
	})
}

func splitColumns(s string) (out []string) {
	depth, start := 0, 0
	for i, c := range s {
		switch {
		case c == '(':
			depth++
		case c == ')':
			depth--
		case c == ',' && depth == 0:
			out, start = append(out, s[start:i]), i+1
		}
	}
	return append(out, s[start:])
}

func sorted(t *testing.T, rows db.Rows) string {
	t.Helper()
	defer rows.Close()
	var out []string
	for rows.Next() {
		var line string
		if err := rows.Scan(&line); err != nil {
			t.Fatal(err)
		}
		out = append(out, line)
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	slices.Sort(out)
	return strings.Join(out, "\n")
}
