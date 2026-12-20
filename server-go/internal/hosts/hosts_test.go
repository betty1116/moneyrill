package hosts

import "testing"

// Cases ported from tests/hosts.test.ts.
func TestPrivateAddresses(t *testing.T) {
	for _, ok := range []string{"192.168.1.20", "10.0.0.5", "172.16.4.2", "172.31.255.1", "macbook.local"} {
		if !IsPrivateAddress(ok) {
			t.Errorf("%s should be private", ok)
		}
	}
	for _, no := range []string{"8.8.8.8", "172.32.0.1", "192.169.1.1", "300.1.1.1", "example.com", ""} {
		if IsPrivateAddress(no) {
			t.Errorf("%s should not be private", no)
		}
	}
}

func TestOnlyLocalhostUnlessLan(t *testing.T) {
	cases := []struct {
		host string
		lan  bool
		want bool
	}{
		{"localhost:3003", false, true}, {"127.0.0.1:3003", false, true},
		{"192.168.1.20:3003", false, false}, {"192.168.1.20:3003", true, true},
		{"evil.example", true, false}, {"", true, false},
	}
	for _, c := range cases {
		if got := IsAllowedHost(c.host, c.lan, ""); got != c.want {
			t.Errorf("IsAllowedHost(%q, %v) = %v", c.host, c.lan, got)
		}
	}
}

func TestOrigins(t *testing.T) {
	cfg := "http://localhost:3003"
	cases := []struct {
		origin, host string
		lan, want    bool
	}{
		{"http://localhost:3003", "localhost:3003", false, true},
		{"http://192.168.1.20:3003", "192.168.1.20:3003", false, false},
		{"http://192.168.1.20:3003", "192.168.1.20:3003", true, true},
		{"http://192.168.1.99:3003", "192.168.1.20:3003", true, false},
		{"https://evil.example", "192.168.1.20:3003", true, false},
	}
	for _, c := range cases {
		if got := IsAllowedOrigin(c.origin, c.host, cfg, c.lan, ""); got != c.want {
			t.Errorf("IsAllowedOrigin(%q, %q, lan=%v) = %v", c.origin, c.host, c.lan, got)
		}
	}
}

func TestTailscaleNameOnlyWhenConfiguredAndOverHTTPS(t *testing.T) {
	ts, cfg := "my-mac.tail1234.ts.net", "http://localhost:3003"
	checks := map[string]bool{
		"host unset":            IsAllowedHost(ts, true, ""),
		"host set":              IsAllowedHost(ts, false, ts),
		"host upper case":       IsAllowedHost("MY-MAC.tail1234.ts.net", false, ts),
		"other mac":             IsAllowedHost("other-mac.tail1234.ts.net", false, ts),
		"lan address":           IsAllowedHost("192.168.1.20", false, ts),
		"origin unset":          IsAllowedOrigin("https://"+ts, ts, cfg, true, ""),
		"origin https":          IsAllowedOrigin("https://"+ts, ts, cfg, false, ts),
		"origin http":           IsAllowedOrigin("http://"+ts, ts, cfg, false, ts),
		"origin evil":           IsAllowedOrigin("https://evil.example", ts, cfg, false, ts),
		"origin with evil host": IsAllowedOrigin("https://"+ts, "evil.example", cfg, false, ts),
	}
	want := map[string]bool{
		"host unset": false, "host set": true, "host upper case": true, "other mac": false, "lan address": false,
		"origin unset": false, "origin https": true, "origin http": false, "origin evil": false, "origin with evil host": false,
	}
	for k, got := range checks {
		if got != want[k] {
			t.Errorf("%s: got %v, want %v", k, got, want[k])
		}
	}
}
