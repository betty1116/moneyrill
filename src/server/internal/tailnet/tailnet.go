// Package tailnet joins this Mac to the owner's Tailscale network from inside the server (tsnet), so the iPhone can
// reach it with no Tailscale app on the Mac. The Mac app drives it over the control routes; a device on the tailnet
// can only reach the app's own handler, never these.
package tailnet

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"tailscale.com/tsnet"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
)

// State names, as the Mac app shows them.
const (
	Off        = "off"
	Starting   = "starting"
	NeedsLogin = "needs_login"
	Running    = "running"
	Failed     = "error"
)

// Status is what the control routes answer. AuthURL is a sign-in link: whoever opens it can attach this device to
// their own tailnet, so it is only ever sent to the Mac app (never logged, never on the web API).
type Status struct {
	State   string `json:"state"`
	AuthURL string `json:"authUrl,omitempty"`
	Host    string `json:"host,omitempty"`
	Error   string `json:"error,omitempty"`
}

// Manager owns the tsnet server. Dir holds the device's keys: private, deleted on sign-out.
type Manager struct {
	Dir      string            // state folder
	Hostname string            // the device name on the tailnet
	Handler  http.Handler      // what the tailnet may reach: the app, without the control routes
	OnHost   func(host string) // told the tailnet name when it is up, "" when it is gone
	Logout   func(ctx context.Context) error
	mu       sync.Mutex
	st       Status
	srv      *tsnet.Server
	cancel   context.CancelFunc
	newSrv   func() *tsnet.Server // replaced in tests
}

func New(dir string, handler http.Handler, onHost func(string)) *Manager {
	return &Manager{Dir: dir, Hostname: "moneyrill", Handler: handler, OnHost: onHost, st: Status{State: Off}}
}

func (m *Manager) marker() string { return filepath.Join(m.Dir, "enabled") }

// Status is the current state.
func (m *Manager) Status() Status {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.st
}

func (m *Manager) set(s Status) {
	m.mu.Lock()
	m.st = s
	m.mu.Unlock()
}

// Resume reconnects at start-up when the owner had it on (the device keys are still there: no new sign-in).
func (m *Manager) Resume() {
	if _, err := os.Stat(m.marker()); err == nil {
		m.Connect()
	}
}

// Connect starts tsnet in the background. It is safe to call twice.
func (m *Manager) Connect() Status {
	m.mu.Lock()
	if m.cancel != nil {
		st := m.st
		m.mu.Unlock()
		return st
	}
	ctx, cancel := context.WithCancel(context.Background())
	m.cancel = cancel
	m.st = Status{State: Starting}
	m.mu.Unlock()
	_ = os.MkdirAll(m.Dir, 0o700)
	_ = os.WriteFile(m.marker(), []byte("on"), 0o600)
	go m.run(ctx)
	return m.Status()
}

