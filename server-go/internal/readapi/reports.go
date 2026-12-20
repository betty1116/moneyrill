package readapi

import (
	"context"
	"math/big"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

const invalidReport = BadRequest("Invalid report filter: use real dates, with the start not after the end")

// ReportQuery is reportQuery in server/lib/schemas.ts.
type ReportQuery struct {
	From, To, Merchant, Interval, Type, BreakdownFrom, BreakdownTo, Today string
	Accounts                                                              []string
	Categories                                                            []int64
}

func ParseReportQuery(v url.Values) (ReportQuery, error) {
	q := ReportQuery{Interval: "month", Type: "expense"}
	bad := func() (ReportQuery, error) { return q, invalidReport }
	get := func(k string) (string, bool, bool) {
		vs, has := v[k]
		if !has {
			return "", false, true
		}
		if len(vs) != 1 {
			return "", true, false
		}
		return vs[0], true, true
	}
	for _, f := range []struct {
		key string
		dst *string
	}{{"from", &q.From}, {"to", &q.To}, {"breakdownFrom", &q.BreakdownFrom}, {"breakdownTo", &q.BreakdownTo}, {"today", &q.Today}} {
		s, has, ok := get(f.key)
		if !ok || (has && !IsoDate(s)) {
			return bad()
		}
		*f.dst = s
	}
	if s, has, ok := get("merchant"); !ok || (has && (s == "" || !maxLen(s, 200))) {
		return bad()
	} else {
		q.Merchant = s
	}
	if s, has, ok := get("interval"); !ok {
		return bad()
	} else if has {
		if s != "day" && s != "month" && s != "quarter" && s != "year" {
			return bad()
		}
		q.Interval = s
	}
	if s, has, ok := get("type"); !ok {
		return bad()
	} else if has {
		if s != "income" && s != "expense" {
			return bad()
		}
		q.Type = s
	}
	if s, has, ok := get("accounts"); !ok || (has && !maxLen(s, 8000)) {
		return bad()
	} else if has {
		q.Accounts = splitList(s)
		if len(q.Accounts) > 200 {
			return bad()
		}
		for _, a := range q.Accounts {
			if !maxLen(a, 200) {
				return bad()
			}
		}
	}
	if s, has, ok := get("categories"); !ok || (has && !maxLen(s, 4000)) {
		return bad()
	} else if has {
		for _, p := range splitList(s) {
			n, ok := positiveInt(p)
			if !ok {
				return bad()
			}
			q.Categories = append(q.Categories, n)
		}
		if len(q.Categories) > 500 {
			return bad()
		}
	}
	if (q.From != "" && q.To != "" && q.From > q.To) || (q.BreakdownFrom != "" && q.BreakdownTo != "" && q.BreakdownFrom > q.BreakdownTo) {
		return bad()
	}
	return q, nil
}

// --- period arithmetic (server/lib/reports.ts) ---

func parts(v string) (y, m, d int) {
	y, _ = strconv.Atoi(v[:4])
	m, _ = strconv.Atoi(v[5:7])
	d, _ = strconv.Atoi(v[8:10])
	return
}

func iso(y, m, d int) string {
	return time.Date(y, time.Month(m), d, 0, 0, 0, 0, time.UTC).Format("2006-01-02")
}

func isoPad(y, m, d int) string {
	return pad4(y) + "-" + pad2(m) + "-" + pad2(d)
}
func pad2(n int) string { s := strconv.Itoa(n); return strings.Repeat("0", 2-len(s)) + s }
func pad4(n int) string {
	s := strconv.Itoa(n)
	if len(s) < 4 {
		return strings.Repeat("0", 4-len(s)) + s
	}
	return s
}

func lastDay(y, m int) int { return time.Date(y, time.Month(m)+1, 0, 0, 0, 0, 0, time.UTC).Day() }

func shiftDay(v string, by int) string {
	y, m, d := parts(v)
	return iso(y, m, d+by)
}

func periodStart(date, interval string) string {
	if interval == "day" {
		return date
	}
	y, m, _ := parts(date)
	switch interval {
	case "year":
		return isoPad(y, 1, 1)
	case "quarter":
		return isoPad(y, (m-1)/3*3+1, 1)
	}
	return isoPad(y, m, 1)
}

func periodEnd(start, interval string) string {
	if interval == "day" {
		return start
	}
	y, m, _ := parts(start)
	end := m
	if interval == "year" {
		end = 12
	} else if interval == "quarter" {
		end = m + 2
	}
	return isoPad(y, end, lastDay(y, end))
}

func nextPeriod(start, interval string) string {
	if interval == "day" {
		return shiftDay(start, 1)
	}
	y, m, _ := parts(start)
	add := 1
	if interval == "year" {
		add = 12
	} else if interval == "quarter" {
		add = 3
	}
	total := y*12 + (m - 1) + add
	return isoPad(total/12, total%12+1, 1)
}

const maxPeriods = 600

type seriesRow struct{ income, expenses, net string }

// fillPeriods: every period from `from` to `to` inclusive, zeros where nothing happened.
func fillPeriods(rows map[string]seriesRow, from, to, interval string, explicitFrom bool) []any {
	out := []any{}
	for s := periodStart(from, interval); s <= to; s = nextPeriod(s, interval) {
		end := periodEnd(s, interval)
		r, ok := rows[s]
		if !ok {
			r = seriesRow{"0.00", "0.00", "0.00"}
		}
		out = append(out, obj("start", s, "end", end, "income", r.income, "expenses", r.expenses, "net", r.net,
			"partial", end > to || (explicitFrom && s < from)))
	}
	if len(out) > maxPeriods {
		out = out[len(out)-maxPeriods:]
	}
	return out
}

func rat(s string) *big.Rat {
	r, ok := new(big.Rat).SetString(s)
	if !ok {
		return new(big.Rat)
	}
	return r
}

// toDP1 is Decimal.toDecimalPlaces(1).toNumber(): round half up to one decimal.
func toDP1(x *big.Rat) float64 {
	t := new(big.Rat).Mul(x, big.NewRat(10, 1))
	neg := t.Sign() < 0
	if neg {
		t.Neg(t)
	}
	t.Add(t, big.NewRat(1, 2))
	n := new(big.Int).Div(t.Num(), t.Denom())
	f, _ := new(big.Float).SetInt(n).Float64()
	if neg {
		f = -f
	}
	return f / 10
}

// savingsRate: net as a percentage of income, one decimal; null when there was no income.
func savingsRate(income, net string) any {
	i := rat(income)
	if i.Sign() <= 0 {
		return nil
	}
	return toDP1(new(big.Rat).Mul(new(big.Rat).Quo(rat(net), i), big.NewRat(100, 1)))
}

// shareOf: a share of the total in percent, one decimal; 0 when the total is not positive.
func shareOf(amount, total string) float64 {
	t := rat(total)
	if t.Sign() <= 0 {
		return 0
	}
	return toDP1(new(big.Rat).Mul(new(big.Rat).Quo(rat(amount), t), big.NewRat(100, 1)))
}

// --- queries ---

type typed struct {
	sql    string
	params []any
}

func baseSQL(q ReportQuery) typed {
	w := &sqlArgs{}
	var where []string
	if len(q.Accounts) > 0 {
		where = append(where, "l.account_id = ANY("+w.param(q.Accounts)+"::text[])")
	}
	if len(q.Categories) > 0 {
		where = append(where, "l.category_id = ANY("+w.param(q.Categories)+"::bigint[])")
	}
	if q.Merchant != "" {
		where = append(where, "lower(l.merchant) = lower("+w.param(q.Merchant)+")")
	}
	extra := ""
	for _, c := range where {
		extra += " AND " + c
	}
	sql := `WITH lines AS (` + linesSQL + `),
    typed AS (
      SELECT l.txn_id,l.date,l.category_id,l.merchant,c.name,c.emoji,g.name AS group_name,k.kind,
        CASE k.kind WHEN 'income' THEN -l.amount ELSE l.amount END AS value
      FROM lines l
      JOIN categories c ON c.id=l.category_id
      JOIN category_groups g ON g.id=c.group_id
      CROSS JOIN LATERAL (SELECT ` + lineKindSQL("l.category_id", "l.amount") + ` AS kind) k
      WHERE k.kind IN ('income','expense') ` + extra + `
    )`
	return typed{sql, w.params}
}

func rangeSQL(params *[]any, from, to string) string {
	out := []string{"true"}
	if from != "" {
		*params = append(*params, from)
		out = append(out, "date >= $"+strconv.Itoa(len(*params))+"::date")
	}
	if to != "" {
		*params = append(*params, to)
		out = append(out, "date <= $"+strconv.Itoa(len(*params))+"::date")
	}
	return strings.Join(out, " AND ")
}

type totalsRes struct {
	income, expenses, net string
	first, last           *string
}

func (t totalsRes) row() pgjson.Row {
	return obj("income", t.income, "expenses", t.expenses, "net", t.net, "savings_rate", savingsRate(t.income, t.net))
}

func (a API) totals(ctx context.Context, q ReportQuery, from, to string) (totalsRes, error) {
	b := baseSQL(q)
	params := append([]any{}, b.params...)
	cond := rangeSQL(&params, from, to)
	rows, err := pgjson.Query(ctx, a.DB, b.sql+` SELECT
         round(coalesce(sum(value) FILTER (WHERE kind='income'),0),2)::text AS income,
         round(coalesce(sum(value) FILTER (WHERE kind='expense'),0),2)::text AS expenses,
         round(coalesce(sum(value) FILTER (WHERE kind='income'),0) - coalesce(sum(value) FILTER (WHERE kind='expense'),0),2)::text AS net,
         min(date)::text AS first_date, max(date)::text AS last_date
       FROM typed WHERE `+cond, params...)
	if err != nil {
		return totalsRes{}, err
	}
	r := rows[0]
	str := func(k string) *string {
		if s, ok := r.Get(k).(string); ok {
			return &s
		}
		return nil
	}
	return totalsRes{r.Get("income").(string), r.Get("expenses").(string), r.Get("net").(string), str("first_date"), str("last_date")}, nil
}

func (a API) slices(ctx context.Context, q ReportQuery, kind, from, to string) (pgjson.Rows, error) {
	b := baseSQL(q)
	params := append([]any{}, b.params...)
	cond := rangeSQL(&params, from, to)
	rows, err := pgjson.Query(ctx, a.DB, b.sql+` SELECT category_id,name,emoji,group_name,round(sum(value),2)::text AS amount
       FROM typed WHERE kind='`+kind+`' AND `+cond+`
       GROUP BY category_id,name,emoji,group_name ORDER BY sum(value) DESC,name`, params...)
	if err != nil {
		return nil, err
	}
	total := new(big.Rat)
	for _, r := range rows {
		total.Add(total, rat(r.Get("amount").(string)))
	}
	ts := total.FloatString(2)
	out := pgjson.Rows{}
	for _, r := range rows {
		out = append(out, obj(
			"category", obj("id", bigintNum(r.Get("category_id")), "name", r.Get("name"), "emoji", r.Get("emoji"), "group", r.Get("group_name")),
			"amount", r.Get("amount"), "share", shareOf(r.Get("amount").(string), ts)))
	}
	return out, nil
}

func strOrNil(p *string) any {
	if p == nil {
		return nil
	}
	return *p
}

func orNil(s string) any {
	if s == "" {
		return nil
	}
	return s
}

// ReportCashFlow is GET /api/reports/cash-flow.
func (a API) ReportCashFlow(ctx context.Context, query url.Values) (any, error) {
	q, err := ParseReportQuery(query)
	if err != nil {
		return nil, err
	}
	whole, err := a.totals(ctx, q, q.From, q.To)
	if err != nil {
		return nil, err
	}
	b := baseSQL(q)
	params := append([]any{}, b.params...)
	cond := rangeSQL(&params, q.From, q.To)
	bucket, err := pgjson.Query(ctx, a.DB, b.sql+` SELECT date_trunc('`+q.Interval+`',date)::date::text AS start,
       round(coalesce(sum(value) FILTER (WHERE kind='income'),0),2)::text AS income,
       round(coalesce(sum(value) FILTER (WHERE kind='expense'),0),2)::text AS expenses,
       round(coalesce(sum(value) FILTER (WHERE kind='income'),0) - coalesce(sum(value) FILTER (WHERE kind='expense'),0),2)::text AS net
     FROM typed WHERE `+cond+` GROUP BY 1 ORDER BY 1`, params...)
	if err != nil {
		return nil, err
	}
	byStart := map[string]seriesRow{}
	for _, r := range bucket {
		byStart[r.Get("start").(string)] = seriesRow{r.Get("income").(string), r.Get("expenses").(string), r.Get("net").(string)}
	}
	from := q.From
	if from == "" && whole.first != nil {
		from = *whole.first
	}
	last := ""
	if whole.last != nil {
		last = *whole.last
	}
	lastDay := last
	if last != "" && q.Today != "" && q.Today > last {
		lastDay = q.Today
	}
	to := q.To
	if to == "" {
		to = lastDay
	}
	series := []any{}
	if from != "" && to != "" {
		series = fillPeriods(byStart, from, to, q.Interval, q.From != "")
	}
	bFrom, bTo := q.BreakdownFrom, q.BreakdownTo
	if bFrom == "" {
		bFrom = q.From
	}
	if bTo == "" {
		bTo = q.To
	}
	narrowed := bFrom != q.From || bTo != q.To
	var skipped int64
	if err := a.DB.QueryRow(ctx, "SELECT count(*) AS n FROM transactions WHERE removed_at IS NULL AND currency<>'USD'").Scan(&skipped); err != nil {
		return nil, err
	}
	bt := whole
	if narrowed {
		if bt, err = a.totals(ctx, q, bFrom, bTo); err != nil {
			return nil, err
		}
	}
	income, err := a.slices(ctx, q, "income", bFrom, bTo)
	if err != nil {
		return nil, err
	}
	expenses, err := a.slices(ctx, q, "expense", bFrom, bTo)
	if err != nil {
		return nil, err
	}
	var bf, bto any = orNil(bFrom), orNil(bTo)
	if bFrom == "" {
		bf = strOrNil(whole.first)
	}
	if bTo == "" {
		bto = strOrNil(whole.last)
	}
	return obj(
		"range", obj("from", orNil(q.From), "to", orNil(q.To)),
		"totals", whole.row(),
		"series", series,
		"breakdown", obj("from", bf, "to", bto, "totals", bt.row(), "income", income, "expenses", expenses),
		"first_date", strOrNil(whole.first), "last_date", strOrNil(whole.last),
		"skipped_non_usd", skipped,
	), nil
}

// ReportCategories is GET /api/reports/categories: the donut and summary for spending or income.
func (a API) ReportCategories(ctx context.Context, query url.Values) (any, error) {
	q, err := ParseReportQuery(query)
	if err != nil {
		return nil, err
	}
	b := baseSQL(q)
	params := append(append([]any{}, b.params...), q.Type)
	kind := "$" + strconv.Itoa(len(params))
	cond := rangeSQL(&params, q.From, q.To)
	rows, err := pgjson.Query(ctx, a.DB, b.sql+` SELECT count(DISTINCT txn_id)::int AS count,
         round(coalesce(sum(value),0),2)::text AS total,
         round(coalesce(max(value),0),2)::text AS largest,
         min(date)::text AS first_date, max(date)::text AS last_date
       FROM typed WHERE kind=`+kind+` AND `+cond, params...)
	if err != nil {
		return nil, err
	}
	r := rows[0]
	list, err := a.slices(ctx, q, q.Type, q.From, q.To)
	if err != nil {
		return nil, err
	}
	count := r.Get("count").(int64)
	average := "0.00"
	if count > 0 {
		average = new(big.Rat).Quo(rat(r.Get("total").(string)), new(big.Rat).SetInt64(count)).FloatString(2)
	}
	return obj("type", q.Type, "total", r.Get("total"), "slices", list,
		"summary", obj("count", count, "largest", r.Get("largest"), "average", average,
			"first_date", r.Get("first_date"), "last_date", r.Get("last_date"))), nil
}
