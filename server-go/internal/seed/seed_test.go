package seed

import (
	"testing"
	"time"
)

// Expected values come from running the same expressions in JavaScript, where this generator came from.
func TestToFixedIsJavaScriptsToFixed(t *testing.T) {
	cases := []struct {
		v      float64
		digits int
		want   string
	}{
		{0.125, 2, "0.13"}, // a tie: JavaScript rounds it up, strconv would give 0.12
		{2.5, 0, "3"},
		{-0.001, 2, "-0.00"},
		{1.005, 2, "1.00"}, // the double is just below 1.005
		{286.42 * 0.93, 6, "266.370600"},
		{1e-7, 8, "0.00000010"},
		{12840 * 0.8712345, 2, "11186.65"},
	}
	for _, c := range cases {
		if got := toFixed(c.v, c.digits); got != c.want {
			t.Errorf("toFixed(%v, %d) = %s, want %s", c.v, c.digits, got, c.want)
		}
	}
}

func TestJsRound(t *testing.T) {
	if jsRound(250) != 250 || jsRound(-2.5) != -2 || jsRound(0.5) != 1 {
		t.Fatal("Math.round rounds halves toward +infinity")
	}
}

// The generator passes 2^53 on its second step, where a fused multiply-add (arm64) would give other numbers.
func TestGeneratorMatchesJavaScript(t *testing.T) {
	g := &lcg{seed: 7}
	got := make([]float64, 60)
	for i := range got {
		got[i] = g.next()
	}
	for i, want := range map[int]float64{0: 0.5970560554414988, 1: 0.2992647886276245, 2: 0.5422919988632202, 59: 0.08624926209449768} {
		if got[i] != want {
			t.Errorf("step %d: %v, want %v", i, got[i], want)
		}
	}
}

func TestDemoDataShape(t *testing.T) {
	now := time.Date(2026, 12, 19, 8, 0, 0, 0, time.UTC)
	if n := len(demoTransactions(now)); n != 107 {
		t.Errorf("transactions: %d rows", n)
	}
	rows, splits := demoHistory(now)
	if len(rows) == 0 || len(splits) != 2 {
		t.Errorf("history: %d rows, %d splits", len(rows), len(splits))
	}
	// The newest history month is four months back; the split's second part is billed in the month after its purchase.
	if last := rows[len(rows)-1].Date; last >= "2026-09" {
		t.Errorf("history reaches %s", last)
	}
	if a := demoActivity(now); len(a) != 15 || a[0].ID != "demo-activity:1" {
		t.Errorf("activity: %d rows", len(a))
	}
}
