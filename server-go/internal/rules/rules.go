// Package rules is the rules engine: which rule wins for a transaction (pure), and what applying the rules changes
// (server/lib/rules.ts and server/services/rules.ts). Sync uses ApplyToSynced; the routes use Plan and WriteChanges.
package rules

import (
	"context"
	"encoding/json"
	"math/big"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

type TextMatch struct {
	Op     string   `json:"op"`
	Values []string `json:"values"`
}

type AmountMatch struct {
	Direction string  `json:"direction"`
	Op        string  `json:"op"`
	Value     string  `json:"value"`
	Value2    *string `json:"value2"`
}

type Conditions struct {
	Merchant   *TextMatch   `json:"merchant"`
	Statement  *TextMatch   `json:"statement"`
	Amount     *AmountMatch `json:"amount"`
	Categories []int64      `json:"categories"`
	Accounts   []string     `json:"accounts"`
}

type Def struct {
	ID         *int64
	Conditions Conditions
	CategoryID int64
}

// Input is what a rule looks at. Amount has Plaid's sign: positive is money out.
type Input struct{ Merchant, Statement, Amount, AccountID string }

func lower(s string) string { return strings.ToLower(strings.TrimSpace(s)) }

func textMatches(m TextMatch, text string) bool {
	t := lower(text)
	for _, v := range m.Values {
		w := lower(v)
		if w == "" {
			continue
		}
		switch m.Op {
		case "equals":
			if t == w {
				return true
			}
		case "starts_with":
			if strings.HasPrefix(t, w) {
				return true
			}
		default:
			if strings.Contains(t, w) {
				return true
			}
		}
	}
	return false
}

func dec(s string) *big.Rat {
	r, ok := new(big.Rat).SetString(s)
	if !ok {
		return new(big.Rat)
	}
	return r
}

func amountMatches(m AmountMatch, amount string) bool {
	a := dec(amount)
	if (m.Direction == "debit" && a.Sign() <= 0) || (m.Direction != "debit" && a.Sign() >= 0) {
		return false
	}
	size := new(big.Rat).Abs(a)
	v := dec(m.Value)
	switch m.Op {
	case "gt":
		return size.Cmp(v) > 0
	case "lt":
		return size.Cmp(v) < 0
	case "eq":
		return size.Cmp(v) == 0
	}
	other := m.Value
	if m.Value2 != nil {
		other = *m.Value2
	}
	o := dec(other)
	lo, hi := v, o
	if lo.Cmp(hi) > 0 {
		lo, hi = hi, lo
	}
	return size.Cmp(lo) >= 0 && size.Cmp(hi) <= 0
}

// Matches: every condition the rule has must hold; a rule with no conditions matches nothing. category is the current one.
func Matches(c Conditions, row Input, category int64) bool {
	any := false
	if c.Merchant != nil {
		any = true
		if !textMatches(*c.Merchant, row.Merchant) {
			return false
		}
	}
	if c.Statement != nil {
		any = true
		if !textMatches(*c.Statement, row.Statement) {
			return false
		}
	}
	if c.Amount != nil {
		any = true
		if !amountMatches(*c.Amount, row.Amount) {
			return false
		}
	}
	if c.Categories != nil {
		any = true
		found := false
		for _, id := range c.Categories {
			found = found || id == category
		}
		if !found {
			return false
		}
	}
	if c.Accounts != nil {
		any = true
		found := false
		for _, id := range c.Accounts {
			found = found || id == row.AccountID
		}
		if !found {
			return false
		}
	}
	return any
}

type Result struct {
	RuleID     *int64
	CategoryID int64
}

// Resolve runs the rules top to bottom: each sees the category the ones above left, and a later match wins. base is
// the category without any rule. Nil when no rule matches.
func Resolve(rules []Def, row Input, base int64) *Result {
	category := base
	var winner *Def
	for i := range rules {
		if Matches(rules[i].Conditions, row, category) {
			category = rules[i].CategoryID
			winner = &rules[i]
		}
	}
	if winner == nil {
		return nil
	}
	return &Result{winner.ID, category}
}

// DB is a pool or a transaction.
type DB interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
}

