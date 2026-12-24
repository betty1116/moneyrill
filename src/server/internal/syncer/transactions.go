package syncer

import (
	"context"
	"math/big"
	"regexp"
	"sort"
	"strconv"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/jstext"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/plaid"
	"github.com/betty1116/moneyrill/src/server/internal/rules"
)

// Plaid's detailed personal_finance_category first, then its primary; values are categories.key.
var detailedCategory = map[string]string{
	"INCOME_WAGES": "paychecks", "INCOME_INTEREST_EARNED": "interest", "FOOD_AND_DRINK_GROCERIES": "groceries",
	"LOAN_PAYMENTS_CREDIT_CARD_PAYMENT": "credit_card_payment", "RENT_AND_UTILITIES_RENT": "rent",
	"GENERAL_SERVICES_INSURANCE": "insurance", "GENERAL_SERVICES_AUTOMOTIVE": "auto_maintenance",
	"FOOD_AND_DRINK_COFFEE": "coffee_shops", "RENT_AND_UTILITIES_TELEPHONE": "phone",
	"LOAN_PAYMENTS_MORTGAGE_PAYMENT": "mortgage", "LOAN_PAYMENTS_CAR_PAYMENT": "auto_payment",
	"GOVERNMENT_AND_NON_PROFIT_DONATIONS": "charity", "TRANSPORTATION_GAS": "gas_ev",
	"TRANSPORTATION_PARKING": "parking_tolls", "TRANSPORTATION_TOLLS": "parking_tolls",
	"TRANSPORTATION_PUBLIC_TRANSIT": "public_transit", "TRANSPORTATION_TAXIS_AND_RIDE_SHARES": "taxi",
}
var primaryCategory = map[string]string{
	"INCOME": "other_income", "TRANSFER_IN": "transfer", "TRANSFER_OUT": "transfer", "LOAN_PAYMENTS": "credit_card_payment",
	"FOOD_AND_DRINK": "restaurants", "GENERAL_MERCHANDISE": "shopping", "HOME_IMPROVEMENT": "home_improvement",
	"RENT_AND_UTILITIES": "utilities", "TRANSPORTATION": "transportation", "TRAVEL": "travel", "ENTERTAINMENT": "entertainment",
	"PERSONAL_CARE": "personal_care", "MEDICAL": "medical", "GOVERNMENT_AND_NON_PROFIT": "government",
	"GENERAL_SERVICES": "services", "BANK_FEES": "fees",
}

// Card payments are often labelled as income or a transfer by the provider.
var cardPayment = regexp.MustCompile(`(?i)\b(automatic payment|autopay|payment - thank|payment thank)`)

func mapProviderCategory(primary, detailed *string, name string) string {
	if cardPayment.MatchString(name) {
		return "credit_card_payment"
	}
	if detailed != nil && *detailed != "" {
		if k, ok := detailedCategory[*detailed]; ok {
			return k
		}
	}
	if primary != nil && *primary != "" {
		if k, ok := primaryCategory[*primary]; ok {
			return k
		}
	}
	return "uncategorized"
}

// Plaid error codes that mean "this Item has no transactions to give us (yet)": not a failure.
var quietErrors = map[string]bool{"PRODUCTS_NOT_SUPPORTED": true, "ADDITIONAL_CONSENT_REQUIRED": true, "PRODUCT_NOT_READY": true, "NO_ACCOUNTS": true}

// num is String(number): the shortest text that reads back as the same value.
func num(f float64) string { return strconv.FormatFloat(f, 'f', -1, 64) }

// stored is a number of num as the database keeps it (money.Amount, money.Quantity); nil stays null.
func stored(s *string, format func(money.Dec) string) any {
	if s == nil {
		return nil
	}
	d, err := money.Parse(*s)
	if err != nil {
		return *s // refused by the database
	}
	return format(d)
}

// storedFloat is stored for a number just read from a provider's JSON.
func storedFloat(f *float64, format func(money.Dec) string) any { return stored(optNum(f), format) }

// instant reads a provider's timestamp; one that is missing or not readable is unknown.
func instant(p *string) *time.Time {
	if p == nil {
		return nil
	}
	t, err := time.Parse(time.RFC3339, *p)
	if err != nil {
		return nil
	}
	return &t
}

