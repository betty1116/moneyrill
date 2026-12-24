package pgjson

import "testing"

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
