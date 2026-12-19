package auth

import "testing"

// Cases ported from tests/auth.test.ts.
func TestCookies(t *testing.T) {
	if got := ReadCookie("a=1; sw_session=abc%20d; b=2", "sw_session"); got != "abc d" {
		t.Fatal(got)
	}
	if ReadCookie("", "sw_session") != "" || ReadCookie("x=1", "sw_session") != "" {
		t.Fatal("absent")
	}
	if ReadCookie("sw_session=%zz", "sw_session") != "" {
		t.Fatal("a bad escape must not authenticate")
	}
	c := SessionCookie("tok", false)
	for _, want := range []string{"HttpOnly", "SameSite=Strict"} {
		if !contains(c, want) {
			t.Errorf("%q lacks %s", c, want)
		}
	}
	if contains(c, "Secure") || !contains(SessionCookie("tok", true), "Secure") {
		t.Error("Secure only when asked")
	}
}

func contains(s, sub string) bool {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return true
		}
	}
	return false
}
