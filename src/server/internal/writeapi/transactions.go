package writeapi

import (
	"context"
	"errors"
	"math/big"
	"strconv"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/apierr"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
	"github.com/betty1116/moneyrill/src/server/internal/readapi"
)

const (
	manualOnly       = "Only a transaction you added yourself can have its name, amount or account changed"
	categoryAndNotes = "Only the category and notes of investment activity can be changed"
	maxSplits        = 20
)

func (a API) reader() readapi.API { return readapi.API{DB: a.DB, Cfg: a.Cfg} }

func isoDay(v any) (string, bool) {
	s, ok := v.(string)
	return s, ok && readapi.IsoDate(s)
}

// notTooFar: a date more than a year ahead is refused (tooFar() in schemas.ts).
func notTooFar(v string) bool {
	return v <= time.Now().UTC().Add(366*24*time.Hour).Format("2006-01-02")
}

func nullOrPosInt(v any) (any, bool) {
	if v == nil {
		return nil, true
	}
	n, ok := posInt(v)
	return n, ok
}

func nullOrDay(v any) (any, bool) {
	if v == nil {
		return nil, true
	}
	s, ok := isoDay(v)
	return s, ok && notTooFar(s)
}

func (a API) exists(ctx context.Context, sql string, args ...any) (bool, error) {
	var n int
	err := a.DB.QueryRow(ctx, `SELECT count(*) FROM (`+sql+` LIMIT 1) x`, args...).Scan(&n)
	return n > 0, err
}

func notFoundTx() error { return apierr.New(404, "Transaction not found") }

func (a API) oneTx(ctx context.Context, id string) (pgjson.Row, error) {
	row, err := a.reader().OneTransaction(ctx, id)
	if err != nil {
		return row, err
	}
	if row.Get("id") == nil {
		return row, notFoundTx()
	}
	return row, nil
}

func assertEditable(row pgjson.Row) error {
	if p, _ := row.Get("pending").(bool); p {
		return apierr.New(409, "A pending transaction cannot be edited until it posts")
	}
	return nil
}

func activityLocked() error { return apierr.New(409, categoryAndNotes) }

