package writeapi

import (
	"context"
	"encoding/json"
	"errors"
	"strconv"
	"strings"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/readapi"
)

func isTestMarker(v any) bool { return v == "simulated" || v == "plaid_sandbox" }

// validateArchiveEnvironment: production only takes production archives, with no test data in them.
func (a API) validateArchiveEnvironment(arch obj) error {
	if !a.Cfg.Production {
		return nil
	}
	if arch["environment"] != "production" {
		return bad("Production only accepts production archives")
	}
	tables, _ := arch["tables"].(map[string]any)
	for _, t := range tables {
		rows, ok := t.([]any)
		if !ok {
			return bad("Invalid archive table")
		}
		for _, r := range rows {
			if row, ok := r.(map[string]any); ok && (isTestMarker(row["source"]) || isTestMarker(row["provenance"])) {
				return bad("Test data cannot be imported into production")
			}
		}
	}
	return nil
}

// sqlValue turns a JSON value into a query argument: objects and arrays travel as JSON text, like node-postgres does.
func sqlValue(v any) any {
	switch v.(type) {
	case map[string]any, []any:
		b, _ := json.Marshal(v)
		return string(b)
	}
	return v
}

func asRows(v any) ([]any, bool) {
	if v == nil || v == false || v == "" || v == float64(0) {
		return nil, true // `|| []`
	}
	if str, isStr := v.(string); isStr { // `for ... of "text"` walks its characters
		var chars []any
		for _, r := range str {
			chars = append(chars, string(r))
		}
		return chars, true
	}
	rows, ok := v.([]any)
	return rows, ok
}

func optionalAmount(v any) bool { return v == nil || finiteLike(v) }

// archiveDay reads the date of an archive: the export writes a day as its midnight, 2026-01-02T00:00:00.000Z.
func archiveDay(v any) (string, bool) {
	s, _ := v.(string)
	day, _, _ := strings.Cut(s, "T")
	return day, readapi.IsoDate(day)
}

func str(v any) (string, bool) { s, ok := v.(string); return s, ok }

