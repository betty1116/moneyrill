package rules

import "testing"

func s(v string) *string { return &v }

func TestMatches(t *testing.T) {
	row := Input{Merchant: "  The Corner Bistro ", Statement: "POS 1234", Amount: "21.75", AccountID: "a1"}
	for _, c := range []struct {
		name string
		c    Conditions
		cat  int64
		want bool
	}{
		{"empty matches nothing", Conditions{}, 1, false},
		{"contains, trimmed and case-folded", Conditions{Merchant: &TextMatch{"contains", []string{" CORNER"}}}, 1, true},
		{"equals", Conditions{Merchant: &TextMatch{"equals", []string{"the corner bistro"}}}, 1, true},
		{"starts_with", Conditions{Merchant: &TextMatch{"starts_with", []string{"corner"}}}, 1, false},
		{"an empty word never matches", Conditions{Merchant: &TextMatch{"contains", []string{"", "  "}}}, 1, false},
		{"debit over", Conditions{Amount: &AmountMatch{"debit", "gt", "20", nil}}, 1, true},
		{"credit does not match money out", Conditions{Amount: &AmountMatch{"credit", "gt", "1", nil}}, 1, false},
		{"between in either order", Conditions{Amount: &AmountMatch{"debit", "between", "30", s("20")}}, 1, true},
		{"eq is exact", Conditions{Amount: &AmountMatch{"debit", "eq", "21.750", nil}}, 1, true},
		{"category must be the current one", Conditions{Categories: []int64{2}}, 1, false},
		{"account", Conditions{Accounts: []string{"a1"}, Statement: &TextMatch{"contains", []string{"pos"}}}, 1, true},
		{"every condition must hold", Conditions{Accounts: []string{"a2"}, Statement: &TextMatch{"contains", []string{"pos"}}}, 1, false},
	} {
		if got := Matches(c.c, row, c.cat); got != c.want {
			t.Errorf("%s: %v", c.name, got)
		}
	}
}

func TestResolveLaterWinsAndSeesEarlierCategory(t *testing.T) {
	id := func(n int64) *int64 { return &n }
	row := Input{Merchant: "Shop", Amount: "5", AccountID: "a"}
	defs := []Def{
		{id(1), Conditions{Merchant: &TextMatch{"contains", []string{"shop"}}}, 10},
		{id(2), Conditions{Categories: []int64{10}}, 20},
		{id(3), Conditions{Merchant: &TextMatch{"contains", []string{"nope"}}}, 30},
	}
	got := Resolve(defs, row, 1)
	if got == nil || *got.RuleID != 2 || got.CategoryID != 20 {
		t.Fatalf("%+v", got)
	}
	if Resolve(defs[2:], row, 1) != nil {
		t.Error("no match must give nil")
	}
}