// UpdateTransaction is PATCH /api/transactions/:id.
func (a API) UpdateTransaction(ctx context.Context, id string, body any) (any, error) {
	if _, isAct, err := a.reader().OneActivity(ctx, id); err != nil {
		return nil, err
	} else if isAct {
		return a.updateActivity(ctx, id, body)
	}
	const msg = "Check the date, category, notes, name (up to 200 characters) and amount (positive, at most 2 decimals)"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "date", "category_id", "notes", "name", "amount", "direction", "account_id") || len(o) == 0 {
		return nil, bad(msg)
	}
	var (
		date, category                            any
		hasDate, hasCat                           bool
		notes, name, amount, direction, accountID *string
	)
	var err error
	if v, ok := o["date"]; ok {
		hasDate = true
		if date, ok = nullOrDay(v); !ok {
			return nil, bad(msg)
		}
	}
	if v, ok := o["category_id"]; ok {
		hasCat = true
		if category, ok = nullOrPosInt(v); !ok {
			return nil, bad(msg)
		}
	}
	if v, ok := o["notes"]; ok {
		s, isStr := v.(string)
		if !isStr || utf16Len(s) > 2000 {
			return nil, bad(msg)
		}
		notes = &s
	}
	if v, ok := o["name"]; ok {
		s, ok := trimmed(v, 200)
		if !ok {
			return nil, bad(msg)
		}
		name = &s
	}
	if v, ok := o["amount"]; ok {
		if !moneyAmount(v) {
			return nil, bad(msg)
		}
		s := strings.TrimSpace(jsString(v))
		amount = &s
	}
	if v, ok := o["direction"]; ok {
		s, ok := oneOf(v, "in", "out")
		if !ok {
			return nil, bad(msg)
		}
		direction = &s
	}
	if v, ok := o["account_id"]; ok {
		s, isStr := v.(string)
		if !isStr || s == "" || utf16Len(s) > 200 {
			return nil, bad(msg)
		}
		accountID = &s
	}
	current, err := a.oneTx(ctx, id)
	if err != nil {
		return nil, err
	}
	if err := assertEditable(current); err != nil {
		return nil, err
	}
	manual := current.Get("source") == "manual"
	if (name != nil || amount != nil || direction != nil || accountID != nil) && !manual {
		return nil, bad(manualOnly)
	}
	if n, ok := category.(int64); ok {
		if found, err := a.exists(ctx, `SELECT 1 FROM categories WHERE id=$1`, n); err != nil {
			return nil, err
		} else if !found {
			return nil, bad("Unknown category")
		}
	}
	if accountID != nil {
		if found, err := a.exists(ctx, `SELECT 1 FROM accounts WHERE id=$1`, *accountID); err != nil {
			return nil, err
		} else if !found {
			return nil, bad("Unknown account")
		}
	}
	var sets []string
	params := []any{id}
	set := func(col string, v any) {
		params = append(params, v)
		sets = append(sets, col+"=$"+strconv.Itoa(len(params)))
	}
	// A transaction you added has no bank date to fall back to: its date is simply its date.
	if hasDate {
		if manual {
			if date == nil {
				return nil, bad("A transaction you added needs a date")
			}
			set("date", date)
		} else {
			set("user_date", date)
		}
	}
	if hasCat {
		set("category_id", category)
	}
	if notes != nil {
		set("notes", *notes)
	}
	if name != nil {
		set("name", *name)
		set("merchant_name", *name)
	}
	if accountID != nil {
		set("account_id", *accountID)
	}
	if amount != nil || direction != nil {
		// Money in is negative, like the bank's own sign. Either part can change on its own.
		cur, err := money.Parse(current.Get("amount").(string))
		if err != nil {
			return nil, err
		}
		dir := "out"
		if direction != nil {
			dir = *direction
		} else if cur.IsNegative() {
			dir = "in"
		}
		size := cur.Abs()
		if amount != nil {
			if size, err = money.Parse(*amount); err != nil {
				return nil, bad(msg)
			}
		}
		if dir == "in" {
			size = size.Neg()
		}
		set("amount", money.Amount(size))
	}
	if _, err := a.DB.Exec(ctx, `UPDATE transactions SET `+strings.Join(sets, ",")+`,updated_at=now() WHERE id=$1`, params...); err != nil {
		return nil, err
	}
	return a.oneTx(ctx, id)
}

// CreateTransaction is POST /api/transactions: a transaction recorded by hand.
func (a API) CreateTransaction(ctx context.Context, body any) (any, error) {
	const msg = "Choose an account and a date, give it a name, and enter a positive amount with at most 2 decimals"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "account_id", "date", "amount", "direction", "name", "category_id", "notes") {
		return nil, bad(msg)
	}
	acct, isStr := o["account_id"].(string)
	date, okDate := isoDay(o["date"])
	dir, okDir := oneOf(o["direction"], "in", "out")
	name, okName := trimmed(o["name"], 200)
	if !isStr || acct == "" || utf16Len(acct) > 200 || !okDate || !notTooFar(date) || !moneyAmount(o["amount"]) || !okDir || !okName {
		return nil, bad(msg)
	}
	var category any
	if v, ok := o["category_id"]; ok {
		if category, ok = nullOrPosInt(v); !ok {
			return nil, bad(msg)
		}
	}
	notes := ""
	if v, ok := o["notes"]; ok {
		s, isStr := v.(string)
		if !isStr || utf16Len(s) > 2000 {
			return nil, bad(msg)
		}
		notes = s
	}
	var currency string
	if err := a.DB.QueryRow(ctx, `SELECT currency FROM accounts WHERE id=$1`, acct).Scan(&currency); errors.Is(err, db.ErrNoRows) {
		return nil, bad("Unknown account")
	} else if err != nil {
		return nil, err
	}
	if n, ok := category.(int64); ok {
		if found, err := a.exists(ctx, `SELECT 1 FROM categories WHERE id=$1`, n); err != nil {
			return nil, err
		} else if !found {
			return nil, bad("Unknown category")
		}
	}
	id := "manual:" + uuid4()
	if currency == "UNKNOWN" {
		currency = "USD"
	}
	amount, err := money.Parse(strings.TrimSpace(jsString(o["amount"])))
	if err != nil {
		return nil, bad(msg)
	}
	if dir == "in" {
		amount = amount.Neg()
	}
	if _, err := a.DB.Exec(ctx, `INSERT INTO transactions(id,account_id,source,date,amount,currency,name,merchant_name,pending,provenance,category_id,notes)
     VALUES($1,$2,'manual',$3,$4,$5,$6,$6,false,'manual',$7,$8)`,
		id, acct, date, money.Amount(amount), currency, name, category, notes); err != nil {
		return nil, err
	}
	return a.oneTx(ctx, id)
}

