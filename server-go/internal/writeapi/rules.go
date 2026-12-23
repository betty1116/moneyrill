package writeapi

import (
	"context"
	"encoding/json"
	"errors"
	"sort"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/apierr"
	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
	"github.com/betty1116/moneyrill/server-go/internal/rules"
)

const checkRule = "Check the conditions (at least one) and the category"

func ruleNotFound() error { return apierr.New(404, "Rule not found") }

func textMatchOf(v any) (*rules.TextMatch, bool) {
	o, ok := asObj(v)
	if !ok || !onlyKeys(o, "op", "values") {
		return nil, false
	}
	op, ok := oneOf(o["op"], "contains", "equals", "starts_with")
	list, ok2 := o["values"].([]any)
	if !ok || !ok2 || len(list) < 1 || len(list) > 20 {
		return nil, false
	}
	m := &rules.TextMatch{Op: op}
	for _, e := range list {
		s, ok := trimmed(e, 200)
		if !ok {
			return nil, false
		}
		m.Values = append(m.Values, s)
	}
	return m, true
}

func ruleAmount(v any) (string, bool) {
	s, ok := v.(string)
	return s, ok && amountRe.MatchString(s)
}

// ruleConditions checks the conditions object like the zod schema and returns it with the trimmed values.
func ruleConditions(v any) (rules.Conditions, bool) {
	var c rules.Conditions
	o, ok := asObj(v)
	if !ok || !onlyKeys(o, "merchant", "statement", "amount", "categories", "accounts") || len(o) == 0 {
		return c, false
	}
	if x, ok := o["merchant"]; ok {
		if c.Merchant, ok = textMatchOf(x); !ok {
			return c, false
		}
	}
	if x, ok := o["statement"]; ok {
		if c.Statement, ok = textMatchOf(x); !ok {
			return c, false
		}
	}
	if x, ok := o["amount"]; ok {
		a, ok := asObj(x)
		if !ok || !onlyKeys(a, "direction", "op", "value", "value2") {
			return c, false
		}
		dir, ok1 := oneOf(a["direction"], "debit", "credit")
		op, ok2 := oneOf(a["op"], "gt", "lt", "eq", "between")
		val, ok3 := ruleAmount(a["value"])
		if !ok1 || !ok2 || !ok3 {
			return c, false
		}
		m := &rules.AmountMatch{Direction: dir, Op: op, Value: val}
		v2, has := a["value2"]
		if has {
			s, ok := ruleAmount(v2)
			if !ok {
				return c, false
			}
			m.Value2 = &s
		}
		if (op == "between") != has {
			return c, false
		}
		c.Amount = m
	}
	if x, ok := o["categories"]; ok {
		list, ok := x.([]any)
		if !ok || len(list) < 1 || len(list) > 100 {
			return c, false
		}
		for _, e := range list {
			n, ok := posInt(e)
			if !ok {
				return c, false
			}
			c.Categories = append(c.Categories, n)
		}
	}
	if x, ok := o["accounts"]; ok {
		list, ok := x.([]any)
		if !ok || len(list) < 1 || len(list) > 100 {
			return c, false
		}
		for _, e := range list {
			s, ok := e.(string)
			if !ok || s == "" || utf16Len(s) > 200 {
				return c, false
			}
			c.Accounts = append(c.Accounts, s)
		}
	}
	return c, true
}

type ruleBody struct {
	conditions rules.Conditions
	categoryID int64
	ruleID     *int64
	apply      bool
}

// parseRuleBody: extra is "rule_id" (preview) or "apply" (save), or "" for the plain rule.
func parseRuleBody(body any, extra string) (ruleBody, bool) {
	var b ruleBody
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "conditions", "category_id", extra) {
		return b, false
	}
	if b.conditions, ok = ruleConditions(o["conditions"]); !ok {
		return b, false
	}
	if b.categoryID, ok = posInt(o["category_id"]); !ok {
		return b, false
	}
	if v, has := o[extra]; has && extra == "rule_id" {
		n, ok := posInt(v)
		if !ok {
			return b, false
		}
		b.ruleID = &n
	}
	if v, has := o[extra]; has && extra == "apply" {
		if b.apply, ok = v.(bool); !ok {
			return b, false
		}
	}
	return b, true
}

// conditionsJSON is what is stored: the checked conditions (jsonb keeps its own key order).
func conditionsJSON(c rules.Conditions) string {
	b, _ := json.Marshal(c)
	var m map[string]json.RawMessage
	_ = json.Unmarshal(b, &m)
	for k, v := range m {
		if string(v) == "null" {
			delete(m, k)
		}
	}
	if am, ok := m["amount"]; ok {
		var inner map[string]json.RawMessage
		_ = json.Unmarshal(am, &inner)
		if string(inner["value2"]) == "null" {
			delete(inner, "value2")
		}
		m["amount"], _ = json.Marshal(inner)
	}
	out, _ := json.Marshal(m)
	return string(out)
}

