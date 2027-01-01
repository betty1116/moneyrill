# Moneyrill server

The one server of Moneyrill, in Go: the API, the web UI, the sync and its schedule in one static binary. It runs in
Docker (`Dockerfile`, 45 MB) and inside the Mac app. The web, Mac and iPhone apps use the same API.

## What is where

| Part                                                                                                  | Where                                                  |
| ----------------------------------------------------------------------------------------------------- | ------------------------------------------------------ |
| Configuration and its checks                                                                          | `internal/config`                                      |
| Bind address rule (`HOST`)                                                                            | `internal/config` (`CheckBindAddress`)                 |
| Host / Origin rules                                                                                   | `internal/hosts`                                       |
| Migrations (checksums, lock, environment check)                                                       | `internal/migrate`, `embed.go`                         |
| Plaid token encryption (AES-256-GCM)                                                                  | `internal/tokencrypto`                                 |
| Sign-in passphrase (scrypt)                                                                           | `internal/passphrase`                                  |
| Sign-in: sessions, lockout, setup, change, logout                                                     | `internal/auth`, `internal/httpapi/authroutes.go`      |
| The web UI: static files, single-page fallback, the Content-Security-Policy, gzip                     | `internal/httpapi/static.go`, `gzip.go`, `ui_embed.go` |
| `GET /api/overview`                                                                                   | `internal/overview`, `internal/pgjson`                 |
| `GET /api/categories`, `/api/rules`, `/api/sync/schedule`, `/api/investments/cash-flows`              | `internal/readapi`                                     |
| `GET /api/transactions` (filters, split parts, brokerage activity, cursor paging, merchant total)     | `internal/readapi/transactions.go`, `query.go`         |
| `GET /api/reports/cash-flow`, `/api/reports/categories`                                               | `internal/readapi/reports.go`                          |
| `GET /api/export`, `/api/export.csv`                                                                  | `internal/readapi/archive.go`                          |
| Writes: `POST /api/accounts`, `PATCH /api/accounts/:id`, `PUT /api/accounts/:id/holdings`             | `internal/writeapi/accounts.go`                        |
| Writes: `POST/PUT/PATCH/DELETE /api/transactions…` (create, edit, delete, splits, brokerage activity) | `internal/writeapi/transactions.go`                    |
| Writes: categories and groups                                                                         | `internal/writeapi/categories.go`                      |
| Writes: rules (create, edit, preview, apply, order, delete) and the rules engine                      | `internal/writeapi/rules.go`, `internal/rules`         |
| Writes: sync schedule, cash-flows start date                                                          | `internal/writeapi/settings.go`                        |
| Writes: archive import (`POST /api/import`)                                                           | `internal/writeapi/archive.go`                         |
| Plaid client, link, exchange, disconnect, sandbox samples                                             | `internal/plaid`, `internal/syncer/connections.go`     |
| Sync: balances, holdings, bank and card transactions, brokerage activity                              | `internal/syncer`                                      |
| Market data: benchmarks, ticker prices, holding revaluation                                           | `internal/syncer/market.go`                            |
| Schedule: `moneyrill-server worker`, or `RUN_WORKER=true` inside the server                           | `internal/syncer/worker.go`                            |
| `GET /api/health` and the request guards                                                              | `internal/httpapi`                                     |
| Demo data (staging only; `SEED_DEMO=false` turns it off)                                              | `internal/seed`                                        |
| The public demo on Cloudflare (`src/demo`): what it turns off, and its entry point                    | `internal/demo`, `cmd/demo-worker`                     |
| Encrypted backups, moving another installation in                                                     | `internal/backup`                                      |
| The release rehearsal (`moneyrill-server rehearsal-check`)                                            | `internal/rehearsal`                                   |
| Net worth from balances                                                                               | `internal/ledger`                                      |

Where the UI comes from: `UI_DIR`, else `./dist` if it exists, else the copy compiled in with `-tags embedui`
(`npm run build` first; the Docker image does both). `pgjson` turns rows into the JSON the apps expect (numeric and
bigint as strings, timestamps as ISO strings, `date` at UTC midnight); a column type it does not know is an error, not a
guess.

## The database

