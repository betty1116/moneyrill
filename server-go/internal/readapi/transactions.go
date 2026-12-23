package readapi

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

// Effective values: the user's date and category win over the provider's.
const txSelect = `SELECT t.id,t.account_id,a.name AS account_name,a.mask AS account_mask,a.institution,a.included AS account_included,a.kind AS account_kind,
  coalesce(t.user_date,t.date)::text AS date,t.date::text AS provider_date,t.user_date::text AS user_date,
  t.amount,t.currency,t.name,t.merchant_name,t.pending,t.notes,t.source,
  coalesce(uc.id,rc.id,ac.id,un.id) AS category_id,coalesce(uc.name,rc.name,ac.name,un.name) AS category_name,
  coalesce(uc.emoji,rc.emoji,ac.emoji,un.emoji) AS category_emoji,coalesce(uc.group_name,rc.group_name,ac.group_name,un.group_name) AS category_group,
  t.rule_id,
  CASE WHEN uc.id IS NOT NULL THEN 'user' WHEN rc.id IS NOT NULL THEN 'rule' WHEN ac.id IS NOT NULL AND ac.key<>'uncategorized' THEN 'auto' ELSE 'none' END AS category_source,
  (SELECT coalesce(json_agg(json_build_object('id',s.id,'amount',s.amount::text,'notes',s.notes,'date',s.date::text,'category_id',coalesce(sc.id,un.id),'category_name',coalesce(sc.name,un.name),'category_emoji',coalesce(sc.emoji,un.emoji),'category_group',coalesce(sc.group_name,un.group_name)) ORDER BY s.sort_order,s.id),'[]'::json)
    FROM transaction_splits s LEFT JOIN categories sc ON sc.id=s.category_id WHERE s.transaction_id=t.id) AS splits
  FROM transactions t JOIN accounts a ON a.id=t.account_id
  LEFT JOIN categories uc ON uc.id=t.category_id
  LEFT JOIN categories rc ON rc.id=t.rule_category_id
  LEFT JOIN categories ac ON ac.key=t.auto_category_key
  LEFT JOIN categories un ON un.key='uncategorized'`

const (
	effectiveDate     = "coalesce(t.user_date,t.date)"
	effectiveCategory = "coalesce(uc.id,rc.id,ac.id,un.id)"
)

const actSelect = `SELECT i.id,i.account_id,a.name AS account_name,a.mask AS account_mask,a.institution,a.included AS account_included,a.kind AS account_kind,
  i.date::text AS date,i.amount::text AS amount,i.currency,i.name,i.notes,i.type,i.subtype,
  trim_scale(i.quantity)::text AS quantity,trim_scale(i.price)::text AS price,trim_scale(i.fees)::text AS fees,
  c.id AS category_id,i.category_id AS user_category_id,i.rule_id,c.name AS category_name,c.emoji AS category_emoji,c.group_name AS category_group,
  s.symbol AS security_symbol,s.name AS security_name
  FROM investment_transactions i JOIN accounts a ON a.id=i.account_id
  LEFT JOIN categories c ON c.id=coalesce(i.category_id,i.rule_category_id)
  LEFT JOIN securities s ON s.id=i.security_id`

var likeEscape = regexp.MustCompile(`[\\%_]`)

func likePattern(q string) string {
	return "%" + likeEscape.ReplaceAllString(strings.TrimSpace(q), `\$0`) + "%"
}

type splitPart struct {
	ID       json.Number
	Amount   string
	Notes    *string
	Date     *string
	CatID    *json.Number `json:"category_id"`
	CatName  *string      `json:"category_name"`
	CatEmoji *string      `json:"category_emoji"`
	CatGroup *string      `json:"category_group"`
}

func (p *splitPart) UnmarshalJSON(b []byte) error {
	var raw struct {
		ID       json.Number  `json:"id"`
		Amount   string       `json:"amount"`
		Notes    *string      `json:"notes"`
		Date     *string      `json:"date"`
		CatID    *json.Number `json:"category_id"`
		CatName  *string      `json:"category_name"`
		CatEmoji *string      `json:"category_emoji"`
		CatGroup *string      `json:"category_group"`
	}
	if err := json.Unmarshal(b, &raw); err != nil {
		return err
	}
	*p = splitPart(raw)
	return nil
}

func ptr(s *string) any {
	if s == nil {
		return nil
	}
	return *s
}

func jnum(n json.Number) int64 { v, _ := n.Int64(); return v }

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

// txShape is shape() in server/services/transactions.ts.
func txShape(r pgjson.Row) (pgjson.Row, error) {
	var out pgjson.Row
	for _, k := range r.Keys() {
		switch k {
		case "category_id", "category_name", "category_emoji", "category_group", "splits":
		default:
			out.Set(k, r.Get(k))
		}
	}
	var parts []splitPart
	if raw, ok := r.Get("splits").(json.RawMessage); ok {
		if err := json.Unmarshal(raw, &parts); err != nil {
			return out, err
		}
	}
	splits := make([]any, 0, len(parts))
	sum := new(big.Rat)
	for _, p := range parts {
		var cid any
		if p.CatID != nil {
			cid = jnum(*p.CatID)
		} else {
			cid = int64(0) // Number(null)
		}
		splits = append(splits, obj("id", jnum(p.ID), "amount", p.Amount, "notes", ptr(p.Notes), "date", ptr(p.Date),
			"category", obj("id", cid, "name", ptr(p.CatName), "emoji", ptr(p.CatEmoji), "group", ptr(p.CatGroup))))
		if v, ok := new(big.Rat).SetString(p.Amount); ok {
			sum.Add(sum, v)
		}
	}
	balanced := true
	if len(parts) > 0 {
		parent, _ := r.Get("amount").(string)
		pv, ok := new(big.Rat).SetString(parent)
		balanced = ok && sum.Cmp(pv) == 0
	}
	out.Set("activity", "bank")
	out.Set("splits", splits)
	out.Set("split_balanced", balanced)
	out.Set("category", category(r))
	return out, nil
}

