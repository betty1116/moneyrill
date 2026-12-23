# Moneyrill Go server (in progress)

A Go port of `server/`, meant to replace the Node server on the **same database, same API and same secrets formats**, so
the web UI and the iOS app do not change. It runs in Docker (a ~22 MB image) and, later, inside a macOS app next to a
bundled PostgreSQL 17. The plan and the reasons are in `docs/plans/macos-app.md` (on the `feature/macos-app-plan`
branch). **The Node server is still the live one**: nothing deploys this yet.

## What is ported so far (three slices)

| Part                                                                                                  | Go                                                     | Node original                                                              |
| ----------------------------------------------------------------------------------------------------- | ------------------------------------------------------ | -------------------------------------------------------------------------- |
| Configuration and its checks                                                                          | `internal/config`                                      | `server/lib/config.ts`                                                     |
| Bind address rule (`HOST`)                                                                            | `internal/config` (`CheckBindAddress`)                 | new (see below)                                                            |
| Host / Origin rules                                                                                   | `internal/hosts`                                       | `server/lib/hosts.ts`                                                      |
| Migrations (same table, checksums, lock, env check)                                                   | `internal/migrate`, `embed.go`                         | `server/db/migrate.ts`                                                     |
| Plaid token encryption (AES-256-GCM)                                                                  | `internal/tokencrypto`                                 | `server/services/token-crypto.ts`                                          |
| Sign-in passphrase (scrypt)                                                                           | `internal/passphrase`                                  | `server/auth/passphrase.ts`                                                |
| Sign-in: sessions, lockout, setup, change, logout                                                     | `internal/auth`, `internal/httpapi/authroutes.go`      | `server/auth/service.ts`, `store.ts`, `routes/auth.ts`                     |
| The web UI: static files, single-page fallback, the same Content-Security-Policy, gzip                | `internal/httpapi/static.go`, `gzip.go`, `ui_embed.go` | `server/app.ts`                                                            |
| `GET /api/overview`                                                                                   | `internal/overview`, `internal/pgjson`                 | `server/db/queries.ts`                                                     |
| `GET /api/categories`, `/api/rules`, `/api/sync/schedule`, `/api/investments/cash-flows`              | `internal/readapi`                                     | `server/services/{categories,rules,sync-schedule,investment-flows}.ts`     |
| `GET /api/transactions` (filters, split parts, brokerage activity, cursor paging, merchant total)     | `internal/readapi/transactions.go`, `query.go`         | `server/services/transactions.ts`, `investment-transactions.ts`            |
| `GET /api/reports/cash-flow`, `/api/reports/categories`                                               | `internal/readapi/reports.go`                          | `server/services/reports.ts`, `server/lib/reports.ts`                      |
| `GET /api/export`, `/api/export.csv`                                                                  | `internal/readapi/archive.go`                          | `server/services/archive.ts`                                               |
| Writes: `POST /api/accounts`, `PATCH /api/accounts/:id`, `PUT /api/accounts/:id/holdings`             | `internal/writeapi/accounts.go`                        | `server/services/accounts.ts`, `holdings.ts`                               |
| Writes: `POST/PUT/PATCH/DELETE /api/transactions…` (create, edit, delete, splits, brokerage activity) | `internal/writeapi/transactions.go`                    | `server/services/transactions.ts`                                          |
| Writes: categories and groups                                                                         | `internal/writeapi/categories.go`                      | `server/services/categories.ts`                                            |
| Writes: rules (create, edit, preview, apply, order, delete) and the rules engine                      | `internal/writeapi/rules.go`, `internal/rules`         | `server/services/rules.ts`, `server/lib/rules.ts`                          |
| Writes: sync schedule, cash-flows start date                                                          | `internal/writeapi/settings.go`                        | `server/services/sync-schedule.ts`, `investment-flows.ts`                  |
| Writes: archive import (`POST /api/import`)                                                           | `internal/writeapi/archive.go`                         | `server/services/archive.ts`                                               |
| Writes: Monarch CSV import (dry run and commit)                                                       | `internal/writeapi/monarch.go`, `internal/monarch`     | `server/services/monarch-import.ts`, `server/lib/monarch.ts`               |
| Plaid client, link, exchange, disconnect, sandbox samples                                             | `internal/plaid`, `internal/syncer/connections.go`     | `plaid-client.ts`, `connections.ts`                                        |
| Sync: balances, holdings, bank and card transactions, brokerage activity                              | `internal/syncer`                                      | `server/services/sync.ts`, `transactions.ts`, `investment-transactions.ts` |
| Market data: benchmarks, ticker prices, holding revaluation                                           | `internal/syncer/market.go`                            | `prices.ts`, `benchmarks.ts`                                               |
| Schedule: `moneyrill-server worker`, or `RUN_WORKER=true` inside the server (no pg-boss)              | `internal/syncer/worker.go`                            | `server/worker.ts`                                                         |
| `GET /api/health` and the request guards                                                              | `internal/httpapi`                                     | `server/app.ts`, `routes/overview.ts`                                      |