func (a API) checkReferences(ctx context.Context, c rules.Conditions, categoryID int64) error {
	seen := map[int64]bool{categoryID: true}
	ids := []int64{categoryID}
	for _, id := range c.Categories {
		if !seen[id] {
			seen[id] = true
			ids = append(ids, id)
		}
	}
	var n int
	if err := a.DB.QueryRow(ctx, `SELECT count(*)::int AS n FROM categories WHERE id=ANY($1::bigint[])`, ids).Scan(&n); err != nil {
		return err
	}
	if n != len(ids) {
		return bad("Unknown category")
	}
	if len(c.Accounts) > 0 {
		uniq := map[string]bool{}
		var accts []string
		for _, id := range c.Accounts {
			if !uniq[id] {
				uniq[id] = true
				accts = append(accts, id)
			}
		}
		if err := a.DB.QueryRow(ctx, `SELECT count(*)::int AS n FROM accounts WHERE id=ANY($1::text[])`, accts).Scan(&n); err != nil {
			return err
		}
		if n != len(accts) {
			return bad("Unknown account")
		}
	}
	return nil
}

// withCandidate: the rules in order with the one being previewed in its place (or last when it is new).
func (a API) withCandidate(ctx context.Context, b ruleBody, ruleID *int64) ([]rules.Def, error) {
	defs, err := rules.Defs(ctx, a.DB)
	if err != nil {
		return nil, err
	}
	cand := rules.Def{ID: ruleID, Conditions: b.conditions, CategoryID: b.categoryID}
	if ruleID == nil {
		return append(defs, cand), nil
	}
	found := false
	for i := range defs {
		if defs[i].ID != nil && *defs[i].ID == *ruleID {
			defs[i], found = cand, true
		}
	}
	if !found {
		return nil, ruleNotFound()
	}
	return defs, nil
}

const previewRows = 200

// PreviewRule is POST /api/rules/preview: what saving this rule and updating existing transactions would change.
func (a API) PreviewRule(ctx context.Context, body any) (any, error) {
	b, ok := parseRuleBody(body, "rule_id")
	if !ok {
		return nil, bad(checkRule)
	}
	if err := a.checkReferences(ctx, b.conditions, b.categoryID); err != nil {
		return nil, err
	}
	defs, err := a.withCandidate(ctx, b, b.ruleID)
	if err != nil {
		return nil, err
	}
	plan, err := rules.Plan(ctx, a.DB, defs, b.ruleID)
	if err != nil {
		return nil, err
	}
	catRows, err := pgjson.Query(ctx, a.DB, `SELECT id,name,emoji FROM categories`)
	if err != nil {
		return nil, err
	}
	names := map[int64]pgjson.Row{rules.NotCounted: obj2("id", rules.NotCounted, "name", "Not counted", "emoji", nil)}
	for _, c := range catRows {
		id, _ := strconv.ParseInt(c.Get("id").(string), 10, 64)
		names[id] = obj2("id", id, "name", c.Get("name"), "emoji", c.Get("emoji"))
	}
	changes := plan.Changes
	if len(changes) > previewRows {
		changes = changes[:previewRows]
	}
	out := pgjson.Rows{}
	for _, c := range changes {
		cur := c.Row.BaseCategoryID
		if c.Row.RuleCategoryID != nil {
			cur = *c.Row.RuleCategoryID
		}
		to := c.Row.BaseCategoryID
		if c.Next != nil {
			to = c.Next.CategoryID
		}
		out = append(out, obj2("id", c.Row.ID, "date", c.Row.Date, "merchant", c.Row.Merchant, "account", c.Row.AccountName,
			"amount", c.Row.Amount, "from", names[cur], "to", names[to]))
	}
	return obj2("matching", int64(plan.Matching),
		"skipped", obj2("edited", int64(plan.Skipped.Edited), "split", int64(plan.Skipped.Split), "manual", int64(plan.Skipped.Manual)),
		"total", int64(len(plan.Changes)), "changes", out), nil
}

func applyOne(ctx context.Context, tx pgx.Tx, id int64) (int, error) {
	defs, err := rules.Defs(ctx, tx)
	if err != nil {
		return 0, err
	}
	plan, err := rules.Plan(ctx, tx, defs, &id)
	if err != nil {
		return 0, err
	}
	n, err := rules.WriteChanges(ctx, tx, plan.Changes)
	if err != nil {
		return 0, err
	}
	_, err = tx.Exec(ctx, `UPDATE rules SET last_applied_at=now(),last_applied_count=$2 WHERE id=$1`, id, n)
	return n, err
}

func (a API) ruleResponse(ctx context.Context, id int64, updated any) (any, error) {
	one, found, err := a.reader().OneRule(ctx, id)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, ruleNotFound()
	}
	r := one.(pgjson.Row)
	r.Set("updated", updated)
	return r, nil
}

