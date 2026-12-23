package syncer

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/apierr"
	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
	"github.com/betty1116/moneyrill/server-go/internal/plaid"
	"github.com/betty1116/moneyrill/server-go/internal/tokencrypto"
)

// Plaid's recommended personal-finance flow keeps brokerage coverage while requesting investment consent without
// requiring every bank to support it.
var requestedAccountProducts = []string{"transactions", "investments"}

func (s *Service) storeToken(ctx context.Context, id, accessToken string, products []string) error {
	enc, err := s.encrypt(accessToken)
	if err != nil {
		return err
	}
	p, _ := json.Marshal(products)
	_, err = s.DB.Exec(ctx, `INSERT INTO connections(id,institution,token,products,environment) VALUES($1,'Connected institution',$2,$3,$4) ON CONFLICT(id) DO UPDATE SET token=excluded.token,disconnected_at=NULL`,
		id, enc, string(p), s.Cfg.PlaidEnv)
	return err
}

func (s *Service) updateMetadata(ctx context.Context, id, token string, item *plaid.Item) error {
	if item == nil {
		it, err := s.Plaid.ItemGet(ctx, token)
		if err != nil {
			return err
		}
		item = &it
	}
	var name *string
	if item.InstitutionID != nil && *item.InstitutionID != "" {
		if n, err := s.Plaid.InstitutionName(ctx, *item.InstitutionID); err == nil && n != "" {
			name = &n
		} // best effort: the connection is already saved
	}
	_, err := s.DB.Exec(ctx, `UPDATE connections SET institution=coalesce($1,institution),consent_expires_at=$2 WHERE id=$3`, name, nonEmpty(item.ConsentExpirationTime), id)
	return err
}

// saveConnection exchanges a public token from Link and stores the Item. It returns the Item id.
func (s *Service) saveConnection(ctx context.Context, publicToken string, products []string) (string, error) {
	if err := s.assertTokenEnvironment(publicToken, "public"); err != nil {
		return "", err
	}
	itemID, access, err := s.Plaid.ExchangePublicToken(ctx, publicToken)
	if err != nil {
		return "", err
	}
	// Persist immediately: a later metadata failure must not lose an exchanged token.
	if err := s.storeToken(ctx, itemID, access, products); err != nil {
		return "", err
	}
	if accounts, err := s.Plaid.Accounts(ctx, access); err == nil {
		var kept []string
		for _, p := range products {
			has := false
			for _, a := range accounts {
				has = has || a.Type == "investment"
			}
			if p != "investments" || has {
				kept = append(kept, p)
			}
		}
		j, _ := json.Marshal(kept)
		if _, err := s.DB.Exec(ctx, `UPDATE connections SET products=$1 WHERE id=$2`, string(j), itemID); err == nil {
			_ = s.updateMetadata(ctx, itemID, access, nil) // best effort: the connection is already saved
		}
	}
	return itemID, nil
}

// Exchange is POST /api/exchange: save the Item Link made, then sync.
func (s *Service) Exchange(ctx context.Context, body any) (SyncResult, error) {
	o, _ := body.(map[string]any)
	public, _ := o["public_token"].(string)
	if _, err := s.saveConnection(ctx, public, requestedAccountProducts); err != nil {
		code := err.Error()
		if c := plaid.CodeOf(err); c != "" {
			code = c
		}
		applog.Error("link.exchange_failed", applog.Fields{"code": code})
		return SyncResult{}, apiErr(err)
	}
	return s.SyncAll(ctx)
}

