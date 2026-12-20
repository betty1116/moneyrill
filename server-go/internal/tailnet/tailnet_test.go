package tailnet

import (
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestControlNeedsTheToken(t *testing.T) {
	m := New(t.TempDir(), http.NotFoundHandler(), nil)
	h := Control(m, "secret-token")
	for name, hdr := range map[string]string{"none": "", "wrong": "nope", "prefix": "secret"} {
		r := httptest.NewRequest("GET", "/control/tailscale", nil)
		if hdr != "" {
			r.Header.Set("X-Moneyrill-Control", hdr)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != 404 {
			t.Errorf("%s: want 404, got %d", name, w.Code)
		}
	}
	r := httptest.NewRequest("GET", "/control/tailscale", nil)
	r.Header.Set("X-Moneyrill-Control", "secret-token")
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"state":"off"`) {
		t.Fatalf("status: %d %s", w.Code, w.Body.String())
	}
	if w := httptest.NewRecorder(); func() int { Control(m, "").ServeHTTP(w, r); return w.Code }() != 404 {
		t.Fatal("no token configured: the routes must not exist")
	}
}

func TestScrubHidesLoginLinks(t *testing.T) {
	got := scrub("go to https://login.tailscale.com/a/abc123 now")
	if strings.Contains(got, "abc123") {
		t.Fatalf("link leaked: %s", got)
	}
}

func TestShutdownKeepsTheMarkerButDisconnectRemovesIt(t *testing.T) {
	dir := t.TempDir()
	m := New(dir, http.NotFoundHandler(), nil)
	if err := os.WriteFile(m.marker(), []byte("on"), 0o600); err != nil {
		t.Fatal(err)
	}
	m.Close() // the server is shutting down
	if _, err := os.Stat(m.marker()); err != nil {
		t.Fatal("a shutdown must keep the marker, or the next start does not reconnect")
	}
	m.Disconnect() // the owner pressed Disconnect
	if _, err := os.Stat(m.marker()); err == nil {
		t.Fatal("Disconnect must remove the marker: the owner wants it off")
	}
}
