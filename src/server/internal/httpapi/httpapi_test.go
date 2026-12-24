package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/auth"
	"github.com/betty1116/moneyrill/src/server/internal/config"
)

func serve(t *testing.T, kv map[string]string, host string, hdr map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	cfg, err := config.Load(func(k string) string { return kv[k] })
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest("GET", "/api/health", nil)
	req.Host = host
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	New(cfg, Deps{Auth: auth.New(auth.NewMemoryStore(), 0)}).ServeHTTP(rec, req)
	return rec
}

func TestHealth(t *testing.T) {
	rec := serve(t, map[string]string{"COMMIT_SHA": "abc1234"}, "localhost:3002", nil)
	if rec.Code != 200 {
		t.Fatal(rec.Code)
	}
	var body map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	v := body["version"].(map[string]any)
	if body["ok"] != true || body["mode"] != "sandbox" || v["commit"] != "abc1234" || v["builtAt"] != nil {
		t.Fatalf("%v", body)
	}
	if rec.Header().Get("Cache-Control") != "no-store" || rec.Header().Get("X-Frame-Options") != "DENY" {
		t.Fatal("missing headers")
	}
}

func TestGuards(t *testing.T) {
	for name, c := range map[string]struct {
		host string
		hdr  map[string]string
		want int
	}{
		"other host":     {"evil.example", nil, 403},
		"lan host off":   {"192.168.1.20:3002", nil, 403},
		"other origin":   {"localhost:3002", map[string]string{"Origin": "https://evil.example"}, 403},
		"cross site":     {"localhost:3002", map[string]string{"Sec-Fetch-Site": "cross-site"}, 403},
		"same origin ok": {"localhost:3002", map[string]string{"Origin": "http://localhost:3002"}, http.StatusOK},
	} {
		if got := serve(t, nil, c.host, c.hdr).Code; got != c.want {
			t.Errorf("%s: %d, want %d", name, got, c.want)
		}
	}
}
