package readapi

import (
	"encoding/json"
	"net/url"
	"testing"

	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

func TestPeriods(t *testing.T) {
	for _, c := range []struct{ date, interval, start, end, next string }{
		{"2026-02-17", "day", "2026-02-17", "2026-02-17", "2026-02-18"},
		{"2026-02-28", "day", "2026-02-28", "2026-02-28", "2026-03-01"},
		{"2024-02-29", "day", "2024-02-29", "2024-02-29", "2024-03-01"},
		{"2026-02-17", "month", "2026-02-01", "2026-02-28", "2026-03-01"},
		{"2024-02-17", "month", "2024-02-01", "2024-02-29", "2024-03-01"},
		{"2026-12-05", "month", "2026-12-01", "2026-12-31", "2027-01-01"},
		{"2026-05-20", "quarter", "2026-04-01", "2026-06-30", "2026-07-01"},
		{"2026-11-20", "quarter", "2026-10-01", "2026-12-31", "2027-01-01"},
		{"2026-06-15", "year", "2026-01-01", "2026-12-31", "2027-01-01"},
	} {
		s := periodStart(c.date, c.interval)
		if s != c.start || periodEnd(s, c.interval) != c.end || nextPeriod(s, c.interval) != c.next {
			t.Errorf("%v: got %s %s %s", c, s, periodEnd(s, c.interval), nextPeriod(s, c.interval))
		}
	}
}

func TestFillPeriodsMarksPartialAndFillsZeros(t *testing.T) {
	rows := map[string]seriesRow{"2026-01-01": {"10.00", "4.00", "6.00"}}
	got, _ := pgjson.Marshal(fillPeriods(rows, "2026-01-10", "2026-03-15", "month", true))
	want := `[{"start":"2026-01-01","end":"2026-01-31","income":"10.00","expenses":"4.00","net":"6.00","partial":true},` +
		`{"start":"2026-02-01","end":"2026-02-28","income":"0.00","expenses":"0.00","net":"0.00","partial":false},` +
		`{"start":"2026-03-01","end":"2026-03-31","income":"0.00","expenses":"0.00","net":"0.00","partial":true}]`
	if string(got) != want {
		t.Errorf("got  %s\nwant %s", got, want)
	}
	if n := len(fillPeriods(nil, "2000-01-01", "2026-01-01", "day", false)); n != maxPeriods {
		t.Errorf("a long range keeps the last %d periods, got %d", maxPeriods, n)
	}
}

func TestSavingsRateAndShareRoundHalfUpToOneDecimal(t *testing.T) {
	if savingsRate("0.00", "5.00") != nil || savingsRate("-3", "1") != nil {
		t.Error("no income, no rate")
	}
	for _, c := range []struct {
		income, net string
		want        float64
	}{{"1000.00", "250.00", 25}, {"3.00", "1.00", 33.3}, {"2000.00", "1.00", 0.1}, {"2000.00", "-1.00", -0.1}, {"3000.00", "1.00", 0}} {
		if got := savingsRate(c.income, c.net); got != c.want {
			t.Errorf("%v: %v", c, got)
		}
	}
	if shareOf("1.00", "0.00") != 0 || shareOf("1.00", "-5") != 0 {
		t.Error("a total that is not positive has no shares")
	}
	if got := shareOf("1.00", "8.00"); got != 12.5 {
		t.Errorf("%v", got)
	}
	if got := shareOf("1.00", "16.00"); got != 6.3 { // 6.25 rounds up
		t.Errorf("%v", got)
	}
	b, _ := pgjson.Marshal(obj("zero", shareOf("-0.01", "100.00")))
	if string(b) != `{"zero":0}` {
		t.Errorf("a share that rounds to -0 must print as 0: %s", b)
	}
}

func TestReportQuery(t *testing.T) {
	parse := func(qs string) (ReportQuery, error) { v, _ := url.ParseQuery(qs); return ParseReportQuery(v) }
	q, err := parse("")
	if err != nil || q.Interval != "month" || q.Type != "expense" {
		t.Fatalf("defaults %+v %v", q, err)
	}
	if q, err := parse("from=2026-01-01&to=2026-01-01&interval=quarter&type=income&accounts=a,b&categories=1,2&breakdownFrom=2026-01-02&today=2026-03-04"); err != nil || len(q.Accounts) != 2 || len(q.Categories) != 2 || q.Interval != "quarter" {
		t.Errorf("%+v %v", q, err)
	}
	for _, qs := range []string{"from=2026-02-02&to=2026-01-01", "breakdownFrom=2026-02-02&breakdownTo=2026-01-01", "from=2026-02-30", "interval=week", "type=transfer", "merchant=", "interval=day&interval=month", "categories=0"} {
		if _, err := parse(qs); err == nil || err.Error() != "Invalid report filter: use real dates, with the start not after the end" {
			t.Errorf("%q: %v", qs, err)
		}
	}
}

func TestNegativeZeroNeverPrintsMinus(t *testing.T) {
	var buf []byte
	buf, _ = pgjson.Marshal([]any{-0.0 * 1, float64(0)})
	var v []float64
	if err := json.Unmarshal(buf, &v); err != nil || string(buf) != "[0,0]" {
		t.Errorf("%s", buf)
	}
}
