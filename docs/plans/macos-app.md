# A macOS app with the server built in

> **Changed 2026-12-22:** the app no longer carries PostgreSQL. It keeps its data in one SQLite file
> ([sqlite-storage.md](sqlite-storage.md)); what this plan says about a bundled Postgres is history.

Status: **decided and being built** (updated 2026-12-18). The owner chose the Go server (same API, still runs in Docker)
and a SwiftUI Mac shell around the existing web UI, with the server and database inside the app, usable as the server
for the iOS app. Progress is in [Where it stands](#where-it-stands). The spikes ran in a scratch folder on made-up
data; staging, production and the iOS demo server were not touched. **Plaid Link in a native SwiftUI sheet is verified
in Sandbox**, plain and OAuth banks (see [section 4](#4-connecting-banks-with-plaid)).

## Where it stands

Branch `feature/macos-app-plan` (the plan plus `feature/go-server`); nothing is on `main`, production still runs the
Node server in Docker.

| Part                                  | State                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| ------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Go server (`server-go/`)              | **Every route ported**: sign-in, reads, reports, export, all writes, rules engine, settings, imports, Plaid link/exchange/disconnect, sync, market data, the schedule (replaces pg-boss, with catch-up after sleep). Compression was built in.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| Same server as Node                   | `tests/integration.ts` passes against Go on a disposable database (`scripts/integration-go.sh`), and the demo seed is identical to Node's. The Go Docker image (`Dockerfile.goserver` + `compose.go.yaml`, 44.6 MB) passes the 15 smoke checks on a throwaway copy of the staging stack; Yahoo downloads checked live; `api-snapshot.py` signs in. Production rehearsal on a restored copy (`scripts/rehearse-go.sh`): 0 differences in 43 checks, the export identical. Not yet: the real staging on the Go image.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| Mac shell (`macos/`)                  | SwiftUI window with the web UI in a `WKWebView`; starts Postgres (Unix socket only) and the Go server; token key and Plaid keys in the Keychain; Plaid Link pop-up in a sheet. Built and started; the UI rendered.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| PostgreSQL in the app                 | **Built from source** (2026-12-19): `macos/scripts/build-postgres.sh` builds 17.12 from the official tarball (pinned checksum, cross-checked with Homebrew's), system libraries only, relative library paths; 19 MB in the app with `pg_dump`/`pg_restore`. `tests/integration.ts` passes on it. Universal (Intel) build not done.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| iPhone access                         | **Step 2 built** (sign-in inside the app, `tsnet`): token-gated control routes in the server, and a panel in the Mac app (Connect, Sign in to Tailscale, QR code, Disconnect, Sign out). Checked against Tailscale's servers up to the sign-in link, and sign-out deleting the device state. **Checked by the owner on their tailnet:** the sign-in, the running state and the QR code (2026-12-18). The owner also opened the address from their iPhone's browser (the first attempt failed and a later one worked: on a fresh sign-in the first HTTPS certificate takes over 30 seconds to issue, shown again when the iOS client's own API client timed out on its first request and then passed all 19 other steps; the server now fetches the certificate before it says "connected", not yet re-checked on a fresh sign-in). The iOS app's own API client (`MoneyrillKit`, run from a scratch package) passed every step against the Go server, on localhost and over the tailnet address: sign-in with its cookie, reads, reports, export and a write round trip. **Not checked yet:** the iOS app's screens, reconnecting after sleep. `tailscale serve` (step 1) is not built. |
| Keep awake, launch at login, menu bar | Built: a menu-bar item (the server keeps running when the window closes), keep-awake and launch-at-login settings, catch-up sync after sleep (tested). The keep-awake and launch-at-login switches are not tried yet.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| Plaid Link in the shell               | **Works in Sandbox** (2026-12-19): Link opened inside the app window, the saved-user phone flow and bank picker worked, two token exchanges succeeded (a plain bank: 3 accounts, 219 transactions synced; and the OAuth Platypus bank, which Plaid answers `PRODUCTS_NOT_SUPPORTED` on sync, handled the same way as in the Node server). Not confirmed: whether the OAuth step used the pop-up sheet.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| Plaid Link in the shell               | **Works in Sandbox** (2026-12-19): Link opened inside the app window; the saved-user phone flow and bank picker worked; two token exchanges succeeded (a plain bank: 3 accounts and 219 transactions synced; the OAuth Platypus bank, which Plaid answers `PRODUCTS_NOT_SUPPORTED` on sync, handled as the Node server does). Not confirmed: whether the OAuth step used the pop-up sheet.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| Backups, supervision, first run       | **Built** (2026-12-19): daily encrypted backups by the Go server in the `scripts/backup.sh` format (verified, 14 kept, restore checked), restarts of a stopped server or database on the same port, the backend started at launch, a first-run sheet.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| Releases                              | **Pipeline built, not run for real**: `macos/scripts/release.sh` (Release build, signatures checked, the app started once, DMG, notarization, staple, Sparkle appcast); `--dry-run` passes. Needs the owner's Developer ID, notary profile, Sparkle keys and a feed host.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| Docker import                         | **Tool built** (2026-12-19): Settings → Move in, `moneyrill-server import-backup` (empty installation only, restored aside, environment and token key checked, then swapped). Checked with a `scripts/backup.sh`-format backup on made-up data. Moving production is the owner's decision.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |

## The idea

Today Moneyrill runs as three Docker containers (PostgreSQL 17, the Fastify app, the pg-boss sync worker). The idea
is one Mac app instead: install it, open it, and that Mac is the server. The same Mac is what the iPhone app (branch
`feature/ios-app`) connects to, over Tailscale.

## Recommendation in one paragraph

Rewrite the server in **Go**, keeping the API exactly as it is so the web UI and the iOS app do not change, and keep
**PostgreSQL 17**. The Go server is one static binary with the UI and migrations embedded. It runs in **Docker** for
development, staging and anyone who self-hosts that way, and inside a **native SwiftUI Mac app** (menu bar + window)
next to a bundled Postgres that listens only on a Unix socket. The window shows the existing web UI in a `WKWebView`.
Secrets live in the **Keychain**. **Plaid Link** opens in a sheet from a native SwiftUI button, and an OAuth bank's
page opens in a separate window the app creates (verified in Sandbox); Plaid's Hosted Link in a system browser sheet
is the fallback. The iPhone reaches the Mac
through **Tailscale**: first through the Tailscale app already installed (`tailscale serve`, which works today, kept as a fallback), and mainly
through **`tsnet` built into the Go server**, with a Tailscale sign-in inside the Mac app so no separate Tailscale
install is needed on the Mac. The owner asked for that sign-in workflow, so it is built first. Ship it outside the App Store, signed with Developer ID and notarized, with Sparkle for
updates.

## What the spikes showed so far

All in a throwaway scratch folder (not kept), on an M-series Mac, macOS 27:

| Spike                                                                                           | Result                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| ----------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Bundled PostgreSQL 17.12 (`embedded-postgres` npm binaries), `listen_addresses=''`, Unix socket | `initdb` 2.6 s, empty cluster 39 MB. All 16 migrations applied unchanged in **31 ms**; the current server and pg-boss worker ran against it. `lsof` showed **no TCP listener** for Postgres. Idle Postgres used about 49 MB RSS.                                                                                                                                                                                                           |
| Binary size                                                                                     | That package is a universal (x86_64 + arm64) build: **140 MB** of unique files; arm64-only is roughly half. It has `initdb`, `pg_ctl` and `postgres` only: **no `pg_dump`, `pg_restore` or `psql`**, so the product needs its own build (below).                                                                                                                                                                                           |
| PGlite 0.6.3 (Postgres in WebAssembly)                                                          | All 16 migrations applied unchanged, but every connection shares **one session**: two clients both got `pg_try_advisory_lock(931877)` (the sync lock, which must be exclusive), and the second client **hung** while the first held a transaction open. The bundled Postgres behaved correctly. Not usable.                                                                                                                                |
| Current server as one Node file (`esbuild`)                                                     | Worked (5.5 MB plus migrations), but **superseded** by the Go plan: a Node bundle would also need a ~100 MB runtime and the JIT entitlement.                                                                                                                                                                                                                                                                                               |
| Plaid Link in a native SwiftUI Mac app (Sandbox, separate throwaway project)                    | **Works**, plain and OAuth banks. A SwiftUI button opened a sheet hosting Link (`WKWebView`); Link's result came back to Swift, a token server on `127.0.0.1` exchanged it. Plain bank: 14 accounts. OAuth bank: Link opened the bank's page in a separate window the app created, it closed after approval, and the exchange returned 9 accounts. No redirect URI was registered. Details in [section 4](#4-connecting-banks-with-plaid). |
| Bind address                                                                                    | `server/index.ts` listens on **`0.0.0.0`**: correct inside Docker (Compose publishes `127.0.0.1` only), wrong natively. The Go server must default to `127.0.0.1` and refuse `0.0.0.0` (see Safety).                                                                                                                                                                                                                                       |

## 1. Shape of the app

```
Moneyrill.app/Contents/
  MacOS/Moneyrill                      ← Swift shell: menu bar, window (WKWebView), Keychain, login item, sleep/wake
  Helpers/moneyrill-server             ← the Go binary (UI and migrations embedded)
  Helpers/postgres/{bin,lib,share}     ← PostgreSQL 17, built for this app
  Resources/  Info.plist
```

- The Swift shell is a menu bar app started at login (`SMAppService.mainApp`). It starts Postgres on a socket in a
  `0700` folder, then `moneyrill-server`, and passes the secrets from the Keychain on a pipe (never in arguments,
  environment or files). It restarts a crashed child with backoff and stops both cleanly on quit (`SIGTERM`, then
  `pg_ctl stop -m fast`). Closing the window keeps the server running; quitting warns that the phone can no longer
  connect.
- The window is the existing web UI at `http://127.0.0.1:<port>`. Native Mac screens from `MoneyrillKit` (it already
  declares `.macOS("26.0")`) can replace it later, one screen at a time, behind the same API.
- **Why a Swift shell and not Go alone** (Wails gives Go + the same webview): Keychain, sleep/wake events, the menu bar
  and login items are native APIs; from Go they go through cgo packages. The iOS app is already Swift.

Rejected shapes: Electron (adds Chromium, ~250 MB, and reuses none of the Swift work); a Node server bundled as is
(works, see spikes, but ~100 MB of runtime and two runtimes to sign); a Swift server (reuses no server code and Docker
would still need one).

**Size estimate** (unpacked, arm64): Go server 15-30 MB, UI a few MB, Postgres with `pg_dump`/`pg_restore` ~70 MB,
Swift shell a few MB, `tsnet` adds roughly 15-25 MB. About 110-130 MB, likely 40-60 MB as a DMG (Docker today: a
540 MB image plus Docker Desktop). Not measured.

## 2. The Go server

### Why Go (and not Rust)

- **Plaid has an official Go library** (`github.com/plaid/plaid-go`). Plaid ships no official Rust client; we would
  generate one from Plaid's OpenAPI spec or use a community crate, and own its bugs, on the part where a mistake costs
  real connections.
- Mature parts for everything the server does: `pgx` (Postgres), `shopspring/decimal` (exact money, like
  `decimal.js`), River or `robfig/cron` + the existing advisory lock (replacing pg-boss), `net/http` (routing,
  cookies), `golang.org/x/crypto/scrypt` and `crypto/aes` (passphrase and token encryption), and `tsnet` (Tailscale,
  below), which exists only for Go.
- One small static binary, no JIT entitlement, trivial to put in a Docker image or a Mac bundle.
- Rust would work too, but is slower to write and port, and its speed does not matter here: the slow parts today
  (`/overview` sends 8.4 MB) are fixed by the queries and response shape, not the language.

### What is ported

About 6,000 lines of TypeScript under `server/`: 45 routes, the services and their SQL, sign-in, token encryption, the
sync and its schedule, Yahoo prices, benchmarks, archive export/import, the Monarch import, the seed for staging.
The Plaid surface is 10 calls: `linkTokenCreate`, `itemPublicTokenExchange`, `transactionsSync`, `accountsGet`,
`itemGet`, `itemRemove`, `institutionsGetById`, `investmentsHoldingsGet`, `investmentsTransactionsGet` and
`sandboxPublicTokenCreate`.

- **SQL and migrations carry over.** The database stays Postgres, so the queries move mostly as written and
  `server/db/migrations/` stays the one numbered, additive folder (embedded with `//go:embed`). The migration table
  and checksums keep their format so a database migrated by the Node server is recognised as up to date.
- **Formats that must not change**, or existing data breaks:
  - Plaid tokens: AES-256-GCM, `base64(iv[12] ‖ tag[16] ‖ ciphertext)`, key = 64 hex characters
    (`server/services/token-crypto.ts`). Same key, same format, or every connection fails to decrypt.
  - Passphrase: scrypt, N=2^15, r=8, p=1, 64-byte key, 16-byte salt, NFKC-normalised, stored with its parameters in
    `settings.auth_passphrase` (`server/auth/passphrase.ts`). Same, or the owner has to reset the passphrase.
  - Sessions: random 32-byte base64url token in the cookie, SHA-256 hex in the database (`server/auth/service.ts`).
    Same cookie name and attributes.
  - The environment identity stored in the database, the archive format, and the backup format of
    `scripts/backup.sh`.
- **Same configuration**: `APP_ENV`, `PLAID_ENV`, `DATABASE_URL`, `PUBLIC_ORIGIN`, `ALLOW_LAN`, `TAILSCALE_HOST`,
  `TRUST_PROXY`, `SYNC_CRON`, `SYNC_TIMEZONE`, `MARKET_DATA`, with the same checks (`server/lib/config.ts`). In Docker
  the token key still comes from `KEY_FILE`; in the Mac app it arrives on the pipe.
- **Same rules** as today: Host and Origin checks, CSP and security headers, five-attempt lockout, production refusing
  Sandbox tokens and staging archives, user edits winning over synced data, a failed provider not breaking the others,
  logs with no balances, holdings, tokens or account numbers.

### How we know it is the same server

- `tests/integration.ts` runs against the Go server on a disposable database (it talks HTTP, so it does not care what
  language answers).
- `scripts/api-snapshot.py PORT baseline` on the Node server, then `compare` on the Go server, on the same seeded
  data: every endpoint's JSON must match.
- `tests/smoke.ts` against the staged Go build; the web UI tests and the iOS app's `MoneyrillKit` tests are unchanged
  because the API is.
- Go unit tests for the pure parts (`server/lib/*` today: reports, rules, prices, hosts), ported with their cases.
- A rehearsal on a restored copy of production (as `rehearse-migrations.sh` does) before production ever runs the Go
  build: same counts, same overview totals.

The port goes route by route behind the same API. Until it is complete, the Node server stays the one in staging and
production, so there is never a half-ported server holding real data.

### Docker stays

The Go server runs in Docker exactly as it runs in the Mac app; only the packaging differs.

- `Dockerfile`: build with the `golang` image, copy the one binary into a small runtime image (distroless or Alpine).
  Roughly 20-40 MB instead of 540 MB.
- Compose barely changes: the same `db` service, volumes and healthcheck, still published on `127.0.0.1` only. App and
  worker can stay two services (`moneyrill-server serve` / `moneyrill-server worker`) or become one.
- The workflow stays: staging on 3002 with fake data and Plaid Sandbox, `./scripts/ship.sh --stage-only`, the
  integration test on a disposable database, the smoke test, promote on request. Production can keep running on
  Docker until the owner decides to move it.
- Without Docker: `go run ./cmd/server` against a local Postgres for quick iteration.

One codebase, one migrations folder, one set of API tests for both. The Mac app adds only packaging checks (it starts,
binds `127.0.0.1`, survives sleep, upgrades).

## 3. Database: keep PostgreSQL, bundle it

**Bundle PostgreSQL 17**, the same major version as the Docker images, so dumps move both ways.

- **Not SQLite.** The SQL is Postgres throughout: `jsonb` (26 uses), `ON CONFLICT` upserts (29),
  `timestamptz`/`numeric(…)` columns (50+), `::date`/`::text` casts (74), `= ANY($1)` (17),
  `unnest(…) WITH ORDINALITY`, `JOIN LATERAL`, `FILTER (WHERE …)`, `date_trunc`, `FOR UPDATE`, a PL/pgSQL trigger, and
  advisory locks for migrations, seeding and the sync lock. SQLite has no exact decimal type. Changing the database
  on top of changing the language would make the port impossible to check against the current server.
- **Not PGlite**: one shared session (spike above), Postgres 19 in 32-bit WebAssembly, and pre-1.0. It is also a
  JavaScript library, which the Go plan removes.
- **Binaries:** build PostgreSQL 17 from source with a script in the repo (arm64, relocatable install names, each
  binary signed with the hardened runtime), or take them from Postgres.app (PostgreSQL licence). Only `postgres`,
  `initdb`, `pg_ctl`, `pg_dump`, `pg_restore`, `pg_isready`, `psql`. Pin the minor version; update it like a
  dependency.
- **Data location:** `~/Library/Application Support/Moneyrill/` with `db/` (the cluster, `0700`), `run/` (the socket,
  `0700`), `tailscale/` (the `tsnet` state, `0700`), `backups/` (encrypted dumps) and `logs/`. FileVault protects it at
  rest. Exclude `db/` from Time Machine (a copy of a running cluster can be inconsistent) and keep `backups/` in it.
  Postgres never opens a TCP port; connections use `peer` auth over the socket.
- **Backups:** a daily job in the Go server (and before every update and every migration): `pg_dump -Fc`, encrypted in
  the format of `scripts/backup.sh` (`openssl enc -aes-256-cbc -pbkdf2 -iter 600000`, done in Go so no OpenSSL CLI is
  needed), verified by restoring into a throwaway cluster as `restore-check.sh` does, keep 14. A Docker backup
  restores into the Mac app and the reverse.
- **Upgrading Postgres:** minor versions swap binaries. Major versions (17 → 18): ship the old major's binaries for one
  release, back up, dump with the new `pg_dump`, `initdb` a new cluster, restore, keep the old cluster folder until the
  user deletes it.

## 4. Connecting banks with Plaid

The server's part is small and the same in Docker and the Mac app: create a link token, exchange the public token for
an access token, encrypt and save it, sync. `plaid-go` covers all of it. What needs proving is where **Link** runs.

Plaid has no macOS SDK, so even with native SwiftUI screens Link itself is a web page: the app opens it only for
connecting or reconnecting a bank.

**A. A Link sheet opened from native SwiftUI (chosen, verified in Sandbox).**

1. A native **Connect a bank** button opens a SwiftUI sheet hosting a `WKWebView`.
2. The sheet loads a small page served by the server (`/plaid/link`) that creates a link token and opens Link with
   Plaid's `link-initialize.js`.
3. Link's callbacks go to Swift through a `WKScriptMessageHandler`: `onSuccess` hands over the public token, which
   Swift sends to the server to exchange; `onExit` closes the sheet; `onEvent` can drive progress or logging.
4. **OAuth banks:** Link opens the bank's page with `window.open`. The app's `WKUIDelegate` creates a real window for
   it (`createWebViewWith`) and closes it on `webViewDidClose`. The configuration sets
   `javaScriptCanOpenWindowsAutomatically = true`, since Link may open that window after an async step rather than
   inside the click.

**Spike result (2026-12-18, Plaid Sandbox, a throwaway SwiftUI app and a throwaway token server on `127.0.0.1`, no
Moneyrill code; deleted afterwards along with its 3 Sandbox Items):**

| Bank                                                     | Result                                                                                                                                                                                                                             |
| -------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| First Platypus Bank (no OAuth), Sandbox test credentials | Connected, 3 times. Link finished in the sheet; `onSuccess` reached Swift; the exchange and `/accounts/get` returned 14 accounts.                                                                                                  |
| First Platypus Bank – OAuth                              | Connected. Link's `OPEN_OAUTH` opened the bank page in a separate app window; after approval the window closed and Link continued to account selection and success; the exchange returned 9 accounts. **No redirect URI was set.** |

What it showed, and what it did not:

- The OAuth round trip ran in the separate window, so **no redirect URI was needed in Sandbox**. Production may still
  require one for some banks; Plaid's rules for desktop web are to be confirmed. If it does, the Mac's Tailscale HTTPS
  address (`https://moneyrill.tail1234.ts.net/plaid/oauth`) can be registered in the Plaid dashboard (each
  self-hosted install has its own Plaid keys, so its own registration).
- Sandbox's OAuth page is hosted by Plaid. **A real bank's site may refuse to load in an app's web view.** Only a
  production Reconnect will show that; option B is the fallback.
- Size the sheet so Link's buttons stay clear of Plaid's Sandbox-mode panel (the spike used 460 × 900).
- The page the sheet loads must keep the server's CSP (Plaid Link is already allowed there).

**B. Plaid Hosted Link in a system browser sheet (fallback).** The server asks Plaid for a hosted Link URL, the app
opens it with `ASWebAuthenticationSession` (real Safari, which banks accept), Plaid handles the OAuth round trip on its own pages, and the server polls `/link/token/get`
until the public token arrives (no public webhook needed). Avoids the redirect and webview questions; check that the
owner's Plaid plan includes Hosted Link.

**From the iPhone:** at first, connect and reconnect banks on the Mac only (as today); the phone reads data. Later,
optionally, Plaid's native iOS SDK with the same two server calls.

**Reconnect** (update mode) uses the same flow, so existing connections can be repaired without new Items. Never
create new real Plaid Items to test: test in Sandbox, including Sandbox's OAuth test bank.

## 5. Reaching the Mac from the iPhone: Tailscale

The iOS app accepts `http://` only for localhost, and that stays: the passphrase never crosses a network in clear
text. Tailscale gives the phone an HTTPS address that only the owner's devices can reach. Never Funnel.

### Step 1: the Tailscale app on the Mac (works today)

1. The user installs Tailscale on the Mac and the iPhone, same account, with **MagicDNS** and **HTTPS certificates**
   on in the admin console.
2. The Mac app finds the CLI (on the `PATH` or inside `Tailscale.app`; the Mac App Store edition to be checked) and
   reads the name from `tailscale status --json`.
3. **Make it reachable from my phone** runs `tailscale serve --bg --https=443 http://127.0.0.1:<port>` and tells the
   server to accept that name (`TAILSCALE_HOST`, `TRUST_PROXY`). **Turn off** runs `tailscale serve reset`.
4. The app shows the `https://…ts.net` address as a QR code for the iPhone app.

The server stays on `127.0.0.1`; Tailscale holds the certificate.

### Step 2: Tailscale built into the server (`tsnet`)

`tsnet` is Tailscale's Go library for a program that joins a tailnet as its own device. The Go server can use it, so
the Mac needs no Tailscale app (the iPhone still does).

**Sign-in, inside the Mac app:**

1. **Connect to Tailscale** starts `tsnet` in the server with the device name `moneyrill` and the state folder
   `tailscale/`.
2. `tsnet` reports that it needs a sign-in and gives a link (`https://login.tailscale.com/a/…`). The server hands it
   to the Mac app.
3. The app shows **Sign in to Tailscale**, which opens the link in the default browser (and a QR code to approve on
   the phone). The user signs in on Tailscale's site and approves the device; Moneyrill never sees their Tailscale
   password.
4. The server sees the state turn to running, reads its name (`moneyrill.tail1234.ts.net`), gets a certificate and
   serves HTTPS **on the tailnet only**, and accepts that name in its Host check.
5. The app shows the address as a QR code for the iPhone, plus **Disconnect** and **Sign out of Tailscale** (removes
   the device and deletes its state).

A sketch (names to check against the current `tsnet` docs):

```go
ts := &tsnet.Server{Hostname: "moneyrill", Dir: stateDir}
ts.Start()
lc, _ := ts.LocalClient()
st, _ := lc.Status(ctx) // BackendState "NeedsLogin" → st.AuthURL is the sign-in link
// … wait for BackendState "Running", then:
ln, _ := ts.ListenTLS("tcp", ":443") // HTTPS on the tailnet only
go http.Serve(ln, app)
```

| State               | The Mac app shows                                                                                                  |
| ------------------- | ------------------------------------------------------------------------------------------------------------------ |
| Off                 | **Connect to Tailscale**                                                                                           |
| Waiting for sign-in | **Sign in to Tailscale** (opens the link), a QR code, "waiting…"                                                   |
| Connected           | The address, a QR code for the iPhone, **Disconnect**                                                              |
| Sign-in expired     | **Sign in again** (device keys expire, by default after 180 days, unless key expiry is turned off for this device) |
| Error               | What to do, for example "HTTPS certificates are off in your Tailscale admin console"                               |

**Safety, built in:**

- **The sign-in link is sensitive**: whoever opens it can attach the device to their own tailnet. It is shown only in
  the Mac app, never logged and never served by the web API.
- **Only the Mac controls it.** Connect, the sign-in link and sign-out go over the pipe between the Mac app and the
  server (or a `127.0.0.1` endpoint that refuses tailnet requests). A device on the tailnet cannot change the
  Tailscale setup.
- Tailnet only: no Funnel, never `0.0.0.0`. The `tailscale/` folder holds the device's keys: private, not in
  unencrypted backups, deleted on sign-out.
- The tailnet name appears in public certificate-transparency logs, so it must not contain anything personal.
- Sign-in with a pasted auth key can come later for people who manage their tailnet that way.

Built: `server-go/internal/tailnet`. Binary growth is measured: the server went to **25 MB** stripped with `tsnet` in it. The certificate and the connected state worked on the owner's tailnet; still to check: reconnecting after sleep.

**Data size over the phone link.** The API has no response compression and `/overview` is 8.4 MB (1.1 MB gzipped).
The Go server should compress responses and the API performance work should shrink `/overview` before the phone is
used over mobile data.

**Local network without Tailscale** (later, only if needed): HTTPS with a self-signed certificate made by the Mac app
and pinned by the iPhone on QR pairing; Bonjour (`_moneyrill._tcp`) only to find the Mac; `ALLOW_LAN` binding one
private address.

### Sleep and wake

A sleeping Mac answers nothing; the phone shows its existing "can't reach the server" screen.

- **Keep the Mac awake while on power** (`IOPMAssertionCreateWithName`, `PreventUserIdleSystemSleep`): a setting, on
  by default for a desktop, off for a laptop. A closed laptop still sleeps unless on an external display.
- **Catch up on wake:** if the Mac slept through the scheduled sync, the app hears `NSWorkspace.didWakeNotification`
  and the server runs the sync when the last one is older than the last scheduled time. The same check helps Docker.
- The app says plainly that an always-on Mac (a mini) is the right host.

## 6. Secrets and safety

| Secret                            | Docker                                        | Mac app                                                                                                    |
| --------------------------------- | --------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Token key (encrypts Plaid tokens) | `secrets/*.key`, mounted as a file            | Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), generated on first run, passed on the pipe. |
| Recovery (backup) key             | `secrets/backup.key`                          | Keychain, with an **Export** button: without it, backups are useless.                                      |
| Plaid client id and secret        | `.env*`                                       | Keychain, entered once in the app; passed on the pipe.                                                     |
| Plaid access tokens               | in the database, encrypted with the token key | Unchanged.                                                                                                 |
| Sign-in passphrase                | scrypt hash in `settings`                     | Unchanged: created in the web UI on first run; the Mac app never sees it.                                  |
| Database password                 | generated in `.env*`                          | Not needed: `peer` auth on a socket in a `0700` folder.                                                    |
| Tailscale device keys (`tsnet`)   | none                                          | `tailscale/` in the app's data folder, `0700`, deleted on sign-out.                                        |

- **Bind address:** the Go server takes `HOST`, defaults to `127.0.0.1` outside Docker, and refuses anything that is
  not loopback or a private address, the rule `deploy.sh` applies today. Never `0.0.0.0` natively. Tested. With
  `tsnet` the tailnet listener is separate and reaches only the tailnet.
- Until the user turns on phone access the server is on loopback only, so nobody else can claim the passphrase on a
  fresh install.
- The shell refuses to start a second copy on the same data folder (Postgres's `postmaster.pid` covers most of it).

## 7. Distribution

- **Direct download, Developer ID, notarized.** Apple Developer Program ($99/year). Sign every binary inside out with
  `codesign --options runtime` (Go and Postgres need no JIT entitlement), `xcrun notarytool submit`,
  `xcrun stapler staple`. A DMG on GitHub Releases, built by CI from a tag, like the Docker image.
- **Updates with Sparkle** (EdDSA-signed appcast): back up, swap the app, restart, migrations run, health check; on
  failure offer the previous version (migrations stay backward compatible, as the Docker upgrade notes promise).
- **Mac App Store: not now.** A sandboxed Postgres needs testing (shared-memory names, child processes), the app needs
  the incoming-network entitlement, and review of a finance app that runs a server is unpredictable.
- arm64 only unless someone asks for Intel (Go cross-compiles easily; Postgres would need a second build).

## 8. Moving the current installation

The current installation is Docker (Compose projects named after `INSTANCE_NAME`), production on 3003 and staging on 3002. Staging stays Docker
(it is the dev gate, Sandbox only). Production moves in two separate decisions, each the owner's: first to the Go
server (still in Docker), then, optionally, from Docker to the Mac app. Nothing in this exploration touched it.

1. **Go server on Docker.** Rehearse on a restored production copy (counts, overview totals, `api-snapshot.py
compare` against the Node server on the same copy), then promote as any release. Same database, same token key,
   same passphrase; sessions keep working if the cookie is unchanged.
2. **Docker to the Mac app.** `./scripts/backup.sh production` makes the encrypted dump. The Mac app's **Import a
   Moneyrill backup** takes the `.dump.enc`, `backup.key`, the production token key and the Plaid keys, restores with
   `pg_restore --no-owner` (the Docker database user does not matter), runs migrations and shows counts per table
   next to those `restore-check.sh` prints. Rehearse into a separate data folder first and delete it.
3. **Cut over.** Stop the Docker app and worker (`docker compose -p <instance>-production stop`, never `down -v`),
   take a fresh backup, import, sign in with the same passphrase, check accounts and balances.
4. **Never let both sync.** Plaid's `transactions/sync` keeps one cursor per Item; if the Docker worker and the Mac app
   both sync, each misses what the other fetched. After the cut-over Docker stays stopped (keep its volume and the
   dump for a few weeks). Existing Items keep working: **no new Plaid Items**; Reconnect if a bank asks.
5. **Plaid settings.** If a bank needs a redirect URI in Production, register the Mac's Tailscale address in the
   Plaid dashboard before reconnecting it from the Mac app (not needed in the Sandbox test).

## 9. Effort and phases

Rough, for one person working with an assistant; each phase ends usable on its own branch, staged and approved as
usual.

| Phase                      | What                                                                                                                                                                                                                                             | Effort                       |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------- |
| 0. Exploration             | This document; the Postgres, PGlite and Plaid Link spikes.                                                                                                                                                                                       | done                         |
| 1. Spike                   | Go server with health, sign-in, link token and exchange; `tsnet` sign-in and HTTPS on a test device; the Go Docker image. See [Next spike](#next-spike).                                                                                         | done (folded into 2)         |
| 2. Go server, full parity  | Port all 45 routes, sync, schedule (River or cron + lock), prices, archive, imports, seed; `HOST` rule, compression, catch-up sync. Integration test, `api-snapshot.py compare` and smoke test pass; staging runs the Go build.                  | built, parity checks pending |
| 3. Go server in production | Rehearsal on a production copy, then promote on the owner's request (still Docker).                                                                                                                                                              | 2-3 days                     |
| 4. Mac app MVP             | Swift shell, bundled Postgres built from source, supervision, Keychain, first run, daily encrypted backups, Plaid Link in the window, Safari pass on the UI. Signed, notarized DMG, run on Sandbox data first.                                   | started                      |
| 5. iPhone access           | The owner asked for the Tailscale sign-in inside the app, so **step 2 (`tsnet`) first**, `tailscale serve` as a fallback; QR pairing in the iOS app; keep-awake, launch at login, menu bar, catch-up sync after wake (done in the Go scheduler). | in progress                  |
| 6. Import from Docker      | Import flow, count comparison, rehearsal; the production cut-over on the owner's decision.                                                                                                                                                       | 3-5 days                     |
| 7. Releases                | CI: build Postgres, build Go, sign, notarize, Sparkle appcast; update flow with backup and rollback; Postgres major-upgrade path.                                                                                                                | 1-2 weeks                    |
| 8. Later, optional         | Native Mac screens from `MoneyrillKit`; Plaid iOS SDK on the phone; LAN mode with a pinned certificate; auth-key Tailscale sign-in; App Store study.                                                                                             | open                         |

The Go port is the largest part and is worth it only together with the Mac app (or for the smaller Docker image).
First usable Mac app for the owner: phases 1-5, about 8-10 weeks. Complete for other people: phases 1-7, about 10-13
weeks.

## Next spike

Throwaway, in a scratch folder, Sandbox only, nothing on staging or production:

1. A Go server on a copy of the current tables (bundled Postgres on a socket), listening on `127.0.0.1`: `/api/health`,
   the passphrase sign-in (reading a hash made by the Node server, to prove the format), `link/token/create` and the
   public-token exchange (decryptable by the Node code, to prove the token format).
2. `tsnet`: sign in a test device to the owner's tailnet (the owner opens the link), serve a page over HTTPS, open it
   from the iPhone, check the binary size and reconnecting after sleep, then sign the device out and remove it.
3. The Go server as a Docker image on a throwaway database: image size, the integration test's first endpoints.
4. Write the results into this document: what worked, sizes, and the Go server's link-token and exchange calls
   against the verified Link sheet.

Plaid Link in a native Mac app was spiked on its own and works in Sandbox (section 4).

## Risks to check early

- **Real banks' OAuth pages in an app's web view** (Sandbox works) and whether Production needs a redirect URI.
  Fallback: Hosted Link in `ASWebAuthenticationSession`.
- **Port drift:** a subtle difference (rounding, dates in UTC, sort order, null vs missing) between the Node and Go
  servers. Mitigated by `api-snapshot.py compare` on the same data and the rehearsal on a production copy.
- **Safari engine:** charts, date inputs and the hashed inline script under CSP in `WKWebView`.
- **`tsnet` certificates and sleep:** expected to work; not yet tried here.
- **Signing a bundled Postgres** with the hardened runtime: every dylib must be signed; notarization finds the rest.

## Open questions for the owner

1. Is the app for you only, or for other people to download? (Decides phase 7, the Apple Developer account and the
   import/upgrade polish.)
2. Is the Go port worth 3-5 weeks on its own merits, or only if the Mac app goes ahead?
3. Which Mac would be the server: an always-on desktop or mini, or a laptop?
4. ~~Tailscale step 1 only at first, or go straight to the built-in `tsnet` sign-in?~~ **Decided: the sign-in inside
   the app (`tsnet`) first**; `tailscale serve` stays as a fallback for people who already run the Tailscale app.
5. Is connecting banks on the Mac only (as today) enough, or should the iPhone connect banks too (Plaid iOS SDK)?
6. Does your Plaid plan include Hosted Link (the fallback), and is a redirect URI registered today?
7. When (if ever) to move production: to the Go server on Docker first, then to the Mac app?
