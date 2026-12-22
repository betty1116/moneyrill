// Package syncer talks to Plaid and Yahoo Finance and writes what they return: connections (link, exchange, disconnect),
// the sync of balances, holdings, bank and card transactions and brokerage activity, market data, and the schedule
// (server/services/{sync,connections,transactions,investment-transactions,prices,benchmarks}.ts, server/worker.ts).
package syncer

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/betty1116/moneyrill/server-go/internal/apierr"
	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/ledger"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
	"github.com/betty1116/moneyrill/server-go/internal/plaid"
	"github.com/betty1116/moneyrill/server-go/internal/tokencrypto"
)

// Service is everything a sync needs.
type Service struct {
	DB       *pgxpool.Pool
	Cfg      *config.Config
	Plaid    *plaid.Client
	HTTP     *http.Client // Yahoo Finance
	YahooURL string       // https://query1.finance.yahoo.com unless a test sets it
}

func New(db *pgxpool.Pool, cfg *config.Config) *Service {
	return &Service{DB: db, Cfg: cfg, Plaid: plaid.New(cfg.PlaidEnv, cfg.PlaidClientID, cfg.PlaidSecret),
		HTTP: &http.Client{Timeout: 20 * time.Second}, YahooURL: "https://query1.finance.yahoo.com"}
}

const syncLock = 931877

func (s *Service) provenance() string { return "plaid_" + s.Cfg.PlaidEnv }

func (s *Service) key() ([]byte, error) { return tokencrypto.Load(s.Cfg.TokenKey, s.Cfg.KeyFile) }

func (s *Service) encrypt(v string) (string, error) {
	k, err := s.key()
	if err != nil {
		return "", err
	}
	return tokencrypto.Encrypt(k, v)
}

func (s *Service) decrypt(v string) (string, error) {
	k, err := s.key()
	if err != nil {
		return "", err
	}
	return tokencrypto.Decrypt(k, v)
}

// tokenUnreadable is the code of a connection whose token was saved with a key this installation no longer has. No
// retry or reconnect can help: Plaid needs that token for both.
const tokenUnreadable = "TOKEN_UNREADABLE"

// assertTokenEnvironment: a sandbox server only takes sandbox tokens and a production one production tokens.
func (s *Service) assertTokenEnvironment(token, kind string) error {
	if !strings.HasPrefix(token, kind+"-"+s.Cfg.PlaidEnv+"-") {
		return apierr.Bad("A " + s.Cfg.PlaidEnv + " token is required")
	}
	return nil
}

// apiErr turns a Plaid failure into what the Node server answers: 400 with Plaid's error code (or the message).
func apiErr(err error) error {
	var pe *plaid.Error
	if errors.As(err, &pe) {
		return apierr.Bad(pe.Error())
	}
	return err
}

func errorCode(err error) string {
	if c := plaid.CodeOf(err); c != "" {
		return c
	}
	if errors.Is(err, tokencrypto.ErrWrongKey) {
		return tokenUnreadable
	}
	return "SYNC_FAILED"
}

type connection struct {
	ID          string
	Institution string
	Token       string
	Products    []string
}

func (c connection) has(product string) bool {
	for _, p := range c.Products {
		if p == product {
			return true
		}
	}
	return false
}

func (s *Service) activeConnections(ctx context.Context) ([]connection, error) {
	rows, err := s.DB.Query(ctx, `SELECT id,institution,token,products::text FROM connections WHERE environment=$1 AND disconnected_at IS NULL`, s.Cfg.PlaidEnv)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []connection
	for rows.Next() {
		var c connection
		var products string
		if err := rows.Scan(&c.ID, &c.Institution, &c.Token, &products); err != nil {
			return nil, err
		}
		_ = json.Unmarshal([]byte(products), &c.Products)
		out = append(out, c)
	}
	return out, rows.Err()
}

func kindOf(t string) string {
	switch t {
	case "investment", "credit", "loan":
		return t
	case "depository":
		return "cash"
	}
	return ""
}

// SyncResult is what POST /api/sync answers.
type SyncResult struct{ Status, Message string }

// Row is the JSON answer.
func (r SyncResult) Row() pgjson.Row {
	var o pgjson.Row
	o.Set("status", r.Status)
	o.Set("message", r.Message)
	return o
}

// Tx runs fn in a transaction.
func (s *Service) Tx(ctx context.Context, fn func(tx pgx.Tx) error) error {
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		_ = tx.Rollback(ctx)
		return err
	}
	return tx.Commit(ctx)
}

