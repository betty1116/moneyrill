package writeapi

import "testing"

// Cases ported from the splitProblem tests in tests/transactions.test.ts.
func TestSplitProblem(t *testing.T) {
	for _, c := range []struct {
		parent any
		parts  []any
		want   string
	}{
		{"-12.34", []any{"-6.00", "-6.34"}, ""},
		{"12.34", []any{"6", 6.34}, ""},
		{"12.34", []any{"12.34"}, "A split needs at least two parts"},
		{"0", []any{"1", "-1"}, "A transaction with no amount cannot be split"},
		{"10", []any{"5", "0"}, "Every part needs an amount"},
		{"10", []any{"5", "-5"}, "Every part must be money out, like the transaction"},
		{"-10", []any{"-5", "5"}, "Every part must be money in, like the transaction"},
		{"10", []any{"5", "6"}, "The parts add up to 11.00, not 10.00"},
		{"10.005", []any{"5", "5"}, "The parts add up to 10.00, not 10.01"},
	} {
		got, err := splitProblem(c.parent, c.parts)
		if err != nil || got != c.want {
			t.Errorf("%v %v: %q %v, want %q", c.parent, c.parts, got, err, c.want)
		}
	}
	if _, err := splitProblem("10", []any{"x", "5"}); err == nil || err.Error() != "[DecimalError] Invalid argument: x" {
		t.Errorf("unreadable amount: %v", err)
	}
	many := make([]any, 21)
	for i := range many {
		many[i] = "1"
	}
	if got, _ := splitProblem("21", many); got != "A split can have at most 20 parts" {
		t.Error(got)
	}
}

func TestTooFarAndDays(t *testing.T) {
	if !notTooFar("2026-01-01") || notTooFar("2999-01-01") {
		t.Error("tooFar")
	}
	if _, ok := isoDay("2026-02-30"); ok {
		t.Error("30 Feb")
	}
	if v, ok := nullOrDay(nil); !ok || v != nil {
		t.Error("null day")
	}
	if v, ok := nullOrPosInt(3.0); !ok || v != int64(3) {
		t.Error("posint")
	}
}
