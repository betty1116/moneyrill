package writeapi

import "testing"

func TestAmounts(t *testing.T) {
	for _, c := range []struct {
		name string
		got  bool
		want bool
	}{
		{"required 12.5", requiredAmount("12.5"), true},
		{"required number", requiredAmount(12.5), true},
		{"required empty", requiredAmount(""), false},
		{"required blank is 0", requiredAmount("  "), true}, // Number("  ") is 0
		{"required text", requiredAmount("abc"), false},
		{"required Infinity", requiredAmount("Infinity"), false},
		{"required bool", requiredAmount(true), false},
		{"required null", requiredAmount(nil), false},
		{"money 12.50", moneyAmount("12.50"), true},
		{"money 12.505", moneyAmount("12.505"), false},
		{"money 0", moneyAmount(0.0), false},
		{"money -1", moneyAmount("-1"), false},
		{"money 13 digits", moneyAmount("1234567890123"), false},
		{"money padded", moneyAmount(" 5 "), true},
		{"holding 8 decimals", holdingNumber("1.12345678", false), true},
		{"holding 9 decimals", holdingNumber("1.123456789", false), false},
		{"holding zero price", holdingNumber(0.0, true), true},
		{"holding zero quantity", holdingNumber("0", false), false},
	} {
		if c.got != c.want {
			t.Errorf("%s: got %v", c.name, c.got)
		}
	}
}

func TestJSString(t *testing.T) {
	for in, want := range map[any]string{12.0: "12", 12.5: "12.5", 0.1: "0.1", "x": "x", true: "true", -5.25: "-5.25"} {
		if got := jsString(in); got != want {
			t.Errorf("%v: %s, want %s", in, got, want)
		}
	}
}

func TestHelpers(t *testing.T) {
	if s, ok := trimmed("  hi ", 5); !ok || s != "hi" {
		t.Error("trim")
	}
	if _, ok := trimmed("   ", 5); ok {
		t.Error("blank")
	}
	if _, ok := trimmed("toolong", 3); ok {
		t.Error("too long")
	}
	if _, ok := trimmed(5.0, 3); ok {
		t.Error("not a string")
	}
	if _, ok := posInt(1.5); ok {
		t.Error("1.5")
	}
	if n, ok := posInt(7.0); !ok || n != 7 {
		t.Error("7")
	}
	if _, ok := posInt(0.0); ok {
		t.Error("0")
	}
	if !onlyKeys(obj{"a": 1}, "a", "b") || onlyKeys(obj{"c": 1}, "a") {
		t.Error("onlyKeys")
	}
	if id := uuid4(); len(id) != 36 || id[14] != '4' {
		t.Errorf("uuid %s", id)
	}
}