func (m *Manager) run(ctx context.Context) {
	srv := &tsnet.Server{Hostname: m.Hostname, Dir: m.Dir, Logf: func(string, ...any) {}, UserLogf: func(string, ...any) {}}
	if m.newSrv != nil {
		srv = m.newSrv()
	}
	m.mu.Lock()
	m.srv = srv
	m.mu.Unlock()
	fail := func(err error) {
		applog.Error("tailnet.failed", applog.Fields{"message": scrub(err.Error())})
		m.set(Status{State: Failed, Error: scrub(err.Error())})
	}
	if err := srv.Start(); err != nil {
		fail(err)
		return
	}
	lc, err := srv.LocalClient()
	if err != nil {
		fail(err)
		return
	}
	m.mu.Lock()
	m.Logout = lc.Logout
	m.mu.Unlock()
	for {
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Second):
		}
		st, err := lc.StatusWithoutPeers(ctx)
		if err != nil {
			continue
		}
		switch st.BackendState {
		case "NeedsLogin":
			m.set(Status{State: NeedsLogin, AuthURL: st.AuthURL})
		case "Running":
			host := ""
			if st.Self != nil {
				host = strings.TrimSuffix(strings.ToLower(st.Self.DNSName), ".")
			}
			if host == "" {
				m.set(Status{State: Failed, Error: "MagicDNS is off for this tailnet: turn on MagicDNS and HTTPS in the Tailscale admin console (DNS page)."})
				continue
			}
			// The first HTTPS certificate takes a while to issue (long enough for a phone's first request to time out):
			// get it now, and say "connected" only when the address will answer at once.
			m.set(Status{State: Starting, Host: host})
			cctx, ccancel := context.WithTimeout(ctx, 3*time.Minute)
			_, _, certErr := lc.CertPair(cctx, host)
			ccancel()
			if ctx.Err() != nil {
				return
			}
			if certErr != nil {
				m.set(Status{State: Failed, Host: host, Error: "Could not get an HTTPS certificate: turn on MagicDNS and HTTPS in the Tailscale admin console (DNS page), then connect again."})
				return
			}
			ln, err := srv.ListenTLS("tcp", ":443")
			if err != nil {
				m.set(Status{State: Failed, Host: host, Error: "HTTPS certificates are off for this tailnet: turn on MagicDNS and HTTPS in the Tailscale admin console (DNS page), then connect again."})
				return
			}
			if m.OnHost != nil {
				m.OnHost(host)
			}
			m.set(Status{State: Running, Host: host})
			applog.Info("tailnet.running", applog.Fields{})
			httpSrv := &http.Server{Handler: m.Handler, ReadHeaderTimeout: 10 * time.Second}
			go func() { <-ctx.Done(); _ = httpSrv.Close() }()
			if err := httpSrv.Serve(ln); err != nil && !errors.Is(err, http.ErrServerClosed) {
				fail(err)
			}
			return
		}
	}
}

// scrub keeps a sign-in link out of an error message.
func scrub(s string) string {
	for _, w := range strings.Fields(s) {
		if strings.Contains(w, "login.tailscale.com") || strings.Contains(w, "/a/") {
			s = strings.ReplaceAll(s, w, "[link]")
		}
	}
	return s
}

// Close stops serving because the server is shutting down and keeps the "connect at start" marker, so the next start reconnects.
// (Disconnect, the owner's button, removes it: that one means "stay off".)
func (m *Manager) Close() { m.stop() }

// Disconnect stops serving and leaves the device signed in (Connect again needs no new sign-in).
func (m *Manager) Disconnect() Status {
	m.stop()
	_ = os.Remove(m.marker())
	return m.Status()
}

func (m *Manager) stop() {
	m.mu.Lock()
	cancel, srv := m.cancel, m.srv
	m.cancel, m.srv = nil, nil
	m.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	if srv != nil {
		_ = srv.Close()
	}
	if m.OnHost != nil {
		m.OnHost("")
	}
	m.set(Status{State: Off})
}

// SignOut removes this device from the tailnet and deletes its keys.
func (m *Manager) SignOut(ctx context.Context) Status {
	m.mu.Lock()
	logout := m.Logout
	m.mu.Unlock()
	if logout != nil && m.Status().State == Running {
		lctx, cancel := context.WithTimeout(ctx, 10*time.Second)
		_ = logout(lctx)
		cancel()
	}
	m.stop()
	_ = os.RemoveAll(m.Dir)
	return m.Status()
}

// Control serves the Mac app's routes under /control/tailscale. They need the per-launch token the app handed to the
// server (X-Moneyrill-Control); without a token they do not exist. Mount it on the loopback listener only.
func Control(m *Manager, token string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got := r.Header.Get("X-Moneyrill-Control")
		if token == "" || subtle.ConstantTimeCompare([]byte(got), []byte(token)) != 1 {
			http.NotFound(w, r)
			return
		}
		var st Status
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/control/tailscale":
			st = m.Status()
		case r.Method == http.MethodPost && r.URL.Path == "/control/tailscale/connect":
			st = m.Connect()
		case r.Method == http.MethodPost && r.URL.Path == "/control/tailscale/disconnect":
			st = m.Disconnect()
		case r.Method == http.MethodPost && r.URL.Path == "/control/tailscale/signout":
			st = m.SignOut(r.Context())
		default:
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		_ = json.NewEncoder(w).Encode(st)
	})
}
