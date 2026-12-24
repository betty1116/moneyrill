package db

import (
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

func TestConvertMatchesNodePostgres(t *testing.T) {
	cases := []struct {
		oid  uint32
		in   string
		want string
	}{
		{16, "t", `true`},
		{23, "42", `42`},
		{20, "9007199254740993", `"9007199254740993"`}, // bigint: string, never rounded
		{1700, "1234.500", `"1234.500"`},               // numeric keeps its digits
		{701, "1.5", `1.5`},
		{25, `a "quoted" <b>`, `"a \"quoted\" <b>"`},
		{1082, "2026-03-01", `"2026-03-01T00:00:00.000Z"`},
		{1184, "2026-03-01 10:20:30.5+00", `"2026-03-01T10:20:30.500Z"`},
		{1184, "2026-03-01 12:20:30+02", `"2026-03-01T10:20:30.000Z"`},
		{25, "line\u2028sep", "\"line\u2028sep\""},
		{3802, `{"a":  [1, 2]}`, `{"a":[1,2]}`},
	}
	for _, c := range cases {
		v, err := convert(c.oid, []byte(c.in))
		if err != nil {
			t.Fatalf("%d %q: %v", c.oid, c.in, err)
		}
		b, _ := pgjson.Marshal(v)
		if string(b) != c.want {
			t.Errorf("oid %d %q: got %s, want %s", c.oid, c.in, b, c.want)
		}
	}
	if v, _ := convert(25, nil); v != nil {
		t.Error("NULL must stay null")
	}
	if _, err := convert(2951, []byte("x")); err == nil {
		t.Error("an unknown type must fail loudly rather than guess")
	}
}
