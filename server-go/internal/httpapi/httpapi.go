// Package httpapi is the HTTP surface. This first slice has the guards every /api request passes (Host, Origin,
// cross-site, no-store, security headers) and GET /api/health; the other routes of server/routes/* follow.
package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/auth"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/hosts"
	"github.com/betty1116/moneyrill/server-go/internal/overview"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
	"github.com/betty1116/moneyrill/server-go/internal/readapi"
	"github.com/betty1116/moneyrill/server-go/internal/syncer"
	"github.com/betty1116/moneyrill/server-go/internal/writeapi"
)

// Deps is what the routes use: sign-in, the database, and the built web UI (nil when not built).
type Deps struct {
	Auth *auth.Service
	DB   *pgxpool.Pool
	UI   fs.FS
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	// Like JSON.stringify: no HTML escaping and no trailing newline.
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(v)
	w.Write(bytes.TrimSuffix(b.Bytes(), []byte("\n"))) //nolint:errcheck
}

// New builds the handler: guards (Host, Origin), then the sign-in gate, then the routes.
func New(cfg *config.Config, d Deps) http.Handler {
	svc := d.Auth
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, struct {
			OK      bool           `json:"ok"`
			Mode    string         `json:"mode"`
			Version config.Version `json:"version"`
		}{true, cfg.PlaidEnv, cfg.Version})
	})
	authRoutes(mux, cfg, svc)
	mux.HandleFunc("GET /api/overview", func(w http.ResponseWriter, r *http.Request) {
		res, err := overview.Build(r.Context(), d.DB, cfg)
		if err != nil {
			fail(w, r, err)
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		if err := res.WriteJSON(w); err != nil {
			applog.Warn("request.failed", applog.Fields{"method": r.Method, "route": r.URL.Path, "code": "write failed"})
		}
	})
	data := readapi.API{DB: d.DB, Cfg: cfg}
	for path, fn := range map[string]func(context.Context) (any, error){
		"/api/categories":             data.Categories,
		"/api/rules":                  data.Rules,
		"/api/sync/schedule":          data.SyncSchedule,
		"/api/investments/cash-flows": data.CashFlows,
	} {
		mux.HandleFunc("GET "+path, func(w http.ResponseWriter, r *http.Request) {
			v, err := fn(r.Context())
			if err != nil {
				fail(w, r, err)
				return
			}
			b, err := pgjson.Marshal(v)
			if err != nil {
				fail(w, r, err)
				return
			}
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Write(b) //nolint:errcheck
		})
	}
	for path, fn := range map[string]func(context.Context, url.Values) (any, error){
		"/api/transactions":       data.Transactions,
		"/api/reports/cash-flow":  data.ReportCashFlow,
		"/api/reports/categories": data.ReportCategories,
	} {
		mux.HandleFunc("GET "+path, func(w http.ResponseWriter, r *http.Request) {
			v, err := fn(r.Context(), r.URL.Query())
			if err != nil {
				fail(w, r, err)
				return
			}
			b, err := pgjson.Marshal(v)
			if err != nil {
				fail(w, r, err)
				return
			}
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Write(b) //nolint:errcheck
		})
	}
	mux.HandleFunc("GET /api/export", func(w http.ResponseWriter, r *http.Request) {
		v, err := data.Export(r.Context())
		if err != nil {
			fail(w, r, err)
			return
		}
		b, err := pgjson.Marshal(v)
		if err != nil {
			fail(w, r, err)
			return
		}
		w.Header().Set("Content-Disposition", `attachment; filename="moneyrill-archive.json"`)
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Write(b) //nolint:errcheck
	})
	mux.HandleFunc("GET /api/export.csv", func(w http.ResponseWriter, r *http.Request) {
		csv, err := data.AccountsCSV(r.Context())
		if err != nil {
			fail(w, r, err)
			return
		}
		w.Header().Set("Content-Disposition", `attachment; filename="accounts.csv"`)
		w.Header().Set("Content-Type", "text/csv")
		io.WriteString(w, csv) //nolint:errcheck
	})
	registerWrites(mux, writeapi.API{DB: d.DB, Cfg: cfg})
	registerSync(mux, syncer.New(d.DB, cfg))
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 404, map[string]string{"error": "Unknown endpoint"})
	})
	registerLinkPage(mux)
	mux.Handle("/", staticHandler(d.UI))
	csp := ""
	if d.UI != nil {
		if b, err := fs.ReadFile(d.UI, "index.html"); err == nil {
			csp = ContentSecurityPolicy(string(b))
		}
	}
	if csp == "" {
		csp = ContentSecurityPolicy("") // not built yet (tests): the policy then has no inline-script hash
	}
	return Gzip(guard(cfg, csp, gate(svc, mux)))
}

func guard(cfg *config.Config, csp string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", csp)
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		h.Set("Cross-Origin-Opener-Policy", "same-origin")
		if strings.HasPrefix(r.URL.Path, "/api/") {
			h.Set("Cache-Control", "no-store")
			if !hosts.IsAllowedHost(r.Host, cfg.AllowLan, cfg.TailscaleName()) {
				writeJSON(w, 403, map[string]string{"error": "Local access only"})
				return
			}
			if o := r.Header.Get("Origin"); o != "" && !hosts.IsAllowedOrigin(o, r.Host, cfg.Origin, cfg.AllowLan, cfg.TailscaleName()) {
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