func asInt(v any) int64 {
	switch x := v.(type) {
	case int64:
		return x
	case string:
		n, _ := strconv.ParseInt(x, 10, 64)
		return n
	}
	return 0
}

func asIntPtr(v any) *int64 {
	if v == nil {
		return nil
	}
	n := asInt(v)
	return &n
}

// Defs loads every rule in order.
func Defs(ctx context.Context, db DB) ([]Def, error) {
	rows, err := pgjson.Query(ctx, db, `SELECT id,conditions,category_id FROM rules ORDER BY sort_order,id`)
	if err != nil {
		return nil, err
	}
	out := make([]Def, 0, len(rows))
	for _, r := range rows {
		var c Conditions
		if raw, ok := r.Get("conditions").(json.RawMessage); ok {
			if err := json.Unmarshal(raw, &c); err != nil {
				return nil, err
			}
		}
		id := asInt(r.Get("id"))
		out = append(out, Def{&id, c, asInt(r.Get("category_id"))})
	}
	return out, nil
}

// NotCounted is the category a brokerage row has before any rule. No real category has this id.
const NotCounted int64 = 0

// RowsSQL: every row a rule looks at: bank and card transactions, and brokerage activity (which has no merchant, so
// its name is both merchant and statement, and no automatic category). Rows added by hand, split rows and rows you
// categorised are read too, so a preview can say how many it skipped, but a rule never changes them.
const RowsSQL = `SELECT * FROM (
  SELECT 'bank' AS origin,t.id,t.date::text AS date,t.amount::text AS amount,t.account_id,a.name AS account_name,
    coalesce(nullif(t.merchant_name,''),t.name) AS merchant,t.name AS statement,t.source='manual' AS manual,
    t.category_id AS user_category_id,t.rule_id,t.rule_category_id,
    coalesce(ac.id,un.id) AS base_category_id,
    EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id) AS split
  FROM transactions t JOIN accounts a ON a.id=t.account_id
  LEFT JOIN categories ac ON ac.key=t.auto_category_key
  LEFT JOIN categories un ON un.key='uncategorized'
  WHERE t.removed_at IS NULL
  UNION ALL
  SELECT 'investment',i.id,i.date::text,i.amount::text,i.account_id,a.name,i.name,i.name,false,
    i.category_id,i.rule_id,i.rule_category_id,0,false
  FROM investment_transactions i JOIN accounts a ON a.id=i.account_id
  WHERE i.removed_at IS NULL) x`

type Candidate struct {
	Origin, ID, Date, Merchant, AccountName, Amount string
	Input
	Manual, Split                          bool
	UserCategoryID, RuleID, RuleCategoryID *int64
	BaseCategoryID                         int64
}

func candidates(rows pgjson.Rows) []Candidate {
	out := make([]Candidate, 0, len(rows))
	for _, r := range rows {
		s := func(k string) string { v, _ := r.Get(k).(string); return v }
		b := func(k string) bool { v, _ := r.Get(k).(bool); return v }
		out = append(out, Candidate{
			Origin: s("origin"), ID: s("id"), Date: s("date"), Merchant: s("merchant"), AccountName: s("account_name"), Amount: s("amount"),
			Input:  Input{Merchant: s("merchant"), Statement: s("statement"), Amount: s("amount"), AccountID: s("account_id")},
			Manual: b("manual"), Split: b("split"),
			UserCategoryID: asIntPtr(r.Get("user_category_id")), RuleID: asIntPtr(r.Get("rule_id")),
			RuleCategoryID: asIntPtr(r.Get("rule_category_id")), BaseCategoryID: asInt(r.Get("base_category_id")),
		})
	}
	return out
}

type Change struct {
	Row  Candidate
	Next *Result
}

type Skipped struct{ Edited, Split, Manual int }

type PlanResult struct {
	Changes  []Change
	Matching int
	Skipped  Skipped
}

func eq(a, b *int64) bool { return (a == nil && b == nil) || (a != nil && b != nil && *a == *b) }