// SyncAll pulls every active connection, then the market data. Only one runs at a time (an advisory lock): a second
// call answers "busy". A connection that fails is recorded on it and the others still sync.
func (s *Service) SyncAll(ctx context.Context) (SyncResult, error) {
	lock, err := s.DB.Acquire(ctx)
	if err != nil {
		return SyncResult{}, err
	}
	defer lock.Release()
	var got bool
	if err := lock.QueryRow(ctx, `SELECT pg_try_advisory_lock($1) AS ok`, syncLock).Scan(&got); err != nil {
		return SyncResult{}, err
	}
	if !got {
		return SyncResult{"busy", "A sync is already running"}, nil
	}
	defer func() { _, _ = lock.Exec(context.WithoutCancel(ctx), `SELECT pg_advisory_unlock($1)`, syncLock) }()
	var run int64
	if err := s.DB.QueryRow(ctx, `INSERT INTO sync_runs(status) VALUES('running') RETURNING id`).Scan(&run); err != nil {
		return SyncResult{}, err
	}
	connections, err := s.activeConnections(ctx)
	if err != nil {
		return SyncResult{}, err
	}
	succeeded := 0
	var failures []string
	// Without Plaid keys there is no bank syncing at all: no call to Plaid, and the connections keep their state. A
	// copy of an installation (moved into the Mac app while the original still syncs) must never touch its banks.
	// (Node calls Plaid anyway and marks every connection with Plaid's refusal.)
	if !s.Cfg.HasKeys && len(connections) > 0 {
		applog.Warn("sync.no_plaid_keys", applog.Fields{"connections": len(connections)})
		failures = append(failures, "PLAID_KEYS_MISSING")
		connections = nil
	}
	for _, c := range connections {
		if err := s.syncConnection(ctx, c, &failures); err != nil {
			code := errorCode(err)
			failures = append(failures, code)
			applog.Warn("sync.connection_failed", applog.Fields{"connection": c.ID, "institution": c.Institution, "code": code})
			_, _ = s.DB.Exec(ctx, `UPDATE accounts SET last_error=$1 WHERE connection_id=$2`, code, c.ID)
			_, _ = s.DB.Exec(ctx, `UPDATE connections SET last_error=$1 WHERE id=$2`, code, c.ID)
			continue
		}
		succeeded++
	}
	if s.Cfg.MarketData {
		// Market data is best effort: a failed download keeps the stored history.
		if b := s.RefreshBenchmarks(ctx); len(b.Failed) > 0 {
			failures = append(failures, "BENCHMARKS_FAILED")
		}
		s.RefreshSecurityPrices(ctx)
		s.ApplyHoldingPrices(ctx)
	}
	status := "success"
	if len(failures) > 0 {
		status = "partial"
	} else if len(connections) == 0 {
		status = "idle"
	}
	message := itoa(succeeded) + " connections updated"
	if len(failures) > 0 {
		message += "; " + strings.Join(failures, ", ")
	}
	if _, err := s.DB.Exec(ctx, `UPDATE sync_runs SET status=$1,message=$2,finished_at=now() WHERE id=$3`, status, message, run); err != nil {
		return SyncResult{}, err
	}
	return SyncResult{status, message}, nil
}

func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }

// syncConnection saves one Item's balances and holdings in one database transaction, then its transactions and
// brokerage activity separately (a failure there never undoes the balances).
func (s *Service) syncConnection(ctx context.Context, c connection, failures *[]string) error {
	token, err := s.decrypt(c.Token)
	if err != nil {
		return err
	}
	if err := s.assertTokenEnvironment(token, "access"); err != nil {
		return err
	}
	accounts, err := s.Plaid.Accounts(ctx, token)
	if err != nil {
		return err
	}
	var h *plaid.Holdings
	if c.has("investments") {
		for _, a := range accounts {
			if a.Type == "investment" {
				r, err := s.Plaid.InvestmentHoldings(ctx, token)
				if plaid.CodeOf(err) == "PRODUCTS_NOT_SUPPORTED" {
					// The bank lists an investment account but has no holdings to give: its balances still count.
					applog.Info("sync.holdings_not_supported", applog.Fields{"connection": c.ID})
					break
				}
				if err != nil {
					return err
				}
				h = &r
				accounts = r.Accounts
				break
			}
		}
	}
	rematched := map[string]string{}
	err = s.Tx(ctx, func(tx pgx.Tx) error { return s.saveBalances(ctx, tx, c, accounts, h, rematched) })
	if err != nil {
		return err
	}
	// Best effort and separate: a transactions problem must never undo or fail the balances.
	if e := s.syncTransactions(ctx, c, token, rematched); e != "" {
		*failures = append(*failures, e)
	}
	if e := s.syncInvestmentTransactions(ctx, c, token); e != "" {
		*failures = append(*failures, e)
	}
	if err := s.updateMetadata(ctx, c.ID, token, nil); err != nil {
		_ = err // best effort: the connection is already saved
	}
	return nil
}

