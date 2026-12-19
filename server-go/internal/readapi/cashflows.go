package readapi

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

// linesSQL is LINES_SQL in server/lib/reports.ts: every report line (whole transactions, split parts, categorised
// brokerage activity). Keep the two in step.
const merchantSQL = "coalesce(nullif(t.merchant_name,''),t.name)"

const linesSQL = `SELECT t.id AS txn_id,t.account_id,coalesce(t.user_date,t.date) AS date,t.amount,coalesce(uc.id,rc.id,ac.id,un.id) AS category_id,` + merchantSQL + ` AS merchant,'bank' AS origin
  FROM transactions t
  LEFT JOIN categories uc ON uc.id=t.category_id
  LEFT JOIN categories rc ON rc.id=t.rule_category_id
  LEFT JOIN categories ac ON ac.key=t.auto_category_key
  LEFT JOIN categories un ON un.key='uncategorized'
  WHERE t.removed_at IS NULL AND t.currency='USD' AND NOT t.pending
  AND NOT EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id)
  UNION ALL
  SELECT t.id,t.account_id,coalesce(s.date,t.user_date,t.date),s.amount,coalesce(s.category_id,un.id),` + merchantSQL + `,'bank'
  FROM transaction_splits s
  JOIN transactions t ON t.id=s.transaction_id AND t.removed_at IS NULL AND t.currency='USD' AND NOT t.pending
  LEFT JOIN categories un ON un.key='uncategorized'
  UNION ALL
  SELECT i.id,i.account_id,i.date,i.amount,coalesce(i.category_id,i.rule_category_id),i.name,'investment'
  FROM investment_transactions i
  WHERE i.removed_at IS NULL AND i.currency='USD' AND coalesce(i.category_id,i.rule_category_id) IS NOT NULL`

func lineKindSQL(categoryID, amount string) string {
	return `(SELECT CASE WHEN c.key='uncategorized' THEN CASE WHEN ` + amount + `<0 THEN 'income' ELSE 'expense' END ELSE g.type END
    FROM categories c JOIN category_groups g ON g.id=c.group_id WHERE c.id=` + categoryID + `)`
}

// CashFlows is GET /api/investments/cash-flows: net money added to (positive) or taken out of the investments, per day.
func (a API) CashFlows(ctx context.Context) (any, error) {
	flows, err := pgjson.Query(ctx, a.DB, `WITH lines AS (`+linesSQL+`)
       SELECT l.date::text AS date, (-sum(l.amount))::text AS amount
       FROM lines l JOIN accounts a ON a.id=l.account_id AND a.included
       WHERE l.origin='bank' AND `+lineKindSQL("l.category_id", "l.amount")+` IN ('income','expense')
       GROUP BY l.date ORDER BY l.date`)
	if err != nil {
		return nil, err
	}
	var auto *string
	err = a.DB.QueryRow(ctx, `SELECT date_trunc('month', min(coalesce(t.user_date, t.date)))::date::text AS day
       FROM transactions t JOIN accounts a ON a.id=t.account_id AND a.included AND a.kind='cash'
       WHERE t.removed_at IS NULL AND NOT t.pending AND t.currency='USD'`).Scan(&auto)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	raw, err := a.setting(ctx, "cash_flows_from")
	if err != nil {
		return nil, err
	}
	var override *string
	if raw != nil {
		var s string
		if json.Unmarshal(raw, &s) == nil {
			override = &s
		}
	}
	str := func(p *string) any {
		if p == nil {
			return nil
		}
		return *p
	}
	from := override
	if from == nil {
		from = auto
	}
	return obj("flows", flows, "from", str(from), "auto_from", str(auto), "override", str(override)), nil
}