// DeleteTransaction is DELETE /api/transactions/:id: only what you added yourself.
func (a API) DeleteTransaction(ctx context.Context, id string) (any, error) {
	if _, isAct, err := a.reader().OneActivity(ctx, id); err != nil {
		return nil, err
	} else if isAct {
		return nil, activityLocked()
	}
	current, err := a.oneTx(ctx, id)
	if err != nil {
		return nil, err
	}
	if current.Get("source") != "manual" {
		return nil, bad("Only a transaction you added yourself can be deleted")
	}
	if _, err := a.DB.Exec(ctx, `DELETE FROM transactions WHERE id=$1`, id); err != nil {
		return nil, err
	}
	return obj2("ok", true), nil
}

// decimal parses like decimal.js: a string it cannot read is a DecimalError.
func decimal(v any) (*big.Rat, error) {
	s := jsString(v)
	r, ok := new(big.Rat).SetString(s)
	if !ok {
		return nil, bad("[DecimalError] Invalid argument: " + s)
	}
	return r, nil
}

func splitProblem(parent any, parts []any) (string, error) {
	if len(parts) < 2 {
		return "A split needs at least two parts", nil
	}
	if len(parts) > maxSplits {
		return "A split can have at most 20 parts", nil
	}
	p, err := decimal(parent)
	if err != nil {
		return "", err
	}
	if p.Sign() == 0 {
		return "A transaction with no amount cannot be split", nil
	}
	total := new(big.Rat)
	for _, part := range parts {
		amt, err := decimal(part)
		if err != nil {
			return "", err
		}
		if amt.Sign() == 0 {
			return "Every part needs an amount", nil
		}
		if (amt.Sign() < 0) != (p.Sign() < 0) {
			if p.Sign() < 0 {
				return "Every part must be money in, like the transaction", nil
			}
			return "Every part must be money out, like the transaction", nil
		}
		total.Add(total, amt)
	}
	if total.Cmp(p) != 0 {
		return "The parts add up to " + total.FloatString(2) + ", not " + p.FloatString(2), nil
	}
	return "", nil
}