func (s *Service) saveBalances(ctx context.Context, tx pgx.Tx, c connection, accounts []plaid.Account, h *plaid.Holdings, rematched map[string]string) error {
	today := time.Now().UTC().Format("2006-01-02")
	// An account removed and added back in Link comes back with a new Plaid id: keep the saved account.
	rows, err := tx.Query(ctx, `SELECT id,provider_id,name,mask,kind,currency,to_char(last_synced AT TIME ZONE 'UTC','YYYY-MM-DD') FROM accounts WHERE connection_id=$1`, c.ID)
	if err != nil {
		return err
	}
	var saved []knownAccount
	localID := map[string]string{}
	lastSynced := map[string]string{}
	for rows.Next() {
		var k knownAccount
		var synced *string
		if err := rows.Scan(&k.ID, &k.ProviderID, &k.Name, &k.Mask, &k.Kind, &k.Currency, &synced); err != nil {
			return err
		}
		saved = append(saved, k)
		localID[k.ProviderID] = k.ID
		if synced != nil {
			lastSynced[k.ID] = *synced
		}
	}
	rows.Close()
	if rows.Err() != nil {
		return rows.Err()
	}
	var returned []returnedAccount
	for _, a := range accounts {
		if kind := kindOf(a.Type); kind != "" {
			returned = append(returned, returnedAccount{a.AccountID, a.Name, a.Mask, kind, currencyOf(a)})
		}
	}
	for _, m := range matchReturnedAccounts(saved, returned) {
		if _, err := tx.Exec(ctx, `UPDATE accounts SET provider_id=$1 WHERE id=$2`, m.providerID, m.id); err != nil {
			return err
		}
		localID[m.providerID] = m.id
		if before, ok := lastSynced[m.id]; ok {
			rematched[m.id] = before
		}
		applog.Info("sync.account_rematched", applog.Fields{"connection": c.ID})
	}
	idOf := func(providerID string) string {
		if id, ok := localID[providerID]; ok {
			return id
		}
		return c.ID + ":" + providerID
	}
	prov := s.provenance()
	for _, a := range accounts {
		kind := kindOf(a.Type)
		if kind == "" {
			continue
		}
		id := idOf(a.AccountID)
		if _, err := tx.Exec(ctx, `INSERT INTO accounts(id,connection_id,provider_id,name,institution,kind,currency,mask,source,last_synced,provider_as_of) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,now(),$10) ON CONFLICT(id) DO UPDATE SET name=excluded.name,currency=excluded.currency,provider_as_of=excluded.provider_as_of,last_synced=now(),included=CASE WHEN accounts.last_error='ACCOUNT_NOT_RETURNED' THEN true ELSE accounts.included END,last_error=NULL`,
			id, c.ID, a.AccountID, a.Name, c.Institution, kind, currencyOf(a), a.Mask, prov, a.Balances.LastUpdatedDatetime); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO balance_snapshots(account_id,date,current_balance,provenance) VALUES($1,$2,$3,$4) ON CONFLICT(account_id,date) DO UPDATE SET current_balance=excluded.current_balance,holdings_adjustment=0,observed_at=now()`,
			id, today, a.Balances.Current, prov); err != nil {
			return err
		}
	}
	if h != nil {
		for _, sec := range h.Securities {
			if _, err := tx.Exec(ctx, `INSERT INTO securities(id,symbol,name,asset_class) VALUES($1,$2,$3,$4) ON CONFLICT(id) DO UPDATE SET name=excluded.name,symbol=excluded.symbol`,
				c.ID+":"+sec.SecurityID, sec.TickerSymbol, orElse(sec.Name, "Unnamed security"), AssetClassOf(sec)); err != nil {
				return err
			}
		}
		for _, a := range accounts {
			if a.Type != "investment" {
				continue
			}
			if _, err := tx.Exec(ctx, `DELETE FROM holding_snapshots WHERE account_id=$1 AND date=$2`, idOf(a.AccountID), today); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `UPDATE accounts SET holdings_as_of=$1 WHERE id=$2`, today, idOf(a.AccountID)); err != nil {
				return err
			}
		}
		for _, x := range h.Holdings {
			if _, err := tx.Exec(ctx, `INSERT INTO holding_snapshots(account_id,security_id,date,quantity,price,value,cost_basis,provenance) VALUES($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT(account_id,security_id,date) DO UPDATE SET quantity=excluded.quantity,price=excluded.price,value=excluded.value,cost_basis=excluded.cost_basis`,
				idOf(x.AccountID), c.ID+":"+x.SecurityID, today, x.Quantity, x.InstitutionPrice, x.InstitutionValue, x.CostBasis, prov); err != nil {
				return err
			}
		}
	}
	// Accounts the user un-selected in Link are no longer returned: keep their history but drop them from totals.
	// Only the first sync that notices changes `included`, so a later manual re-include sticks.
	ids := []string{}
	for _, a := range accounts {
		ids = append(ids, a.AccountID)
	}
	if _, err := tx.Exec(ctx, `UPDATE accounts SET included=false,last_error=$1 WHERE connection_id=$2 AND NOT(provider_id=ANY($3::text[])) AND last_error IS DISTINCT FROM $1`,
		"ACCOUNT_NOT_RETURNED", c.ID, ids); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `UPDATE connections SET last_synced=now(),last_error=NULL WHERE id=$1`, c.ID); err != nil {
		return err
	}
	return ledger.Recompute(ctx, tx)
}

func currencyOf(a plaid.Account) string {
	if a.Balances.ISOCurrencyCode != nil && *a.Balances.ISOCurrencyCode != "" {
		return *a.Balances.ISOCurrencyCode
	}
	return "UNKNOWN"
}

func orElse(p *string, fallback string) string {
	if p != nil && *p != "" {
		return *p
	}
	return fallback
}

// AssetClassOf is the asset class the holdings sync has always used for a Plaid security.
func AssetClassOf(s plaid.Security) string {
	switch {
	case s.IsCashEquivalent != nil && *s.IsCashEquivalent:
		return "Cash"
	case s.Type != nil && *s.Type == "fixed income":
		return "Bonds"
	case s.Type != nil && *s.Type == "equity":
		return "Equities"
	case s.Type != nil && *s.Type != "":
		return *s.Type
	}
	return "Other"
}

type knownAccount struct {
	ID, ProviderID, Name string
	Mask                 *string
	Kind, Currency       string
}

type returnedAccount struct {
	ID, Name string
	Mask     *string
	Kind     string
	Currency string
}

type rematch struct{ providerID, id string }

func accountKey(name string, mask *string, kind, currency string) string {
	m := ""
	if mask != nil {
		m = strings.TrimSpace(*mask)
	}
	return strings.ToLower(strings.TrimSpace(name)) + "|" + m + "|" + kind + "|" + currency
}

func hasMask(m *string) bool { return m != nil && strings.TrimSpace(*m) != "" }

// matchReturnedAccounts: Plaid gives an account a new id when it is removed and added back. Find the saved accounts the
// new ids belong to: a returned id we have never seen, and a saved account Plaid no longer returns, with the same
// name, last digits, type and currency. Only a one-to-one match counts and the last digits are required: a wrong
// merge mixes two accounts' history, a missed one only leaves a duplicate.
func matchReturnedAccounts(known []knownAccount, returned []returnedAccount) []rematch {
	knownIDs, returnedIDs := map[string]bool{}, map[string]bool{}
	for _, k := range known {
		knownIDs[k.ProviderID] = true
	}
	for _, r := range returned {
		returnedIDs[r.ID] = true
	}
	var fresh []returnedAccount
	for _, r := range returned {
		if !knownIDs[r.ID] && hasMask(r.Mask) {
			fresh = append(fresh, r)
		}
	}
	var gone []knownAccount
	for _, k := range known {
		if !returnedIDs[k.ProviderID] && hasMask(k.Mask) {
			gone = append(gone, k)
		}
	}
	var out []rematch
	for _, f := range fresh {
		fk := accountKey(f.Name, f.Mask, f.Kind, f.Currency)
		var candidates []knownAccount
		for _, g := range gone {
			if accountKey(g.Name, g.Mask, g.Kind, g.Currency) == fk {
				candidates = append(candidates, g)
			}
		}
		rivals := 0
		for _, o := range fresh {
			if accountKey(o.Name, o.Mask, o.Kind, o.Currency) == fk {
				rivals++
			}
		}
		if len(candidates) == 1 && rivals == 1 {
			out = append(out, rematch{f.ID, candidates[0].ID})
		}
	}
	return out
}
