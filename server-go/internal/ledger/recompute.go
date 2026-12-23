// Package ledger holds the database steps several write routes share.
package ledger

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// Recompute rebuilds daily_net_worth from the balance snapshots (server/db/queries.ts recompute()). The advisory lock
// 931878 is the Node server's, so the two never rebuild at once.
func Recompute(ctx context.Context, tx pgx.Tx) error {
	steps := []string{
		`SELECT pg_advisory_xact_lock(931878)`,
		`DELETE FROM daily_net_worth`,
		`INSERT INTO daily_net_worth(date,assets,liabilities,net_worth,missing_accounts)
 WITH dates AS (SELECT DISTINCT date FROM balance_snapshots), account_values AS (
 SELECT d.date,a.kind,a.currency,b.current_balance FROM dates d CROSS JOIN accounts a
 JOIN LATERAL (SELECT current_balance FROM balance_snapshots b WHERE b.account_id=a.id AND b.date<=d.date ORDER BY date DESC LIMIT 1) b ON true WHERE a.included)
 SELECT date,coalesce(sum(current_balance) FILTER(WHERE kind IN ('cash','investment') AND currency='USD'),0),
 coalesce(sum(current_balance) FILTER(WHERE kind IN ('credit','loan') AND currency='USD'),0),
 coalesce(sum(CASE WHEN kind IN ('credit','loan') THEN -current_balance ELSE current_balance END) FILTER(WHERE currency='USD'),0),
 count(*) FILTER(WHERE current_balance IS NULL OR currency<>'USD') FROM account_values GROUP BY date`,
		// Imported totals stand in until every included account has a live (non-imported) observation;
		// from that day on the live totals above are authoritative.
		`INSERT INTO daily_net_worth(date,assets,liabilities,net_worth,missing_accounts)
 SELECT i.date,i.assets,i.liabilities,i.net_worth,0 FROM imported_net_worth i,
 (SELECT coalesce(max(first_live),'infinity'::date) AS day FROM (SELECT min(s.date) AS first_live
  FROM balance_snapshots s JOIN accounts a ON a.id=s.account_id
  WHERE a.included AND s.provenance<>'imported' GROUP BY s.account_id) f) cutover
 WHERE i.date<cutover.day
 ON CONFLICT(date) DO UPDATE SET assets=excluded.assets,liabilities=excluded.liabilities,
 net_worth=excluded.net_worth,missing_accounts=0`,
	}
	for _, s := range steps {
		if _, err := tx.Exec(ctx, s); err != nil {
			return err
		}
	}
	return nil
}
