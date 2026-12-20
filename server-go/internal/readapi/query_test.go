package readapi

import (
	"net/url"
	"strings"
	"testing"
)

func parse(t *testing.T, qs string) (TxQuery, error) {
	t.Helper()
	v, err := url.ParseQuery(qs)
	if err != nil {
		t.Fatal(err)
	}
	return ParseTxQuery(v)
}

func TestTxQueryAcceptsWhatZodAccepts(t *testing.T) {
	q, err := parse(t, "from=2026-01-31&to=2026-02-28&account=a1&accounts=a,b,,c&merchant=Cafe&category=7&categories=1,2,,3&type=income&q=&investments=hide&limit=25&cursor=abc&other=ignored")
	if err != nil {
		t.Fatal(err)
	}
	if q.From != "2026-01-31" || q.Limit != 25 || q.Category != 7 || len(q.Accounts) != 3 || len(q.Categories) != 3 || q.Investments != "hide" || q.Type != "income" {
		t.Errorf("%+v", q)
	}
	if q, _ := parse(t, ""); q.Limit != 100 {
		t.Errorf("default limit %d", q.Limit)
	}
	if q, err := parse(t, "limit=%205%20"); err != nil || q.Limit != 5 { // Number(" 5 ") is 5
		t.Errorf("%+v %v", q, err)
	}
	if q, err := parse(t, "limit=1e2"); err != nil || q.Limit != 100 {
		t.Errorf("%+v %v", q, err)
	}
}

func TestTxQueryRefusesWhatZodRefuses(t *testing.T) {
	for _, qs := range []string{
		"from=2026-02-30", "from=", "to=2026-1-1", "limit=0", "limit=501", "limit=abc", "limit=1.5", "limit=", "limit=5&limit=6",
		"category=0", "category=-1", "category=", "categories=1,x", "categories=0", "investments=show", "type=bogus", "account=", "merchant=",
		"accounts=" + strings.Repeat("a,", 201), "q=" + strings.Repeat("x", 201), "cursor=" + strings.Repeat("x", 301),
	} {
		if _, err := parse(t, qs); err == nil || err.Error() != "Invalid transaction filter" {
			t.Errorf("%q: %v", qs, err)
		}
	}
}

func TestCursorRoundTrip(t *testing.T) {
	c, err := decodeCursor("MjAyNi0wMS0wMnxhYmM") // 2026-01-02|abc
	if err != nil || c.date != "2026-01-02" || c.id != "abc" {
		t.Fatalf("%+v %v", c, err)
	}
	for _, bad := range []string{"", "!!!", "bm9wZQ", "MjAyNi0wMS0wMnw"} { // "", "nope", "2026-01-02|"
		if _, err := decodeCursor(bad); err == nil || err.Error() != "Invalid cursor" {
			t.Errorf("%q: %v", bad, err)
		}
	}
}

func TestLikePatternEscapes(t *testing.T) {
	if got := likePattern(` 50%_off\ `); got != `%50\%\_off\\%` {
		t.Error(got)
	}
}
