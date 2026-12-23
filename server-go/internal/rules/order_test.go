package rules

import "testing"

func TestTextAndAmountConditions(t *testing.T) {
	pay := Input{Merchant: "VMware Inc", Statement: "VMWARE PAYROLL 1234", Amount: "-2500.00", AccountID: "a1"}
	spend, zero := pay, pay
	spend.Amount, zero.Amount = "12.50", "0"
	text := func(op string, values ...string) *TextMatch { return &TextMatch{op, values} }
	amount := func(dir, op, v string) Conditions { return Conditions{Amount: &AmountMatch{dir, op, v, nil}} }
	for _, c := range []struct {
		name string
		c    Conditions
		in   Input
		want bool
	}{
		{"any one value is enough", Conditions{Merchant: text("contains", "nope", "WARE")}, pay, true},
		{"equals is the whole text", Conditions{Merchant: text("equals", "vmware")}, pay, false},
		{"starts with", Conditions{Merchant: text("starts_with", "vm")}, pay, true},
		{"the statement", Conditions{Statement: text("contains", "payroll")}, pay, true},
		{"is not the merchant", Conditions{Merchant: text("contains", "payroll")}, pay, false},
		{"money in is a credit", amount("credit", "gt", "0"), pay, true},
		{"and not a debit", amount("debit", "gt", "0"), pay, false},
		{"just over", amount("debit", "gt", "12.49"), spend, true},
		{"not over itself", amount("debit", "gt", "12.50"), spend, false},
		{"under", amount("debit", "lt", "13"), spend, true},
		{"exactly zero is neither", amount("debit", "gt", "-1"), zero, false},
		{"every condition must hold", Conditions{Merchant: text("contains", "vmware"), Accounts: []string{"a2"}}, pay, false},
		{"any of the accounts", Conditions{Merchant: text("contains", "vmware"), Accounts: []string{"a1", "a2"}}, pay, true},
	} {
		if got := Matches(c.c, c.in, 1); got != c.want {
			t.Errorf("%s: %v", c.name, got)
		}
	}
}

func TestRulesRunInOrder(t *testing.T) {
	id := func(n int64) *int64 { return &n }
	vm := Conditions{Merchant: &TextMatch{"contains", []string{"vmware"}}}
	defs := []Def{{id(1), vm, 10}, {id(2), vm, 20}, {id(3), Conditions{Categories: []int64{10}}, 30}, {id(4), Conditions{Categories: []int64{99}}, 40}}
	row, other := Input{Merchant: "VMware Inc", Amount: "1", AccountID: "a"}, Input{Merchant: "Other", Amount: "1", AccountID: "a"}
	for _, c := range []struct {
		name  string
		defs  []Def
		in    Input
		start int64
		rule  int64
	}{
		{"rule 2 replaced the category rule 3 looks for", defs, row, 5, 2},
		{"rule 3 sees what rule 1 left", []Def{defs[0], defs[2]}, row, 5, 3},
		{"nothing matches", defs, other, 5, 0},
		{"the starting category counts", defs[3:], row, 99, 4},
	} {
		got := Resolve(c.defs, c.in, c.start)
		if (got == nil) != (c.rule == 0) || got != nil && *got.RuleID != c.rule {
			t.Errorf("%s: %+v", c.name, got)
		}
	}
}