type providerRow struct {
	ID, AccountID, ProviderID, Date    string
	AuthorizedDate                     *string
	Amount, Currency, Name             string
	MerchantName                       *string
	Pending                            bool
	PendingTransactionID               *string
	ProviderCategory, ProviderDetailed *string
	AutoCategoryKey, Provenance        string
}

type carry struct{ fromID, toID string }

type changes struct {
	upserts  []providerRow
	carry    []carry
	removeID []string
	skipped  int
}

func nonEmpty(p *string) *string {
	if p == nil || *p == "" {
		return nil
	}
	return p
}

// planTransactionChanges turns Plaid's pages into database changes. accounts maps Plaid account_id -> local id for
// the accounts we track; transactions for any other account are skipped, never an error.
func planTransactionChanges(connectionID string, pages []plaid.SyncPage, accounts map[string]string, provenance string) changes {
	upserts := map[string]*providerRow{}
	var upsertOrder []string
	carryTo := map[string]string{}
	var carryOrder []string
	removeSet := map[string]bool{}
	var removeOrder []string
	skipped := 0
	prefix := connectionID + ":"
	addRemove := func(id string) {
		if !removeSet[id] {
			removeSet[id] = true
			removeOrder = append(removeOrder, id)
		}
	}
	for _, page := range pages {
		for _, t := range append(append([]plaid.Transaction{}, page.Added...), page.Modified...) {
			account, ok := accounts[t.AccountID]
			if !ok {
				skipped++
				continue
			}
			id := prefix + t.TransactionID
			name := ""
			if t.Name != nil {
				name = jstext.Trim(*t.Name)
			}
			if name == "" && t.MerchantName != nil {
				name = jstext.Trim(*t.MerchantName)
			}
			if name == "" {
				name = "Unnamed transaction"
			}
			currency := "USD"
			if t.ISOCurrencyCode != nil && *t.ISOCurrencyCode != "" {
				currency = *t.ISOCurrencyCode
			} else if t.UnofficialCurrencyCode != nil && *t.UnofficialCurrencyCode != "" {
				currency = *t.UnofficialCurrencyCode
			}
			row := &providerRow{
				ID: id, AccountID: account, ProviderID: t.TransactionID, Date: t.Date, AuthorizedDate: nonEmpty(t.AuthorizedDate),
				Amount: num(t.Amount), Currency: currency, Name: name, MerchantName: nonEmpty(t.MerchantName), Pending: t.Pending,
				PendingTransactionID: nonEmpty(t.PendingTransactionID), Provenance: provenance,
			}
			var primary, detailed *string
			if c := t.PersonalFinanceCat; c != nil {
				primary, detailed = c.Primary, c.Detailed
				row.ProviderCategory, row.ProviderDetailed = nonEmpty(c.Primary), nonEmpty(c.Detailed)
			}
			row.AutoCategoryKey = mapProviderCategory(primary, detailed, name)
			if _, seen := upserts[id]; !seen {
				upsertOrder = append(upsertOrder, id)
			}
			upserts[id] = row
			if p := nonEmpty(t.PendingTransactionID); p != nil {
				if _, seen := carryTo[id]; !seen {
					carryOrder = append(carryOrder, id)
				}
				carryTo[id] = prefix + *p
				addRemove(prefix + *p)
			}
		}
		for _, r := range page.Removed {
			addRemove(prefix + r.TransactionID)
		}
	}
	// A row that is both updated and removed in one pass ends up removed, unless it was re-added.
	var out changes
	for _, id := range upsertOrder {
		out.upserts = append(out.upserts, *upserts[id])
	}
	for _, id := range carryOrder {
		out.carry = append(out.carry, carry{carryTo[id], id})
	}
	for _, id := range removeOrder {
		if _, re := upserts[id]; !re {
			out.removeID = append(out.removeID, id)
		}
	}
	out.skipped = skipped
	return out
}

type savedRow struct{ ID, AccountID, Date, Amount, Name string }

func ratOf(s string) *big.Rat {
	r, ok := new(big.Rat).SetString(s)
	if !ok {
		return new(big.Rat)
	}
	return r
}

