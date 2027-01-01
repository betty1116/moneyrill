//go:build js

// Command demo-worker is the server of the public demo, as WebAssembly in a Cloudflare Durable Object (src/demo). The
// JavaScript around it sets moneyrillDemo = {database, saved, passphrase, save, ready}; it calls ready(handle),
// save(database) after each change, and handle(method, url, headers, body) gives a promise of {status, headers, body}. Made-up data only: no Plaid, no sync schedule.
package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"syscall/js"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/auth"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/demo"
	"github.com/betty1116/moneyrill/src/server/internal/httpapi"
)

// server serves a demo database that is either new, and gets the passphrase here so that no visitor can choose it, or a
// saved one, which must still have the same passphrase.
func server(name string, file []byte, passphrase string) (http.Handler, *db.DB, error) {
	ctx := context.Background()
	key := make([]byte, 32) // it never has a bank token to encrypt
	if _, err := rand.Read(key); err != nil {
		return nil, nil, err
	}
	env := map[string]string{"MARKET_DATA": "off", "TRUST_PROXY": "true", "TOKEN_KEY": hex.EncodeToString(key)}
	cfg, err := config.Load(func(name string) string { return env[name] })
	if err != nil {
		return nil, nil, err
	}
	db.Load(name, file)
	d, err := db.Open(ctx, "sqlite:/"+name)
	if err != nil {
		return nil, nil, err
	}
	sign := auth.New(auth.DBStore{DB: d}, 400*time.Millisecond)
	st, err := sign.Status(ctx, "")
	if err != nil {
		return nil, nil, err
	}
	enter := sign.Setup
	if st.Configured {
		enter = sign.Login
	}
	session, err := enter(ctx, &passphrase, "demo")
	if err != nil {
		return nil, nil, err
	}
	if err := sign.Logout(ctx, auth.Cookie+"="+session); err != nil { // only the passphrase was wanted
		return nil, nil, err
	}
	return demo.Guard(httpapi.New(cfg, httpapi.Deps{Auth: sign, DB: d})), d, nil
}

// bytesOf copies a Uint8Array.
func bytesOf(v js.Value) []byte {
	b := make([]byte, v.Length())
	js.CopyBytesToGo(b, v)
	return b
}

func uint8Array(b []byte) js.Value {
	v := js.Global().Get("Uint8Array").New(len(b))
	js.CopyBytesToJS(v, b)
	return v
}

// saver gives the whole database to the JavaScript after a change. One at a time, so an older copy never replaces a newer.
type saver struct {
	mu   sync.Mutex
	d    *db.DB
	save js.Value
}

func (s *saver) changed(r *http.Request, status int) bool {
	return r.Method != http.MethodGet && r.Method != http.MethodHead && status < 400
}

func (s *saver) run(ctx context.Context) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	file, err := s.d.Dump(ctx)
	if err != nil {
		return err
	}
	s.save.Invoke(uint8Array(file))
	return nil
}

// answer runs one request. A panic is an error for this request only, as in net/http.
func answer(h http.Handler, r *http.Request) (w *httptest.ResponseRecorder) {
	w = httptest.NewRecorder()
	defer func() {
		if recover() != nil {
			applog.Error("request.panic", applog.Fields{"method": r.Method, "route": r.URL.Path})
			w = httptest.NewRecorder()
			w.WriteHeader(http.StatusInternalServerError)
		}
	}()
	h.ServeHTTP(w, r)
	return w
}

func main() {
	given := js.Global().Get("moneyrillDemo")
	passphrase := given.Get("passphrase").String()
	var h http.Handler
	var d *db.DB
	err, used := errors.New("nothing saved"), true
	if saved := given.Get("saved"); saved.Truthy() {
		if h, d, err = server("saved.db", bytesOf(saved), passphrase); err != nil { // another passphrase since, or damaged
			applog.Warn("demo.saved_not_used", applog.Fields{"message": err.Error()})
		}
	}
	if err != nil {
		used = false
		h, d, err = server("demo.db", bytesOf(given.Get("database")), passphrase)
	}
	if err != nil {
		applog.Error("demo.start", applog.Fields{"message": err.Error()})
		return // the JavaScript sees the program end
	}
	applog.Info("demo.started", applog.Fields{"saved": used})
	keep := &saver{d: d, save: given.Get("save")}
	handle := js.FuncOf(func(_ js.Value, args []js.Value) any {
		// The server answers only to its own name; the public one ends at the JavaScript.
		r, err := http.NewRequest(args[0].String(), "http://localhost:3002"+args[1].String(), strings.NewReader(args[3].String()))
		if err != nil {
			return js.Global().Get("Promise").Call("resolve", map[string]any{"status": 400, "headers": []any{}, "body": js.Null()})
		}
		for i := range args[2].Length() {
			r.Header.Set(args[2].Index(i).Index(0).String(), args[2].Index(i).Index(1).String())
		}
		var run js.Func
		run = js.FuncOf(func(_ js.Value, settle []js.Value) any {
			resolve := settle[0]
			go func() {
				defer run.Release()
				w := answer(h, r)
				if keep.changed(r, w.Code) {
					if err := keep.run(r.Context()); err != nil { // it still counts until the next restart
						applog.Error("demo.save", applog.Fields{"message": err.Error()})
					}
				}
				headers := []any{}
				for name, values := range w.Header() {
					for _, v := range values {
						headers = append(headers, []any{name, v})
					}
				}
				resolve.Invoke(map[string]any{"status": w.Code, "headers": headers, "body": uint8Array(w.Body.Bytes())})
			}()
			return nil
		})
		return js.Global().Get("Promise").New(run)
	})
	given.Call("ready", handle)
	select {}
}
