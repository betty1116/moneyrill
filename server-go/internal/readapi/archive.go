package readapi

import (
	"context"
	"math"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/server-go/internal/overview"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

var archiveTables = []string{
	"accounts", "balance_snapshots", "securities", "holding_snapshots", "benchmark_observations",
	"categories", "transactions", "transaction_splits", "investment_transactions",
}

// Export is GET /api/export: every table of the archive, without the provider's own ids.
func (a API) Export(ctx context.Context) (any, error) {
	var tables pgjson.Row
	for _, t := range archiveTables {
		rows, err := pgjson.Query(ctx, a.DB, "SELECT * FROM "+t)
		if err != nil {
			return nil, err
		}
		for i := range rows {
			rows[i].Delete("connection_id")
			rows[i].Delete("provider_id")
		}
		tables.Set(t, rows)
	}
	return obj("version", 1, "exportedAt", time.Now().UTC().Format("2006-01-02T15:04:05.000Z"),
		"environment", a.Cfg.PlaidEnv, "tables", tables), nil
}

var formula = regexp.MustCompile(`^[=+@-]`)

func finiteNumber(s string) bool {
	f, ok := jsNumber(s)
	return ok && !math.IsInf(f, 0) && !math.IsNaN(f)
}

func csvCell(v any) string {
	s := ""
	switch x := v.(type) {
	case nil:
	case string:
		s = x
	case bool:
		s = strconv.FormatBool(x)
	case int64:
		s = strconv.FormatInt(x, 10)
	default:
		b, _ := pgjson.Marshal(x)
		s = strings.Trim(string(b), `"`)
	}
	if formula.MatchString(s) && !finiteNumber(s) {
		s = "'" + s
	}
	return `"` + strings.ReplaceAll(s, `"`, `""`) + `"`
}

// AccountsCSV is GET /api/export.csv: one line per account, formulas defused for spreadsheets.
func (a API) AccountsCSV(ctx context.Context) (string, error) {
	rows, err := pgjson.Query(ctx, a.DB, overview.AccountsSQL)
	if err != nil {
		return "", err
	}
	lines := []string{"name,institution,kind,currency,balance,source"}
	for _, r := range rows {
		var cells []string
		for _, k := range []string{"name", "institution", "kind", "currency", "balance", "source"} {
			cells = append(cells, csvCell(r.Get(k)))
		}
		lines = append(lines, strings.Join(cells, ","))
	}
	return strings.Join(lines, "\n"), nil
}