// matchResentTransactions: an account removed and added back in Link can be sent again under new transaction ids. In
// that sync only, pair each new row with a saved row of the same account, date, amount and name, one to one, so the
// saved row's edits carry over and it is hidden instead of the purchase showing twice. Strict on purpose: pending
// rows, rows already saved, rows dated on or after the account's previous sync and any row without a one-to-one
// partner are left alone. cutoffs maps a local account id to the date of its previous sync.
func matchResentTransactions(upserts []providerRow, saved []savedRow, cutoffs map[string]string, alreadyCarried map[string]bool) ([]carry, []string) {
	savedIDs := map[string]bool{}
	for _, r := range saved {
		savedIDs[r.ID] = true
	}
	key := func(account, date, amount, name string) string {
		return account + "|" + date + "|" + ratOf(amount).FloatString(2) + "|" + name
	}
	free := map[string][]savedRow{}
	sortedSaved := append([]savedRow{}, saved...)
	sort.SliceStable(sortedSaved, func(i, j int) bool { return sortedSaved[i].ID < sortedSaved[j].ID })
	for _, r := range sortedSaved {
		k := key(r.AccountID, r.Date, r.Amount, r.Name)
		free[k] = append(free[k], r)
	}
	var carries []carry
	var remove []string
	sortedUp := append([]providerRow{}, upserts...)
	sort.SliceStable(sortedUp, func(i, j int) bool { return sortedUp[i].ID < sortedUp[j].ID })
	for _, u := range sortedUp {
		cutoff := cutoffs[u.AccountID]
		if cutoff == "" || u.Pending || savedIDs[u.ID] || alreadyCarried[u.ID] || u.Date >= cutoff {
			continue
		}
		k := key(u.AccountID, u.Date, u.Amount, u.Name)
		if len(free[k]) == 0 {
			continue
		}
		partner := free[k][0]
		free[k] = free[k][1:]
		carries = append(carries, carry{partner.ID, u.ID})
		remove = append(remove, partner.ID)
	}
	return carries, remove
}

