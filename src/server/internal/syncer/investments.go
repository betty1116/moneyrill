package syncer

import (
	"context"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/jstext"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/plaid"
	"github.com/betty1116/moneyrill/src/server/internal/rules"
)

const (
	firstDays = 730 // Plaid's longest history
	laterDays = 30
	pageSize  = 500
)

func day(offsetDays int) string {
	return time.Now().UTC().Add(-time.Duration(offsetDays) * 24 * time.Hour).Format("2006-01-02")
}

type investmentRow struct {
	ID, AccountID, ProviderID string
	SecurityID                *string
	Date, Name, Type          string
	Subtype                   *string
	Amount, Quantity          string
	Price, Fees               *string
	Currency                  string
	CancelTransactionID       *string
	Provenance                string
}

type securityRow struct {
	ID         string
	Symbol     *string
	Name       string
	AssetClass string
}

type investmentChanges struct {
	upserts    []investmentRow
	securities []securityRow
	removeIDs  []string
	skipped    int
}

func optNum(f *float64) *string {
	if f == nil {
		return nil
	}
	s := num(*f)
	return &s
}

// planInvestmentChanges turns Plaid's investment transactions into database rows. Saved rows inside a complete window
// that Plaid no longer returns are removed; nothing is removed from a window that was not fully read.
func planInvestmentChanges(connectionID string, pages []plaid.InvestmentPage, accounts map[string]string, provenance string,
	from, to string, complete bool, saved []savedRow) investmentChanges {
	prefix := connectionID + ":"
	upserts := map[string]*investmentRow{}
	var order []string
	securities := map[string]securityRow{}
	var secOrder []string
	skipped := 0
	for _, page := range pages {
		for _, s := range page.Securities {
			id := prefix + s.SecurityID
			if _, seen := securities[id]; !seen {
				secOrder = append(secOrder, id)
			}
			securities[id] = securityRow{id, nonEmpty(s.TickerSymbol), orElse(s.Name, "Unnamed security"), AssetClassOf(s)}
		}
		for _, t := range page.Transactions {
			account, ok := accounts[t.AccountID]
			if !ok {
				skipped++
				continue
			}
			id := prefix + t.ID
			name := ""
			if t.Name != nil {
				name = jstext.Trim(*t.Name)
			}
			if name == "" {
				name = "Unnamed activity"
			}
			var security *string
			if t.SecurityID != nil && *t.SecurityID != "" {
				v := prefix + *t.SecurityID
				security = &v
			}
			currency := "USD"
			if t.ISOCurrencyCode != nil && *t.ISOCurrencyCode != "" {
				currency = *t.ISOCurrencyCode
			} else if t.UnofficialCurrencyCode != nil && *t.UnofficialCurrencyCode != "" {
				currency = *t.UnofficialCurrencyCode
			}
			quantity := "0"
			if t.Quantity != nil {
				quantity = num(*t.Quantity)
			}
			if _, seen := upserts[id]; !seen {
				order = append(order, id)
			}
			upserts[id] = &investmentRow{ID: id, AccountID: account, ProviderID: t.ID, SecurityID: security, Date: t.Date, Name: name,
				Type: t.Type, Subtype: nonEmpty(t.Subtype), Amount: num(t.Amount), Quantity: quantity, Price: optNum(t.Price), Fees: optNum(t.Fees),
				Currency: currency, CancelTransactionID: nonEmpty(t.CancelTransactionID), Provenance: provenance}
		}
	}
	var out investmentChanges
	used := map[string]bool{}
	for _, id := range order {
		r := *upserts[id]
		out.upserts = append(out.upserts, r)
		if r.SecurityID != nil {
			used[*r.SecurityID] = true
		}
	}
	if complete {
		for _, r := range saved {
			if _, kept := upserts[r.ID]; r.Date >= from && r.Date <= to && !kept {
				out.removeIDs = append(out.removeIDs, r.ID)
			}
		}
	}
	// Only securities a row points at are worth saving.
	for _, id := range secOrder {
		if used[id] {
			out.securities = append(out.securities, securities[id])
		}
	}
	out.skipped = skipped
	return out
}

