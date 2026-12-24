package readapi

import (
	"context"

	"github.com/betty1116/moneyrill/src/server/internal/db"
)

func groupsSQL(q db.Querier) string {
	return `SELECT id AS "id:id",type,name,sort_order AS "sort_order:int" FROM category_groups
       ORDER BY CASE type WHEN 'income' THEN 1 WHEN 'expense' THEN 2 ELSE 3 END,sort_order,` + db.Fold(q, "name")
}

func categoriesSQL(q db.Querier) string {
	return `SELECT c.id AS "id:id",c.name,c.emoji,c.group_id AS "group_id:id",g.name AS group_name,g.type,c.key,c.sort_order AS "sort_order:int",CAST(coalesce(n.count,0) AS int) AS "transaction_count:int"
       FROM categories c JOIN category_groups g ON g.id=c.group_id
       LEFT JOIN (
         -- an unsplit transaction counts once; a split one counts once per part
         SELECT cid AS id,count(*) AS count FROM (
           SELECT coalesce(uc.id,rc.id,ac.id,un.id) AS cid FROM transactions t
           LEFT JOIN categories uc ON uc.id=t.category_id
           LEFT JOIN categories rc ON rc.id=t.rule_category_id
           LEFT JOIN categories ac ON ac.key=t.auto_category_key
           LEFT JOIN categories un ON un.key='uncategorized'
           WHERE t.removed_at IS NULL AND NOT EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id)
           UNION ALL
           SELECT coalesce(sc.id,un.id) FROM transaction_splits s
           JOIN transactions t ON t.id=s.transaction_id AND t.removed_at IS NULL
           LEFT JOIN categories sc ON sc.id=s.category_id
           LEFT JOIN categories un ON un.key='uncategorized'
           UNION ALL
           SELECT coalesce(category_id,rule_category_id) FROM investment_transactions
           WHERE removed_at IS NULL AND coalesce(category_id,rule_category_id) IS NOT NULL) x
         GROUP BY 1) n ON n.id=c.id
       ORDER BY CASE g.type WHEN 'income' THEN 1 WHEN 'expense' THEN 2 ELSE 3 END,g.sort_order,` + db.Fold(q, "g.name") + `,c.sort_order,` + db.Fold(q, "c.name")
}

// Categories is GET /api/categories.
func (a API) Categories(ctx context.Context) (any, error) {
	groups, err := db.QueryJSON(ctx, a.DB, groupsSQL(a.DB))
	if err != nil {
		return nil, err
	}
	cats, err := db.QueryJSON(ctx, a.DB, categoriesSQL(a.DB))
	if err != nil {
		return nil, err
	}
	if err := groups.AsNumber("id"); err != nil {
		return nil, err
	}
	if err := cats.AsNumber("id", "group_id"); err != nil {
		return nil, err
	}
	return obj("groups", groups, "categories", cats), nil
}
