package writeapi

import (
	"context"
	"encoding/json"
	"errors"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/jstext"
	"github.com/betty1116/moneyrill/server-go/internal/monarch"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

const monarchGroup = "Imported from Monarch"

type queryer interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
}

func intOf(v any) int64 {
	switch x := v.(type) {
	case int64:
		return x
	case string:
		n, _ := strconv.ParseInt(x, 10, 64)
		return n
	}
	return 0
}

func strOf(v any) string { s, _ := v.(string); return s }

func loadMonarch(ctx context.Context, db queryer, rows []monarch.Row, today string) (monarch.Input, error) {
	in := monarch.Input{Rows: rows, Today: today, ImportedIDs: map[string]bool{}, Categories: map[string]int64{}}
	accts, err := pgjson.Query(ctx, db, `SELECT id,name,institution,mask FROM accounts WHERE kind IN ('cash','credit') AND mask IS NOT NULL`)
	if err != nil {
		return in, err
	}
	ids := []string{}
	for _, a := range accts {
		in.Accounts = append(in.Accounts, monarch.LocalAccount{ID: strOf(a.Get("id")), Name: strOf(a.Get("name")), Institution: strOf(a.Get("institution")), Mask: strOf(a.Get("mask"))})
		ids = append(ids, strOf(a.Get("id")))
	}
	plaid, err := pgjson.Query(ctx, db, `SELECT id,account_id,date::text,amount::text,category_id,notes FROM transactions
       WHERE source='plaid' AND removed_at IS NULL AND pending=false AND account_id = ANY($1::text[])`, ids)
	if err != nil {
		return in, err
	}
	for _, r := range plaid {
		p := monarch.PlaidRow{ID: strOf(r.Get("id")), AccountID: strOf(r.Get("account_id")), Date: strOf(r.Get("date")), Amount: strOf(r.Get("amount")), Notes: strOf(r.Get("notes"))}
		if r.Get("category_id") != nil {
			n := intOf(r.Get("category_id"))
			p.CategoryID = &n
		}
		in.Plaid = append(in.Plaid, p)
	}
	imported, err := pgjson.Query(ctx, db, `SELECT external_id FROM transactions WHERE source='monarch'`)
	if err != nil {
		return in, err
	}
	for _, r := range imported {
		in.ImportedIDs[strOf(r.Get("external_id"))] = true
	}
	cats, err := pgjson.Query(ctx, db, `SELECT id,lower(name) AS name,key FROM categories`)
	if err != nil {
		return in, err
	}
	for _, c := range cats {
		id := intOf(c.Get("id"))
		in.Categories[strOf(c.Get("name"))] = id
		if c.Get("key") == "uncategorized" && in.Uncategoriz == nil {
			in.Uncategoriz = &id
		}
	}
	return in, nil
}

// summarize is what the screen shows: counts only, never the rows themselves.
func summarize(plan monarch.Plan, invalid []int) pgjson.Row {
	accounts := pgjson.Rows{}
	nullable := func(p *string) any {
		if p == nil {
			return nil
		}
		return *p
	}
	for _, a := range plan.Accounts {
		accounts = append(accounts, obj2("label", a.Label, "rows", int64(a.Rows), "matched", nullable(a.Matched), "skipped", nullable(a.Skipped),
			"toImport", int64(a.ToImport), "toMerge", int64(a.ToMerge), "keptYours", int64(a.KeptYours), "leftOut", int64(a.LeftOut),
			"alreadyImported", int64(a.AlreadyImported)))
	}
	cats := pgjson.Rows{}
	for _, c := range plan.NewCategories {
		cats = append(cats, obj2("name", c.Name, "rows", int64(c.Rows), "income", c.Income))
	}
	lines := []any{}
	for i, l := range invalid {
		if i < 20 {
			lines = append(lines, int64(l))
		}
	}
	t := plan.Totals
	return obj2("accounts", accounts, "newCategories", cats, "futureRows", int64(plan.FutureRows),
		"totals", obj2("rows", int64(t.Rows), "notBankOrCard", int64(t.NotBankOrCard), "toImport", int64(t.ToImport), "toMerge", int64(t.ToMerge),
			"keptYours", int64(t.KeptYours), "leftOut", int64(t.LeftOut), "alreadyImported", int64(t.AlreadyImported)),
		"unreadableRows", int64(len(invalid)), "unreadableLines", lines)
}