// syncInvestmentTransactions pulls brokerage activity for one Item. Plaid has no cursor for it, so this reads a window
// of dates: two years the first time, the last 30 days afterwards. Returns an error code, or "".
func (s *Service) syncInvestmentTransactions(ctx context.Context, c connection, token string) string {
	if !c.has("investments") {
		return ""
	}
	rows, err := s.DB.Query(ctx, `SELECT id, provider_id FROM accounts WHERE connection_id=$1 AND kind='investment'`, c.ID)
	if err != nil {
		return "INVESTMENTS_SYNC_FAILED"
	}
	accounts := map[string]string{}
	var localIDs []string
	for rows.Next() {
		var id, provider string
		if rows.Scan(&id, &provider) == nil {
			accounts[provider] = id
			localIDs = append(localIDs, id)
		}
	}
	rows.Close()
	if len(accounts) == 0 {
		return ""
	}
	fail := func(err error) string {
		code := errorCode(err)
		if quietErrors[code] {
			applog.Info("sync.investment_transactions_skipped", applog.Fields{"connection": c.ID, "code": code})
			return ""
		}
		applog.Warn("sync.investment_transactions_failed", applog.Fields{"connection": c.ID, "code": code})
		return "INVESTMENTS_" + code
	}
	first := true
	_ = s.DB.QueryRow(ctx, `SELECT investments_backfilled_at IS NULL FROM connections WHERE id=$1`, c.ID).Scan(&first)
	days := laterDays
	if first {
		days = firstDays
	}
	from, to := day(days), day(0)
	var pages []plaid.InvestmentPage
	for offset := 0; ; {
		r, err := s.Plaid.InvestmentTransactions(ctx, token, from, to, pageSize, offset)
		if err != nil {
			return fail(err)
		}
		pages = append(pages, r)
		offset += len(r.Transactions)
		if len(r.Transactions) == 0 || offset >= r.Total {
			break
		}
	}
	rs, err := s.DB.Query(ctx, `SELECT id, CAST(date AS text) FROM investment_transactions WHERE removed_at IS NULL AND `+db.In(s.DB, "account_id", "$1"), localIDs)
	if err != nil {
		return fail(err)
	}
	var saved []savedRow
	for rs.Next() {
		var r savedRow
		if rs.Scan(&r.ID, &r.Date) == nil {
			saved = append(saved, r)
		}
	}
	rs.Close()
	ch := planInvestmentChanges(c.ID, pages, accounts, s.provenance(), from, to, true, saved)
	if err := s.applyInvestmentChanges(ctx, c.ID, ch, first); err != nil {
		return fail(err)
	}
	applog.Info("sync.investment_transactions", applog.Fields{"connection": c.ID, "added": len(ch.upserts), "removed": len(ch.removeIDs), "skipped": ch.skipped})
	return ""
}

// applyInvestmentChanges saves one sync's brokerage activity together. Provider columns only: your category and notes
// are never touched.
func (s *Service) applyInvestmentChanges(ctx context.Context, connectionID string, ch investmentChanges, markBackfilled bool) error {
	return s.Tx(ctx, func(tx *db.Tx) error {
		for _, sec := range ch.securities {
			if _, err := tx.Exec(ctx, `INSERT INTO securities(id,symbol,name,asset_class) VALUES($1,$2,$3,$4)
         ON CONFLICT(id) DO UPDATE SET name=excluded.name,symbol=excluded.symbol`, sec.ID, sec.Symbol, sec.Name, sec.AssetClass); err != nil {
				return err
			}
		}
		for _, t := range ch.upserts {
			if _, err := tx.Exec(ctx, `INSERT INTO investment_transactions(id,account_id,provider_id,security_id,date,name,type,subtype,amount,quantity,price,fees,currency,cancel_transaction_id,provenance)
         VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)
         ON CONFLICT(id) DO UPDATE SET account_id=excluded.account_id,security_id=excluded.security_id,date=excluded.date,name=excluded.name,type=excluded.type,subtype=excluded.subtype,amount=excluded.amount,quantity=excluded.quantity,price=excluded.price,fees=excluded.fees,currency=excluded.currency,cancel_transaction_id=excluded.cancel_transaction_id,provenance=excluded.provenance,removed_at=NULL,updated_at=now()`,
				t.ID, t.AccountID, t.ProviderID, t.SecurityID, t.Date, t.Name, t.Type, t.Subtype, stored(&t.Amount, money.Amount),
				stored(&t.Quantity, money.Quantity), stored(t.Price, money.Amount), stored(t.Fees, money.Amount), t.Currency, t.CancelTransactionID, t.Provenance); err != nil {
				return err
			}
		}
		if len(ch.removeIDs) > 0 {
			if _, err := tx.Exec(ctx, `UPDATE investment_transactions SET removed_at=now(),updated_at=now() WHERE removed_at IS NULL AND `+db.In(tx, "id", "$1"), ch.removeIDs); err != nil {
				return err
			}
		}
		if markBackfilled {
			if _, err := tx.Exec(ctx, `UPDATE connections SET investments_backfilled_at=now() WHERE id=$1`, connectionID); err != nil {
				return err
			}
		}
		ids := make([]string, 0, len(ch.upserts))
		for _, t := range ch.upserts {
			ids = append(ids, t.ID)
		}
		rules.ApplyToSynced(ctx, tx, ids, "investment")
		return nil
	})
}
