// Package httpapi is the HTTP surface. This first slice has the guards every /api request passes (Host, Origin,
// cross-site, no-store, security headers) and GET /api/health; the other routes of server/routes/* follow.
package httpapi

import (
	"encoding/json"
	"net/http"
	"strings"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/auth"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/hosts"
)

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

// New builds the handler: guards (Host, Origin), then the sign-in gate, then the routes.
func New(cfg *config.Config, svc *auth.Service) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]any{"ok": true, "mode": cfg.PlaidEnv, "version": cfg.Version})
	})
	authRoutes(mux, cfg, svc)
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 404, map[string]string{"error": "Unknown endpoint"})
	})
	return guard(cfg, gate(svc, mux))
}

func guard(cfg *config.Config, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		h.Set("Cross-Origin-Opener-Policy", "same-origin")
		if strings.HasPrefix(r.URL.Path, "/api/") {
			h.Set("Cache-Control", "no-store")
			if !hosts.IsAllowedHost(r.Host, cfg.AllowLan, cfg.TailscaleHost) {
				writeJSON(w, 403, map[string]string{"error": "Local access only"})
				return
			}
			if o := r.Header.Get("Origin"); o != "" && !hosts.IsAllowedOrigin(o, r.Host, cfg.Origin, cfg.AllowLan, cfg.TailscaleHost) {
				writeJSON(w, 403, map[string]string{"error": "Origin not allowed"})
				return
			}
			if r.Header.Get("Sec-Fetch-Site") == "cross-site" {
				writeJSON(w, 403, map[string]string{"error": "Origin not allowed"})
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

// LogRequests is an access log with the route only: never query strings, cookies or bodies.
func LogRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		next.ServeHTTP(w, r)
		if strings.HasPrefix(r.URL.Path, "/api/") && r.URL.Path != "/api/health" {
			applog.Info("request", applog.Fields{"method": r.Method, "route": r.URL.Path})
		}
	})
}
