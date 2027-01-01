package demo

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestGuard(t *testing.T) {
	h := Guard(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) }))
	for target, want := range map[string]int{
		"/api/auth/setup":                 403,
		"/api/auth/setup/":                403,
		"/api//auth/setup":                403,
		"/%61pi/auth/%73etup":             403,
		"/api/health/../auth/setup":       403,
		"/api/auth/passphrase":            403,
		"/api/link":                       403,
		"/api/exchange":                   403,
		"/api/sandbox-samples":            403,
		"/api/import":                     403,
		"/api/connections/abc/disconnect": 403,
		"/plaid/link":                     403,
		"/plaid/link.js":                  403,
		"/api/auth/login":                 204,
		"/api/auth/logout":                204,
		"/api/auth/status":                204,
		"/api/health":                     204,
		"/api/overview":                   204,
		"/api/sync":                       204, // the app's refresh: no bank is connected, so it has nothing to do
		"/api/accounts/demo-card":         204,
		"/api/transactions":               204,
	} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("POST", target, nil))
		if w.Code != want {
			t.Errorf("%s: %d, want %d", target, w.Code, want)
		}
	}
}
