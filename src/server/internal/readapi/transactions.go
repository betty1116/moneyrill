package readapi

import (
	"context"
	"encoding/base64"
	"net/url"
	"sort"
	"strconv"
	"strings"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// Effective values: the user's date and category win over the provider's.
const txSelect = `SELECT t.id,t.account_id,a.name AS account_name,a.mask AS account_mask,a.institution,a.included AS "account_included:bool",a.kind AS account_kind,
  CAST(coalesce(t.user_date,t.date) AS text) AS date,CAST(t.date AS text) AS provider_date,CAST(t.user_date AS text) AS user_date,
  t.amount,t.currency,t.name,t.merchant_name,t.pending AS "pending:bool",t.notes,t.source,
  coalesce(uc.id,rc.id,ac.id,un.id) AS "category_id:id",coalesce(uc.name,rc.name,ac.name,un.name) AS category_name,
  coalesce(uc.emoji,rc.emoji,ac.emoji,un.emoji) AS category_emoji,coalesce(uc.group_name,rc.group_name,ac.group_name,un.group_name) AS category_group,
  t.rule_id AS "rule_id:id",
  CASE WHEN uc.id IS NOT NULL THEN 'user' WHEN rc.id IS NOT NULL THEN 'rule' WHEN ac.id IS NOT NULL AND ac.key<>'uncategorized' THEN 'auto' ELSE 'none' END AS category_source
  FROM transactions t JOIN accounts a ON a.id=t.account_id
  LEFT JOIN categories uc ON uc.id=t.category_id
  LEFT JOIN categories rc ON rc.id=t.rule_category_id
  LEFT JOIN categories ac ON ac.key=t.auto_category_key
  LEFT JOIN categories un ON un.key='uncategorized'`

const (
	effectiveDate     = "coalesce(t.user_date,t.date)"
	effectiveCategory = "coalesce(uc.id,rc.id,ac.id,un.id)"
)

const actSelect = `SELECT i.id,i.account_id,a.name AS account_name,a.mask AS account_mask,a.institution,a.included AS "account_included:bool",a.kind AS account_kind,
  CAST(i.date AS text) AS date,i.amount,i.currency,i.name,i.notes,i.type,i.subtype,
  i.quantity,i.price,i.fees,
  c.id AS "category_id:id",i.category_id AS "user_category_id:id",i.rule_id AS "rule_id:id",c.name AS category_name,c.emoji AS category_emoji,c.group_name AS category_group,
  s.symbol AS security_symbol,s.name AS security_name
  FROM investment_transactions i JOIN accounts a ON a.id=i.account_id
  LEFT JOIN categories c ON c.id=coalesce(i.category_id,i.rule_category_id)
  LEFT JOIN securities s ON s.id=i.security_id`

// splitsOf are the parts of each split transaction, as the API returns them, by transaction id.
func (a API) splitsOf(ctx context.Context, txns []pgjson.Row) (map[string][]pgjson.Row, error) {
	out := map[string][]pgjson.Row{}
	if len(txns) == 0 {
		return out, nil
	}
	ids := make([]string, len(txns))
	for i, r := range txns {
		ids[i] = r.Get("id").(string)
	}
	w := &sqlArgs{}
	rows, err := db.QueryJSON(ctx, a.DB, `SELECT s.transaction_id,s.id AS "id:id",s.amount,s.notes,CAST(s.date AS text) AS date,coalesce(sc.id,un.id) AS "category_id:id",
  coalesce(sc.name,un.name) AS category_name,coalesce(sc.emoji,un.emoji) AS category_emoji,coalesce(sc.group_name,un.group_name) AS category_group
  FROM transaction_splits s LEFT JOIN categories sc ON sc.id=s.category_id LEFT JOIN categories un ON un.key='uncategorized'
  WHERE s.transaction_id IN `+listOf(w, ids)+` ORDER BY s.sort_order,s.id`, w.params...)
	if err != nil {
		return nil, err
	}
	for _, r := range rows {
		c := category(r)
		if c == nil {
			c = obj("id", int64(0), "name", nil, "emoji", nil, "group", nil)
		}
		id := r.Get("transaction_id").(string)
		out[id] = append(out[id], obj("id", bigintNum(r.Get("id")), "amount", r.Get("amount"), "notes", r.Get("notes"), "date", r.Get("date"), "category", c))
	}
	return out, nil
}

// bigintNum is Number(x) for a bigint column pgjson gave as a string; nil stays null.
func bigintNum(v any) any {
	if s, ok := v.(string); ok {
		n, _ := strconv.ParseInt(s, 10, 64)
		return n
	}
	return nil
}

func category(r pgjson.Row) any {
	if r.Get("category_id") == nil {
		return nil
	}
	return obj("id", bigintNum(r.Get("category_id")), "name", r.Get("category_name"), "emoji", r.Get("category_emoji"), "group", r.Get("category_group"))
}

// txShape is a bank, card or manual transaction as the API returns it.
func txShape(r pgjson.Row, parts []pgjson.Row) (pgjson.Row, error) {
	var out pgjson.Row
	for _, k := range r.Keys() {
		switch k {
		case "category_id", "category_name", "category_emoji", "category_group":
		default:
			out.Set(k, r.Get(k))
		}
	}
	splits := make([]any, 0, len(parts))
	var sum money.Dec
	for _, p := range parts {
		v, err := money.Parse(p.Get("amount").(string))
		if err != nil {
			return out, err
		}
		sum = sum.Add(v)
		splits = append(splits, p)
	}
	amount, err := money.Parse(r.Get("amount").(string))
	if err != nil {
		return out, err
	}
	out.Set("activity", "bank")
	out.Set("splits", splits)
	out.Set("split_balanced", len(parts) == 0 || sum.Equal(amount))
	out.Set("category", category(r))
	return out, nil
}

func (a API) txShapes(ctx context.Context, rows []pgjson.Row) ([]pgjson.Row, error) {
	splits, err := a.splitsOf(ctx, rows)
	if err != nil {
		return nil, err
	}
	out := make([]pgjson.Row, len(rows))
	for i, r := range rows {
		if out[i], err = txShape(r, splits[r.Get("id").(string)]); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// trimmed is a stored decimal without its closing zeros: 5.000000000000 is 5.
func trimmed(v any) any {
	s, ok := v.(string)
	if !ok {
		return nil
	}
	d, err := money.Parse(s)
	if err != nil {
		return s
	}
	return d.String()
}

// actShape is a brokerage activity row as the API returns it.
func actShape(r pgjson.Row) pgjson.Row {
	source := "none"
	if r.Get("user_category_id") != nil {
		source = "user"
	} else if r.Get("category_id") != nil {
		source = "rule"
	}
	var sec any
	if r.Get("security_symbol") != nil || r.Get("security_name") != nil {
		sec = obj("symbol", r.Get("security_symbol"), "name", r.Get("security_name"))
	}
	return obj(
		"id", r.Get("id"), "account_id", r.Get("account_id"), "account_name", r.Get("account_name"),
		"account_mask", r.Get("account_mask"), "institution", r.Get("institution"),
		"account_included", r.Get("account_included"), "account_kind", r.Get("account_kind"),
		"date", r.Get("date"), "provider_date", r.Get("date"), "user_date", nil,
		"amount", r.Get("amount"), "currency", r.Get("currency"), "name", r.Get("name"),
		"merchant_name", nil, "pending", false, "notes", r.Get("notes"), "source", "plaid",
		"category", category(r), "category_source", source, "rule_id", bigintNum(r.Get("rule_id")),
		"splits", []any{}, "split_balanced", true, "activity", "investment",
		"investment", obj("type", r.Get("type"), "subtype", r.Get("subtype"), "quantity", trimmed(r.Get("quantity")),
			"price", trimmed(r.Get("price")), "fees", trimmed(r.Get("fees")), "security", sec),
	)
}

type sqlArgs struct {
	where  []string
	params []any
}

// add appends a condition whose placeholders are written ?; every ? becomes the new parameter.
func (a *sqlArgs) add(sql string, value any) {
	a.params = append(a.params, value)
	a.where = append(a.where, strings.ReplaceAll(sql, "?", "$"+strconv.Itoa(len(a.params))))
}

func (a *sqlArgs) param(value any) string {
	a.params = append(a.params, value)
	return "$" + strconv.Itoa(len(a.params))
}

// listOf adds the values as parameters and returns "($1,$2,...)", for IN.
func listOf[T any](a *sqlArgs, values []T) string {
	names := make([]string, len(values))
	for i, v := range values {
		names[i] = a.param(v)
	}
	return "(" + strings.Join(names, ",") + ")"
}

type cursorKey struct{ date, id string }

func decodeCursor(s string) (*cursorKey, error) {
	// Buffer.from(s,'base64url') ignores characters outside the alphabet.
	clean := strings.Map(func(r rune) rune {
		if r == '-' || r == '_' || (r >= '0' && r <= '9') || (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			return r
		}
		return -1
	}, s)
	b, _ := base64.RawURLEncoding.DecodeString(clean)
	parts := strings.Split(string(b), "|")
	if len(parts) < 2 || !isoDateRe.MatchString(parts[0]) || parts[1] == "" {
		return nil, BadRequest("Invalid cursor")
	}
	return &cursorKey{parts[0], parts[1]}, nil
}

// Transactions is GET /api/transactions.
func (a API) Transactions(ctx context.Context, query url.Values) (any, error) {
	q, err := ParseTxQuery(query)
	if err != nil {
		return nil, err
	}
	w := &sqlArgs{where: []string{"t.removed_at IS NULL"}}
	// A split transaction is in a date range when the transaction or any of its parts is.
	inRange := func(op, value string) {
		n := w.param(value)
		part := `EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND coalesce(s.date,` + effectiveDate + `) ` + op + ` ` + n + `)`
		w.where = append(w.where, `(`+effectiveDate+` `+op+` `+n+` OR `+part+`)`)
	}
	if q.From != "" {
		inRange(">=", q.From)
	}
	if q.To != "" {
		inRange("<=", q.To)
	}
	if q.Investments == "hide" {
		w.where = append(w.where, `a.kind <> 'investment'`)
	}
	if q.Account != "" {
		w.add("t.account_id = ?", q.Account)
	}
	if len(q.Accounts) > 0 {
		w.where = append(w.where, "t.account_id IN "+listOf(w, q.Accounts))
	}
	if q.Merchant != "" {
		w.where = append(w.where, db.Fold(a.DB, merchantSQL)+" = "+db.Fold(a.DB, w.param(q.Merchant)))
	}
	var categoryIDs []int64
	if q.Category != 0 {
		categoryIDs = append(categoryIDs, q.Category)
	}
	categoryIDs = append(categoryIDs, q.Categories...)
	if len(categoryIDs) > 0 {
		// A split transaction belongs to every category its parts use; an unsplit one to its own.
		in := listOf(w, categoryIDs)
		w.where = append(w.where, `((`+effectiveCategory+` IN `+in+` AND NOT EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id))
        OR EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND coalesce(s.category_id,un.id) IN `+in+`))`)
	}
	if q.Type != "" {
		// Income or spending as the reports count it; pending transactions are not counted, so not listed either.
		w.where = append(w.where, "NOT t.pending")
		n := w.param(q.Type)
		w.where = append(w.where, `((NOT EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id) AND `+lineKindSQL(effectiveCategory, "t.amount")+` = `+n+`)
        OR EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND `+lineKindSQL("coalesce(s.category_id,un.id)", "s.amount")+` = `+n+`))`)
	}
	if strings.TrimSpace(q.Q) != "" {
		n := w.param(strings.TrimSpace(q.Q))
		w.where = append(w.where, `(`+db.Contains(a.DB, "t.name", n)+` OR `+db.Contains(a.DB, "t.merchant_name", n)+` OR `+db.Contains(a.DB, "t.notes", n)+
			` OR EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND `+db.Contains(a.DB, "s.notes", n)+`))`)
	}
	// The count a merchant's "View N transactions" link shows ignores paging.
	unpaged := sqlArgs{where: append([]string{}, w.where...), params: append([]any{}, w.params...)}
	byID := db.Pick(a.DB, `t.id COLLATE "C"`, "t.id") // in byte order
	var cur *cursorKey
	if q.Cursor != "" {
		if cur, err = decodeCursor(q.Cursor); err != nil {
			return nil, err
		}
		d, i := w.param(cur.date), w.param(cur.id)
		w.where = append(w.where, `(`+effectiveDate+`, `+byID+`) < (`+d+`, `+i+`)`)
	}
	lim := w.param(q.Limit + 1)
	bankRows, err := db.QueryJSON(ctx, a.DB, txSelect+` WHERE `+strings.Join(w.where, " AND ")+` ORDER BY `+effectiveDate+` DESC, `+byID+` DESC LIMIT `+lim, w.params...)
	if err != nil {
		return nil, err
	}
	rows, err := a.txShapes(ctx, bankRows)
	if err != nil {
		return nil, err
	}
	// Brokerage activity sits in its own table; it has no merchant, and the Transactions page hides it by default.
	if q.Investments != "hide" && q.Merchant == "" {
		act, err := a.activity(ctx, q, categoryIDs, cur)
		if err != nil {
			return nil, err
		}
		rows = append(rows, act...)
	}
	// Both halves are ordered by date, then id in byte order (COLLATE "C"), which is how strings compare here too.
	sort.SliceStable(rows, func(i, j int) bool {
		di, dj := rows[i].Get("date").(string), rows[j].Get("date").(string)
		if di != dj {
			return di > dj
		}
		return rows[i].Get("id").(string) > rows[j].Get("id").(string)
	})
	more := len(rows) > q.Limit
	page := rows
	if more {
		page = rows[:q.Limit]
	}
	var next any
	if more && len(page) > 0 {
		last := page[len(page)-1]
		next = base64.RawURLEncoding.EncodeToString([]byte(last.Get("date").(string) + "|" + last.Get("id").(string)))
	}
	res := obj("transactions", pgjson.Rows(page), "nextCursor", next)
	if q.Merchant != "" {
		var n int64
		err := a.DB.QueryRow(ctx, `SELECT count(*) AS n FROM transactions t JOIN accounts a ON a.id=t.account_id
             LEFT JOIN categories uc ON uc.id=t.category_id
             LEFT JOIN categories rc ON rc.id=t.rule_category_id
             LEFT JOIN categories ac ON ac.key=t.auto_category_key
             LEFT JOIN categories un ON un.key='uncategorized'
             WHERE `+strings.Join(unpaged.where, " AND "), unpaged.params...).Scan(&n)
		if err != nil {
			return nil, err
		}
		res.Set("total", n)
	}
	return res, nil
}

func (a API) activity(ctx context.Context, q TxQuery, categories []int64, cur *cursorKey) ([]pgjson.Row, error) {
	w := &sqlArgs{where: []string{"i.removed_at IS NULL"}}
	if q.From != "" {
		w.add("i.date >= ?", q.From)
	}
	if q.To != "" {
		w.add("i.date <= ?", q.To)
	}
	if q.Account != "" {
		w.add("i.account_id = ?", q.Account)
	}
	if len(q.Accounts) > 0 {
		w.where = append(w.where, "i.account_id IN "+listOf(w, q.Accounts))
	}
	// Your category, else a rule's: the one the row counts under.
	const cat = "coalesce(i.category_id,i.rule_category_id)"
	if len(categories) > 0 {
		w.where = append(w.where, cat+" IN "+listOf(w, categories))
	}
	if q.Type != "" {
		w.add(cat+" IS NOT NULL AND i.currency='USD' AND "+lineKindSQL(cat, "i.amount")+" = ?", q.Type)
	}
	if strings.TrimSpace(q.Q) != "" {
		n := w.param(strings.TrimSpace(q.Q))
		w.where = append(w.where, `(`+db.Contains(a.DB, "i.name", n)+` OR `+db.Contains(a.DB, "i.notes", n)+` OR `+db.Contains(a.DB, "s.symbol", n)+` OR `+db.Contains(a.DB, "s.name", n)+`)`)
	}
	if cur != nil {
		d, i := w.param(cur.date), w.param(cur.id)
		w.where = append(w.where, `(i.date, i.id) < (`+d+`, `+i+`)`)
	}
	lim := w.param(q.Limit + 1)
	rows, err := db.QueryJSON(ctx, a.DB, actSelect+` WHERE `+strings.Join(w.where, " AND ")+` ORDER BY i.date DESC, i.id DESC LIMIT `+lim, w.params...)
	if err != nil {
		return nil, err
	}
	out := make([]pgjson.Row, len(rows))
	for i, r := range rows {
		out[i] = actShape(r)
	}
	return out, nil
}

// OneTransaction is oneTransaction(): one shaped bank row, or nil when it does not exist (or is removed).
func (a API) OneTransaction(ctx context.Context, id string) (pgjson.Row, error) {
	rows, err := db.QueryJSON(ctx, a.DB, txSelect+` WHERE t.id=$1 AND t.removed_at IS NULL`, id)
	if err != nil || len(rows) == 0 {
		return pgjson.Row{}, err
	}
	out, err := a.txShapes(ctx, rows)
	if err != nil {
		return pgjson.Row{}, err
	}
	return out[0], nil
}

// OneActivity is oneActivity(): one shaped brokerage row, or false when there is none.
func (a API) OneActivity(ctx context.Context, id string) (pgjson.Row, bool, error) {
	rows, err := db.QueryJSON(ctx, a.DB, actSelect+` WHERE i.id=$1 AND i.removed_at IS NULL`, id)
	if err != nil || len(rows) == 0 {
		return pgjson.Row{}, false, err
	}
	return actShape(rows[0]), true, nil
}
