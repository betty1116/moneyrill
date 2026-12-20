# SQLite instead of PostgreSQL

Status: **proposal, not decided** (2026-12-20). Nothing here is built. The owner decides whether to do it and which
option to take in [Open decisions](#open-decisions). Nothing in production, staging or the Mac app changes until then.

## Why

The Mac app bundles PostgreSQL 17 (built from source, signed, about 19 MB, started over a Unix socket, stopped on quit).
For one person's data that is a lot of machinery:

- `macos/scripts/build-postgres.sh` and `bundle-postgres.sh`: a pinned source build, signing, a second process to start,
  supervise and stop.
- A PostgreSQL major upgrade (17 to 18) needs `pg_upgrade` on the data directory inside a shipped app.
- Backups need `pg_dump`/`pg_restore`, and Time Machine cannot cover the live database.
- Tests need a disposable PostgreSQL (`scripts/integration.sh`).

SQLite is one library in the Go binary and one file on disk. [Wealthfolio](https://github.com/wealthfolio/wealthfolio)
(a local-first finance app in Rust) does this: its migrations keep money in `TEXT` columns and do the arithmetic with
`rust_decimal` in application code. We read only its migrations and `Cargo.toml`, not its query code.

## Goals and non-goals

Goals: one database engine for the Go server (Mac app, Docker staging, Docker production); no PostgreSQL in the Mac app;
no change to the API, the web UI, the iOS app or any number the app shows; no loss of the existing production data.

Non-goals: a new schema, new features, a different sign convention. The Node server is not ported (see
[Prerequisite](#prerequisite-retire-the-node-server)). A mixed setup (SQLite in the Mac app, PostgreSQL in Docker) is
rejected: it doubles the SQL dialects and the tests ([Open decisions](#open-decisions), 1).

## Prerequisite: retire the Node server

`server/` has its own copy of the SQL (`pg`, `jsonb_to_recordset`, advisory locks, pg-boss). Moving the Go server to
SQLite while Node still runs on PostgreSQL leaves two backends that must give identical answers, which `tests/integration.ts`
and `scripts/rehearse-go.sh` currently check. Do this plan **after** the open TODO item "Retire the Node server" (or
drop the Node server in the same series of changes).

## What changes, measured on the code today

| Area                  | Today (Go server, `server-go/`)                                                                                                                                                      | With SQLite                                                                                                                                                  |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Driver                | `pgx/v5`, `pgxpool`; `internal/pgjson` turns rows into JSON                                                                                                                          | `modernc.org/sqlite` (pure Go, keeps cross-compiling and the small Docker image; slower than the C driver, measured in phase 0) behind a small `internal/db` |
| Money columns         | `numeric(24,8)`: `amount`, `current_balance`, `price`, `value`, `cost_basis`, `holdings_adjustment`, `net_worth`, `assets`, `liabilities`, `close`, `fees`, `weighted_amount`        | [Money storage](#money-storage)                                                                                                                              |
| High precision        | `quantity numeric(28,12)`, benchmark `level numeric(24,10)`                                                                                                                          | `TEXT`, arithmetic in Go                                                                                                                                     |
| Aggregates over money | `sum(...) FILTER (WHERE ...)` in `readapi/reports.go` (about 8 sites), `ledger/recompute.go` (3), `readapi/cashflows.go` (1), `syncer/market.go` (`SUM(quantity * (close - price))`) | Exact with integer columns; `quantity * price` products move to Go                                                                                           |
| `FILTER (WHERE ...)`  | PostgreSQL syntax                                                                                                                                                                    | Supported by SQLite 3.30+ (the bundled version is newer); keep                                                                                               |
| `round(x, 2)::text`   | PostgreSQL `numeric` rounding (half away from zero)                                                                                                                                  | Round in Go with `decimal`, or on integers; tested against the same expected values                                                                          |
| Casts `::text` etc.   | many (`::text`, `::date`, `::jsonb`, `::numeric`, in the Go and Node SQL)                                                                                                            | `CAST(... AS TEXT)`                                                                                                                                          |
| Dates and timestamps  | `date`, `timestamptz` (32 columns)                                                                                                                                                   | `TEXT` in `YYYY-MM-DD` and RFC 3339 UTC (the spec already says dates are UTC days); `STRICT` tables                                                          |
| `jsonb`               | 13 columns; `jsonb_to_recordset` for bulk inserts (seed, prices, benchmarks, Monarch import)                                                                                         | `TEXT` holding JSON; `json_each` for bulk inserts (or plain prepared inserts in one transaction)                                                             |
| Search                | `ILIKE` in `readapi/transactions.go` (2 places)                                                                                                                                      | `LIKE` ignores case for ASCII only; use a lower-cased shadow column or `COLLATE NOCASE` plus tests with accented names                                       |
| Locks                 | `pg_advisory_xact_lock` (migrate, ledger recompute, seed), `FOR UPDATE` (holdings)                                                                                                   | One writer connection and `BEGIN IMMEDIATE`; a Go mutex for the sync-wide lock                                                                               |
| Migrations            | 16 numbered `.sql` files, `schema_migrations` with sha256 checksums                                                                                                                  | Same mechanism and numbering; the baseline is rewritten for SQLite as a new numbered file set (see [Schema](#schema-and-migrations))                         |
| Backups               | `pg_dump -Fc`, encrypted; `pg_restore` to verify and import (`internal/backup`)                                                                                                      | `VACUUM INTO` a temp file, then the same encryption; verify with `PRAGMA integrity_check`                                                                    |
| Tests                 | disposable PostgreSQL (`scripts/integration.sh`, `integration-go.sh`)                                                                                                                | a temp file or `:memory:`; no Docker for the integration test                                                                                                |

## Money storage

SQLite has no decimal type; its `REAL` is a 64-bit float, and `SUM()` over text is also float. Principle 00 says money
is never floating point, so the choice matters more than anything else in this plan.

**Recommended: scaled integers for amounts, `TEXT` for high-precision values.**

- Columns that are `numeric(24,8)` today hold amounts, balances, values and prices with 8 decimals. Store them as
  `INTEGER` (a signed 64-bit count of 10^-8 units). The range is about plus or minus 92 billion units, far beyond
  personal finance. `SUM`, comparison, sorting, `GROUP BY` and `FILTER` are then **exact in SQL**, so most report queries
  keep their shape. The Go layer converts at the edge (`decimal` string in, integer out, and back); the API and the UI
  still see decimal strings with the same formatting as today.
- `quantity numeric(28,12)` and benchmark `level numeric(24,10)` do not fit that scale (12 decimals leaves about 9.2
  million units). Store them as canonical decimal `TEXT` and compute with `decimal` in Go. Never `ORDER BY`, compare or
  `SUM` them in SQL (text sorts lexicographically).
- Any product of two stored numbers (`quantity * price`, `quantity * (close - price)` in `syncer/market.go`) is computed in
  Go, never in SQL.
- A guard test fails the build when a query sums or multiplies a `TEXT` money column, and a migration test checks every
  money column's declared type.

**Alternative (Wealthfolio's way): everything `TEXT`, all arithmetic in Go.** Simpler rule, readable in a SQLite shell,
but every `sum`, sort and filter over money moves into Go, which rewrites the report queries and costs speed on large
ranges. Choose it if you prefer one rule over fewer rewrites.

Either way the existing invariants must hold: Plaid's sign is kept, amounts have two decimals when shown, quantities keep
full precision, an excluded account never counts.

## Schema and migrations

- Add a `STRICT` SQLite schema as a new migration series for the Go server (the Node-compatible PostgreSQL files stay in
  git history). Keep names, constraints, indexes and defaults; map types as in the table above. Foreign keys on
  (`PRAGMA foreign_keys=ON`), `journal_mode=WAL`, `synchronous=NORMAL` (or `FULL` if durability matters more than speed),
  `busy_timeout` set.
- Keep "applied once, inside a transaction, recorded with a checksum, an applied migration is never edited".
- The environment identity check (a database knows whether it is staging or production) stays; it lives in the same table
  as today.

## Moving the real data

Production is real money data, so this is a one-way, rehearsed step, never done on the owner's initiative.

1. Add `moneyrill-server export-sqlite`: reads a PostgreSQL database (a restored backup, never the live one) and writes a
   SQLite file, converting each column with the rules above and checking row counts per table.
2. Rehearse on a restored copy of production, the same way `scripts/rehearse-go.sh` does: run the same API checks
   (`api-snapshot.py baseline|compare`) on the PostgreSQL build and the SQLite build and require **zero differences**,
   including the JSON and CSV exports and the net-worth history.
3. The Mac app's "Move in" import (`internal/backup/importer.go`) accepts the SQLite file (and still reads a PostgreSQL
   backup by converting it first, for people moving from Docker).
4. Keep the last PostgreSQL backup untouched until the owner has run on SQLite for a while.

## Phases

0. **Spike** (a scratch branch, made-up data): open the schema in `modernc.org/sqlite`, run the read routes and the sync
   against it, measure the report queries on a few thousand transactions, and confirm the decimal round trip. Output: the
   decision between the two money options with numbers.
1. **Storage seam**: an `internal/db` layer (open, transaction, lock, JSON rows) so the services stop importing `pgx`.
   PostgreSQL still works. No behaviour change.
2. **SQLite schema and queries**, route group by route group, each checked against the PostgreSQL answers on the demo seed.
3. **Backups and import** on SQLite (`VACUUM INTO`, encryption unchanged, verify, import).
4. **Data conversion tool and rehearsal** on a restored production copy.
5. **Mac app**: drop `build-postgres.sh`, `bundle-postgres.sh`, the Postgres start and stop, the socket and
   `pg_ctl` supervision from `macos/` (`Backend.swift`); update `macos/README.md`.
6. **Docker**: staging and production compose files lose the `db` service; the data lives in a volume file.
   `scripts/integration.sh`, `deploy.sh`, `ship.sh`, `backup.sh`, `restore.sh` and `rehearse-go.sh` are rewritten.
7. **Docs**: `00-principles.md` (Database), `02-foundation.md`, `10-operations-and-release.md`, `README.md`, `TODO.md`,
   `CHANGELOG.md`, `docs/development/*`, `server-go/README.md`.

Each phase is its own pull request or merge, stages on staging, and keeps `npm run check` and the Go tests green.

## Invariants to test (besides the happy path)

- A money column round-trips exactly: `0.1 + 0.2` style values, 8-decimal prices, negative amounts, the largest balance
  that fits.
- Sums are exact: a report over many rows equals the sum computed with `decimal` in the test.
- An excluded account never counts; a failed sync provider does not break the others; user edits win over synced data.
- Case-insensitive search finds accented merchant names the same way as before.
- Two writes at once (a sync and a user edit) both succeed or one waits; neither corrupts the other (single writer).
- A backup restores to a database whose `integrity_check` is `ok` and whose row counts match; a corrupt or wrong-key
  backup is refused.
- A power cut in the middle of a write (kill the process) leaves a consistent database (WAL recovery).

## Acceptance checks

1. The Go integration test passes on SQLite with no Docker and no PostgreSQL installed.
2. On a restored copy of production: `api-snapshot.py compare` shows 0 differences and the exports are byte-identical.
3. The Mac app builds with no `postgres` folder in its resources, starts, syncs against Plaid Sandbox and quits cleanly.
4. A daily encrypted backup is made, verified and restored on a clean machine.
5. Backups and the live database file stay out of git; no balance or token appears in a log.

## Risks and costs

- **Money arithmetic** is the main risk: one query that sums a `TEXT` column silently returns a float. The guard test
  and the rehearsal comparison exist for this.
- **Single writer**: fine for one person, but a long sync transaction blocks user edits. Keep write transactions short.
- **`modernc.org/sqlite` speed**: acceptable for personal data volumes; measured in phase 0, with the C driver
  (`mattn/go-sqlite3`, needs CGo) as the fallback.
- **Rewrite size**: about 13k lines of Go, with SQL concentrated in `readapi`, `writeapi`, `syncer`, `ledger`, `seed`,
  `backup`, `migrate` and `rules`. Estimate several days of focused work plus the rehearsal, not an afternoon.
- **Loses**: PostgreSQL's types, `jsonb`, advisory locks, `pg_dump` tooling, and the option to point a second app at the
  same database over the network (the app is single-user and local, so this is not used today).
- **Gains**: no database process, no bundled build, no `pg_upgrade`, file-copy backups, simpler tests, and a smaller app.

## Open decisions

1. **One engine or two?** Recommended: SQLite everywhere (Mac, staging, production). The alternative, SQLite in the Mac
   app only, keeps PostgreSQL in Docker and doubles the dialect work.
2. **Money storage**: scaled integers plus text (recommended) or all text (Wealthfolio's way).
3. **Driver**: `modernc.org/sqlite` (recommended unless phase 0 shows it is too slow) or `mattn/go-sqlite3`.
4. **When**: after the Node server is retired, and after the owner has moved production into the Mac app, or before? Doing
   the conversion before the Move-in avoids converting a PostgreSQL backup at import time.
