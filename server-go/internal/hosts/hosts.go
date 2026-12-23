// Package hosts decides which Host headers and Origins the API accepts: local only, unless LAN mode or a Tailscale
// name is switched on. Port of server/lib/hosts.ts.
package hosts

import (
	"regexp"
	"strconv"
	"strings"
)

var (
	ipv4  = regexp.MustCompile(`^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$`)
	dotLo = regexp.MustCompile(`(?i)^[a-z0-9-]+(\.[a-z0-9-]+)*\.local$`)
)

func isLocal(host string) bool { return host == "localhost" || host == "127.0.0.1" }

// IsPrivateAddress is true for 10/8, 172.16/12, 192.168/16 and *.local names.
func IsPrivateAddress(host string) bool {
	if m := ipv4.FindStringSubmatch(host); m != nil {
		var n [4]int
		for i := 0; i < 4; i++ {
			n[i], _ = strconv.Atoi(m[i+1])
			if n[i] > 255 {
				return false
			}
		}
		a, b := n[0], n[1]
		return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168)
	}
	return dotLo.MatchString(host)
}

func hostOnly(header string) string {
	return strings.ToLower(strings.SplitN(header, ":", 2)[0])
}

// IsAllowedHost: localhost, a private address in LAN mode, or the configured Tailscale name.
func IsAllowedHost(hostHeader string, allowLan bool, tailscaleHost string) bool {
	host := hostOnly(hostHeader)
	return isLocal(host) ||
		(allowLan && IsPrivateAddress(host)) ||
		(tailscaleHost != "" && host == tailscaleHost)
}

// IsAllowedOrigin: the configured origin, or the same site the request came to (http in LAN mode, https on the
// Tailscale name, where `tailscale serve` terminates HTTPS and keeps the Host).
func IsAllowedOrigin(origin, hostHeader, configured string, allowLan bool, tailscaleHost string) bool {
	if origin == configured || origin == strings.Replace(configured, "localhost", "127.0.0.1", 1) {
		return true
	}
	if allowLan && IsAllowedHost(hostHeader, true, "") && origin == "http://"+hostHeader {
		return true
	}
	return tailscaleHost != "" && IsAllowedHost(hostHeader, false, tailscaleHost) && origin == "https://"+hostHeader
}
