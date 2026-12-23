package pgjson

import (
	"context"
	"os"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"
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
		b, _ := Marshal(v)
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

func TestRowsKeepColumnOrderAndRepeatedNames(t *testing.T) {
	var r Row
	r.Set("b", int64(1))
	r.Set("a", "x")
	r.Set("b", int64(2)) // like a JS object: first position, last value
	b, _ := Rows{r}.MarshalJSON()
	if string(b) != `[{"b":2,"a":"x"}]` {
		t.Fatal(string(b))
	}
	if e, _ := (Rows{}).MarshalJSON(); string(e) != `[]` {
		t.Fatal(string(e))
	}
}

func TestQueryAgainstDatabase(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	rows, err := Query(ctx, pool, `SELECT 1::int4 AS i, 2::int8 AS big, 3.10::numeric AS n, 'x'::text AS t, DATE '2026-02-03' AS d,
	  '2026-02-03 04:05:06.789+00'::timestamptz AS ts, '{"k":[1]}'::jsonb AS j, NULL::text AS nothing, true AS ok, 'it''s' AS q`)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := rows.MarshalJSON()
	want := `[{"i":1,"big":"2","n":"3.10","t":"x","d":"2026-02-03T00:00:00.000Z","ts":"2026-02-03T04:05:06.789Z","j":{"k":[1]},"nothing":null,"ok":true,"q":"it's"}]`
	if string(b) != want {
		t.Fatalf("got  %s\nwant %s", b, want)
	}
}