// CreateLink is POST /api/link: a link token for a new Item, or (with connectionId) to reconnect one.
func (s *Service) CreateLink(ctx context.Context, body any) (any, error) {
	connectionID := ""
	if body != nil {
		o, ok := body.(map[string]any)
		if !ok {
			return nil, apierr.Bad("Invalid request")
		}
		if v, has := o["connectionId"]; has {
			str, ok := v.(string)
			if !ok {
				return nil, apierr.Bad("Invalid request")
			}
			connectionID = str
		}
	}
	params := map[string]any{
		"client_name":   "Moneyrill",
		"user":          map[string]any{"client_user_id": "local-" + s.Cfg.AppEnv},
		"country_codes": []string{"US"},
		"language":      "en",
	}
	if s.Cfg.RedirectURI != "" {
		params["redirect_uri"] = s.Cfg.RedirectURI
	}
	accountSelection := false
	if connectionID != "" {
		var enc string
		err := s.DB.QueryRow(ctx, `SELECT token FROM connections WHERE id=$1 AND environment=$2 AND disconnected_at IS NULL`, connectionID, s.Cfg.PlaidEnv).Scan(&enc)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, apierr.Bad("Active connection not found")
		}
		if err != nil {
			return nil, err
		}
		token, err := s.decrypt(enc)
		if errors.Is(err, tokencrypto.ErrWrongKey) {
			return nil, apierr.New(409, "This connection was saved with a key this installation no longer has, so it cannot be reconnected. Disconnect it, then add the bank again.")
		}
		if err != nil {
			return nil, err
		}
		params["access_token"] = token
		// Reconnect (update mode) lets the owner add or remove accounts only when Account Select is enabled.
		params["update"] = map[string]any{"account_selection_enabled": true}
		accountSelection = true
	} else {
		params["products"] = []string{"transactions"}
		params["additional_consented_products"] = []string{"investments"}
		// Ask for the longest history Plaid offers; existing Items keep their ~90 days.
		params["transactions"] = map[string]any{"days_requested": 730}
	}
	link, err := s.Plaid.LinkTokenCreate(ctx, params)
	if err != nil {
		return nil, apiErr(err)
	}
	mode := "new"
	if connectionID != "" {
		mode = "update"
	}
	applog.Info("link.token_created", applog.Fields{"mode": mode, "accountSelection": accountSelection})
	var cid any
	if connectionID != "" {
		cid = connectionID
	}
	var out pgjson.Row
	out.Set("link_token", link)
	out.Set("products", []any{"transactions", "investments"})
	out.Set("connectionId", cid)
	return out, nil
}

// Disconnect is POST /api/connections/:id/disconnect. Saved balances and history stay.
func (s *Service) Disconnect(ctx context.Context, id string) (any, error) {
	lock, err := s.DB.Acquire(ctx)
	if err != nil {
		return nil, err
	}
	defer lock.Release()
	if _, err := lock.Exec(ctx, `SELECT pg_advisory_lock($1)`, syncLock); err != nil {
		return nil, err
	}
	defer func() { _, _ = lock.Exec(context.WithoutCancel(ctx), `SELECT pg_advisory_unlock($1)`, syncLock) }()
	var enc string
	var disconnected bool
	err = s.DB.QueryRow(ctx, `SELECT token, disconnected_at IS NOT NULL FROM connections WHERE id=$1 AND environment=$2`, id, s.Cfg.PlaidEnv).Scan(&enc, &disconnected)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, apierr.Bad("Connection not found")
	}
	if err != nil {
		return nil, err
	}
	if disconnected {
		return msg("Already disconnected. Saved history retained."), nil
	}
	token, err := s.decrypt(enc)
	unreadable := errors.Is(err, tokencrypto.ErrWrongKey)
	if err != nil && !unreadable {
		return nil, err
	}
	// Without the token Plaid cannot be told; the connection is of no use here either way.
	if unreadable {
		applog.Warn("connection.disconnected_locally", applog.Fields{"connection": id})
	} else if err := s.Plaid.ItemRemove(ctx, token); err != nil {
		if c := plaid.CodeOf(err); c != "ITEM_NOT_FOUND" && c != "INVALID_ACCESS_TOKEN" {
			return nil, apiErr(err)
		}
	}
	if _, err := s.DB.Exec(ctx, `UPDATE connections SET disconnected_at=now(),token='',last_error=NULL WHERE id=$1`, id); err != nil {
		return nil, err
	}
	if _, err := s.DB.Exec(ctx, `UPDATE accounts SET last_error='DISCONNECTED' WHERE connection_id=$1`, id); err != nil {
		return nil, err
	}
	if unreadable {
		return msg("Disconnected here. Its key is gone, so Plaid could not be told: you can also end the access at my.plaid.com. Saved balances and history are retained."), nil
	}
	return msg("Disconnected. Saved balances and history are retained."), nil
}

func msg(s string) pgjson.Row {
	var o pgjson.Row
	o.Set("message", s)
	return o
}

// SandboxSamples is POST /api/sandbox-samples: sample Items from Plaid's sandbox, then a sync. Never in production.
func (s *Service) SandboxSamples(ctx context.Context) (SyncResult, error) {
	if s.Cfg.Production {
		return SyncResult{}, apierr.New(403, "Sandbox samples are disabled in production")
	}
	for _, products := range [][]string{{"transactions"}, {"investments"}} {
		j, _ := json.Marshal(products)
		var n int
		if err := s.DB.QueryRow(ctx, `SELECT count(*) FROM connections WHERE products @> $1::jsonb AND disconnected_at IS NULL`, string(j)).Scan(&n); err != nil {
			return SyncResult{}, err
		}
		if n > 0 {
			continue
		}
		public, err := s.Plaid.SandboxPublicToken(ctx, "ins_109508", products)
		if err != nil {
			return SyncResult{}, apiErr(err)
		}
		if _, err := s.saveConnection(ctx, public, products); err != nil {
			return SyncResult{}, apiErr(err)
		}
	}
	return s.SyncAll(ctx)
}
