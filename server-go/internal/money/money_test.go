package money

import "testing"

func TestStoredFormat(t *testing.T) {
	for _, c := range []struct {
		in     string
		store  func(Dec) string
		stored string
	}{
		{"12.34", Amount, "12.34000000"},
		{"-12.345678905", Amount, "-12.34567891"}, // halves away from zero, as numeric(24,8) did
		{"12.345678905", Amount, "12.34567891"},
		{"12.3456789049", Amount, "12.34567890"},
		{"-0.000000001", Amount, "0.00000000"}, // no negative zero
		{"9999999999999999.99999999", Amount, "9999999999999999.99999999"},
		{"1e3", Amount, "1000.00000000"},
		{"0.1234567890125", Quantity, "0.123456789013"},
		{"101.5", Level, "101.5000000000"},
	} {
		d, err := Parse(c.in)
		if got := c.store(d); err != nil || got != c.stored {
			t.Errorf("%s: %s %v, want %s", c.in, got, err, c.stored)
		}
	}
	if _, err := Parse("12,34"); err == nil {
		t.Error("a comma is not a number")
	}
}

func TestSumsAreExact(t *testing.T) {
	if got := Float(0.1).Add(Float(0.2)); got.String() != "0.3" {
		t.Error(got)
	}
	var sum Dec
	for range 1000 {
		sum = sum.Add(Float(-0.1))
	}
	if got := Amount(sum); got != "-100.00000000" {
		t.Error(got)
	}
}