func countOrNil(applied bool, n int) any {
	if !applied {
		return nil
	}
	return int64(n)
}

// CreateRule is POST /api/rules.
func (a API) CreateRule(ctx context.Context, body any) (any, error) {
	b, ok := parseRuleBody(body, "apply")
	if !ok {
		return nil, bad(checkRule)
	}
	if err := a.checkReferences(ctx, b.conditions, b.categoryID); err != nil {
		return nil, err
	}
	var id int64
	updated := 0
	err := a.Tx(ctx, func(tx pgx.Tx) error {
		var next int64
		if err := tx.QueryRow(ctx, `SELECT coalesce(max(sort_order),0)+1 AS n FROM rules`).Scan(&next); err != nil {
			return err
		}
		if err := tx.QueryRow(ctx, `INSERT INTO rules(sort_order,conditions,category_id) VALUES($1,$2,$3) RETURNING id`,
			next, conditionsJSON(b.conditions), b.categoryID).Scan(&id); err != nil {
			return err
		}
		if b.apply {
			n, err := applyOne(ctx, tx, id)
			updated = n
			return err
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	applog.Info("rules.created", applog.Fields{"id": id})
	return a.ruleResponse(ctx, id, countOrNil(b.apply, updated))
}

// UpdateRule is PATCH /api/rules/:id.
func (a API) UpdateRule(ctx context.Context, id int64, body any) (any, error) {
	b, ok := parseRuleBody(body, "apply")
	if !ok {
		return nil, bad(checkRule)
	}
	if err := a.checkReferences(ctx, b.conditions, b.categoryID); err != nil {
		return nil, err
	}
	updated := 0
	err := a.Tx(ctx, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `UPDATE rules SET conditions=$2,category_id=$3,updated_at=now() WHERE id=$1`,
			id, conditionsJSON(b.conditions), b.categoryID)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return ruleNotFound()
		}
		if b.apply {
			updated, err = applyOne(ctx, tx, id)
		}
		return err
	})
	if err != nil {
		return nil, err
	}
	applog.Info("rules.updated", applog.Fields{"id": id})
	return a.ruleResponse(ctx, id, countOrNil(b.apply, updated))
}

// DeleteRule is DELETE /api/rules/:id[?revert=true].
func (a API) DeleteRule(ctx context.Context, id int64, revert bool) (any, error) {
	reverted := int64(0)
	err := a.Tx(ctx, func(tx pgx.Tx) error {
		if revert {
			for _, t := range []string{"transactions", "investment_transactions"} {
				tag, err := tx.Exec(ctx, `UPDATE `+t+` SET rule_id=NULL,rule_category_id=NULL,updated_at=now() WHERE rule_id=$1`, id)
				if err != nil {
					return err
				}
				reverted += tag.RowsAffected()
			}
		}
		tag, err := tx.Exec(ctx, `DELETE FROM rules WHERE id=$1`, id)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return ruleNotFound()
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return obj2("ok", true, "reverted", reverted), nil
}

// ApplyRule is POST /api/rules/:id/apply.
func (a API) ApplyRule(ctx context.Context, id int64) (any, error) {
	n := 0
	err := a.Tx(ctx, func(tx pgx.Tx) error {
		var err error
		n, err = applyOne(ctx, tx, id)
		return err
	})
	if err != nil {
		return nil, err
	}
	return obj2("updated", int64(n)), nil
}

// ReorderRules is POST /api/rules/order: ids must be every rule exactly once.
func (a API) ReorderRules(ctx context.Context, body any) (any, error) {
	const msg = "Send every rule id once"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "ids") {
		return nil, bad(msg)
	}
	list, ok := o["ids"].([]any)
	if !ok || len(list) < 1 || len(list) > 500 {
		return nil, bad(msg)
	}
	var ids []int64
	for _, e := range list {
		n, ok := posInt(e)
		if !ok {
			return nil, bad(msg)
		}
		ids = append(ids, n)
	}
	err := a.Tx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT id FROM rules`)
		if err != nil {
			return err
		}
		var have []int64
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				return err
			}
			have = append(have, id)
		}
		rows.Close()
		if rows.Err() != nil {
			return rows.Err()
		}
		sortInts := func(x []int64) string {
			c := append([]int64{}, x...)
			sort.Slice(c, func(i, j int) bool { return c[i] < c[j] })
			parts := make([]string, len(c))
			for i, v := range c {
				parts[i] = strconv.FormatInt(v, 10)
			}
			return strings.Join(parts, ",")
		}
		if sortInts(ids) != sortInts(have) {
			return errors.New(msg)
		}
		_, err = tx.Exec(ctx, `UPDATE rules r SET sort_order=x.n FROM unnest($1::bigint[]) WITH ORDINALITY AS x(id,n) WHERE r.id=x.id`, ids)
		return err
	})
	if err != nil {
		if err.Error() == msg {
			return nil, bad(msg)
		}
		return nil, err
	}
	return a.reader().Rules(ctx)
}
