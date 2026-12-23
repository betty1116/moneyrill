package config

import (
	"strings"
	"testing"
)

func env(kv ...string) func(string) string {
	m := map[string]string{}
	for i := 0; i+1 < len(kv); i += 2 {
		m[kv[i]] = kv[i+1]
	}
	return func(k string) string { return m[k] }
}

func TestEnvironmentPairingFailsClosed(t *testing.T) {
	c, err := Load(env())
	if err != nil || c.PlaidEnv != "sandbox" {
		t.Fatalf("defaults: %v %+v", err, c)
	}
	c, err = Load(env("APP_ENV", "production", "PLAID_ENV", "production"))
	if err != nil || !c.Production {
		t.Fatalf("production: %v", err)
	}
	for _, bad := range [][]string{
		{"APP_ENV", "staging", "PLAID_ENV", "production"},
		{"APP_ENV", "production", "PLAID_ENV", "sandbox"},
		{"APP_ENV", "unexpected"},
	} {
		if _, err := Load(env(bad...)); err == nil {
			t.Errorf("%v should fail", bad)
		}
	}
}

func TestTailscaleHostMustBeMagicDNS(t *testing.T) {
	c, _ := Load(env())
	if c.TailscaleHost != "" {
		t.Fatal("default should be empty")
	}
	c, err := Load(env("TAILSCALE_HOST", "My-Mac.tail1234.ts.net"))
	if err != nil || c.TailscaleHost != "my-mac.tail1234.ts.net" {
		t.Fatalf("%v %v", err, c)
	}
	for _, bad := range []string{"example.com", "100.64.0.1", "*.tail1234.ts.net", "ts.net", "a.b.ts.net.evil.com"} {
		if _, err := Load(env("TAILSCALE_HOST", bad)); err == nil {
			t.Errorf("%q should fail", bad)
		}
	}
}

func TestLocalhostOriginOnlyAndCronAndZone(t *testing.T) {
	if _, err := Load(env("PUBLIC_ORIGIN", "https://example.com")); err == nil {
		t.Error("a public origin must fail")
	}
	if _, err := Load(env("SYNC_CRON", "* * *")); err == nil {
		t.Error("a short cron must fail")
	}
	if _, err := Load(env("SYNC_TIMEZONE", "Mars/Olympus")); err == nil {
		t.Error("an unknown zone must fail")
	}
	if _, err := Load(env("SYNC_TIMEZONE", "America/New_York")); err != nil {
		t.Error(err)
	}
}

func TestScheduleMarketDataAndProxyDefaults(t *testing.T) {
	c, err := Load(env())
	if err != nil || c.SyncCron != "0 13 * * *" || c.SyncTimezone != "America/Los_Angeles" || !c.MarketData || c.TrustProxy {
		t.Errorf("defaults: %+v %v", c, err)
	}
	c, err = Load(env("SYNC_CRON", "30 6 * * *", "SYNC_TIMEZONE", "Europe/Berlin", "MARKET_DATA", "off", "TRUST_PROXY", "true"))
	if err != nil || c.SyncCron != "30 6 * * *" || c.SyncTimezone != "Europe/Berlin" || c.MarketData || !c.TrustProxy {
		t.Errorf("set: %+v %v", c, err)
	}
}

// The project rule: listen only on localhost or a private-network address, never on every interface.
func TestBindAddressRule(t *testing.T) {
	ok := []string{"127.0.0.1", "127.0.0.2", "::1", "localhost", "192.168.1.20", "10.0.0.5", "172.16.4.2"}
	bad := []string{"0.0.0.0", "::", "8.8.8.8", "172.32.0.1", "100.64.0.1", "example.com", "*", "192.168.1.256"}
	for _, h := range ok {
		if err := CheckBindAddress(h, false); err != nil {
			t.Errorf("%s should be allowed: %v", h, err)
		}
	}
	for _, h := range bad {
		if err := CheckBindAddress(h, false); err == nil {
			t.Errorf("%s must be refused", h)
		}
	}
	// A wildcard is for containers only (Compose publishes the port on 127.0.0.1), and nothing else widens.
	if err := CheckBindAddress("0.0.0.0", true); err != nil {
		t.Errorf("a container may bind 0.0.0.0: %v", err)
	}
	if err := CheckBindAddress("8.8.8.8", true); err == nil {
		t.Error("a container still may not bind a public address")
	}
	if _, err := Load(env("HOST", "0.0.0.0")); err == nil || !strings.Contains(err.Error(), "HOST") {
		t.Errorf("Load must refuse 0.0.0.0 outside a container: %v", err)
	}
	if c, err := Load(env("HOST", "0.0.0.0", "IN_CONTAINER", "true")); err != nil || c.Host != "0.0.0.0" {
		t.Errorf("container: %v", err)
	}
	if c, _ := Load(env()); c.Host != "127.0.0.1" || c.ListenAddr() != "127.0.0.1:3002" {
		t.Errorf("default must be loopback, got %s", c.ListenAddr())
	}
}