// Plan is what a rule would do to the transactions today: rows where it becomes the winner with a new category, and
// rows it wins now but would lose. rules is the whole list with this rule in its place. Nothing is written here.
func Plan(ctx context.Context, db DB, rules []Def, target *int64) (PlanResult, error) {
	raw, err := pgjson.Query(ctx, db, RowsSQL)
	if err != nil {
		return PlanResult{}, err
	}
	var res PlanResult
	for _, row := range candidates(raw) {
		next := Resolve(rules, row.Input, row.BaseCategoryID)
		wins := next != nil && eq(next.RuleID, target)
		if wins && row.Manual {
			res.Skipped.Manual++
		} else if wins && row.Split {
			res.Skipped.Split++
		} else if wins && row.UserCategoryID != nil {
			res.Skipped.Edited++
		}
		if row.Manual || row.Split || row.UserCategoryID != nil {
			continue
		}
		if wins {
			res.Matching++
		}
		was := row.RuleID != nil && target != nil && *row.RuleID == *target
		if !wins && !was {
			continue
		}
		before := row.BaseCategoryID
		if row.RuleCategoryID != nil {
			before = *row.RuleCategoryID
		}
		after := row.BaseCategoryID
		if next != nil {
			after = next.CategoryID
		}
		if before != after || (was && !wins) {
			res.Changes = append(res.Changes, Change{row, next})
		}
	}
	return res, nil
}

// WriteChanges writes exactly what Plan found. Returns how many transactions changed.
func WriteChanges(ctx context.Context, db DB, changes []Change) (int, error) {
	for _, t := range []struct{ origin, table string }{{"bank", "transactions"}, {"investment", "investment_transactions"}} {
		var ids []string
		var ruleIDs, cats []*int64
		for _, c := range changes {
			if c.Row.Origin != t.origin {
				continue
			}
			ids = append(ids, c.Row.ID)
			if c.Next != nil {
				ruleIDs = append(ruleIDs, c.Next.RuleID)
				cat := c.Next.CategoryID
				cats = append(cats, &cat)
			} else {
				ruleIDs = append(ruleIDs, nil)
				cats = append(cats, nil)
			}
		}
		if len(ids) == 0 {
			continue
		}
		if _, err := db.Exec(ctx, `UPDATE `+t.table+` t SET rule_id=x.rule_id,rule_category_id=x.cat,updated_at=now()
       FROM unnest($1::text[],$2::bigint[],$3::bigint[]) AS x(id,rule_id,cat) WHERE t.id=x.id`, ids, ruleIDs, cats); err != nil {
			return 0, err
		}
	}
	return len(changes), nil
}

// ApplyToSynced gives freshly synced rows their rule result (a winning rule, or none): bank and card transactions, or
// brokerage activity (origin). Skips rows you categorised yourself, split ones and ones you added. It runs inside
// the sync's own transaction, behind a savepoint: a problem with a rule is logged and never costs the sync its data.
func ApplyToSynced(ctx context.Context, tx pgx.Tx, ids []string, origin string) int {
	if len(ids) == 0 {
		return 0
	}
	sp, err := tx.Begin(ctx)
	if err != nil {
		return 0
	}
	n, err := func() (int, error) {
		defs, err := Defs(ctx, sp)
		if err != nil || len(defs) == 0 {
			return 0, err
		}
		raw, err := pgjson.Query(ctx, sp, RowsSQL+` WHERE x.origin=$1 AND x.id=ANY($2::text[])`, origin, ids)
		if err != nil {
			return 0, err
		}
		var changes []Change
		matched := 0
		for _, row := range candidates(raw) {
			if row.UserCategoryID != nil || row.Split || row.Manual {
				continue
			}
			next := Resolve(defs, row.Input, row.BaseCategoryID)
			changes = append(changes, Change{row, next})
			if next != nil {
				matched++
			}
		}
		if _, err := WriteChanges(ctx, sp, changes); err != nil {
			return 0, err
		}
		return matched, nil
	}()
	if err != nil {
		_ = sp.Rollback(ctx)
		msg := err.Error()
		if len(msg) > 200 {
			msg = msg[:200]
		}
		applog.Warn("rules.sync_failed", applog.Fields{"message": msg})
		return 0
	}
	if err := sp.Commit(ctx); err != nil {
		return 0
	}
	return n
}