// ImportArchive is POST /api/import: a Moneyrill version 1 archive; importing the same one again changes nothing.
func (a API) ImportArchive(ctx context.Context, body any) (any, error) {
	arch, ok := asObj(body)
	tables, ok2 := arch["tables"].(map[string]any)
	accountsRaw, ok3 := tables["accounts"].([]any)
	if !ok || !ok2 || !ok3 || arch["version"] != float64(1) {
		return nil, bad("Select a Moneyrill version 1 JSON archive")
	}
	if err := a.validateArchiveEnvironment(arch); err != nil {
		return nil, err
	}
	balances, okB := asRows(tables["balance_snapshots"])
	holdings, okH := asRows(tables["holding_snapshots"])
	securities, okS := asRows(tables["securities"])
	benchmarks, okM := asRows(tables["benchmark_observations"])
	if !okB || !okH || !okS || !okM {
		return nil, bad("Invalid archive table")
	}
	if len(accountsRaw) > 500 || len(balances) > 300000 || len(holdings) > 300000 {
		return nil, bad("Archive exceeds import limit")
	}
	accountMap, securityMap := map[string]string{}, map[string]string{}
	for _, x := range accountsRaw {
		if o, ok := asObj(x); ok {
			if id, ok := str(o["id"]); ok {
				accountMap[id] = "import:" + id
			}
		}
	}
	for _, x := range securities {
		if o, ok := asObj(x); ok {
			if id, ok := str(o["id"]); ok {
				securityMap[id] = "import:" + id
			}
		}
	}
	rec := func(x any, msg string) (obj, error) {
		o, ok := asObj(x)
		if !ok {
			return nil, bad(msg)
		}
		return o, nil
	}
	err := a.Tx(ctx, func(tx *db.Tx) error {
		for _, x := range accountsRaw {
			const msg = "Invalid account record"
			o, err := rec(x, msg)
			if err != nil {
				return err
			}
			id, ok1 := str(o["id"])
			name, ok2 := str(o["name"])
			_, ok3 := oneOf(o["kind"], "cash", "credit", "investment", "loan")
			if !ok1 || !ok2 || name == "" || !ok3 {
				return bad(msg)
			}
			if _, err := tx.Exec(ctx, `INSERT INTO accounts(id,name,institution,kind,currency,mask,included,source,last_synced) VALUES($1,$2,$3,$4,$5,$6,$7,'imported',now()) ON CONFLICT(id) DO NOTHING`,
				accountMap[id], name, sqlValue(o["institution"]), o["kind"], sqlValue(o["currency"]), sqlValue(o["mask"]), o["included"] != false); err != nil {
				return err
			}
		}
		for _, x := range securities {
			const msg = "Invalid security record"
			o, err := rec(x, msg)
			if err != nil {
				return err
			}
			id, ok1 := str(o["id"])
			_, ok2 := str(o["name"])
			_, ok3 := str(o["asset_class"])
			if sym := o["symbol"]; sym != nil {
				if _, ok := str(sym); !ok {
					ok1 = false
				}
			}
			if !ok1 || !ok2 || !ok3 {
				return bad(msg)
			}
			if _, err := tx.Exec(ctx, `INSERT INTO securities(id,symbol,name,asset_class) VALUES($1,$2,$3,$4) ON CONFLICT(id) DO NOTHING`,
				securityMap[id], o["symbol"], o["name"], o["asset_class"]); err != nil {
				return err
			}
		}
		for _, x := range balances {
			const msg = "Invalid balance record"
			o, err := rec(x, msg)
			if err != nil {
				return err
			}
			acct, ok1 := str(o["account_id"])
			date, ok2 := archiveDay(o["date"])
			if !ok1 || !ok2 || !optionalAmount(o["current_balance"]) || accountMap[acct] == "" {
				return bad(msg)
			}
			prov := "imported"
			if o["provenance"] == "simulated" {
				prov = "simulated"
			}
			balance, err := stored(o["current_balance"], money.Amount, msg)
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `INSERT INTO balance_snapshots(account_id,date,current_balance,provenance) VALUES($1,$2,$3,$4) ON CONFLICT(account_id,date) DO NOTHING`,
				accountMap[acct], date, balance, prov); err != nil {
				return err
			}
		}
		for _, x := range holdings {
			const msg = "Invalid holding record"
			o, err := rec(x, msg)
			if err != nil {
				return err
			}
			acct, ok1 := str(o["account_id"])
			sec, ok2 := str(o["security_id"])
			date, ok3 := archiveDay(o["date"])
			if !ok1 || !ok2 || !ok3 || !optionalAmount(o["quantity"]) || !optionalAmount(o["price"]) ||
				!optionalAmount(o["value"]) || !optionalAmount(o["cost_basis"]) {
				return bad(msg)
			}
			if accountMap[acct] == "" || securityMap[sec] == "" {
				return bad("Holding refers to an unknown account/security")
			}
			prov := "imported"
			if o["provenance"] == "simulated" {
				prov = "simulated"
			}
			qty, err1 := stored(o["quantity"], money.Quantity, msg)
			price, err2 := stored(o["price"], money.Amount, msg)
			value, err3 := stored(o["value"], money.Amount, msg)
			cost, err4 := stored(o["cost_basis"], money.Amount, msg)
			if err := errors.Join(err1, err2, err3, err4); err != nil {
				return bad(msg)
			}
			if _, err := tx.Exec(ctx, `INSERT INTO holding_snapshots(account_id,security_id,date,quantity,price,value,cost_basis,provenance) VALUES($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT DO NOTHING`,
				accountMap[acct], securityMap[sec], date, qty, price, value, cost, prov); err != nil {
				return err
			}
		}
		for _, x := range benchmarks {
			const msg = "Invalid benchmark record"
			o, err := rec(x, msg)
			if err != nil {
				return err
			}
			sym, ok1 := str(o["symbol"])
			date, ok2 := archiveDay(o["date"])
			_, ok3 := str(o["provenance"])
			if !ok1 || !ok2 || !ok3 || !finiteLike(o["level"]) {
				return bad(msg)
			}
			level, err := stored(o["level"], money.Level, msg)
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `INSERT INTO benchmark_observations(symbol,date,level,provenance) VALUES($1,$2,$3,$4) ON CONFLICT DO NOTHING`,
				sym, date, level, o["provenance"]); err != nil {
				return err
			}
		}
		return ledger.Recompute(ctx, tx)
	})
	if err != nil {
		return nil, err
	}
	return obj2("message", "Imported "+strconv.Itoa(len(accountsRaw))+" accounts. Re-importing the same archive does not duplicate records."), nil
}
