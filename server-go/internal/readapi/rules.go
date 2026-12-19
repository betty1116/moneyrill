package readapi

import (
	"context"
	"strconv"

	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

// Rules is GET /api/rules.
func (a API) Rules(ctx context.Context) (any, error) {
	out, err := a.RuleRows(ctx)
	if err != nil {
		return nil, err
	}
	return obj("rules", out), nil
}

// OneRule is oneRule(): {rule}, or false when it does not exist.
func (a API) OneRule(ctx context.Context, id int64) (any, bool, error) {
	out, err := a.RuleRows(ctx)
	if err != nil {
		return nil, false, err
	}
	for _, r := range out {
		if r.Get("id") == id {
			return obj("rule", r), true, nil
		}
	}
	return nil, false, nil
}

// RuleRows are the shaped rules in order.
func (a API) RuleRows(ctx context.Context) (pgjson.Rows, error) {
	rows, err := pgjson.Query(ctx, a.DB, `SELECT r.*,c.name AS category_name,c.emoji AS category_emoji FROM rules r
       JOIN categories c ON c.id=r.category_id ORDER BY r.sort_order,r.id`)
	if err != nil {
		return nil, err
	}
	out := pgjson.Rows{}
	for _, r := range rows {
		id, _ := strconv.ParseInt(r.Get("id").(string), 10, 64)
		cat, _ := strconv.ParseInt(r.Get("category_id").(string), 10, 64)
		out = append(out, obj(
			"id", id,
			"sort_order", r.Get("sort_order"),
			"conditions", r.Get("conditions"),
			"category_id", cat,
			"category", obj("id", cat, "name", r.Get("category_name"), "emoji", r.Get("category_emoji")),
			"last_applied_at", r.Get("last_applied_at"),
			"last_applied_count", r.Get("last_applied_count"),
		))
	}
	return out, nil
}
