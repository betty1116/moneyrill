package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/betty1116/moneyrill/server-go/internal/auth"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/passphrase"
)

// Cases ported from tests/auth.test.ts.
const pass = "correct horse battery staple"

type env struct {
	h     http.Handler
	store *auth.MemoryStore
}

func newEnv(t *testing.T, withPass bool) env {
	t.Helper()
	cfg, err := config.Load(func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	st := auth.NewMemoryStore()
	if withPass {
		rec, _ := passphrase.Hash(pass)
		_ = st.SetPassphrase(context.Background(), *rec)
	}
	return env{New(cfg, Deps{Auth: auth.New(st, 0)}), st}
}

type opt struct{ host, cookie, remote string }

func (e env) do(method, url string, payload any, o opt) *httptest.ResponseRecorder {
	var body *strings.Reader
	if payload != nil {
		b, _ := json.Marshal(payload)
		body = strings.NewReader(string(b))
	} else {
		body = strings.NewReader("")
	}
	req := httptest.NewRequest(method, url, body)
	req.Host = "localhost:3002"
	if o.host != "" {
		req.Host = o.host
	}
	if payload != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if o.cookie != "" {
		req.Header.Set("Cookie", o.cookie)
	}
	if o.remote != "" {
		req.RemoteAddr = o.remote + ":5000"
	}
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	return rec
}

func (e env) login(p any, o ...opt) *httptest.ResponseRecorder {
	return e.do("POST", "/api/auth/login", map[string]any{"passphrase": p}, first(o))
}
func first(o []opt) opt {
	if len(o) > 0 {
		return o[0]
	}
	return opt{}
}
func cookieOf(r *httptest.ResponseRecorder) string {
	return strings.SplitN(r.Header().Get("Set-Cookie"), ";", 2)[0]
}
func errOf(r *httptest.ResponseRecorder) string {
	var m map[string]string
	_ = json.Unmarshal(r.Body.Bytes(), &m)
	return m["error"]
}

func TestAPIRequiresASessionExceptOpenEndpoints(t *testing.T) {
	e := newEnv(t, true)
	for _, u := range []string{"/api/overview", "/api/export", "/api/nope"} {
		if c := e.do("GET", u, nil, opt{}).Code; c != 401 {
			t.Errorf("%s: %d", u, c)
		}
	}
	if c := e.do("POST", "/api/sync", nil, opt{}).Code; c != 401 {
		t.Errorf("POST /api/sync: %d", c)
	}
	if c := e.do("GET", "/api/health", nil, opt{}).Code; c != 200 {
		t.Errorf("health: %d", c)
	}
	var st map[string]bool
	_ = json.Unmarshal(e.do("GET", "/api/auth/status", nil, opt{}).Body.Bytes(), &st)
	if !st["configured"] || st["authenticated"] {
		t.Errorf("status %v", st)
	}
}

func TestAPIRouteWrittenAnotherWayStillNeedsASessionAndLocalHost(t *testing.T) {
	e := newEnv(t, true)
	for _, u := range []string{"/%61pi/overview", "/%61%70%69/export", "/api/%6fverview", "/api/overview?x=/api/health"} {
		if c := e.do("GET", u, nil, opt{}).Code; c != 401 {
			t.Errorf("%s: %d, want 401", u, c)
		}
	}
	if c := e.do("GET", "/%61pi/health", nil, opt{}).Code; c != 200 {
		t.Errorf("encoded health: %d", c)
	}
	if c := e.do("GET", "/%61pi/overview", nil, opt{host: "evil.example"}).Code; c != 403 {
		t.Errorf("encoded + evil host: %d", c)
	}
	if c := e.do("GET", "/api/nope", nil, opt{host: "evil.example"}).Code; c != 403 {
		t.Errorf("unknown + evil host: %d", c)
	}
	if c := e.do("GET", "/api/nope", nil, opt{}).Code; c != 401 {
		t.Errorf("unknown, signed out: %d", c)
	}
}

func TestLoginStatusLogout(t *testing.T) {
	e := newEnv(t, true)
	if r := e.login("not the passphrase"); r.Code != 401 || errOf(r) != "Incorrect passphrase" {
		t.Fatalf("wrong: %d %s", r.Code, r.Body)
	}
	if r := e.login(12345); r.Code != 401 {
		t.Fatalf("non-string: %d", r.Code)
	}
	ok := e.login(pass)
	if ok.Code != 200 {
		t.Fatal(ok.Code)
	}
	c := ok.Header().Get("Set-Cookie")
	for _, want := range []string{"sw_session=", "HttpOnly", "SameSite=Strict", "Path=/", "Max-Age=2592000"} {
		if !strings.Contains(c, want) {
			t.Errorf("cookie %q lacks %q", c, want)
		}
	}
	if strings.Contains(c, "Secure") {
		t.Error("plain http must not set Secure")
	}
	cookie := cookieOf(ok)
	var st map[string]bool
	_ = json.Unmarshal(e.do("GET", "/api/auth/status", nil, opt{cookie: cookie}).Body.Bytes(), &st)
	if !st["configured"] || !st["authenticated"] {
		t.Errorf("status %v", st)
	}
	if c := e.do("GET", "/api/nope", nil, opt{cookie: cookie}).Code; c != 404 {
		t.Errorf("signed in: %d", c)
	}
	out := e.do("POST", "/api/auth/logout", nil, opt{cookie: cookie})
	if out.Code != 200 || !strings.Contains(out.Header().Get("Set-Cookie"), "Max-Age=0") {
		t.Errorf("logout: %d %s", out.Code, out.Header().Get("Set-Cookie"))
	}
	if c := e.do("GET", "/api/nope", nil, opt{cookie: cookie}).Code; c != 401 {
		t.Errorf("after logout: %d", c)
	}
}

func TestSecureCookieBehindHTTPSProxy(t *testing.T) {
	e := newEnv(t, true)
	b := strings.NewReader(`{"passphrase":"` + pass + `"}`)
	req := httptest.NewRequest("POST", "/api/auth/login", b)
	req.Host = "localhost:3002"
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Forwarded-Proto", "https")
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	if !strings.Contains(rec.Header().Get("Set-Cookie"), "; Secure") {
		t.Fatal(rec.Header().Get("Set-Cookie"))
	}
}

func TestFiveWrongAttemptsLockEvenTheRightPassphrase(t *testing.T) {
	e := newEnv(t, true)
	for i := 0; i < 5; i++ {
		if c := e.login("nope-nope-nope").Code; c != 401 {
			t.Fatalf("attempt %d: %d", i, c)
		}
	}
	r := e.login(pass)
	if r.Code != 429 || !strings.Contains(errOf(r), "Too many attempts. Try again in 15 minutes.") {
		t.Fatalf("%d %s", r.Code, r.Body)
	}
}

func TestLockoutIsPerClientAddress(t *testing.T) {
	e := newEnv(t, true)
	for i := 0; i < 5; i++ {
		if c := e.login("wrong wrong wrong", opt{remote: "10.1.1.1"}).Code; c != 401 {
			t.Fatal(c)
		}
	}
	if c := e.login(pass, opt{remote: "10.1.1.1"}).Code; c != 429 {
		t.Errorf("locked address: %d", c)
	}
	if c := e.login(pass, opt{remote: "10.2.2.2"}).Code; c != 200 {
		t.Errorf("another address: %d", c)
	}
}

func TestNoPassphraseYetThenSetup(t *testing.T) {
	e := newEnv(t, false)
	var st map[string]bool
	_ = json.Unmarshal(e.do("GET", "/api/auth/status", nil, opt{}).Body.Bytes(), &st)
	if st["configured"] || st["authenticated"] {
		t.Fatalf("%v", st)
	}
	if r := e.do("GET", "/api/nope", nil, opt{}); r.Code != 401 || !strings.Contains(errOf(r), "No passphrase is set yet") {
		t.Fatalf("%d %s", r.Code, r.Body)
	}
	if c := e.login(pass).Code; c != 503 {
		t.Fatalf("login before setup: %d", c)
	}
	// Short or missing passphrase: refused, nothing stored.
	if r := e.do("POST", "/api/auth/setup", map[string]any{"passphrase": "short"}, opt{}); r.Code != 400 || !strings.Contains(errOf(r), "at least 12") {
		t.Fatalf("short: %d %s", r.Code, r.Body)
	}
	if r := e.do("POST", "/api/auth/setup", map[string]any{}, opt{}); r.Code != 400 || errOf(r) != "Enter a passphrase" {
		t.Fatalf("missing: %d %s", r.Code, r.Body)
	}
	if rec, _ := e.store.GetPassphrase(context.Background()); rec != nil {
		t.Fatal("nothing may be stored")
	}
	ok := e.do("POST", "/api/auth/setup", map[string]any{"passphrase": pass}, opt{})
	if ok.Code != 200 {
		t.Fatalf("setup: %d %s", ok.Code, ok.Body)
	}
	if c := e.do("GET", "/api/nope", nil, opt{cookie: cookieOf(ok)}).Code; c != 404 {
		t.Errorf("signed in after setup: %d", c)
	}
	rec, _ := e.store.GetPassphrase(context.Background())
	if b, _ := json.Marshal(rec); strings.Contains(string(b), pass) {
		t.Error("the passphrase must not be stored")
	}
	if r := e.do("POST", "/api/auth/setup", map[string]any{"passphrase": "a different passphrase"}, opt{}); r.Code != 409 {
		t.Errorf("second setup: %d", r.Code)
	}
	if c := e.login("a different passphrase").Code; c != 401 {
		t.Errorf("the old passphrase stays: %d", c)
	}
}

func TestTwoSetupsAtOnceExactlyOneWins(t *testing.T) {
	e := newEnv(t, false)
	var wg sync.WaitGroup
	codes := make([]int, 2)
	for i, p := range []string{"first long passphrase", "second long passphrase"} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			codes[i] = e.do("POST", "/api/auth/setup", map[string]any{"passphrase": p}, opt{}).Code
		}()
	}
	wg.Wait()
	if !(codes[0] == 200 && codes[1] == 409) && !(codes[0] == 409 && codes[1] == 200) {
		t.Fatalf("%v", codes)
	}
}