The server runs on SQLite. It still runs on PostgreSQL until no installation needs that (`docs/plans/sqlite-storage.md`): `internal/db` opens either, and
SQL is written once for both where possible (`db.Pick` where not). `dbtest.Each` runs a test on both engines,
and `enginetest.Same` compares their answers on the same data.

Only `internal/db` imports a driver (`sqlite_native.go`; `sqlite_js.go` is the one of the demo): `Open`, `Exec`/`Query`/`QueryRow`, `Tx` and `Savepoint` (a function that returns an
error is rolled back), named `Lock`s, `QueryJSON` for API rows, `IsUnique`/`IsForeignKey`. Inside a `Tx` use only the `tx` you
are given. A test fails when another package imports the driver or uses its locks directly.

In SQLite a decimal is text, so SQL must not add, compare or sort one: read the rows and calculate with `internal/money`,
which also rounds every value that is stored. A test checks the SQL of the converted packages.

## Safety rules

- **Never every interface.** `HOST` defaults to `127.0.0.1`. Only loopback and private-network addresses are accepted;
  `0.0.0.0` / `::` only when `IN_CONTAINER=true` (the Dockerfile sets it, and Compose publishes the port on `127.0.0.1`
  only). Tested in `internal/config`.
- **Stored formats never change**, or existing data breaks: token ciphertext `base64(iv[12] | tag[16] | data)`,
  passphrase record `{salt, hash, N, r, p}` (scrypt N=2^15, r=8, p=1, NFKC), `schema_migrations` with sha256 checksums.
- Logs are one JSON line per event with no financial data (`internal/applog`).

## Backups by hand

With SQLite, `BACKUP_KEY=… moneyrill-server check-backup FILE.db.enc` proves that a backup restores and prints row counts
only. `decrypt-backup FILE.db.enc > moneyrill.db` gives the plain database file: keep it private. For PostgreSQL pipe
`decrypt-backup FILE.dump.enc` into `pg_restore`.

## From PostgreSQL to SQLite

`DATABASE_URL=postgres://… PLAID_ENV=production KEY_FILE=… moneyrill-server export-sqlite FILE.db` reads a restored backup,
writes a new file and compares every value (`internal/convert`; the Node server's job queue, schema `pgboss`, is left out). It never writes to PostgreSQL and never overwrites a file.
`scripts/rehearse-sqlite.sh` does this on a throwaway copy of the newest backup and compares both servers' answers.

## Tests

- `*_test.go` next to the code. The ones that need a database open it with `dbtest.Open`, and skip without
  `TEST_DATABASE_URL`. The PostgreSQL half of the backup and import tests also needs `PG_BIN` (its tools) and a URL ending in
  `/postgres?sslmode=disable`; `integration.sh` does not run those.
- `./scripts/verify.sh` runs the ones a change needs, with the rest of the local gate.
- `./scripts/integration.sh` runs all of them and then `tests/integration.ts` against a running server, on a disposable
  PostgreSQL and on SQLite. The steps a request cannot reach without Plaid or Yahoo go through `cmd/itest-helper`, built only with
  `-tags itest`: it is never part of the server, and refuses a production database.
- `internal/compat` reads secrets the earlier Node server wrote (`testdata/from-node.json`, made-up values). Existing
  installations still hold that format, so keep it.
- `scripts/api-snapshot.py --passphrase-stdin` compares 43 calls of two builds by hash and never prints an amount.
- This server replaced a Node one in December 2026, after a rehearsal script (now `scripts/rehearse-sqlite.sh`) ran both on a restored copy of
  production: 0 differences in 43 checks, and the same export cell by cell.

## Commands

```sh
npm run test:go                                                         # go vet + go test (needs Go: brew install go)
TEST_DATABASE_URL=postgres://user:pw@127.0.0.1:PORT/db npm run test:go   # also the database tests (disposable DB only!)

# run it
DATABASE_URL=sqlite:/tmp/moneyrill.db KEY_FILE=secrets/token.key go run ./src/server/cmd/moneyrill-server

# image (from the repository root)
docker build -t moneyrill:local .
```

`go.mod` is at the repository root so `embed.go` can embed `src/server/migrations/*.sql` and the built UI.
