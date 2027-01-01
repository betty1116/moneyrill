// Package demo is what the public demo server (src/demo) adds to the API: it turns off what a visitor must not do.
package demo

import (
	"io"
	"net/http"
	"path"
	"strings"
)

const off = `{"error":"This is turned off in the demo"}`

// blocked says whether the demo refuses a path, whatever the method: the passphrase is the deployment's, and there is no bank to
// connect. An import would replace what the next visitor sees.
func blocked(p string) bool {
	p = strings.ToLower(path.Clean("/" + p))
	switch p {
	case "/api/auth/setup", "/api/auth/passphrase", "/api/link", "/api/exchange", "/api/sandbox-samples", "/api/import":
		return true
	}
	for _, under := range []string{"/api/connections", "/plaid"} {
		if p == under || strings.HasPrefix(p, under+"/") {
			return true
		}
	}
	return false
}

// Guard answers 403 for what the demo turns off. It decides on the decoded path, as the routes do.
func Guard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if blocked(r.URL.Path) {
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Cache-Control", "no-store")
			w.WriteHeader(http.StatusForbidden)
			io.WriteString(w, off) //nolint:errcheck
			return
		}
		next.ServeHTTP(w, r)
	})
}