func TestChangePassphrase(t *testing.T) {
	e := newEnv(t, true)
	change := func(cookie string, cur, next any) *httptest.ResponseRecorder {
		return e.do("POST", "/api/auth/passphrase", map[string]any{"current": cur, "passphrase": next}, opt{cookie: cookie})
	}
	cookie := cookieOf(e.login(pass))
	other := cookieOf(e.login(pass))
	if r := change("", pass, "another long passphrase"); r.Code != 401 {
		t.Errorf("needs a session: %d", r.Code)
	}
	if r := change(cookie, "not the right one", "another long passphrase"); r.Code != 401 || errOf(r) != "Incorrect passphrase" {
		t.Errorf("wrong current: %d %s", r.Code, r.Body)
	}
	if r := change(cookie, pass, "short"); r.Code != 400 || !strings.Contains(errOf(r), "at least 12") {
		t.Errorf("short new: %d %s", r.Code, r.Body)
	}
	if r := e.do("POST", "/api/auth/passphrase", map[string]any{"current": pass}, opt{cookie: cookie}); r.Code != 400 || errOf(r) != "Enter your passphrase and a new one" {
		t.Errorf("missing new: %d %s", r.Code, r.Body)
	}
	ok := change(cookie, pass, "another long passphrase")
	if ok.Code != 200 {
		t.Fatalf("change: %d %s", ok.Code, ok.Body)
	}
	// Every device is signed out; the browser that changed it has a fresh session.
	if c := e.do("GET", "/api/nope", nil, opt{cookie: other}).Code; c != 401 {
		t.Errorf("other device: %d", c)
	}
	if c := e.do("GET", "/api/nope", nil, opt{cookie: cookie}).Code; c != 401 {
		t.Errorf("old cookie: %d", c)
	}
	if c := e.do("GET", "/api/nope", nil, opt{cookie: cookieOf(ok)}).Code; c != 404 {
		t.Errorf("new cookie: %d", c)
	}
	if c := e.login(pass).Code; c != 401 {
		t.Errorf("old passphrase: %d", c)
	}
	if c := e.login("another long passphrase").Code; c != 200 {
		t.Errorf("new passphrase: %d", c)
	}
}

func TestBodyErrors(t *testing.T) {
	e := newEnv(t, true)
	req := httptest.NewRequest("POST", "/api/auth/login", strings.NewReader("{bad"))
	req.Host = "localhost:3002"
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	if rec.Code != 400 {
		t.Errorf("bad JSON: %d", rec.Code)
	}
	req = httptest.NewRequest("POST", "/api/auth/login", strings.NewReader("passphrase=x"))
	req.Host = "localhost:3002"
	req.Header.Set("Content-Type", "text/plain")
	rec = httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	if rec.Code != 415 {
		t.Errorf("wrong media type: %d", rec.Code)
	}
}
