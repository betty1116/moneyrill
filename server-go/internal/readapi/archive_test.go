package readapi

import "testing"

func TestCSVCellDefusesFormulasButKeepsNumbers(t *testing.T) {
	for _, c := range []struct {
		in   any
		want string
	}{
		{"Checking", `"Checking"`},
		{nil, `""`},
		{"=SUM(1,2)", `"'=SUM(1,2)"`},
		{"+cmd", `"'+cmd"`},
		{"@x", `"'@x"`},
		{"-5 off", `"'-5 off"`},
		{"-", `"'-"`},
		{"-12.50", `"-12.50"`}, // a negative balance is a number, not a formula
		{"+3", `"+3"`},
		{`He said "hi", ok`, `"He said ""hi"", ok"`},
		{int64(7), `"7"`},
	} {
		if got := csvCell(c.in); got != c.want {
			t.Errorf("%v: %s, want %s", c.in, got, c.want)
		}
	}
}
