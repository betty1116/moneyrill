package enginetest

import (
	"context"
	"encoding/json"
	"regexp"
	"slices"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/db"
)

// Tables is every row of every table as text, to compare what an action stored. Times become "set" and generated ids
// "uuid". The numbers of rows nothing refers to are left out: PostgreSQL skips some after a refused insert.
func Tables(t testing.TB, d *db.DB) string {
	t.Helper()
	ctx := context.Background()
	list := func(sql string, args ...any) (out []string) {
		rows, err := d.Query(ctx, sql, args...)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		for rows.Next() {
			var s string
			if err := rows.Scan(&s); err != nil {
				t.Fatal(err)
			}
			out = append(out, s)
		}
		if rows.Err() != nil {
			t.Fatal(rows.Err())
		}
		return out
	}
	var b strings.Builder
	for _, table := range list(db.Pick(d, "SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE' ORDER BY 1",
		"SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY 1")) {
		if strings.Contains(table, "migrations") {
			continue
		}
		columns := list(db.Pick(d, "SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name=$1", "SELECT name FROM pragma_table_info($1)"), table)
		slices.Sort(columns)
		var parts []string
		for _, c := range columns {
			switch {
			case c == "id" && slices.Contains([]string{"balance_snapshots", "balance_observations", "transaction_splits", "manual_holdings", "sync_runs"}, table):
				continue
			case c == "included" || c == "pending":
				c = "CAST(CAST(" + c + " AS int) AS text)"
			case c == "last_synced" || c == "provider_as_of" || c == "consent_expires_at" || strings.HasSuffix(c, "_at"):
				c = "CASE WHEN " + c + " IS NOT NULL THEN 'set' END"
			}
			parts = append(parts, "coalesce(CAST("+c+" AS text),'NULL')")
		}
		rows := list("SELECT " + strings.Join(parts, "||'|'||") + " FROM " + table)
		for i, r := range rows {
			rows[i] = Steady(r)
		}
		slices.Sort(rows)
		b.WriteString("== " + table + " " + strings.Join(columns, "|") + "\n" + strings.Join(rows, "\n") + "\n")
	}
	return b.String()
}

var (
	uuids   = regexp.MustCompile(`[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}`)
	times   = regexp.MustCompile(`\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z`)
	lists   = regexp.MustCompile(`\["[^\]|]*\]`)
	objects = regexp.MustCompile(`\{.*\}`)
)

// Steady is s without what differs from run to run, and with the keys of a JSON object in order (jsonb has its own way to
// write JSON).
func Steady(s string) string {
	s = objects.ReplaceAllStringFunc(s, func(o string) string {
		var v any
		if json.Unmarshal([]byte(o), &v) != nil {
			return o
		}
		b, _ := json.Marshal(v)
		return string(b)
	})
	s = lists.ReplaceAllStringFunc(s, func(l string) string { return strings.ReplaceAll(l, `", "`, `","`) })
	s = uuids.ReplaceAllString(s, "uuid")
	return times.ReplaceAllStringFunc(s, func(m string) string {
		if strings.HasSuffix(m, "T00:00:00.000Z") {
			return m
		}
		return "time"
	})
}
