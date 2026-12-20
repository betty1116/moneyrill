package backup

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net/http"
)

// Control serves the Mac app's backup routes: GET /control/backups (the list and the last error) and
// POST /control/backups/run. Like the Tailscale routes they need the per-launch token and are mounted on the
// loopback listener only.
func Control(m *Manager, token string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if token == "" || subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Moneyrill-Control")), []byte(token)) != 1 {
			http.NotFound(w, r)
			return
		}
		status := http.StatusOK
		var runErr string
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/control/backups":
		case r.Method == http.MethodPost && r.URL.Path == "/control/backups/run":
			if _, err := m.Run(r.Context()); err != nil {
				status = http.StatusConflict
				if !errors.Is(err, ErrBusy) {
					status = http.StatusInternalServerError
				}
				runErr = err.Error()
			}
		default:
			http.NotFound(w, r)
			return
		}
		list := m.List()
		if list == nil {
			list = []Info{}
		}
		last := m.LastError()
		if runErr != "" {
			last = runErr
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(map[string]any{"backups": list, "lastError": last, "keep": m.Cfg.Keep})
	})
}