// SetSplits is PUT /api/transactions/:id/splits: replace all the parts.
func (a API) SetSplits(ctx context.Context, id string, body any) (any, error) {
	if _, isAct, err := a.reader().OneActivity(ctx, id); err != nil {
		return nil, err
	} else if isAct {
		return nil, activityLocked()
	}
	const msg = "A split needs 2 to 20 parts, each with an amount"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "splits") {
		return nil, bad(msg)
	}
	list, ok := o["splits"].([]any)
	if !ok || len(list) < 2 || len(list) > maxSplits {
		return nil, bad(msg)
	}
	type part struct {
		amount   any
		category any
		notes    string
		date     any
	}
	var parts []part
	var amounts []any
	for _, e := range list {
		p, ok := asObj(e)
		if !ok || !onlyKeys(p, "amount", "category_id", "notes", "date") || !requiredAmount(p["amount"]) {
			return nil, bad(msg)
		}
		cat, present := p["category_id"]
		if !present {
			return nil, bad(msg)
		}
		category, ok := nullOrPosInt(cat)
		if !ok {
			return nil, bad(msg)
		}
		notes := ""
		if v, ok := p["notes"]; ok {
			s, isStr := v.(string)
			if !isStr || utf16Len(s) > 2000 {
				return nil, bad(msg)
			}
			notes = s
		}
		var date any
		if v, ok := p["date"]; ok {
			if date, ok = nullOrDay(v); !ok {
				return nil, bad(msg)
			}
		}
		amount, err := stored(p["amount"], money.Amount, msg)
		if err != nil {
			return nil, err
		}
		parts = append(parts, part{amount, category, notes, date})
		amounts = append(amounts, p["amount"])
	}
	parent, err := a.oneTx(ctx, id)
	if err != nil {
		return nil, err
	}
	if err := assertEditable(parent); err != nil {
		return nil, err
	}
	if problem, err := splitProblem(parent.Get("amount"), amounts); err != nil {
		return nil, err
	} else if problem != "" {
		return nil, bad(problem)
	}
	err = a.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM transaction_splits WHERE transaction_id=$1`, id); err != nil {
			return err
		}
		for i, p := range parts {
			if _, err := tx.Exec(ctx, `INSERT INTO transaction_splits(transaction_id,amount,category_id,notes,sort_order,date) VALUES($1,$2,$3,$4,$5,$6)`,
				id, p.amount, p.category, p.notes, i, p.date); err != nil {
				return err
			}
		}
		_, err := tx.Exec(ctx, `UPDATE transactions SET updated_at=now() WHERE id=$1`, id)
		return err
	})
	if db.IsForeignKey(err) {
		return nil, bad("Unknown category")
	}
	if err != nil {
		return nil, err
	}
	return a.oneTx(ctx, id)
}

// RemoveSplits is DELETE /api/transactions/:id/splits.
func (a API) RemoveSplits(ctx context.Context, id string) (any, error) {
	if _, isAct, err := a.reader().OneActivity(ctx, id); err != nil {
		return nil, err
	} else if isAct {
		return nil, activityLocked()
	}
	cur, err := a.oneTx(ctx, id)
	if err != nil {
		return nil, err
	}
	if err := assertEditable(cur); err != nil {
		return nil, err
	}
	if _, err := a.DB.Exec(ctx, `DELETE FROM transaction_splits WHERE transaction_id=$1`, id); err != nil {
		return nil, err
	}
	return a.oneTx(ctx, id)
}

// updateActivity: brokerage activity can only get a category and notes.
func (a API) updateActivity(ctx context.Context, id string, body any) (any, error) {
	if o, ok := body.(map[string]any); ok {
		for k := range o {
			if k != "category_id" && k != "notes" {
				return nil, apierr.New(409, categoryAndNotes)
			}
		}
	} else if arr, ok := body.([]any); ok && len(arr) > 0 {
		return nil, apierr.New(409, categoryAndNotes)
	}
	const msg = "Check the category and notes"
	o, ok := asObj(body)
	if !ok || len(o) == 0 {
		return nil, bad(msg)
	}
	var sets []string
	params := []any{id}
	set := func(col string, v any) {
		params = append(params, v)
		sets = append(sets, col+"=$"+strconv.Itoa(len(params)))
	}
	if v, ok := o["category_id"]; ok {
		category, ok := nullOrPosInt(v)
		if !ok {
			return nil, bad(msg)
		}
		if n, isNum := category.(int64); isNum {
			if found, err := a.exists(ctx, `SELECT 1 FROM categories WHERE id=$1`, n); err != nil {
				return nil, err
			} else if !found {
				return nil, bad("Unknown category")
			}
		}
		set("category_id", category)
	}
	if v, ok := o["notes"]; ok {
		s, isStr := v.(string)
		if !isStr || utf16Len(s) > 2000 {
			return nil, bad(msg)
		}
		set("notes", s)
	}
	if _, err := a.DB.Exec(ctx, `UPDATE investment_transactions SET `+strings.Join(sets, ",")+`,updated_at=now() WHERE id=$1`, params...); err != nil {
		return nil, err
	}
	row, _, err := a.reader().OneActivity(ctx, id)
	return row, err
}
