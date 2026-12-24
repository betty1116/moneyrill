package readapi

import (
	"cmp"
	"context"
	"maps"
	"math/big"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

const invalidReport = BadRequest("Invalid report filter: use real dates, with the start not after the end")

// ReportQuery is the query string of the report routes.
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

// --- period arithmetic ---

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

// --- the lines a report adds up ---

type reportCategory struct{ name, emoji, group, key, typ string }

type categoryMap map[int64]reportCategory

func (a API) reportCategories(ctx context.Context) (categoryMap, error) {
	rows, err := a.DB.Query(ctx, `SELECT c.id,c.name,c.emoji,g.name,coalesce(c.key,''),g.type FROM categories c JOIN category_groups g ON g.id=c.group_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := categoryMap{}
	for rows.Next() {
		var id int64
		var c reportCategory
		if err := rows.Scan(&id, &c.name, &c.emoji, &c.group, &c.key, &c.typ); err != nil {
			return nil, err
		}
		out[id] = c
	}
	return out, rows.Err()
}

// kind is lineKindSQL in Go; "" for a line without a category.
func (m categoryMap) kind(id *int64, amount money.Dec) string {
	if id == nil {
		return ""
	}
	c := m[*id]
	if c.key == "uncategorized" {
		if amount.IsNegative() {
			return "income"
		}
		return "expense"
	}
	return c.typ
}

// line is one amount that counts: income and spending are both positive (a refund is negative spending).
type line struct {
	txn, date string
	category  int64
	kind      string
	value     money.Dec
}

type lineSet struct {
	lines      []line // by date
	categories categoryMap
}

// reportLines are the income and spending lines that pass the filters, from one day to another ("" is open).
func (a API) reportLines(ctx context.Context, q ReportQuery, from, to string) (*lineSet, error) {
	cats, err := a.reportCategories(ctx)
	if err != nil {
		return nil, err
	}
	w := &sqlArgs{where: []string{"l.category_id IS NOT NULL"}}
	if len(q.Accounts) > 0 {
		w.where = append(w.where, "l.account_id IN "+listOf(w, q.Accounts))
	}
	if len(q.Categories) > 0 {
		w.where = append(w.where, "l.category_id IN "+listOf(w, q.Categories))
	}
	if q.Merchant != "" {
		w.where = append(w.where, db.Fold(a.DB, "l.merchant")+"="+db.Fold(a.DB, w.param(q.Merchant)))
	}
	if from != "" {
		w.add("l.date >= ?", from)
	}
	if to != "" {
		w.add("l.date <= ?", to)
	}
	rows, err := a.DB.Query(ctx, `WITH lines AS (`+linesSQL+`) SELECT l.txn_id,CAST(l.date AS text),l.category_id,CAST(l.amount AS text) FROM lines l
       WHERE `+strings.Join(w.where, " AND ")+` ORDER BY l.date`, w.params...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	set := &lineSet{categories: cats}
	for rows.Next() {
		var l line
		var amount string
		if err := rows.Scan(&l.txn, &l.date, &l.category, &amount); err != nil {
			return nil, err
		}
		if l.value, err = money.Parse(amount); err != nil {
			return nil, err
		}
		switch l.kind = cats.kind(&l.category, l.value); l.kind {
		case "income":
			l.value = l.value.Neg()
		case "expense":
		default:
			continue
		}
		set.lines = append(set.lines, l)
	}
	return set, rows.Err()
}

// span is the first and last day with a line, nil when there is none.
func (s *lineSet) span() (first, last *string) {
	if len(s.lines) == 0 {
		return nil, nil
	}
	return &s.lines[0].date, &s.lines[len(s.lines)-1].date
}

type sums struct{ income, expenses money.Dec }

func (t *sums) add(l line) {
	if l.kind == "income" {
		t.income = t.income.Add(l.value)
	} else {
		t.expenses = t.expenses.Add(l.value)
	}
}

func (t sums) series() seriesRow {
	return seriesRow{t.income.StringFixed(2), t.expenses.StringFixed(2), t.income.Sub(t.expenses).StringFixed(2)}
}

func (s *lineSet) totals() pgjson.Row {
	var t sums
	for _, l := range s.lines {
		t.add(l)
	}
	r := t.series()
	return obj("income", r.income, "expenses", r.expenses, "net", r.net, "savings_rate", savingsRate(r.income, r.net))
}

func (s *lineSet) periods(interval string) map[string]seriesRow {
	all := map[string]*sums{}
	for _, l := range s.lines {
		start := periodStart(l.date, interval)
		if all[start] == nil {
			all[start] = &sums{}
		}
		all[start].add(l)
	}
	out := map[string]seriesRow{}
	for start, t := range all {
		out[start] = t.series()
	}
	return out
}

// slices are the categories of one kind, the largest first, with their share of the total.
func (s *lineSet) slices(kind string) pgjson.Rows {
	byCategory := map[int64]money.Dec{}
	for _, l := range s.lines {
		if l.kind == kind {
			byCategory[l.category] = byCategory[l.category].Add(l.value)
		}
	}
	ids := slices.Collect(maps.Keys(byCategory))
	slices.SortFunc(ids, func(a, b int64) int {
		return cmp.Or(byCategory[b].Cmp(byCategory[a]), cmp.Compare(s.categories[a].name, s.categories[b].name))
	})
	var total money.Dec
	for _, id := range ids {
		total = total.Add(byCategory[id].Round(2))
	}
	out := pgjson.Rows{}
	for _, id := range ids {
		c, amount := s.categories[id], byCategory[id].StringFixed(2)
		out = append(out, obj("category", obj("id", id, "name", c.name, "emoji", c.emoji, "group", c.group),
			"amount", amount, "share", shareOf(amount, total.StringFixed(2))))
	}
	return out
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
	whole, err := a.reportLines(ctx, q, q.From, q.To)
	if err != nil {
		return nil, err
	}
	first, lastLine := whole.span()
	from := q.From
	if from == "" && first != nil {
		from = *first
	}
	last := ""
	if lastLine != nil {
		last = *lastLine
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
		series = fillPeriods(whole.periods(q.Interval), from, to, q.Interval, q.From != "")
	}
	bFrom, bTo := q.BreakdownFrom, q.BreakdownTo
	if bFrom == "" {
		bFrom = q.From
	}
	if bTo == "" {
		bTo = q.To
	}
	var skipped int64
	if err := a.DB.QueryRow(ctx, "SELECT count(*) AS n FROM transactions WHERE removed_at IS NULL AND currency<>'USD'").Scan(&skipped); err != nil {
		return nil, err
	}
	chosen := whole
	if bFrom != q.From || bTo != q.To {
		if chosen, err = a.reportLines(ctx, q, bFrom, bTo); err != nil {
			return nil, err
		}
	}
	var bf, bto any = orNil(bFrom), orNil(bTo)
	if bFrom == "" {
		bf = strOrNil(first)
	}
	if bTo == "" {
		bto = strOrNil(lastLine)
	}
	return obj(
		"range", obj("from", orNil(q.From), "to", orNil(q.To)),
		"totals", whole.totals(),
		"series", series,
		"breakdown", obj("from", bf, "to", bto, "totals", chosen.totals(), "income", chosen.slices("income"), "expenses", chosen.slices("expense")),
		"first_date", strOrNil(first), "last_date", strOrNil(lastLine),
		"skipped_non_usd", skipped,
	), nil
}

// ReportCategories is GET /api/reports/categories: the donut and summary for spending or income.
func (a API) ReportCategories(ctx context.Context, query url.Values) (any, error) {
	q, err := ParseReportQuery(query)
	if err != nil {
		return nil, err
	}
	set, err := a.reportLines(ctx, q, q.From, q.To)
	if err != nil {
		return nil, err
	}
	set.lines = slices.DeleteFunc(set.lines, func(l line) bool { return l.kind != q.Type })
	var total, largest money.Dec
	txns := map[string]bool{}
	for i, l := range set.lines {
		total = total.Add(l.value)
		if i == 0 || l.value.GreaterThan(largest) {
			largest = l.value
		}
		txns[l.txn] = true
	}
	average := "0.00"
	if len(txns) > 0 {
		average = new(big.Rat).Quo(rat(total.StringFixed(2)), big.NewRat(int64(len(txns)), 1)).FloatString(2)
	}
	first, last := set.span()
	return obj("type", q.Type, "total", total.StringFixed(2), "slices", set.slices(q.Type),
		"summary", obj("count", len(txns), "largest", largest.StringFixed(2), "average", average,
			"first_date", strOrNil(first), "last_date", strOrNil(last))), nil
}
