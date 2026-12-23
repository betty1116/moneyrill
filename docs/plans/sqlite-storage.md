# SQLite instead of PostgreSQL

Status: **decided, not built** (2026-12-22): SQLite everywhere, money as text, see [Decisions](#decisions). Production,
staging and the Mac app stay on PostgreSQL until the owner approves the [cutover](#moving-the-real-data).

Base: written against `feature/mac-ios-app`. The work happens on `feature/sqlite` and is squash-merged into
`feature/mac-ios-app` as one feature.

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
`rust_decimal` in application code. Its query code (commit `60ce447`, `crates/storage-sqlite`) says why: `SUM()` over
`TEXT` would cast to `REAL`, so it loads the rows and adds them in Rust.

## Goals and non-goals

Goals: one database engine for the Go server (Mac app, Docker staging, Docker production); no PostgreSQL in the Mac app;
no change to the API, the web UI, the iOS app or any number the app shows; no loss of the existing production data.

Non-goals: a new schema, new features, a different sign convention. The Node server is not ported (see
[Prerequisite](#prerequisite-retire-the-node-server)). A mixed setup (SQLite in the Mac app, PostgreSQL in Docker) is
rejected: it doubles the SQL dialects and the tests.

## Prerequisite: retire the Node server

**Done** (2026-12-22, on this branch). The Node server had its own copy of the SQL, so moving the Go server to SQLite
beside it would have left two backends that must give identical answers. Its tests are ported to Go, the migrations live
in `server-go/migrations/`, and `tests/integration.ts` drives the Go server alone. Production still runs a Node image, so
`rollback.sh` keeps a way to start one (`compose.production.node.yaml`).

## What changes, measured on the code today

| Area                  | Today (Go server, `server-go/`)                                                                                                                                                | With SQLite                                                                                                                             |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------- |
| Driver                | `pgx/v5`, `pgxpool`; `internal/pgjson` turns rows into JSON                                                                                                                    | `modernc.org/sqlite` (pure Go, keeps cross-compiling and the small Docker image; fast enough in the trial) behind a small `internal/db` |
| Money columns         | `numeric(24,8)`: `amount`, `current_balance`, `price`, `value`, `cost_basis`, `holdings_adjustment`, `net_worth`, `assets`, `liabilities`, `close`, `fees`, `weighted_amount`  | `TEXT`, see [Money storage](#money-storage)                                                                                             |
| High precision        | `quantity numeric(28,12)`, benchmark `level numeric(24,10)`                                                                                                                    | `TEXT`, arithmetic in Go                                                                                                                |
| Aggregates over money | `sum(...) FILTER (WHERE ...)` in `readapi/reports.go` (9 lines), `ledger/recompute.go` (3), `readapi/cashflows.go` (1), `syncer/market.go` (`SUM(quantity * (close - price))`) | All move into Go: SQL returns rows                                                                                                      |
| `FILTER (WHERE ...)`  | PostgreSQL syntax                                                                                                                                                              | Gone with the money sums; still works for counts                                                                                        |
| `round(x, 2)::text`   | PostgreSQL `numeric` rounding (half away from zero)                                                                                                                            | Round in Go with `decimal`; tested against the same expected values                                                                     |
| Casts `::text` etc.   | many (`::text`, `::date`, `::jsonb`, `::numeric`, in the Go and Node SQL)                                                                                                      | `CAST(... AS TEXT)`                                                                                                                     |
| Dates and timestamps  | `date`, `timestamptz` (32 columns)                                                                                                                                             | `TEXT` in `YYYY-MM-DD` and RFC 3339 UTC (the spec already says dates are UTC days); `STRICT` tables                                     |
| `jsonb` operators     | `value #>> '{}'` and `to_jsonb()` on `settings` (`migrate`, `backup/importer.go`, `backup/keycopy.go`)                                                                         | `json_extract` and `json_quote`                                                                                                         |
| `jsonb`               | 13 columns; `jsonb_to_recordset` for bulk inserts (seed, prices, benchmarks)                                                                                                   | `TEXT` holding JSON; `json_each` for bulk inserts (or plain prepared inserts in one transaction)                                        |
| Search                | `ILIKE` in `readapi/transactions.go` (2 places)                                                                                                                                | `LIKE` ignores case for ASCII only; use a lower-cased shadow column or `COLLATE NOCASE` plus tests with accented names                  |
| Locks                 | `pg_advisory_xact_lock` (migrate, ledger recompute, seed), `FOR UPDATE` (holdings)                                                                                             | One writer connection and `BEGIN IMMEDIATE`; a Go mutex for the sync-wide lock                                                          |
| Migrations            | 16 numbered `.sql` files, `schema_migrations` with sha256 checksums                                                                                                            | Same mechanism and numbering; the baseline is rewritten for SQLite as a new numbered file set (see [Schema](#schema-and-migrations))    |
| Backups               | `pg_dump -Fc`, encrypted; `pg_restore` to verify and import (`internal/backup`)                                                                                                | `VACUUM INTO` a temp file, then the same encryption; verify with `PRAGMA integrity_check`                                               |
| Tests                 | disposable PostgreSQL (`scripts/integration.sh`)                                                                                                                               | a temp file or `:memory:`; no Docker for the integration test                                                                           |

The recovery-key copy of the bank and Plaid keys (`internal/backup/keycopy.go`) lives in `settings`, so it must survive the
conversion and stay inside every SQLite backup: a backup plus the recovery key still brings back the bank connections.

## Money storage

**Decided (2026-12-22): every money value, quantity and benchmark level is stored as decimal `TEXT`, and all arithmetic
is done in Go.** SQLite has no decimal type; its `REAL` is a 64-bit float, and `SUM()` over `TEXT` returns one without
any error. Principle 00 says money is never floating point.

- **Format.** A plain decimal string (`-12.34`): no exponent, no thousands separator, no leading `+`, no `-0`. The API
  and the UI see the same strings and formatting as today.
- **Arithmetic.** Sums, differences, products, rounding (half away from zero) and ratios are done in Go with
  `shopspring/decimal`. It is a new dependency, justified because every report goes through it and it was up to about 15%
  faster than `big.Rat` in the trial.
- **What SQL still does.** Filtering by account, category, date and flags, joins, and paging. It returns rows; Go groups
  and adds them.
- **What SQL must not do with these columns.** `SUM`, `AVG`, `TOTAL`, `MIN`, `MAX`, arithmetic, `ORDER BY`, or a
  comparison with another number (text sorts character by character). Where only the sign matters, as in the
  income-or-expense lookup, test for a leading `-`, or decide in Go.
- **Write rounding.** PostgreSQL rounds extra decimals to the column's scale on insert (8 for money, 12 for quantities,
  10 for benchmark levels). SQLite does not, so one Go function per scale rounds before every write.
- **Guards.** A test fails the build when a query aggregates, calculates with, sorts or compares a decimal column, and
  every write goes through the rounding functions.

Considered and not chosen: amounts as integers counting 10^-8 units. SQL would keep summing them exactly and most report
queries would keep their shape, but it needs a conversion at every edge, a second rule for quantities, and has a range of
about 92 billion. Speed did not separate the two ([Trial results](#trial-results)).

The existing invariants must hold: Plaid's sign is kept, amounts have two decimals when shown, quantities keep full
precision, an excluded account never counts.

## Schema and migrations

- Add a `STRICT` SQLite schema as a new migration series for the Go server (the Node-compatible PostgreSQL files stay in
  git history). Keep names, constraints, indexes and defaults; map types as in the table above. Foreign keys on
  (`PRAGMA foreign_keys=ON`), `journal_mode=WAL`, `synchronous=NORMAL` (or `FULL` if durability matters more than speed),
  `busy_timeout` set.
- Keep "applied once, inside a transaction, recorded with a checksum, an applied migration is never edited".
- The environment identity check (a database knows whether it is staging or production) stays; it lives in the same table
  as today.

## Moving the real data

**Rule: production data is copied, never moved.** The PostgreSQL volume is not written to, converted in place or deleted
by any step or script here. The owner approves the cutover separately; merging this work is not that approval.

Starting point (checked 2026-12-22): production is PostgreSQL 17 in Docker, all 16 migrations applied (the same files as
this branch), running the **Node** server from `main`. So the cutover changes the server and the database together, and the
rehearsal must compare today's production image with the Go server on SQLite. The daily backup job was not installed.

**Before any work on real data**

1. A fresh production backup that passes `scripts/restore-check.sh`, and the daily backup job running.
2. A copy of that backup, `secrets/backup.key`, `secrets/production.key` and `.env.production` off this computer, with the
   keys kept apart from the backup. The database alone cannot open the bank connections.

**The converter** (`moneyrill-server export-sqlite`) reads a **restored backup**, never the live database, in one read-only
transaction, and writes a new file; it refuses to overwrite one. It fails, leaving no usable file, unless:

- every PostgreSQL table and column is either converted or on an explicit skip list (an unknown one is an error);
- every row of every table, read back from SQLite, equals its source value exactly (decimals by value, timestamps to the
  microsecond, JSON by content), not only the row counts;
- `PRAGMA integrity_check` and `foreign_key_check` are clean, and id sequences continue after the highest id;
- the environment identity is production, and every bank token still opens with the production key (counts only are printed).

**Rehearsal**, as often as needed, on a restored copy with no Plaid keys: today's production image on PostgreSQL against the
Go server on the converted file: `scripts/rehearse-sqlite.sh`. It must show **0 differences**. Row order counts only where
today's version promises one (it sorts the overview by day only and the export not at all), and `updated_at` is left to the
converter's own comparison, because each server corrects automatic categories when it starts.

**Cutover** (the owner says when)

1. Stop the production app and worker; leave the database running. Nothing can be written from here on.
2. Take the final backup, run the restore check, and copy it to a folder that backup rotation does not touch (`backup.sh`
   deletes all but the newest 14).
3. Convert from that backup into a **new** volume with a new name, with every check above.
4. Start the new version and compare it with the snapshot taken before step 1. The owner checks accounts and net worth.
5. Take the first SQLite backup and restore it into a scratch file to prove it works.

If any step fails, start the old image again on the untouched PostgreSQL volume: nothing is lost.

**Afterwards**

- The old volume, the old image and the final backup are kept. Only the owner removes them, by hand, after at least 30 days
  and a proven SQLite restore. No script offers it, and `docker compose down -v` is never used.
- Going back later is possible, but the old database lacks what happened since: bank data syncs again, while edits, manual
  entries and rules made on SQLite do not. Export them first.
- `deploy.sh` refuses to start production on an empty SQLite database while a PostgreSQL volume for the installation exists
  (as `check_instance` does today for a changed name).

**Or straight into the Mac app** (the owner asked for this on 2026-12-22): `scripts/docker-to-mac.sh` converts a production
backup on a throwaway copy into one that "Move in" takes, so Docker's production need not move first. The rules above hold:
Docker's database is only copied, and stays. Steps: OPERATIONS.md, "From Docker to the Mac app".
Done on 2026-12-22: every value and bank connection came across, and the first sync in the Mac app succeeded.

**Then the Mac app.** Moving production into it comes after the cutover, as a separate step: "Move in"
(`internal/backup/importer.go`) takes a SQLite backup (`.db.enc`) made by Docker after its own move. A PostgreSQL backup is
refused with that advice: converting one needs a running PostgreSQL, which the Mac app is to lose. Docker's sync is stopped
first so that only one copy is live, and the Docker volume is kept in the same way.

## Phases

0. **Spike** (done for the report queries, [Trial results](#trial-results); the sync and other routes were not run).
1. **Storage seam** (done 2026-12-22): `internal/db` (open, transaction, savepoint, named locks, JSON rows, error checks) is
   the only package that imports `pgx`; `seam_test.go` keeps it so. Still PostgreSQL, no behaviour change: the server before
   and after gave 0 differences in 43 checks on the demo data. The SQL itself is still PostgreSQL's, for phase 2.
2. **SQLite schema and queries**, route group by route group, each checked against the PostgreSQL answers on the demo seed.
   `internal/db` opens both engines meanwhile, so most SQL is written once for both and one test compares the answers;
   the PostgreSQL half goes when the last group is done.
   - [x] The schema (`server-go/migrations-sqlite/001_schema.sql`), `internal/money`, migrations, demo data, the net worth
         rebuild and `GET /api/overview` (2026-12-22). `overview/engines_test.go` compares every stored value and the answer.
   - [x] Sign-in (`auth`) and every read route (`readapi`: transactions, categories, rules, reports, cash flows, schedule,
         export) (2026-12-22). SQL filters and returns rows; reports group and add them in Go, once per request.
         `readapi/engines_test.go` compares every filter on both engines.
   - [x] Rules, the write routes (`writeapi`) and sync (`syncer`) (2026-12-22). `engines_test.go` in both compares every
         table after every edit and after whole syncs against a made-up bank. **The server runs on SQLite**
         (`DATABASE_URL=sqlite:/path`), and `scripts/integration.sh` runs the API test on both engines.
         `db/deadlock_test.go` refuses code that uses the DB inside its own transaction (one writer: it would wait forever).
   - [ ] Drop the PostgreSQL half (`db/postgres*.go`, `db.Pick`, `migrations/`, pgx). Only after phases 3 to 6: production,
         the backups and the conversion still need it.
3. **Backups and import** on SQLite (done 2026-12-22, `internal/backup/sqlite.go`), with no PostgreSQL tools. A backup is a
   `VACUUM INTO` copy made while the server runs, checked (`integrity_check`, `foreign_key_check`), encrypted as before,
   and read back in full against the checksum of the copy. It is named `.db.enc`; the `.dump.enc` files from before the move
   are never counted or rotated away. "Move in" restores beside the empty database, checks it, applies missing migrations
   and swaps the file in one rename; it refuses a damaged file, a wrong key, another environment, a newer version and a
   database that is in use. `check-backup FILE` proves that a backup restores. A PostgreSQL backup going into a
   SQLite installation is refused with a message.
4. **Data conversion tool and rehearsal** ([Moving the real data](#moving-the-real-data)).
   - [x] The converter (`internal/convert`, `moneyrill-server export-sqlite FILE.db`) and `scripts/rehearse-sqlite.sh`
         (2026-12-22), on made-up data: tests change one value in every column and each is found; an unknown table, column
         or type, `NaN`, an infinite or BC date each stop it. The rehearsal ran the production image against this version
         on 20,000 made-up transactions: 0 differences in 43 checks, and it fails when one amount is changed.
   - [x] The rehearsal on a restored production backup. First run by the owner on 2026-12-22: every value came across and
         every bank connection opened; 42 of 43 checks were the same. The accounts CSV differed only in the order of accounts
         that share a kind and a name, which the Node server leaves open; the check now allows that and nothing else. Run
         again the same day: 0 differences in 43 checks.
5. **Mac app** (done 2026-12-22): no PostgreSQL in the bundle (63 to 48 MB), no second process to supervise. The app opens
   `<mode>/db/moneyrill.db`. `macos/scripts/convert-data.sh` converts a copy of an earlier version's data; without it the app
   refuses to start next to an old `pg` folder. The owner's sandbox data was converted, and the old folder's checksum is
   the same as before.
6. **Docker** (built 2026-12-22; no real installation moved yet): one container with the schedule inside, the data in a file
   on a new volume `data`. `deploy.sh` moves an installation only with `MOVE_TO_SQLITE=1` (`scripts/move-to-sqlite.sh`, which
   also goes `--back`); the backup, restore check, rehearsal and rollback scripts run the server's own commands in the
   container. Tried on a throwaway installation that ran the production image with 20,000 made-up transactions: 0 differences
   in 43 checks after the move, after each failure (wrong key, a version that does not start, an interruption) and after going
   back. The trial found that a database the Node server ran on also has pg-boss's own schema (`pgboss`), which stopped the
   converter: that schema, and only that one, is now left out, because it holds no data of the owner.
   - [ ] The owner's staging, then production, each when the owner says so.
7. **Docs**: `00-principles.md` (Database), `02-foundation.md`, `10-operations-and-release.md`, `README.md`, `TODO.md`,
   `CHANGELOG.md`, `docs/development/*`, `server-go/README.md`.

All phases are commits on `feature/sqlite`, each keeping `npm run check` and the Go tests green. The branch is
squash-merged into `feature/mac-ios-app` as one feature once the acceptance checks pass.

## Invariants to test (besides the happy path)

- A decimal column round-trips exactly: `0.1 + 0.2` style values, 8-decimal prices, 12-decimal quantities, negative and
  very large amounts.
- A value with more decimals than its scale is rounded on write as PostgreSQL did.
- Sums are exact: a report over many rows equals the PostgreSQL answer.
- No query aggregates, calculates with, sorts or compares a decimal column.
- An excluded account never counts; a failed sync provider does not break the others; user edits win over synced data.
- Case-insensitive search finds accented merchant names the same way as before.
- Two writes at once (a sync and a user edit) both succeed or one waits; neither corrupts the other (single writer).
- A backup restores to a database whose `integrity_check` is `ok` and whose row counts match; a corrupt or wrong-key
  backup is refused.
- A power cut in the middle of a write (kill the process) leaves a consistent database (WAL recovery).

## Acceptance checks

1. The Go integration test passes on SQLite with no Docker and no PostgreSQL installed.
2. On a restored copy of production: the converter's row-by-row check passes, `api-snapshot.py compare` shows 0 differences
   and the exports are byte-identical. A deliberately changed value, a missing row and an unknown column each make it fail.
3. The Mac app builds with no `postgres` folder in its resources, starts, syncs against Plaid Sandbox and quits cleanly.
4. A daily encrypted backup is made, verified and restored on a clean machine.
5. Backups and the live database file stay out of git; no balance or token appears in a log.

## Risks and costs

- **Money arithmetic** is the main risk: one query that sums a `TEXT` column silently returns a float. The guard test
  and the rehearsal comparison exist for this.
- **One process**: with SQLite the named locks (a sync, for one) hold inside one server process. Docker runs the worker as a
  second one today; phase 6 must run it inside the server (`RUN_WORKER=true`, as the Mac app does).
- **Single writer**: fine for one person, but a long sync transaction blocks user edits. Keep write transactions short.
- **Speed and memory**: reports now load every matching row into Go. Speed matched in the trial; memory was not
  measured.
- **More rewrite than integers**: every money sum moves from SQL to Go.
- **Rewrite size**: about 13k lines of Go, with SQL concentrated in `readapi`, `writeapi`, `syncer`, `ledger`, `seed`,
  `backup`, `migrate` and `rules`. Estimate several days of focused work plus the rehearsal, not an afternoon.
- **Loses**: PostgreSQL's types, `jsonb`, advisory locks, `pg_dump` tooling, and the option to point a second app at the
  same database over the network (the app is single-user and local, so this is not used today).
- **Gains**: no database process, no bundled build, no `pg_upgrade`, file-copy backups, simpler tests, and a smaller app.

## Trial results

Run on 2026-12-22 on made-up data: the demo seed, then 10,000 and 110,000 extra transactions with 8-decimal amounts,
converted from PostgreSQL 17 (the Mac app's build) to `modernc.org/sqlite` 1.64.0, money as integers.

| Query                 | Differences | 10k extra: PostgreSQL / SQLite | 110k extra: PostgreSQL / SQLite |
| --------------------- | ----------- | ------------------------------ | ------------------------------- |
| Report totals         | 0           | 62 / 49 ms                     | 738 / 512 ms                    |
| Monthly series        | 0           | 68 / 51 ms                     | 745 / 548 ms                    |
| Expense by category   | 0           | 49 / 32 ms                     | 551 / 353 ms                    |
| Category summary      | 0           | 70 / 32 ms                     | 923 / 350 ms                    |
| Investment cash flows | 0           | 35 / 24 ms                     | 278 / 302 ms                    |
| Net worth history     | 0           | 9 / 4 ms                       | 9 / 4 ms                        |

Best of 5 runs each, warm, one connection. So integer money keeps the numbers exact and the pure-Go driver is fast
enough; the C driver is not needed.

### Text money, compared

Same data and same day, money kept as `TEXT`: SQL filters and joins, Go parses and adds. 110,000 extra transactions,
with the income/expense lookup computed once (`WITH ... AS MATERIALIZED`) in both designs.

| Query                 | Integers, summed in SQL | Text, `big.Rat` | Text, `shopspring/decimal` |
| --------------------- | ----------------------- | --------------- | -------------------------- |
| Report totals         | 212 ms                  | 263 ms          | 224 ms                     |
| Monthly series        | 243 ms                  | 271 ms          | 234 ms                     |
| Expense by category   | 476 ms                  | 481 ms          | 451 ms                     |
| Category summary      | 488 ms                  | 516 ms          | 480 ms                     |
| Investment cash flows | 306 ms                  | 325 ms          | 286 ms                     |
| Net worth history     | 4 ms                    | 5 ms            | 3 ms                       |

All gave the same numbers. **Speed does not separate the two designs**; the choice is about how much report code moves
into Go and the integer range limit. Query shape matters more: without `MATERIALIZED` the integer totals query took
837 ms, because SQLite recomputed the lookup at each reference (the first table above has that cost in its SQLite
column), while `MATERIALIZED` made expense by category slower (392 to 476 ms). Tune each query in phase 2. Memory use
was not measured.

What the trial found that the port must handle:

- **No `LATERAL`** in SQLite (`ledger/recompute.go`, `readapi/reports.go`, `overview/overview.go`, `syncer/market.go`). The
  net worth rebuild and report queries take the rewrite used in the trial (a join on
  the latest snapshot's `rowid`, and a CTE).
- **Search and accents:** SQLite's `LIKE` and `lower()` ignore case for A to Z only, so `internal/db` registers `fold()` from
  Go and offers `db.Fold` and `db.Contains`; `CAFÉ` finds `Café` on both engines (tested).
- **Name order:** SQLite sorts by bytes (`Banana Zoo _misc apple`, accents last). So does PostgreSQL in Docker
  (`postgres:17-alpine`, checked 2026-12-22), so production's order does not change and no collation is needed. Only the
  Mac app's own PostgreSQL sorts by locale (`apple Banana Éclair`); its lists change to production's order.

Not covered: report filters, the transaction list and its paging, holdings and `quantity * price`, writes, sync,
concurrent writers, backups, the data conversion on real data.

## Decisions

Made by the owner on 2026-12-22:

1. **SQLite everywhere**: the Mac app, Docker staging and Docker production.
2. **Money is `TEXT`** with arithmetic in Go ([Money storage](#money-storage)).
3. **Order**: SQLite first, then production moves into the Mac app. No production data may be lost
   ([Moving the real data](#moving-the-real-data)).
