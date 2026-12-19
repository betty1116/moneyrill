# Moneyrill Go server (in progress)

A Go port of `server/`, meant to replace the Node server on the **same database, same API and same secrets formats**, so
the web UI and the iOS app do not change. It runs in Docker (a ~22 MB image) and, later, inside a macOS app next to a
bundled PostgreSQL 17. The plan and the reasons are in `docs/plans/macos-app.md` (on the `feature/macos-app-plan`
branch). **The Node server is still the live one**: nothing deploys this yet.

## What is ported so far (first slice)

| Part                                                | Go                                     | Node original                         |
| --------------------------------------------------- | -------------------------------------- | ------------------------------------- |
| Configuration and its checks                        | `internal/config`                      | `server/lib/config.ts`                |
| Bind address rule (`HOST`)                          | `internal/config` (`CheckBindAddress`) | new (see below)                       |
| Host / Origin rules                                 | `internal/hosts`                       | `server/lib/hosts.ts`                 |
| Migrations (same table, checksums, lock, env check) | `internal/migrate`, `embed.go`         | `server/db/migrate.ts`                |
| Plaid token encryption (AES-256-GCM)                | `internal/tokencrypto`                 | `server/services/token-crypto.ts`     |
| Sign-in passphrase (scrypt)                         | `internal/passphrase`                  | `server/auth/passphrase.ts`           |
| `GET /api/health` and the request guards            | `internal/httpapi`                     | `server/app.ts`, `routes/overview.ts` |

Not ported yet: every other route, sessions, sync and its schedule, Plaid calls, prices, archive and imports, the
staging seed, serving the built UI. Port route by route and keep each one checked against the Node server (see
"Same server" below).

## Safety rules kept

- **Never every interface.** `HOST` defaults to `127.0.0.1`. Only loopback and private-network addresses are accepted;
  `0.0.0.0` / `::` only when `IN_CONTAINER=true` (the Dockerfile sets it, and Compose publishes the port on `127.0.0.1`
  only). Tested in `internal/config`.
- **Same formats as Node**, or existing data breaks: token ciphertext `base64(iv[12] | tag[16] | data)`, passphrase
  record `{salt, hash, N, r, p}` (scrypt N=2^15, r=8, p=1, NFKC), `schema_migrations` with sha256 checksums.
- Logs are one JSON line per event with no financial data (`internal/applog`).

## Same server: how it is checked

- `internal/compat` + `tests/go-compat.test.ts`: values the Node code wrote (`testdata/from-node.json`, made by
  `npx tsx tests/gen-go-fixtures.ts`) are read by Go, and values Go wrote (`testdata/from-go.json`, made by
  `go test ./server-go/internal/compat -update`) are read by Node. All values are made up.
- `internal/migrate` against a disposable database: a database migrated by Go is a no-op for Node and the other way
  round (checked by hand when this slice was written; CI runs the Go side).
- Ported unit cases: `internal/hosts`, `internal/config`.
- Still to add as routes arrive: `tests/integration.ts` and `scripts/api-snapshot.py compare` against the Go server.

## Commands

```sh
npm run test:go                                    # go vet + go test (needs Go: brew install go)
TEST_DATABASE_URL=postgres://user:pw@127.0.0.1:PORT/db npm run test:go   # also the migration test (disposable DB only!)

# run it
DATABASE_URL=postgres://... KEY_FILE=secrets/token.key go run ./server-go/cmd/moneyrill-server

# image (build from the repository root)
docker build -f server-go/Dockerfile -t moneyrill-go:local .
```

`go.mod` is at the repository root so `embed.go` can embed `server/db/migrations/*.sql`: the Go and Node servers always
read the same migrations.