// actShape is shape() in server/services/investment-transactions.ts.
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
		"investment", obj("type", r.Get("type"), "subtype", r.Get("subtype"), "quantity", r.Get("quantity"),
			"price", r.Get("price"), "fees", r.Get("fees"), "security", sec),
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
		part := `EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND coalesce(s.date,` + effectiveDate + `) ` + op + ` ` + n + `::date)`
		w.where = append(w.where, `(`+effectiveDate+` `+op+` `+n+`::date OR `+part+`)`)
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
		w.add("t.account_id = ANY(?::text[])", q.Accounts)
	}
	if q.Merchant != "" {
		w.add("lower("+merchantSQL+") = lower(?)", q.Merchant)
	}
	var categoryIDs []int64
	if q.Category != 0 {
		categoryIDs = append(categoryIDs, q.Category)
	}
	categoryIDs = append(categoryIDs, q.Categories...)
	if len(categoryIDs) > 0 {
		// A split transaction belongs to every category its parts use; an unsplit one to its own.
		n := w.param(categoryIDs)
		w.where = append(w.where, `((`+effectiveCategory+` = ANY(`+n+`::bigint[]) AND NOT EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id))
        OR EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND coalesce(s.category_id,un.id)=ANY(`+n+`::bigint[])))`)
	}
	if q.Type != "" {
		// Income or spending as the reports count it; pending transactions are not counted, so not listed either.
		w.where = append(w.where, "NOT t.pending")
		n := w.param(q.Type)
		w.where = append(w.where, `((NOT EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id) AND `+lineKindSQL(effectiveCategory, "t.amount")+` = `+n+`)
        OR EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND `+lineKindSQL("coalesce(s.category_id,un.id)", "s.amount")+` = `+n+`))`)
	}
	if strings.TrimSpace(q.Q) != "" {
		n := w.param(likePattern(q.Q))
		w.where = append(w.where, `(t.name ILIKE `+n+` OR t.merchant_name ILIKE `+n+` OR t.notes ILIKE `+n+` OR EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id=t.id AND s.notes ILIKE `+n+`))`)
	}
	// The count a merchant's "View N transactions" link shows ignores paging.
	unpaged := sqlArgs{where: append([]string{}, w.where...), params: append([]any{}, w.params...)}
	var cur *cursorKey
	if q.Cursor != "" {
		if cur, err = decodeCursor(q.Cursor); err != nil {
			return nil, err
		}
		d, i := w.param(cur.date), w.param(cur.id)
		w.where = append(w.where, `(`+effectiveDate+`, t.id COLLATE "C") < (`+d+`::date, `+i+` COLLATE "C")`)
	}
	lim := w.param(q.Limit + 1)
	bankRows, err := pgjson.Query(ctx, a.DB, txSelect+` WHERE `+strings.Join(w.where, " AND ")+` ORDER BY `+effectiveDate+` DESC, t.id COLLATE "C" DESC LIMIT `+lim, w.params...)
	if err != nil {
		return nil, err
	}
	rows := make([]pgjson.Row, 0, len(bankRows))
	for _, r := range bankRows {
		s, err := txShape(r)
		if err != nil {
			return nil, err
		}
		rows = append(rows, s)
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
		w.add("i.date >= ?::date", q.From)
	}
	if q.To != "" {
		w.add("i.date <= ?::date", q.To)
	}
	if q.Account != "" {
		w.add("i.account_id = ?", q.Account)
	}
	if len(q.Accounts) > 0 {
		w.add("i.account_id = ANY(?::text[])", q.Accounts)
	}
	// Your category, else a rule's: the one the row counts under.
	const cat = "coalesce(i.category_id,i.rule_category_id)"
	if len(categories) > 0 {
		w.add(cat+" = ANY(?::bigint[])", categories)
	}
	if q.Type != "" {
		w.add(cat+" IS NOT NULL AND i.currency='USD' AND "+lineKindSQL(cat, "i.amount")+" = ?", q.Type)
	}
	if strings.TrimSpace(q.Q) != "" {
		w.add("(i.name ILIKE ? OR i.notes ILIKE ? OR s.symbol ILIKE ? OR s.name ILIKE ?)", likePattern(q.Q))
	}
	if cur != nil {
		d, i := w.param(cur.date), w.param(cur.id)
		w.where = append(w.where, `(i.date, i.id) < (`+d+`::date, `+i+`)`)
	}
	lim := w.param(q.Limit + 1)
	rows, err := pgjson.Query(ctx, a.DB, actSelect+` WHERE `+strings.Join(w.where, " AND ")+` ORDER BY i.date DESC, i.id DESC LIMIT `+lim, w.params...)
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
	rows, err := pgjson.Query(ctx, a.DB, txSelect+` WHERE t.id=$1 AND t.removed_at IS NULL`, id)
	if err != nil || len(rows) == 0 {
		return pgjson.Row{}, err
	}
	s, err := txShape(rows[0])
	return s, err
}

// OneActivity is oneActivity(): one shaped brokerage row, or false when there is none.
func (a API) OneActivity(ctx context.Context, id string) (pgjson.Row, bool, error) {
	rows, err := pgjson.Query(ctx, a.DB, actSelect+` WHERE i.id=$1 AND i.removed_at IS NULL`, id)
	if err != nil || len(rows) == 0 {
		return pgjson.Row{}, false, err
	}
	return actShape(rows[0]), true, nil
}