func applyMonarch(ctx context.Context, tx pgx.Tx, plan monarch.Plan) (pgjson.Row, error) {
	var none pgjson.Row
	made := map[string]int64{}
	for _, c := range plan.NewCategories {
		typ := "expense"
		if c.Income {
			typ = "income"
		}
		var group int64
		if err := tx.QueryRow(ctx, `INSERT INTO category_groups(type,name,sort_order)
         VALUES($1,$2,(SELECT coalesce(max(sort_order),0)+10 FROM category_groups WHERE type=$1))
         ON CONFLICT (type, lower(name)) DO UPDATE SET name=category_groups.name RETURNING id`, typ, monarchGroup).Scan(&group); err != nil {
			return none, err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO categories(name,group_name,group_id,emoji,sort_order)
       VALUES($1,$2,$3,'',(SELECT coalesce(max(sort_order),0)+1 FROM categories WHERE group_id=$3))
       ON CONFLICT DO NOTHING`, c.Name, monarchGroup, group); err != nil {
			return none, err
		}
		var id int64
		if err := tx.QueryRow(ctx, `SELECT id FROM categories WHERE lower(name)=lower($1)`, c.Name).Scan(&id); err != nil {
			return none, err
		}
		made[lowerJS(c.Name)] = id
	}
	category := func(id *int64, fresh *string) any {
		if id != nil {
			return *id
		}
		if fresh != nil {
			if m, ok := made[lowerJS(*fresh)]; ok {
				return m
			}
		}
		return nil
	}
	imported := int64(0)
	for i := 0; i < len(plan.Insert); i += 1000 {
		end := min(i+1000, len(plan.Insert))
		batch := []map[string]any{}
		for _, t := range plan.Insert[i:end] {
			var merchant any
			if t.MerchantName != nil {
				merchant = *t.MerchantName
			}
			batch = append(batch, map[string]any{"id": "monarch:" + t.ExternalID, "account_id": t.AccountID, "external_id": t.ExternalID,
				"date": t.Date, "amount": t.Amount, "name": t.Name, "merchant_name": merchant, "notes": t.Notes, "category_id": category(t.CategoryID, t.NewCategory)})
		}
		j, _ := json.Marshal(batch)
		tag, err := tx.Exec(ctx, `INSERT INTO transactions(id,account_id,source,external_id,date,amount,currency,name,merchant_name,pending,provenance,category_id,notes)
       SELECT id,account_id,'monarch',external_id,date,amount,'USD',name,merchant_name,false,'monarch_import',category_id,notes
       FROM jsonb_to_recordset($1::jsonb) AS x(id text,account_id text,external_id text,date date,amount numeric,name text,merchant_name text,notes text,category_id bigint)
       ON CONFLICT (source, external_id) WHERE external_id IS NOT NULL DO NOTHING`, string(j))
		if err != nil {
			return none, err
		}
		imported += tag.RowsAffected()
	}
	merged := int64(0)
	if len(plan.Merge) > 0 {
		var ids, notes []string
		var cats []*int64
		for _, m := range plan.Merge {
			ids = append(ids, m.ID)
			notes = append(notes, m.Notes)
			if c, ok := category(m.CategoryID, m.NewCategory).(int64); ok {
				cats = append(cats, &c)
			} else {
				cats = append(cats, nil)
			}
		}
		tag, err := tx.Exec(ctx, `UPDATE transactions t SET category_id=coalesce(t.category_id,x.cat),
         notes=CASE WHEN t.notes='' THEN x.notes ELSE t.notes END, updated_at=now()
       FROM unnest($1::text[],$2::bigint[],$3::text[]) AS x(id,cat,notes)
       WHERE t.id=x.id AND ((t.category_id IS NULL AND x.cat IS NOT NULL) OR (t.notes='' AND x.notes<>''))`, ids, cats, notes)
		if err != nil {
			return none, err
		}
		merged = tag.RowsAffected()
	}
	return obj2("imported", imported, "merged", merged, "categoriesCreated", int64(len(made))), nil
}

// lowerJS is toLowerCase for the keys of the categories made in this import.
func lowerJS(s string) string { return strings.ToLower(s) }

// ImportMonarch is POST /api/transactions/import-monarch: a dry run (commit false) reads and plans; commit applies
// the same plan in one database transaction.
func (a API) ImportMonarch(ctx context.Context, body any) (any, error) {
	const msg = "Send the CSV text and whether to import it"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "csv", "commit") {
		return nil, bad(msg)
	}
	csv, ok1 := o["csv"].(string)
	commit, ok2 := o["commit"].(bool)
	if !ok1 || !ok2 || csv == "" || jstext.Len(csv) > 11_000_000 {
		return nil, bad(msg)
	}
	rows, invalid, err := monarch.ParseMonarchCSV(csv)
	if err != nil {
		return nil, bad(err.Error())
	}
	today := time.Now().UTC().Format("2006-01-02")
	if !commit {
		in, err := loadMonarch(ctx, a.DB, rows, today)
		if err != nil {
			return nil, err
		}
		out := obj2("committed", false)
		s := summarize(monarch.MakePlan(in), invalid)
		for _, k := range s.Keys() {
			out.Set(k, s.Get(k))
		}
		return out, nil
	}
	var out pgjson.Row
	err = a.Tx(ctx, func(tx pgx.Tx) error {
		// Never overlap a sync: both would be changing transactions.
		var free bool
		if err := tx.QueryRow(ctx, `SELECT pg_try_advisory_xact_lock(931877) AS ok`).Scan(&free); err != nil {
			return err
		}
		if !free {
			return errors.New("A sync is running. Try the import again in a minute.")
		}
		in, err := loadMonarch(ctx, tx, rows, today)
		if err != nil {
			return err
		}
		plan := monarch.MakePlan(in)
		applied, err := applyMonarch(ctx, tx, plan)
		if err != nil {
			return err
		}
		out = obj2("committed", true, "applied", applied)
		s := summarize(plan, invalid)
		for _, k := range s.Keys() {
			out.Set(k, s.Get(k))
		}
		applog.Info("monarch.import", applog.Fields{"rows": len(rows), "imported": applied.Get("imported"), "merged": applied.Get("merged")})
		return nil
	})
	if err != nil {
		if err.Error() == "A sync is running. Try the import again in a minute." {
			return nil, bad(err.Error())
		}
		return nil, err
	}
	return out, nil
}
