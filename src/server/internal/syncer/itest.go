//go:build itest

package syncer

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/plaid"
)

// RunTestStep runs one internal sync step for tests/integration.ts (cmd/itest-helper), which has no Plaid or Yahoo to
// drive a whole sync with. Only in builds tagged itest: never in the shipped server.
func (s *Service) RunTestStep(ctx context.Context, step string, input []byte) (any, error) {
	var in struct {
		Connection string                 `json:"connection"`
		Accounts   map[string]string      `json:"accounts"` // Plaid account id -> local id
		Pages      []plaid.SyncPage       `json:"pages"`
		Cursor     string                 `json:"cursor"`
		Activity   []plaid.InvestmentPage `json:"activity"`
		From       string                 `json:"from"`
		To         string                 `json:"to"`
		Complete   bool                   `json:"complete"`
		Saved      []savedRow             `json:"saved"`
		Returned   []plaid.Account        `json:"returned"`
	}
	if err := json.Unmarshal(input, &in); err != nil {
		return nil, err
	}
	switch step {
	case "transactions":
		return nil, s.applyTransactionChanges(ctx, in.Connection, planTransactionChanges(in.Connection, in.Pages, in.Accounts, s.provenance()), in.Cursor)
	case "investments":
		ch := planInvestmentChanges(in.Connection, in.Activity, in.Accounts, s.provenance(), in.From, in.To, in.Complete, in.Saved)
		return nil, s.applyInvestmentChanges(ctx, in.Connection, ch, false)
	case "balances":
		return nil, s.Tx(ctx, func(tx *db.Tx) error {
			return s.saveBalances(ctx, tx, connection{ID: in.Connection, Institution: "Test"}, in.Returned, nil, map[string]string{})
		})
	case "remap":
		return s.RemapAutoCategories(ctx)
	case "refresh-prices":
		r := s.RefreshSecurityPrices(ctx)
		return map[string][]string{"updated": append([]string{}, r.Updated...), "failed": append([]string{}, r.Failed...)}, nil
	case "apply-prices":
		return s.ApplyHoldingPrices(ctx), nil
	case "recompute":
		return nil, s.Tx(ctx, func(tx *db.Tx) error { return ledger.Recompute(ctx, tx) })
	}
	return nil, fmt.Errorf("unknown step %q", step)
}
