package monarch

import (
	"reflect"
	"testing"
)

func TestParseCSV(t *testing.T) {
	got, err := ParseCSV("\ufeffa,\"b,\"\"c\"\"\nd\",e\r\n\r\n x ,y\r\n,\n")
	want := [][]string{{"a", "b,\"c\"\nd", "e"}, {" x ", "y"}, {"", ""}}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Errorf("%q %v", got, err)
	}
	if _, err := ParseCSV(`a,"open`); err == nil || err.Error() != "The file has a quote that is never closed" {
		t.Error(err)
	}
}

func TestMaskOf(t *testing.T) {
	for in, want := range map[string]string{
		"Rewards Card (...1111)": "1111", "Checking (....0042) ": "0042", "Apple Card": "", "Plan (...77)": "", "X (a) (1234)": "1234", "Y (abc)": "",
	} {
		if got := MaskOf(in); got != want {
			t.Errorf("%q: %q, want %q", in, got, want)
		}
	}
}

func TestNegateAndDates(t *testing.T) {
	for in, want := range map[string]string{"5": "-5", "-5": "5", ".5": "-0.5", "1.50": "-1.5", "007": "-7", "0": "0", "-0.00": "0", "12345678901234567890.1200": "-12345678901234567890.12"} {
		if got := negate(in); got != want {
			t.Errorf("%q: %q, want %q", in, got, want)
		}
	}
	for in, want := range map[string]bool{"2024-02-29": true, "2023-02-29": false, "2024-13-01": false, "0050-01-01": false, "2024-1-1": false} {
		if realDate(in) != want {
			t.Errorf("%s", in)
		}
	}
}

func TestParseMonarchCSV(t *testing.T) {
	head := "Date,Merchant,Category,Account,Original Statement,Notes,Amount,Id\n"
	rows, bad, err := ParseMonarchCSV(head +
		"2024-01-02,Shop,Food,Card (...1111),SHOP 1,hi,\"$1,234.50\",a1\n" +
		"2024-01-03,Shop,Food,Card (...1111),SHOP 1,hi,abc,a2\n" +
		"2024-01-04,Shop,Food\n")
	if err != nil || len(rows) != 1 || !reflect.DeepEqual(bad, []int{3, 4}) || rows[0].Amount != "-1234.5" || rows[0].Line != 2 {
		t.Errorf("%+v %v %v", rows, bad, err)
	}
	if _, _, err := ParseMonarchCSV("a,b\n"); err == nil || err.Error() != `This does not look like a Monarch export: no "Date" column` {
		t.Error(err)
	}
	if _, _, err := ParseMonarchCSV(""); err == nil || err.Error() != "The file is empty" {
		t.Error(err)
	}
}

func TestPlan(t *testing.T) {
	id := func(n int64) *int64 { return &n }
	in := Input{
		Today:      "2026-06-01",
		Accounts:   []LocalAccount{{"a1", "Card", "Bank", "1111"}},
		Plaid:      []PlaidRow{{"p1", "a1", "2026-03-10", "10.00000000", nil, ""}, {"p2", "a1", "2026-03-11", "7", id(5), "mine"}},
		Categories: map[string]int64{"food": 3}, ImportedIDs: map[string]bool{"seen": true},
		Rows: []Row{
			{Line: 2, Date: "2025-12-01", Merchant: "Old", Category: "Food", Account: "Card (...1111)", Amount: "4", ID: "old"},
			{Line: 3, Date: "2026-03-12", Category: "Brand New", Account: "Card (...1111)", Notes: "n", Amount: "10", ID: "m1"},
			{Line: 4, Date: "2026-03-11", Category: "Food", Account: "Card (...1111)", Notes: "n", Amount: "7.0", ID: "m2"},
			{Line: 5, Date: "2026-04-01", Account: "Card (...1111)", Amount: "99", ID: "none"},
			{Line: 6, Date: "2026-12-01", Account: "Card (...1111)", Amount: "1", ID: "future"},
			{Line: 7, Date: "2025-11-01", Account: "Card (...1111)", Amount: "1", ID: "seen"},
			{Line: 8, Date: "2025-11-01", Account: "Elsewhere", Amount: "1", ID: "x"},
		},
	}
	p := MakePlan(in)
	want := Totals{Rows: 7, NotBankOrCard: 1, ToImport: 1, ToMerge: 1, KeptYours: 1, LeftOut: 1, AlreadyImported: 1}
	if p.Totals != want || p.FutureRows != 1 || len(p.Insert) != 1 || len(p.Merge) != 1 || p.Insert[0].Name != "Old" || *p.Insert[0].CategoryID != 3 {
		t.Fatalf("%+v", p)
	}
	if p.Merge[0].ID != "p1" || *p.Merge[0].NewCategory != "Brand New" || len(p.NewCategories) != 1 || p.NewCategories[0].Income {
		t.Errorf("%+v", p.Merge)
	}
}
