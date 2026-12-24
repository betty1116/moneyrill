package syncer

import (
	"context"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/db"
)

// RemapAutoCategories corrects automatic categories saved under an older version of the mapping, at start-up. Only
// auto_category_key changes: a category you chose, or one a rule set, is stored elsewhere and wins. Returns how many
// rows changed.
func (s *Service) RemapAutoCategories(ctx context.Context) (int, error) {
	rows, err := s.DB.Query(ctx, `SELECT id,name,provider_category,provider_category_detailed,auto_category_key FROM transactions WHERE removed_at IS NULL AND source='plaid'`)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	ids, n := map[string][]string{}, 0 // by the category they should have
	for rows.Next() {
		var id, name string
		var primary, detailed, old *string
		if err := rows.Scan(&id, &name, &primary, &detailed, &old); err != nil {
			return 0, err
		}
		if key := mapProviderCategory(primary, detailed, name); old == nil || *old != key {
			ids[key], n = append(ids[key], id), n+1
		}
	}
	if err := rows.Err(); err != nil {
		return 0, err
	}
	if n == 0 {
		return 0, nil
	}
	if err := s.Tx(ctx, func(tx *db.Tx) error {
		for key, of := range ids {
			if _, err := tx.Exec(ctx, `UPDATE transactions SET auto_category_key=$1,updated_at=now() WHERE `+db.In(tx, "id", "$2"), key, of); err != nil {
				return err
			}
		}
		return nil
	}); err != nil {
		return 0, err
	}
	applog.Info("transactions.remapped", applog.Fields{"count": n})
	return n, nil
}
