//go:build js

// Command demo-worker is the server of the public demo, as WebAssembly in a Cloudflare Durable Object (src/demo). The
// JavaScript around it sets moneyrillDemo = {database, passphrase, ready}; it calls ready(handle), and
// handle(method, url, headers, body) gives a promise of {status, headers, body}. Made-up data only: no Plaid, no sync schedule.
package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"strings"
	"syscall/js"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/auth"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/demo"
	"github.com/betty1116/moneyrill/src/server/internal/httpapi"
)

// server opens the demo database and sets the passphrase, so that no visitor can choose it.
func server(database []byte, passphrase string) (http.Handler, error) {
	key := make([]byte, 32) // it never has a bank token to encrypt
	if _, err := rand.Read(key); err != nil {
		return nil, err
	}
	env := map[string]string{"MARKET_DATA": "off", "TRUST_PROXY": "true", "TOKEN_KEY": hex.EncodeToString(key)}
	cfg, err := config.Load(func(name string) string { return env[name] })
	if err != nil {
		return nil, err
	}
	db.Load("demo.db", database)
	d, err := db.Open(context.Background(), "sqlite:/demo.db")
	if err != nil {
		return nil, err
	}
	sign := auth.New(auth.DBStore{DB: d}, 400*time.Millisecond)
	if _, err := sign.Setup(context.Background(), &passphrase, "demo"); err != nil {
		return nil, err
	}
	return demo.Guard(httpapi.New(cfg, httpapi.Deps{Auth: sign, DB: d})), nil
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
	database := make([]byte, given.Get("database").Length())
	js.CopyBytesToGo(database, given.Get("database"))
	h, err := server(database, given.Get("passphrase").String())
	if err != nil {
		applog.Error("demo.start", applog.Fields{"message": err.Error()})
		return // the JavaScript sees the program end
	}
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
				body := js.Global().Get("Uint8Array").New(w.Body.Len())
				js.CopyBytesToJS(body, w.Body.Bytes())
				headers := []any{}
				for name, values := range w.Header() {
					for _, v := range values {
						headers = append(headers, []any{name, v})
					}
				}
				resolve.Invoke(map[string]any{"status": w.Code, "headers": headers, "body": body})
			}()
			return nil
		})
		return js.Global().Get("Promise").New(run)
	})
	given.Call("ready", handle)
	select {}
}
