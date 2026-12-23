package readapi

import (
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf16"
)

var isoDateRe = regexp.MustCompile(`^\d{4}-\d{2}-\d{2}$`)

// IsoDate is a real calendar day written YYYY-MM-DD.
func IsoDate(v string) bool {
	if !isoDateRe.MatchString(v) {
		return false
	}
	t, err := time.Parse("2006-01-02", v)
	return err == nil && t.Format("2006-01-02") == v
}

// maxLen counts UTF-16 code units, as zod's max() does.
func maxLen(s string, n int) bool { return len(utf16.Encode([]rune(s))) <= n }

// splitList is z.string().transform(split(',').filter(Boolean)).
func splitList(s string) []string {
	var out []string
	for _, p := range strings.Split(s, ",") {
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}

// jsNumber is Number(s) for the cases a query string can produce: surrounding spaces ignored, "" is 0.
func jsNumber(s string) (float64, bool) {
	s = strings.TrimSpace(s)
	if s == "" {
		return 0, true
	}
	f, err := strconv.ParseFloat(s, 64)
	return f, err == nil
}

func positiveInt(s string) (int64, bool) {
	f, ok := jsNumber(s)
	if !ok || f != float64(int64(f)) || f < 1 || f > 9007199254740991 {
		return 0, false
	}
	return int64(f), true
}

// TxQuery is the query string of GET /api/transactions.
type TxQuery struct {
	From, To, Account, Merchant, Type, Q, Investments, Cursor string
	Accounts                                                  []string
	Category                                                  int64
	Categories                                                []int64
	Limit                                                     int
}

const invalidFilter = BadRequest("Invalid transaction filter")

// ParseTxQuery validates the query string the way zod does: unknown keys are ignored, a repeated key or any bad
// value fails the whole request.
func ParseTxQuery(v url.Values) (TxQuery, error) {
	q := TxQuery{Limit: 100}
	get := func(k string) (string, bool, bool) { // value, present, ok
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
	}{{"from", &q.From}, {"to", &q.To}} {
		s, has, ok := get(f.key)
		if !ok || (has && !IsoDate(s)) {
			return q, invalidFilter
		}
		*f.dst = s
	}
	for _, f := range []struct {
		key      string
		dst      *string
		min, max int
	}{{"account", &q.Account, 1, 200}, {"merchant", &q.Merchant, 1, 200}, {"q", &q.Q, 0, 200}, {"cursor", &q.Cursor, 0, 300}} {
		s, has, ok := get(f.key)
		if !ok || (has && (len(s) < f.min || !maxLen(s, f.max))) {
			return q, invalidFilter
		}
		*f.dst = s
	}
	if s, has, ok := get("type"); !ok || (has && s != "income" && s != "expense") {
		return q, invalidFilter
	} else {
		q.Type = s
	}
	if s, has, ok := get("investments"); !ok || (has && s != "hide") {
		return q, invalidFilter
	} else {
		q.Investments = s
	}
	if s, has, ok := get("accounts"); !ok || (has && !maxLen(s, 8000)) {
		return q, invalidFilter
	} else if has {
		q.Accounts = splitList(s)
		if len(q.Accounts) > 200 {
			return q, invalidFilter
		}
		for _, a := range q.Accounts {
			if !maxLen(a, 200) {
				return q, invalidFilter
			}
		}
	}
	if s, has, ok := get("categories"); !ok || (has && !maxLen(s, 4000)) {
		return q, invalidFilter
	} else if has {
		for _, p := range splitList(s) {
			n, ok := positiveInt(p)
			if !ok {
				return q, invalidFilter
			}
			q.Categories = append(q.Categories, n)
		}
		if len(q.Categories) > 500 {
			return q, invalidFilter
		}
	}
	if s, has, ok := get("category"); !ok {
		return q, invalidFilter
	} else if has {
		n, ok := positiveInt(s)
		if !ok {
			return q, invalidFilter
		}
		q.Category = n
	}
	if s, has, ok := get("limit"); !ok {
		return q, invalidFilter
	} else if has {
		n, ok := positiveInt(s)
		if !ok || n > 500 {
			return q, invalidFilter
		}
		q.Limit = int(n)
	}
	return q, nil
}