// syncTransactions pulls new bank and card transactions for one Item, in its own database transaction: a failure here
// never rolls back balances. Returns an error code, or "".
func (s *Service) syncTransactions(ctx context.Context, c connection, token string, rematched map[string]string) string {
	rows, err := s.DB.Query(ctx, `SELECT id, provider_id FROM accounts WHERE connection_id=$1 AND kind IN ('cash','credit')`, c.ID)
	if err != nil {
		return "TRANSACTIONS_SYNC_FAILED"
	}
	accounts := map[string]string{}
	for rows.Next() {
		var id, provider string
		if rows.Scan(&id, &provider) == nil {
			accounts[provider] = id
		}
	}
	rows.Close()
	if len(accounts) == 0 {
		return ""
	}
	fail := func(err error) string {
		code := errorCode(err)
		if quietErrors[code] {
			applog.Info("sync.transactions_skipped", applog.Fields{"connection": c.ID, "code": code})
			return ""
		}
		applog.Warn("sync.transactions_failed", applog.Fields{"connection": c.ID, "code": code})
		return "TRANSACTIONS_" + code
	}
	var saved *string
	_ = s.DB.QueryRow(ctx, `SELECT transactions_cursor FROM connections WHERE id=$1`, c.ID).Scan(&saved)
	var pages []plaid.SyncPage
	cursor := ""
	if saved != nil {
		cursor = *saved
	}
	for attempt := 0; ; attempt++ {
		pages = nil
		cursor = ""
		if saved != nil {
			cursor = *saved
		}
		err := func() error {
			for {
				r, err := s.Plaid.TransactionsSync(ctx, token, cursor)
				if err != nil {
					return err
				}
				pages = append(pages, r)
				cursor = r.NextCursor
				if !r.HasMore {
					return nil
				}
			}
		}()
		if err == nil {
			break
		}
		// Data changed while paging: start again from the saved cursor.
		if plaid.CodeOf(err) == "TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION" && attempt < 2 {
			continue
		}
		return fail(err)
	}
	ch := planTransactionChanges(c.ID, pages, accounts, s.provenance())
	if len(rematched) > 0 {
		// Accounts re-matched in this sync may be sent again under new transaction ids.
		ids := []string{}
		for id := range rematched {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		rs, err := s.DB.Query(ctx, `SELECT id,account_id,CAST(date AS text),CAST(amount AS text),name FROM transactions
           WHERE source='plaid' AND removed_at IS NULL AND NOT pending AND `+db.In(s.DB, "account_id", "$1"), ids)
		if err != nil {
			return fail(err)
		}
		var savedRows []savedRow
		for rs.Next() {
			var r savedRow
			if rs.Scan(&r.ID, &r.AccountID, &r.Date, &r.Amount, &r.Name) == nil {
				savedRows = append(savedRows, r)
			}
		}
		rs.Close()
		already := map[string]bool{}
		for _, x := range ch.carry {
			already[x.toID] = true
		}
		carries, remove := matchResentTransactions(ch.upserts, savedRows, rematched, already)
		ch.carry = append(ch.carry, carries...)
		ch.removeID = append(ch.removeID, remove...)
		if len(carries) > 0 {
			applog.Info("sync.transactions_resent", applog.Fields{"connection": c.ID, "matched": len(carries)})
		}
	}
	if err := s.applyTransactionChanges(ctx, c.ID, ch, cursor); err != nil {
		return fail(err)
	}
	applog.Info("sync.transactions", applog.Fields{"connection": c.ID, "added": len(ch.upserts), "removed": len(ch.removeID), "skipped": ch.skipped})
	return ""
}

// applyTransactionChanges saves one sync's changes and the new cursor together, so the cursor never moves ahead of the data.
func (s *Service) applyTransactionChanges(ctx context.Context, connectionID string, ch changes, cursor string) error {
	return s.Tx(ctx, func(tx *db.Tx) error {
		for _, t := range ch.upserts {
			if _, err := tx.Exec(ctx, `INSERT INTO transactions(id,account_id,provider_id,source,date,authorized_date,amount,currency,name,merchant_name,pending,pending_transaction_id,provider_category,provider_category_detailed,auto_category_key,provenance)
         VALUES($1,$2,$3,'plaid',$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)
         ON CONFLICT(id) DO UPDATE SET date=excluded.date,authorized_date=excluded.authorized_date,amount=excluded.amount,currency=excluded.currency,name=excluded.name,merchant_name=excluded.merchant_name,pending=excluded.pending,pending_transaction_id=excluded.pending_transaction_id,provider_category=excluded.provider_category,provider_category_detailed=excluded.provider_category_detailed,auto_category_key=excluded.auto_category_key,provenance=excluded.provenance,removed_at=NULL,updated_at=now()`,
				t.ID, t.AccountID, t.ProviderID, t.Date, t.AuthorizedDate, stored(&t.Amount, money.Amount), t.Currency, t.Name, t.MerchantName, t.Pending,
				t.PendingTransactionID, t.ProviderCategory, t.ProviderDetailed, t.AutoCategoryKey, t.Provenance); err != nil {
				return err
			}
		}
		// A pending row became a posted one: keep what the user entered on the pending row.
		for _, x := range ch.carry {
			if _, err := tx.Exec(ctx, `UPDATE transactions AS n SET user_date=o.user_date,category_id=o.category_id,notes=o.notes
         FROM transactions o WHERE n.id=$2 AND o.id=$1
         AND n.user_date IS NULL AND n.category_id IS NULL AND n.notes=''`, x.fromID, x.toID); err != nil {
				return err
			}
		}
		// The parts move too, but only if the amount did not change when the transaction posted.
		for _, x := range ch.carry {
			if _, err := tx.Exec(ctx, `INSERT INTO transaction_splits(transaction_id,amount,category_id,notes,sort_order,date)
         SELECT n.id,s.amount,s.category_id,s.notes,s.sort_order,s.date
         FROM transaction_splits s JOIN transactions o ON o.id=s.transaction_id JOIN transactions n ON n.id=$2
         WHERE o.id=$1 AND n.amount=o.amount
         AND NOT EXISTS (SELECT 1 FROM transaction_splits x WHERE x.transaction_id=n.id)`, x.fromID, x.toID); err != nil {
				return err
			}
		}
		ids := make([]string, 0, len(ch.upserts))
		for _, t := range ch.upserts {
			ids = append(ids, t.ID)
		}
		rules.ApplyToSynced(ctx, tx, ids, "bank")
		if len(ch.removeID) > 0 {
			if _, err := tx.Exec(ctx, `UPDATE transactions SET removed_at=now(),updated_at=now() WHERE removed_at IS NULL AND `+db.In(tx, "id", "$1"), ch.removeID); err != nil {
				return err
			}
		}
		var cur any
		if cursor != "" {
			cur = cursor
		}
		_, err := tx.Exec(ctx, `UPDATE connections SET transactions_cursor=$1 WHERE id=$2`, cur, connectionID)
		return err
	})
}
