package writeapi

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"strings"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/money"
)

func uuid4() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:])
}

// CreateAccount is POST /api/accounts: an account you keep by hand.
func (a API) CreateAccount(ctx context.Context, body any) (any, error) {
	const msg = "Enter a name, account type and valid balance"
	o, ok := asObj(body)
	if !ok {
		return nil, bad(msg)
	}
	name, isStr := o["name"].(string)
	if !isStr || strings.TrimSpace(name) == "" {
		return nil, bad(msg)
	}
	institution := ""
	if v, present := o["institution"]; present && v != nil {
		s, ok := v.(string)
		if !ok {
			return nil, bad(msg)
		}
		institution = s
	}
	kind, ok := oneOf(o["kind"], "cash", "credit", "investment", "loan")
	if !ok || !requiredAmount(o["balance"]) {
		return nil, bad(msg)
	}
	if institution == "" {
		institution = "Manual account"
	}
	balance, err := stored(o["balance"], money.Amount, msg)
	if err != nil {
		return nil, err
	}
	id := uuid4()
	err = a.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO accounts(id,name,institution,kind,currency,source,last_synced) VALUES($1,$2,$3,$4,'USD','manual',now())`,
			id, strings.TrimSpace(name), institution, kind); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO balance_snapshots(account_id,date,current_balance,provenance) VALUES($1,CURRENT_DATE,$2,'manual')`,
			id, balance); err != nil {
			return err
		}
		return ledger.Recompute(ctx, tx)
	})
	if err != nil {
		return nil, err
	}
	return obj2("id", id), nil
}

// UpdateAccount is PATCH /api/accounts/:id: include or exclude an account, or set a manual account's balance.
func (a API) UpdateAccount(ctx context.Context, id string, body any) (any, error) {
	err := a.Tx(ctx, func(tx *db.Tx) error {
		var source string
		err := tx.QueryRow(ctx, `SELECT source FROM accounts WHERE id=$1`, id).Scan(&source)
		if errors.Is(err, db.ErrNoRows) {
			return bad("Account not found")
		}
		if err != nil {
			return err
		}
		if body == nil {
			return bad("Cannot read properties of undefined (reading 'included')")
		}
		o, isObj := asObj(body)
		if included, ok := o["included"].(bool); isObj && ok {
			if _, err := tx.Exec(ctx, `UPDATE accounts SET included=$1 WHERE id=$2`, included, id); err != nil {
				return err
			}
		}
		if bal, present := o["balance"]; isObj && present {
			if source != "manual" {
				return bad("Only manual balances may be edited")
			}
			if !requiredAmount(bal) {
				return bad("Balance must be a number")
			}
			balance, err := stored(bal, money.Amount, "Balance must be a number")
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `INSERT INTO balance_snapshots(account_id,date,current_balance,provenance) VALUES($1,CURRENT_DATE,$2,'manual') ON CONFLICT(account_id,date) DO UPDATE SET current_balance=excluded.current_balance,observed_at=now()`,
				id, balance); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `UPDATE accounts SET last_synced=now() WHERE id=$1`, id); err != nil {
				return err
			}
		}
		return ledger.Recompute(ctx, tx)
	})
	if err != nil {
		return nil, err
	}
	return obj2("ok", true), nil
}

// SetManualHoldings is PUT /api/accounts/:id/holdings: the whole list of holdings typed in for one account.
func (a API) SetManualHoldings(ctx context.Context, accountID string, body any) (any, error) {
	const msg = "Each holding needs a name, a type, a quantity above zero and a price"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "holdings") {
		return nil, bad(msg)
	}
	list, ok := o["holdings"].([]any)
	if !ok || len(list) > 100 {
		return nil, bad(msg)
	}
	type holding struct {
		symbol, name, class string
		qty, price          any
	}
	var hs []holding
	for _, e := range list {
		h, ok := asObj(e)
		if !ok || !onlyKeys(h, "symbol", "name", "asset_class", "quantity", "price") {
			return nil, bad(msg)
		}
		sym, ok1 := h["symbol"].(string)
		name, ok2 := trimmed(h["name"], 80)
		class, ok3 := oneOf(h["asset_class"], "Equities", "Bonds", "Cash", "Other")
		sym = strings.ToUpper(strings.TrimSpace(sym))
		if !ok1 || utf16Len(sym) > 12 || !ok2 || !ok3 || !holdingNumber(h["quantity"], false) || !holdingNumber(h["price"], true) {
			return nil, bad(msg)
		}
		qty, err1 := stored(h["quantity"], money.Amount, msg)
		price, err2 := stored(h["price"], money.Amount, msg)
		if err1 != nil || err2 != nil {
			return nil, bad(msg)
		}
		hs = append(hs, holding{sym, name, class, qty, price})
	}
	err := a.Tx(ctx, func(tx *db.Tx) error {
		var kind, source string
		var holdingsAsOf *string
		err := tx.QueryRow(ctx, `SELECT kind,source,CAST(holdings_as_of AS text) FROM accounts WHERE id=$1`+db.Pick(tx, " FOR UPDATE", ""), accountID).Scan(&kind, &source, &holdingsAsOf)
		if errors.Is(err, db.ErrNoRows) {
			return bad("Account not found")
		}
		if err != nil {
			return err
		}
		editable := kind == "investment" && source == "manual"
		if kind == "investment" && !editable {
			var n int
			if err := tx.QueryRow(ctx, `SELECT count(*) FROM (SELECT 1 FROM holding_snapshots WHERE account_id=$1
       AND date=COALESCE($2,(SELECT max(date) FROM holding_snapshots WHERE account_id=$1)) LIMIT 1) x`, accountID, holdingsAsOf).Scan(&n); err != nil {
				return err
			}
			editable = n == 0
		}
		if !editable {
			return bad("Holdings can only be entered for an account the provider gives none for")
		}
		if _, err := tx.Exec(ctx, `DELETE FROM manual_holdings WHERE account_id=$1`, accountID); err != nil {
			return err
		}
		for _, h := range hs {
			if _, err := tx.Exec(ctx, `INSERT INTO manual_holdings(account_id,symbol,name,asset_class,quantity,price) VALUES($1,$2,$3,$4,$5,$6)`,
				accountID, h.symbol, h.name, h.class, h.qty, h.price); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return obj2("ok", true, "count", int64(len(hs))), nil
}
