// Package writeapi holds the routes that change data. Request bodies are decoded into plain JSON values and checked by hand:
// strict (an unknown key is refused), with one message per route.
package writeapi

import (
	"context"
	"github.com/betty1116/moneyrill/src/server/internal/jstext"
	"math"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf16"

	"github.com/betty1116/moneyrill/src/server/internal/apierr"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/money"
	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// API is what the write routes need.
type API struct {
	DB  *db.DB
	Cfg *config.Config
}

type obj = map[string]any

// Tx runs fn in a transaction: committed when it returns nil, rolled back otherwise.
func (a API) Tx(ctx context.Context, fn func(tx *db.Tx) error) error {
	return a.DB.Tx(ctx, fn)
}

func bad(msg string) error { return apierr.Bad(msg) }

// asObj: the body must be a JSON object (zod's z.object rejects null, arrays and scalars).
func asObj(v any) (obj, bool) { o, ok := v.(map[string]any); return o, ok }

// onlyKeys is .strict(): no key outside the list.
func onlyKeys(o obj, keys ...string) bool {
	for k := range o {
		found := false
		for _, a := range keys {
			found = found || a == k
		}
		if !found {
			return false
		}
	}
	return true
}

func utf16Len(s string) int { return len(utf16.Encode([]rune(s))) }

// jsString is String(v) for a JSON number, string or bool.
func jsString(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case float64:
		if x == math.Trunc(x) && math.Abs(x) < 1e21 {
			return strconv.FormatFloat(x, 'f', -1, 64)
		}
		return strconv.FormatFloat(x, 'g', -1, 64)
	case bool:
		return strconv.FormatBool(x)
	}
	return ""
}

// finiteLike: a number, or a string such as "12.50" that Number() reads as a finite number.
func finiteLike(v any) bool {
	switch x := v.(type) {
	case float64:
		return !math.IsInf(x, 0) && !math.IsNaN(x)
	case string:
		t := strings.TrimSpace(x)
		if t == "" {
			return true // Number("") is 0
		}
		f, err := strconv.ParseFloat(t, 64)
		return err == nil && !math.IsInf(f, 0) && !math.IsNaN(f)
	}
	return false
}

// stored is a number of a request as the database keeps it (money.Amount, money.Quantity or money.Level); null stays null.
func stored(v any, format func(money.Dec) string, msg string) (any, error) {
	if v == nil {
		return nil, nil
	}
	d, err := money.Parse(strings.TrimSpace(jsString(v)))
	if err != nil || d.Abs().GreaterThanOrEqual(tooLarge) {
		return nil, bad(msg)
	}
	return format(d), nil
}

// tooLarge: amounts, prices and quantities have at most 16 digits before the point.
var tooLarge = money.Float(1e16)

// requiredAmount is finiteLike, but an empty string is not an amount.
func requiredAmount(v any) bool { s, isStr := v.(string); return finiteLike(v) && !(isStr && s == "") }

var amountRe = regexp.MustCompile(`^\d{1,12}(\.\d{1,2})?$`)
var holdingRe = regexp.MustCompile(`^\d{1,14}(\.\d{1,8})?$`)

func num(v any) (float64, bool) {
	switch x := v.(type) {
	case float64:
		return x, true
	case string:
		f, err := strconv.ParseFloat(strings.TrimSpace(x), 64)
		return f, err == nil
	}
	return 0, false
}

// moneyAmount: a positive amount with at most two decimals (transactions).
func moneyAmount(v any) bool {
	if _, ok := v.(float64); !ok {
		if _, ok := v.(string); !ok {
			return false
		}
	}
	f, ok := num(v)
	return amountRe.MatchString(strings.TrimSpace(jsString(v))) && ok && f > 0
}

// holdingNumber: up to 14 digits and 8 decimals; positive, or zero allowed.
func holdingNumber(v any, allowZero bool) bool {
	if _, ok := v.(float64); !ok {
		if _, ok := v.(string); !ok {
			return false
		}
	}
	f, ok := num(v)
	return holdingRe.MatchString(strings.TrimSpace(jsString(v))) && ok && (allowZero || f > 0)
}

func isInt(v any) (int64, bool) {
	f, ok := v.(float64)
	if !ok || f != math.Trunc(f) || math.Abs(f) > 9007199254740991 {
		return 0, false
	}
	return int64(f), true
}

func posInt(v any) (int64, bool) { n, ok := isInt(v); return n, ok && n > 0 }

// trimmed is z.string().transform(trim).pipe(min(1).max(max)).
func trimmed(v any, max int) (string, bool) {
	s, ok := v.(string)
	if !ok {
		return "", false
	}
	s = jstext.Trim(s)
	return s, s != "" && utf16Len(s) <= max
}

func oneOf(v any, options ...string) (string, bool) {
	s, ok := v.(string)
	for _, o := range options {
		if ok && s == o {
			return s, true
		}
	}
	return "", false
}

// obj2 builds an ordered JSON object for a response.
func obj2(kv ...any) pgjson.Row {
	var r pgjson.Row
	for i := 0; i+1 < len(kv); i += 2 {
		r.Set(kv[i].(string), kv[i+1])
	}
	return r
}
