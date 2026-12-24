package httpapi

import (
	"compress/gzip"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"

	"github.com/betty1116/moneyrill/src/server/internal/auth"
	"github.com/betty1116/moneyrill/src/server/internal/config"
)

const indexHTML = `<html><head><script>var t=1;</script></head><body><script type="module" src="/assets/app.js"></script></body></html>`

func uiHandler(t *testing.T) http.Handler {
	t.Helper()
	cfg, err := config.Load(func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	ui := fstest.MapFS{
		"index.html":           {Data: []byte(indexHTML)},
		"assets/app.js":        {Data: []byte(strings.Repeat("console.log(1);", 200))},
		"manifest.webmanifest": {Data: []byte("{}")},
	}
	return New(cfg, Deps{Auth: auth.New(auth.NewMemoryStore(), 0), UI: ui})
}

func get(h http.Handler, path string, hdr map[string]string) *httptest.ResponseRecorder {
	req := httptest.NewRequest("GET", path, nil)
	req.Host = "localhost:3002"
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestStaticFilesAndSPAFallback(t *testing.T) {
	h := uiHandler(t)
	for _, p := range []string{"/", "/accounts/some-id", "/index.html", "/..%2f..%2fetc/passwd"} {
		r := get(h, p, nil)
		if r.Code != 200 || r.Body.String() != indexHTML || !strings.HasPrefix(r.Header().Get("Content-Type"), "text/html") {
			t.Errorf("%s: %d %q", p, r.Code, r.Header().Get("Content-Type"))
		}
	}
	if r := get(h, "/assets/app.js", nil); r.Code != 200 || !strings.Contains(r.Header().Get("Content-Type"), "javascript") {
		t.Errorf("asset: %d %s", r.Code, r.Header().Get("Content-Type"))
	}
	if r := get(h, "/manifest.webmanifest", nil); r.Header().Get("Content-Type") != "application/manifest+json" {
		t.Errorf("manifest: %s", r.Header().Get("Content-Type"))
	}
	if r := get(h, "/api/nope", nil); r.Code != 401 {
		t.Errorf("unknown API path must not fall back to index.html: %d", r.Code)
	}
	post := httptest.NewRecorder()
	req := httptest.NewRequest("POST", "/", nil)
	req.Host = "localhost:3002"
	h.ServeHTTP(post, req)
	if post.Code != 404 {
		t.Errorf("POST /: %d", post.Code)
	}
}

func TestContentSecurityPolicyHashesInlineScriptsOnly(t *testing.T) {
	csp := ContentSecurityPolicy(indexHTML)
	if strings.Count(csp, "'sha256-") != 1 {
		t.Fatalf("one inline script, one hash: %s", csp)
	}
	for _, want := range []string{"default-src 'self'", "script-src 'self' https://cdn.plaid.com 'sha256-", "frame-ancestors 'none'", "object-src 'none'"} {
		if !strings.Contains(csp, want) {
			t.Errorf("missing %q in %s", want, csp)
		}
	}
	if strings.Contains(ContentSecurityPolicy(""), "sha256") {
		t.Error("no index, no hash")
	}
	if got := get(uiHandler(t), "/", nil).Header().Get("Content-Security-Policy"); got != csp {
		t.Errorf("served policy differs:\n%s\n%s", got, csp)
	}
}

func TestGzipOnlyWhenAsked(t *testing.T) {
	h := uiHandler(t)
	plain := get(h, "/assets/app.js", nil)
	if plain.Header().Get("Content-Encoding") != "" {
		t.Fatal("no gzip unless asked")
	}
	zipped := get(h, "/assets/app.js", map[string]string{"Accept-Encoding": "gzip"})
	if zipped.Header().Get("Content-Encoding") != "gzip" || !strings.Contains(zipped.Header().Get("Vary"), "Accept-Encoding") {
		t.Fatalf("headers %v", zipped.Header())
	}
	zr, err := gzip.NewReader(zipped.Body)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(zr)
	if string(body) != plain.Body.String() {
		t.Error("the compressed body must decode to the same bytes")
	}
}

func TestLinkPageForTheNativeApps(t *testing.T) {
	h := uiHandler(t)
	page := get(h, "/plaid/link", nil)
	if page.Code != 200 || !strings.Contains(page.Header().Get("Content-Type"), "text/html") || !strings.Contains(page.Body.String(), "link-initialize.js") {
		t.Fatalf("page: %d %s", page.Code, page.Header().Get("Content-Type"))
	}
	if strings.Contains(strings.ToLower(page.Body.String()), "<script>") {
		t.Fatal("the page must use only script files: the CSP allows no inline script")
	}
	js := get(h, "/plaid/link.js", nil)
	if js.Code != 200 || !strings.Contains(js.Header().Get("Content-Type"), "javascript") || !strings.Contains(js.Body.String(), "messageHandlers.link") {
		t.Fatalf("script: %d", js.Code)
	}
	csp := page.Header().Get("Content-Security-Policy")
	if !strings.Contains(csp, "https://cdn.plaid.com") || !strings.Contains(csp, "frame-src") {
		t.Fatalf("the CSP must let Link load: %s", csp)
	}
}
