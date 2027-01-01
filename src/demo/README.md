# The public demo server

A Moneyrill server with made-up data on the public internet, on Cloudflare's free plan: for App Review and for trying the
iPhone app. The app connects to it like to any other server, with an address and a passphrase.

```
iPhone app ──HTTPS──> Worker ──> Durable Object "demo": the Go server as WebAssembly, a saved copy of the database
```

It is the one Moneyrill server that may be public, because it holds nothing real: no Plaid keys, no bank connections, and
no link to staging or production. Never give it other data.

## Use it

```sh
./scripts/demo.sh dev           # on this computer: http://localhost:3013, passphrase in src/demo/.dev.vars
npx wrangler login              # once
./scripts/demo.sh passphrase    # once, and to change it; use one you use nowhere else
./scripts/demo.sh deploy        # publish it, with data dated today; prints the address
```

Deploy again before each App Review: the demo data ends on the day it was made. Without a passphrase the demo answers 503.

## How it works

- `worker.js` passes each request on with only the headers the server needs, and the visitor's address for the sign-in
  lockout. There is one Durable Object, so every visitor sees the same data.
- `src/server/cmd/demo-worker` is the same API as the real server. `src/server/internal/demo` refuses what a visitor must not
  do: set or change the passphrase, connect a bank, import an archive.
- Cloudflare stops the Durable Object after some seconds without a request. The database is in memory, so after each change
  a copy goes into the object's storage, and the next start reads it. A new deployment or passphrase starts from new demo data.
- The real server's SQLite library does not compile to WebAssembly, so this build uses `ncruces/go-sqlite3`
  (`src/server/internal/db/sqlite_js.go`). The real app does not contain it.

## Limits

- The sign-in lockout is in memory only, so a pause resets it: use a long passphrase.
- There is no web UI, only the API.
- The free plan gives a plain Worker 10 ms of CPU per request, too little for this server. A Durable Object got much more when
  this was measured (January 2027: up to 3.6 s in one request), but Cloudflare's documentation does not promise it.
