// Package config reads and checks the environment, with the same rules and messages as server/lib/config.ts, plus
// the bind-address rule (HOST) that a native, non-Docker run needs.
package config

import (
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
	_ "time/tzdata" // IANA zones for SYNC_TIMEZONE, with no zoneinfo on the host

	"github.com/betty1116/moneyrill/server-go/internal/hosts"
)

type Version struct {
	Commit  string  `json:"commit"`
	BuiltAt *string `json:"builtAt"`
}

// tailName is this Mac's tailnet name once the built-in Tailscale (tsnet) is signed in; it is set while running, so the
// host and origin checks accept it. TAILSCALE_HOST (the `tailscale serve` setup) is the other way to name it.
var tailName atomic.Pointer[string]

// SetTailnetName records (or, with "", forgets) the name the built-in Tailscale serves on.
func SetTailnetName(name string) { n := strings.ToLower(strings.TrimSpace(name)); tailName.Store(&n) }

// TailscaleName is the name the host and origin checks accept besides localhost.
func (c *Config) TailscaleName() string {
	if c.TailscaleHost != "" {
		return c.TailscaleHost
	}
	if n := tailName.Load(); n != nil {
		return *n
	}
	return ""
}

type Config struct {
	AppEnv        string
	PlaidEnv      string // "sandbox" | "production"
	Production    bool
	Origin        string
	HasKeys       bool
	PlaidClientID string
	PlaidSecret   string
	RedirectURI   string
	AllowLan      bool
	TailscaleHost string
	TrustProxy    bool
	SyncCron      string
	SyncTimezone  string
	MarketData    bool
	Version       Version
	Host          string // address to listen on
	Port          int
	DatabaseURL   string
	KeyFile       string
	TokenKey      string // TOKEN_KEY: the key itself, instead of a file (the Mac app)
	UIDir         string // folder with the built web UI; empty = ./dist if present, else the embedded copy
}

var magicDNS = regexp.MustCompile(`^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$`)

// Load validates env (a lookup function, os.Getenv in main) and fails closed.
func Load(get func(string) string) (*Config, error) {
	or := func(key, def string) string {
		if v := get(key); v != "" {
			return v
		}
		return def
	}
	appEnv := or("APP_ENV", "staging")
	if appEnv != "staging" && appEnv != "production" {
		return nil, errors.New("APP_ENV must be staging or production")
	}
	want := "sandbox"
	if appEnv == "production" {
		want = "production"
	}
	plaidEnv := or("PLAID_ENV", want)
	if plaidEnv != want {
		return nil, errors.New("APP_ENV and PLAID_ENV do not match")
	}
	origin := or("PUBLIC_ORIGIN", "http://localhost:3002")
	u, err := url.Parse(origin)
	if err != nil || (u.Hostname() != "localhost" && u.Hostname() != "127.0.0.1") {
		return nil, errors.New("This deployment supports localhost only")
	}
	tz := or("SYNC_TIMEZONE", "America/Los_Angeles")
	if _, err := time.LoadLocation(tz); err != nil {
		return nil, errors.New("SYNC_TIMEZONE must be an IANA time zone such as America/New_York")
	}
	ts := strings.ToLower(strings.TrimSpace(get("TAILSCALE_HOST")))
	if ts != "" && !magicDNS.MatchString(ts) {
		return nil, errors.New("TAILSCALE_HOST must be this computer's MagicDNS name, such as my-mac.tail1234.ts.net")
	}
	cron := or("SYNC_CRON", "0 13 * * *")
	if len(strings.Fields(strings.TrimSpace(cron))) != 5 {
		return nil, errors.New("SYNC_CRON must be a five-field cron expression such as 0 13 * * *")
	}
	port := 3002
	if p := get("PORT"); p != "" {
		n, err := strconv.Atoi(p)
		if err != nil || n < 1 || n > 65535 {
			return nil, errors.New("PORT must be a number from 1 to 65535")
		}
		port = n
	}
	host := or("HOST", "127.0.0.1")
	if err := CheckBindAddress(host, get("IN_CONTAINER") == "true"); err != nil {
		return nil, err
	}
	var builtAt *string
	if b := get("BUILT_AT"); b != "" {
		builtAt = &b
	}
	return &Config{
		AppEnv: appEnv, PlaidEnv: plaidEnv, Production: appEnv == "production", Origin: origin,
		HasKeys: get("PLAID_CLIENT_ID") != "" && get("PLAID_SECRET") != "", PlaidClientID: get("PLAID_CLIENT_ID"), PlaidSecret: get("PLAID_SECRET"),
		RedirectURI: get("PLAID_REDIRECT_URI"),
		AllowLan:    get("ALLOW_LAN") == "true", TailscaleHost: ts, TrustProxy: get("TRUST_PROXY") == "true",
		SyncCron: cron, SyncTimezone: tz, MarketData: get("MARKET_DATA") != "off",
		Version: Version{Commit: or("COMMIT_SHA", "dev"), BuiltAt: builtAt},
		Host:    host, Port: port, DatabaseURL: get("DATABASE_URL"), KeyFile: or("KEY_FILE", "secrets/token.key"), TokenKey: get("TOKEN_KEY"), UIDir: get("UI_DIR"),
	}, nil
}

// CheckBindAddress is the project rule: listen only on loopback or a private-network address, never on every
// interface. A wildcard address is accepted only inside a container (IN_CONTAINER=true, set by the Dockerfile),
// where Compose publishes the port on 127.0.0.1 only.
func CheckBindAddress(host string, inContainer bool) error {
	if host == "localhost" {
		return nil
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return fmt.Errorf("HOST must be an IP address on this computer, such as 127.0.0.1 (got %q)", host)
	}
	switch {
	case ip.IsUnspecified():
		if inContainer {
			return nil
		}
		return errors.New("HOST must not be 0.0.0.0 or :: (every network interface): use 127.0.0.1 or this computer's private-network address")
	case ip.IsLoopback():
		return nil
	case ip.Is4() && hosts.IsPrivateAddress(ip.String()):
		return nil
	}
	return errors.New("HOST must be 127.0.0.1 or a private-network address (10.x, 172.16-31.x, 192.168.x)")
}

// ListenAddr is HOST:PORT, bracketing IPv6.
func (c *Config) ListenAddr() string { return net.JoinHostPort(c.Host, strconv.Itoa(c.Port)) }
