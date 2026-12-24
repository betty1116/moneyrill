package readapi

import (
	"context"
	"math"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/overview"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// archiveTables is every table of the archive with its columns (all but the provider's own ids) and its order.
var archiveTables = []struct{ name, columns, order string }{
	{"accounts", `id,name,institution,kind,currency,mask,included AS "included:bool",source,last_synced AS "last_synced:time",last_error,
	  provider_as_of AS "provider_as_of:time",holdings_as_of AS "holdings_as_of:date"`, "id"},
	{"balance_snapshots", `id AS "id:id",account_id,date AS "date:date",observed_at AS "observed_at:time",current_balance,provenance,holdings_adjustment`, "id"},
	{"securities", `id,symbol,name,asset_class`, "id"},
	{"holding_snapshots", `account_id,security_id,date AS "date:date",quantity,price,value,cost_basis,provenance`, "date,account_id,security_id"},
	{"benchmark_observations", `symbol,date AS "date:date",level,provenance`, "date,symbol"},
	{"categories", `id AS "id:id",name,group_name,emoji,key,sort_order AS "sort_order:int",created_at AS "created_at:time",group_id AS "group_id:id"`, "id"},
	{"transactions", `id,account_id,source,external_id,date AS "date:date",authorized_date AS "authorized_date:date",amount,currency,name,merchant_name,
	  pending AS "pending:bool",pending_transaction_id,provider_category,provider_category_detailed,auto_category_key,provenance,removed_at AS "removed_at:time",
	  user_date AS "user_date:date",category_id AS "category_id:id",notes,created_at AS "created_at:time",updated_at AS "updated_at:time",
	  rule_id AS "rule_id:id",rule_category_id AS "rule_category_id:id"`, "id"},
	{"transaction_splits", `id AS "id:id",transaction_id,amount,category_id AS "category_id:id",notes,sort_order AS "sort_order:int",
	  created_at AS "created_at:time",updated_at AS "updated_at:time",date AS "date:date"`, "id"},
	{"investment_transactions", `id,account_id,security_id,date AS "date:date",name,type,subtype,amount,quantity,price,fees,currency,cancel_transaction_id,
	  category_id AS "category_id:id",notes,provenance,removed_at AS "removed_at:time",created_at AS "created_at:time",updated_at AS "updated_at:time",
	  rule_id AS "rule_id:id",rule_category_id AS "rule_category_id:id"`, "id"},
}

// Export is GET /api/export: every table of the archive, without the provider's own ids.
func (a API) Export(ctx context.Context) (any, error) {
	var tables pgjson.Row
	for _, t := range archiveTables {
		rows, err := db.QueryJSON(ctx, a.DB, "SELECT "+t.columns+" FROM "+t.name+" ORDER BY "+t.order)
		if err != nil {
			return nil, err
		}
		tables.Set(t.name, rows)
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
	rows, err := db.QueryJSON(ctx, a.DB, overview.AccountsSQL)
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
