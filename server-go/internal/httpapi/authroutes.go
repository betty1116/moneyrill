package httpapi

import (
	"encoding/json"
	"errors"
	"github.com/betty1116/moneyrill/server-go/internal/apierr"
	"github.com/betty1116/moneyrill/server-go/internal/readapi"
	"io"
	"net"
	"net/http"
	"strings"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/auth"
	"github.com/betty1116/moneyrill/server-go/internal/config"
)

// open is what needs no session: the same list as server/routes/auth.ts.
var open = map[string]bool{
	"/api/health": true, "/api/auth/status": true, "/api/auth/login": true,
	"/api/auth/setup": true, "/api/auth/logout": true,
}

// fail answers an error the way server/app.ts does: {"error": message} and the error's status (400 by default).
func fail(w http.ResponseWriter, r *http.Request, err error) {
	var ae *auth.Error
	status, msg := 400, err.Error()
	cause := ""
	var bad readapi.BadRequest
	var api *apierr.Error
	if errors.As(err, &ae) {
		status = ae.Status
	} else if errors.As(err, &api) {
		status = api.Status
	} else if errors.As(err, &bad) {
		status = 400
	} else {
		status, msg = 500, "Request failed" // database and other internal errors: never leak details to the client
		cause = err.Error()                 // the log gets the error text (a database error's message and code, not its row detail)
		if len(cause) > 300 {
			cause = cause[:300]
		}
	}
	f := applog.Fields{"method": r.Method, "route": r.URL.Path, "code": msg}
	if cause != "" {
		f["cause"] = cause
	}
	applog.Warn("request.failed", f)
	writeJSON(w, status, map[string]string{"error": msg})
}

// gate makes everything under /api need a session, except the open endpoints. It decides on the decoded path, so
// /%61pi/overview cannot hide an API request.
func gate(svc *auth.Service, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/api") && !open[r.URL.Path] {
			st, err := svc.Status(r.Context(), r.Header.Get("Cookie"))
			if err != nil {
				fail(w, r, err)
				return
			}
			if !st.Authenticated {
				msg := "Sign in required"
				if !st.Configured {
					msg = "No passphrase is set yet. Open the app in a browser to create one."
				}
				writeJSON(w, 401, map[string]string{"error": msg})
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

// clientIP is req.ip: the socket address, or with TRUST_PROXY the first X-Forwarded-For entry.
func clientIP(r *http.Request, trustProxy bool) string {
	if trustProxy {
		if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
			return strings.TrimSpace(strings.Split(xff, ",")[0])
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// body reads a small JSON object; an empty body is fine (all fields then count as missing).
func body(w http.ResponseWriter, r *http.Request) (map[string]json.RawMessage, error) {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
	if err != nil {
		return nil, &auth.Error{Message: "Request body is too large", Status: 413}
	}
	if len(strings.TrimSpace(string(raw))) == 0 {
		return nil, nil
	}
	if ct := r.Header.Get("Content-Type"); !strings.HasPrefix(strings.ToLower(ct), "application/json") {
		return nil, &auth.Error{Message: "Unsupported Media Type", Status: 415}
	}
	var m map[string]json.RawMessage
	if err := json.Unmarshal(raw, &m); err != nil {
		return nil, &auth.Error{Message: "Body is not valid JSON", Status: 400}
	}
	return m, nil
}

// str is a JSON string field, or nil when it is missing or not a string.
func str(m map[string]json.RawMessage, key string) *string {
	var s string
	if raw, ok := m[key]; ok && json.Unmarshal(raw, &s) == nil {
		return &s
	}
	return nil
}

func setCookie(w http.ResponseWriter, r *http.Request, token string) {
	secure := r.Header.Get("X-Forwarded-Proto") == "https"
	w.Header().Add("Set-Cookie", auth.SessionCookie(token, secure))
}

func authRoutes(mux *http.ServeMux, cfg *config.Config, svc *auth.Service) {
	ok := func(w http.ResponseWriter) { writeJSON(w, 200, map[string]bool{"ok": true}) }
	mux.HandleFunc("GET /api/auth/status", func(w http.ResponseWriter, r *http.Request) {
		st, err := svc.Status(r.Context(), r.Header.Get("Cookie"))
		if err != nil {
			fail(w, r, err)
			return
		}
		writeJSON(w, 200, st)
	})
	mux.HandleFunc("POST /api/auth/login", func(w http.ResponseWriter, r *http.Request) {
		b, err := body(w, r)
		if err != nil {
			fail(w, r, err)
			return
		}
		token, err := svc.Login(r.Context(), str(b, "passphrase"), clientIP(r, cfg.TrustProxy))
		if err != nil {
			fail(w, r, err)
			return
		}
		setCookie(w, r, token)
		ok(w)
	})
	mux.HandleFunc("POST /api/auth/setup", func(w http.ResponseWriter, r *http.Request) {
		b, err := body(w, r)
		if err != nil {
			fail(w, r, err)
			return
		}
		pass := str(b, "passphrase")
		if pass == nil {
			writeJSON(w, 400, map[string]string{"error": "Enter a passphrase"})
			return
		}
		token, err := svc.Setup(r.Context(), pass, clientIP(r, cfg.TrustProxy))
		if err != nil {
			fail(w, r, err)
			return
		}
		setCookie(w, r, token)
		ok(w)
	})
	mux.HandleFunc("POST /api/auth/passphrase", func(w http.ResponseWriter, r *http.Request) {
		b, err := body(w, r)
		if err != nil {
			fail(w, r, err)
			return
		}
		cur, next := str(b, "current"), str(b, "passphrase")
		if cur == nil || next == nil {
			writeJSON(w, 400, map[string]string{"error": "Enter your passphrase and a new one"})
			return
		}
		token, err := svc.Change(r.Context(), cur, next, r.Header.Get("Cookie"), clientIP(r, cfg.TrustProxy))
		if err != nil {
			fail(w, r, err)
			return
		}
		setCookie(w, r, token)
		ok(w)
	})
	mux.HandleFunc("POST /api/auth/logout", func(w http.ResponseWriter, r *http.Request) {
		if err := svc.Logout(r.Context(), r.Header.Get("Cookie")); err != nil {
			fail(w, r, err)
			return
		}
		w.Header().Add("Set-Cookie", auth.ClearedCookie)
		ok(w)
	})
}