Where the UI comes from: `UI_DIR`, else `./dist` if it exists, else the copy compiled in with `-tags embedui`
(`npm run build` first; the Docker image does both). `pgjson` turns rows into the JSON node-postgres would give
(numeric and bigint as strings, timestamps as ISO strings, `date` at UTC midnight); a column type it does not know is
an error, not a guess.

Checked on a seeded database: `/api/overview` from Go is byte-for-byte the same as from Node (2 MB, 204 KB gzipped),
`index.html` and the assets match, the Content-Security-Policy is identical, and the real UI signs in and shows the net
worth from the Go server. The four `readapi` routes were compared the same way on one database in many states (rules with `<`, `&`, U+2028 and emoji, every schedule kind, a corrupt saved schedule, a cash-flow override): 0 differences. `GET /api/transactions` was compared over 266 requests (every filter, bad values, paging through every page at two sizes, before and after a split, a user category and date, and an investment category): 0 differences. The two reports were compared over 600 requests (every interval, type, range, breakdown range, account, category and merchant filter, bad values, before and after a split and a categorised investment row): 0 differences. Export (JSON and CSV, with formula-looking names) is byte-identical apart from the time it was made. Everything else the UI calls still answers 404 until it is ported.

Not ported yet (every read route is ported, and writes are being ported (a write is checked by sending the same request to a Node server and a Go server on two copies of one database, then comparing the answers and the data: accounts and holdings, 43 requests, 0 differences)): every other route (they answer 401 signed out, 404 "Unknown endpoint" signed in), sync and its schedule, Plaid calls, prices, archive and imports, the
serving the built UI. Port route by route and keep each one checked against the Node server (see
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
- Ported unit cases: `internal/hosts`, `internal/config`, and `tests/auth.test.ts` (`internal/httpapi/auth_test.go`:
  the gate, encoded `/api` paths, lockout per address, setup races, change signs every device out).
- Both servers on **one database** (checked by hand when the sign-in slice was written, 29 requests, 0 differences):
  the same request to each gives the same status, body and cookie attributes; a session created by one is accepted by
  the other; a passphrase set or changed by one is accepted by the other, and changing it signs the other's sessions out.
- `./scripts/integration-go.sh` runs `tests/integration.ts` against the Go server on a disposable database (all five
  groups pass). The demo seed (`internal/seed`, a port of `server/db/seed.ts`; `SEED_DEMO=false` turns it off) was
  checked against Node's: six tables, 5,510 holdings and the net-worth series are identical row for row. A fused
  multiply-add in Go changed the generator's numbers on arm64 until it was written so it rounds twice, as JavaScript does.
- `scripts/api-snapshot.py --passphrase-stdin` signs in (the passphrase on stdin, never an argument) and compares 43
  signed-in and refused calls by hash, including every page of transactions and the reports; it prints only hashes.
- `scripts/rehearse-go.sh` is the production rehearsal: the newest production backup restored twice into a throwaway
  PostgreSQL, Node (its release image, 127.0.0.1 only) on one copy and Go on the other, a throwaway passphrase on both,
  no Plaid keys, then `api-snapshot.py` and `compare-export.py` (names only, never values). Run on 2026-12-19: 0
  differences in 43 checks, and the export identical table by table and cell by cell.
- **Docker:** `Dockerfile.goserver` builds the Go image (44.6 MB, the Node image is 540 MB; the server's tests run in its
  build stage) and `compose.go.yaml` runs it with `compose.yaml` (healthcheck and worker command). Checked on a throwaway
  copy of the staging stack: healthy app and worker, the demo seed, all 15 smoke checks, the port on 127.0.0.1 only, and
  live Yahoo downloads (benchmarks and a typed-in ticker's prices).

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
