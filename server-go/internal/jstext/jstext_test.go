package jstext

import "testing"

func TestTrimLenPrefix(t *testing.T) {
	if Trim("\u00a0\ufeff a b \u2003\n") != "a b" || Trim("\u0085x") != "\u0085x" {
		t.Error("trim")
	}
	if Len("a😀") != 3 || Prefix("ab😀c", 3) != "ab" || Prefix("ab😀c", 4) != "ab😀" || Prefix("abc", 9) != "abc" {
		t.Error("len/prefix")
	}
}
