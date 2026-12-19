package readapi

import (
	"context"
	"encoding/json"
	neturl "net/url"
	"os"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/migrate"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

// Cases ported from tests/sync-schedule.test.ts.
func TestScheduleCron(t *testing.T) {
	at := Schedule{Every: 1, Weekday: 1, Day: 1, Time: "13:00"}
	with := func(f func(*Schedule)) Schedule { s := at; f(&s); return s }
	for want, s := range map[string]Schedule{
		"0 13 * * *":   with(func(s *Schedule) { s.Frequency = "days" }),
		"30 6 */3 * *": with(func(s *Schedule) { s.Frequency, s.Time, s.Every = "days", "06:30", 3 }),
		"0 13 * * 5":   with(func(s *Schedule) { s.Frequency, s.Weekday = "weekly", 5 }),
		"5 7 15 * *":   with(func(s *Schedule) { s.Frequency, s.Day, s.Time = "monthly", 15, "07:05" }),
		"15 * * * *":   with(func(s *Schedule) { s.Frequency, s.Time = "hours", "00:15" }),
		"0 */6 * * *":  with(func(s *Schedule) { s.Frequency, s.Every, s.Time = "hours", 6, "00:00" }),
	} {
		if got := ScheduleCron(s); got != want {
			t.Errorf("%+v: %s, want %s", s, got, want)
		}
	}
}

func TestCronReadsBackToItsSchedule(t *testing.T) {
	at := Schedule{Every: 1, Weekday: 1, Day: 1, Time: "13:00"}
	for _, mod := range []func(*Schedule){
		func(s *Schedule) { s.Frequency = "days" },
		func(s *Schedule) { s.Frequency, s.Every, s.Time = "days", 7, "06:30" },
		func(s *Schedule) { s.Frequency, s.Weekday = "weekly", 0 },
		func(s *Schedule) { s.Frequency, s.Day = "monthly", 28 },
		func(s *Schedule) { s.Frequency, s.Every, s.Time = "hours", 4, "00:45" },
	} {
		s := at
		mod(&s)
		got, ok := CronSchedule(ScheduleCron(s))
		if !ok || got != s {
			t.Errorf("%+v read back as %+v (%v)", s, got, ok)
		}
	}
	for _, odd := range []string{"0 9-17 * * *", "0 13 * * 1-5", "0 13 29 * *", "0 */5 * * *", "0 13 1 6 *", "daily"} {
		if _, ok := CronSchedule(odd); ok {
			t.Errorf("%q must not read back", odd)
		}
	}
}

func TestSavedScheduleNeedsARealChoice(t *testing.T) {
	ok := map[string]any{"enabled": true, "time": "06:30", "timezone": "Europe/Berlin"}
	parse := func(m map[string]any) (Schedule, bool) { b, _ := json.Marshal(m); return ParseSchedule(b) }
	with := func(kv ...any) map[string]any {
		m := map[string]any{}
		for k, v := range ok {
			m[k] = v
		}
		for i := 0; i < len(kv); i += 2 {
			m[kv[i].(string)] = kv[i+1]
		}
		return m
	}
	s, good := parse(ok)
	if !good || s.Frequency != "days" || s.Every != 1 || s.Weekday != 1 || s.Day != 1 {
		t.Fatalf("defaults: %+v %v", s, good)
	}
	for _, m := range []map[string]any{
		with("enabled", false, "frequency", "weekly", "weekday", 6), with("frequency", "hours", "every", 6),
	} {
		if _, good := parse(m); !good {
			t.Errorf("%v should be accepted", m)
		}
	}
	for _, m := range []map[string]any{
		with("time", "24:00"), with("time", "6:30"), with("timezone", "Mars/Base"), with("enabled", "yes"),
		with("frequency", "yearly"), with("frequency", "hours", "every", 5), with("every", 16), with("every", 1.5),
		with("frequency", "monthly", "day", 31), with("frequency", "weekly", "weekday", 7),
		{"time": "06:30", "timezone": "Europe/Berlin"},
	} {
		if _, good := parse(m); good {
			t.Errorf("%v should be refused", m)
		}
	}
	if _, good := ParseSchedule(json.RawMessage(`"x"`)); good {
		t.Error("a string is not a schedule")
	}
}

// Needs TEST_DATABASE_URL: every read route runs against an empty migrated database and returns valid JSON.
func TestRoutesOnAnEmptyDatabase(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := migrate.Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", "sandbox", false); err != nil {
		t.Fatal(err)
	}
	pool.Exec(ctx, "DELETE FROM settings WHERE key IN ('sync_schedule','cash_flows_from')") //nolint:errcheck
	cfg, _ := config.Load(func(string) string { return "" })
	a := API{DB: pool, Cfg: cfg}
	for name, fn := range map[string]func(context.Context) (any, error){
		"categories": a.Categories, "rules": a.Rules, "schedule": a.SyncSchedule, "cash-flows": a.CashFlows,
	} {
		v, err := fn(ctx)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		b, err := pgjson.Marshal(v)
		if err != nil || !json.Valid(b) {
			t.Fatalf("%s: invalid JSON %s (%v)", name, b, err)
		}
	}
	for _, qs := range []string{"", "limit=5&merchant=x", "type=expense&q=a&categories=1,2&accounts=a,b&from=2026-01-01&to=2026-02-01"} {
		vals, _ := neturl.ParseQuery(qs)
		for name, fn := range map[string]func(context.Context, neturl.Values) (any, error){
			"transactions": a.Transactions, "cash-flow report": a.ReportCashFlow, "category report": a.ReportCategories,
		} {
			if name != "transactions" && strings.Contains(qs, "limit") {
				continue
			}
			v, err := fn(ctx, vals)
			if err != nil {
				if _, bad := err.(BadRequest); bad && name != "transactions" {
					continue // report filters differ from transaction filters
				}
				t.Fatalf("%s %q: %v", name, qs, err)
			}
			if b, err := pgjson.Marshal(v); err != nil || !json.Valid(b) {
				t.Fatalf("%s %q: %s %v", name, qs, b, err)
			}
		}
	}
	if v, err := a.Export(ctx); err != nil {
		t.Fatalf("export: %v", err)
	} else if b, err := pgjson.Marshal(v); err != nil || !json.Valid(b) {
		t.Fatalf("export: %s %v", b, err)
	}
	if csv, err := a.AccountsCSV(ctx); err != nil || !strings.HasPrefix(csv, "name,institution,kind,currency,balance,source") {
		t.Fatalf("csv: %q %v", csv, err)
	}
	v, _ := a.SyncSchedule(ctx)
	b, _ := pgjson.Marshal(v)
	var m map[string]any
	_ = json.Unmarshal(b, &m)
	if m["source"] != "default" || m["cron"] != "0 13 * * *" || m["frequency"] != "days" {
		t.Errorf("default schedule: %s", b)
	}
}
