package readapi

import (
	"context"
	"fmt"
	neturl "net/url"
	"regexp"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// Every filter of the list and the reports, alone and together. scripts and people can run the same list by hand.
var (
	txQueries = []string{"", "limit=500", "limit=7", "from=2026-01-02", "to=2025-12-31&limit=20", "from=2026-01-02&to=2026-01-05", "from=2025-11-30&to=2025-11-30", "account=demo-checking",
		"accounts=demo-card,demo-ira,x-eur,nope", "investments=hide&limit=500", "category=901", "categories=901,902,21&limit=500", "categories=21", "type=income&limit=500", "type=expense&limit=500",
		"merchant=café ünal", "merchant=SHOPÉ&limit=1", "merchant=Unknown money in", "merchant=Whole Market&from=2025-12-01", "q=CAFÉ", "q=ünal", "q=größe", "q=GRÖSSE", "q=50%25 off_", "q=_", "q=%25", "q=\\", "q=\"quoted\"", "q=für märz", "q=vti",
		"q=crème", "q= bistro ", "q=nothing like this", "type=expense&category=902&q=refund", "type=income&categories=21,38&from=2025-10-01"}
	reportQueries = []string{"", "from=2025-01-01&to=2025-12-31", "from=2026-01-01", "to=2025-06-30", "interval=day&from=2025-12-15&today=2026-01-20", "interval=quarter", "interval=year", "type=income", "type=income&from=2026-01-05&to=2026-01-05",
		"accounts=demo-checking,demo-ira", "accounts=nope", "categories=901,902", "categories=21", "categories=4", "merchant=CAFÉ ünal", "merchant=shopé&interval=day", "from=2025-01-01&to=2026-01-31&breakdownFrom=2025-12-01&breakdownTo=2025-12-31",
		"breakdownFrom=2026-01-05", "from=2030-01-01", "from=2025-01-15&to=2025-03-10&accounts=demo-card,demo-card2&interval=month", "type=expense&categories=902&from=2025-11-01"}
)

func TestSQLiteAnswersAsPostgres(t *testing.T) {
	enginetest.Same(t, func(t *testing.T, d *db.DB) map[string]string {
		ctx, answers := context.Background(), map[string]string{}
		cfg, err := config.Load(func(string) string { return "" })
		if err != nil {
			t.Fatal(err)
		}
		a := API{DB: d, Cfg: cfg}
		add := func(name string, v any, err error) string {
			t.Helper()
			if err != nil {
				t.Fatalf("%s: %v", name, err)
			}
			b, err := pgjson.Marshal(v)
			if err != nil {
				t.Fatalf("%s: %v", name, err)
			}
			answers[name] = varies.ReplaceAllString(string(b), `"$1":"-"`)
			return answers[name]
		}
		values := func(qs string) neturl.Values {
			v, err := neturl.ParseQuery(strings.NewReplacer(" ", "+", `\`, "%5C").Replace(qs))
			if err != nil {
				t.Fatal(err)
			}
			return v
		}
		for _, qs := range txQueries {
			v, err := a.Transactions(ctx, values(qs))
			add("transactions?"+qs, v, err)
		}
		for _, qs := range reportQueries {
			v, err := a.ReportCashFlow(ctx, values(qs))
			add("cash-flow?"+qs, v, err)
			v, err = a.ReportCategories(ctx, values(qs))
			add("categories?"+qs, v, err)
		}
		// Page by page, everything comes once and in order.
		seen, query := map[string]bool{}, neturl.Values{"limit": {"97"}}
		for page := 0; ; page++ {
			v, err := a.Transactions(ctx, query)
			add(fmt.Sprint("page ", page), v, err)
			r := v.(pgjson.Row)
			for _, tx := range r.Get("transactions").(pgjson.Rows) {
				if id := tx.Get("id").(string); seen[id] {
					t.Errorf("%s is on two pages", id)
				} else {
					seen[id] = true
				}
			}
			next, ok := r.Get("nextCursor").(string)
			if !ok {
				break
			}
			query.Set("cursor", next)
		}
		if len(seen) != 755 { // 728 demo and 13 more, one of them removed, and 15 of brokerage activity
			t.Errorf("%d rows over the pages", len(seen))
		}
		one, err := a.OneTransaction(ctx, "x:split")
		if s := add("one split transaction", one, err); !strings.Contains(s, `"split_balanced":true`) || !strings.Contains(s, `"amount":"19.90000000","notes":"no category","date":"2026-01-02"`) {
			t.Error(s)
		}
		one, err = a.OneTransaction(ctx, "x:unbalanced")
		if s := add("one unbalanced transaction", one, err); !strings.Contains(s, `"split_balanced":false`) {
			t.Error(s)
		}
		act, _, err := a.OneActivity(ctx, "demo-activity:2")
		if s := add("one activity", act, err); !strings.Contains(s, `"quantity":"5","price":"286.42","fees":"0"`) {
			t.Error(s)
		}
		for name, fn := range map[string]func(context.Context) (any, error){"category list": a.Categories, "rules": a.Rules, "schedule": a.SyncSchedule, "cash flows": a.CashFlows} {
			v, err := fn(ctx)
			add(name, v, err)
		}
		for key, value := range map[string]string{"cash_flows_from": `"2025-03-01"`, "sync_schedule": `{"enabled":true,"frequency":"weekly","weekday":5,"time":"06:30","timezone":"Europe/Berlin"}`} {
			if _, err := d.Exec(ctx, "INSERT INTO settings(key,value) VALUES($1,$2)", key, value); err != nil {
				t.Fatal(err)
			}
		}
		v, err := a.CashFlows(ctx)
		if s := add("cash flows from a chosen day", v, err); !strings.Contains(s, `"override":"2025-03-01"`) {
			t.Error(s)
		}
		v, err = a.SyncSchedule(ctx)
		if s := add("chosen schedule", v, err); !strings.Contains(s, `"source":"settings"`) {
			t.Error(s)
		}
		v, err = a.Export(ctx)
		add("export", v, err)
		csv, err := a.AccountsCSV(ctx)
		add("accounts.csv", csv, err)
		// Accents do not matter for case, and the special characters of LIKE mean themselves.
		for qs, want := range map[string]int{"q=CAFÉ": 2, "q=50%25 off_": 1, "merchant=café ünal": 2, "q=nothing like this": 0} {
			if n := strings.Count(answers["transactions?"+qs], `"provider_date"`); n != want {
				t.Errorf("%s found %d, want %d", qs, n, want)
			}
		}
		return answers
	})
}

// When a row was written, which differs from run to run.
var varies = regexp.MustCompile(`"(created_at|updated_at|observed_at|exportedAt)":"[^"]*"`)

// The export names its columns, so a new one must be added there (or be one that stays private).
func TestExportHasEveryColumn(t *testing.T) {
	enginetest.Same(t, func(t *testing.T, d *db.DB) map[string]string {
		private := map[string]bool{"connection_id": true, "provider_id": true}
		columns := map[string]string{}
		for _, table := range archiveTables {
			rows, err := d.Query(context.Background(), db.Pick(d, "SELECT column_name FROM information_schema.columns WHERE table_name=$1 ORDER BY 1", "SELECT name FROM pragma_table_info($1) ORDER BY 1"), table.name)
			if err != nil {
				t.Fatal(err)
			}
			for rows.Next() {
				var c string
				if err := rows.Scan(&c); err != nil {
					t.Fatal(err)
				}
				if !private[c] && !regexp.MustCompile(`(^|[\s,])`+c+`\b`).MatchString(table.columns) {
					t.Errorf("%s.%s is not exported", table.name, c)
				}
				columns[table.name] += c + " "
			}
			rows.Close()
		}
		return columns
	})
}
