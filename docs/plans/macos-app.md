# A macOS app with the server built in

Status: **proposal, for the owner to decide** (2026-12-18). Nothing here is built. The spikes below ran in a scratch
folder on made-up data; staging, production and the iOS demo server were not touched.

## The idea

Today Moneyrill runs as three Docker containers (PostgreSQL 17, the Fastify app, the pg-boss sync worker). The idea
is one Mac app instead: install it, open it, and that Mac is the server. The same Mac is what the iPhone app (branch
`feature/ios-app`) connects to.

## Recommendation in one paragraph

Build a **native SwiftUI shell** (menu bar item + one window) that **supervises the existing server unchanged**: a
bundled Node runtime running a bundled build of `server/`, and a **bundled PostgreSQL 17** listening only on a Unix
socket inside the app's data folder. The window shows the existing web UI in a `WKWebView` at `http://localhost`.
Secrets move to the **Keychain**. The iPhone reaches the Mac through **Tailscale** (already supported), and the app
offers a one-click `tailscale serve`. Ship it **outside the App Store**, signed with Developer ID and notarized, with
Sparkle for updates. Keep Docker as a supported way to run the same server; the Mac app is a second way to run it,
not a fork. Do not switch to SQLite or PGlite. Native Mac screens (reusing `MoneyrillKit`) can come later, one screen
at a time, without touching the server.

## What the spikes showed

All in a throwaway scratch folder (not kept), on an M-series Mac, macOS 27, Node 22.24:

| Spike                                                                                           | Result                                                                                                                                                                                                                                                                                                                                            |
| ----------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Bundled PostgreSQL 17.12 (`embedded-postgres` npm binaries), `listen_addresses=''`, Unix socket | `initdb` 2.6 s, empty cluster 39 MB. All 16 migrations applied in **31 ms**, seed ran, `/api/health` answered. `lsof` showed **no TCP listener** for Postgres. Idle Postgres used about 49 MB RSS.                                                                                                                                                |
| The pg-boss worker (`server/worker.ts`, unchanged) on that socket                               | Started, created its queue and schedule (`Sync worker ready…`).                                                                                                                                                                                                                                                                                   |
| Binary size                                                                                     | That package is a universal (x86_64 + arm64) build: **140 MB** of unique files (npm copies its symlinks, so it shows 340 MB on disk). An arm64-only build is roughly half. It ships `initdb`, `pg_ctl` and `postgres` only: **no `pg_dump`, `pg_restore` or `psql`**, so it is fine for a spike but not for the product (backups need `pg_dump`). |
| PGlite 0.6.3 (Postgres in WebAssembly, in-process)                                              | All 16 migrations applied unchanged; advisory locks, `unnest … WITH ORDINALITY`, `date_trunc` all accepted. Through `pglite-socket` the real server and worker even started.                                                                                                                                                                      |
| …but connection isolation on PGlite                                                             | Two `pg` clients both got `pg_try_advisory_lock(931877)` (the sync lock, which must be exclusive), and the second client **hung** while the first held a transaction open. PGlite is one session shared by every connection. Same test on the bundled Postgres: second lock `false`, uncommitted rows invisible. Correct.                         |
| Server as one file (`esbuild --bundle`, ESM, Node 22)                                           | **5.5 MB** `server.mjs` plus the `migrations/` folder next to it (`migrate.ts` reads them relative to `import.meta.url`). Started against the bundled Postgres, on `127.0.0.1` only, and answered `/api/health`. The UI (`dist/`) would sit next to it; `app.ts` resolves `dist` from the working directory, so the shell sets it.                |
| Bind address                                                                                    | `server/index.ts` listens on **`0.0.0.0`**. Inside Docker that is the container's own interface and Compose publishes it on `127.0.0.1` only. Run natively it would listen on every interface of the Mac. **A native build must change this first** (see Safety). The spike used its own entry point that listens on `127.0.0.1`.                 |

## 1. Shape of the app

| Option                                                                             | For                                                                                                                                                                                                                                                                       | Against                                                                                                                                                                                                                                                                                                      |
| ---------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **A. SwiftUI shell + bundled Node server + WKWebView of the web UI** (recommended) | Server, SQL, migrations, Plaid code and tests stay exactly as they are; Docker and the Mac app run the same code. Native menu bar, Keychain, login item, sleep/wake events, Bonjour. Swift skills and `MoneyrillKit` already exist for iOS. Smallest bundle of the three. | Two runtimes to package (Node, Postgres) and sign. WKWebView is Safari's engine; the UI is tested on Chrome-ish browsers today (a quick pass in Safari is needed). Plaid Link inside a webview needs checking (OAuth banks redirect; see Risks).                                                             |
| B. Electron (or Tauri)                                                             | Electron already contains Node, so no separate runtime; mature auto-update. Tauri gives a small shell.                                                                                                                                                                    | Electron adds Chromium (~250 MB) next to Postgres, and none of the Swift/`MoneyrillKit` work is reused. Tauri still needs a Node sidecar for the server, so it saves little and adds Rust. Keychain, login items and sleep events go through plugins.                                                        |
| C. Full native: Swift server + SwiftUI screens from the iOS app                    | One language; the best Mac feel; no Node.                                                                                                                                                                                                                                 | Rewrites ~4,300 lines of services and SQL, the Plaid client, pg-boss scheduling, migrations and the auth code, and then **two servers** must agree (Docker users keep the Node one). The iOS screens are phone-shaped and need Mac layouts anyway. Months, with the highest risk to real data. Not worth it. |

**Process model for A.** The app is a menu bar app started at login (`SMAppService.mainApp`). It starts and watches
three child processes: `postgres` (on a socket in a `0700` folder), the Node server, and the Node worker (or the
worker inside the server process, to save ~70-100 MB; a small change to `index.ts`). It restarts a crashed child with
backoff and stops them cleanly on quit (`SIGTERM`, then `pg_ctl stop -m fast`). Closing the window keeps the server
running; quitting from the menu stops it, with a warning that the phone can no longer connect.

**Later, optional:** native Mac screens built from `MoneyrillKit` (it already declares `.macOS("26.0")`). Do it one
screen at a time behind the same API; the web UI stays the fallback and the Docker experience.

**Size estimate** (unpacked, arm64 only): Node runtime ~100 MB, server bundle 5.5 MB, UI a few MB, Postgres with
`pg_dump`/`pg_restore` ~70 MB. About 180 MB, likely 60-80 MB as a DMG. (Docker today: a 540 MB image plus Docker
Desktop.) Not measured end to end.

## 2. Database: keep PostgreSQL, bundle it

**Recommendation: bundle PostgreSQL 17**, the same major version as the Docker images, so dumps move both ways.

**Why not SQLite.** The SQL is Postgres throughout: `jsonb` (26 uses), `ON CONFLICT` upserts (29),
`timestamptz`/`numeric(…)` columns (50+), `::date`/`::text` casts (74), `= ANY($1)` (17), `unnest(…) WITH
ORDINALITY` for batch updates, `JOIN LATERAL` for "latest balance on or before a date", `FILTER (WHERE …)`,
`date_trunc`, `interval`, `FOR UPDATE`, a PL/pgSQL trigger in `001_baseline.sql`, and **advisory locks** for
migrations, seeding and the sync lock. pg-boss (the scheduler) only runs on Postgres. Moving to SQLite means
rewriting every migration and most services, replacing the job queue, and losing `numeric` (SQLite has no exact
decimal type; money would have to become integer cents everywhere). The Docker install would then have to move too,
or there would be two dialects to test.

**Why not PGlite**, even though it ran every migration: it is one Postgres session shared by all connections (spike
above). The sync code takes `pg_try_advisory_lock` on a dedicated client and runs its work through the pool; on
PGlite the lock never excludes anyone and an open transaction stalls every other request. It is also Postgres 19
compiled to 32-bit WebAssembly (not the 17 we test on), slower, and a pre-1.0 project. Fine for tests; not for real
money.

**Where the binaries come from.** The `embedded-postgres` npm package is not enough (no `pg_dump`/`pg_restore`). Build
PostgreSQL 17 from source with a script in the repo (`./configure --prefix=@rpath… && make install` for arm64, then
fix install names and sign each binary with the hardened runtime), or take the binaries from Postgres.app, which is
built for exactly this (PostgreSQL licence). Pin the minor version and update it like a dependency. Only the binaries
we need: `postgres`, `initdb`, `pg_ctl`, `pg_dump`, `pg_restore`, `pg_isready`, `psql` (for the documented recovery).

**Data location.** `~/Library/Application Support/Moneyrill/` holding `db/` (the cluster, `0700`), `run/` (the socket,
`0700`), `backups/` (encrypted dumps) and `logs/`. FileVault protects it at rest. Exclude `db/` from Time Machine
(a copy of a running cluster can be inconsistent) and keep `backups/` included: Time Machine then carries the
encrypted dumps. Connections use `peer`/`scram` over the socket only; Postgres never opens a TCP port.

**Backups.** A daily job in the app (and before every update and every migration): `pg_dump -Fc`, encrypted in the
same format as `scripts/backup.sh` (`openssl enc -aes-256-cbc -pbkdf2 -iter 600000`, done with Node's crypto so no
OpenSSL CLI is needed), verified by restoring into a throwaway cluster as `restore-check.sh` does, keep 14. Same
format both ways means a Docker backup restores into the Mac app and the reverse.

**Upgrading Postgres.** Minor versions: swap the binaries, restart. Major versions (17 → 18): the app ships the old
major's binaries for one release, takes a backup, then either `pg_upgrade` or (simpler, and fine at tens of MB) dump
with the new `pg_dump`, `initdb` a new cluster, restore, keep the old cluster folder until the user deletes it.
Prefer dump/restore: it is the path already rehearsed for Docker migrations.

## 3. Serving the iPhone app

**Tailscale first (already works).** The server accepts `TAILSCALE_HOST` with an `https://` origin, and
`tailscale serve --bg --https=443 http://127.0.0.1:<port>` gives the phone a real HTTPS certificate on the tailnet
only (see `docs/development/OPERATIONS.md`). The Mac app adds: detect Tailscale (the CLI inside `Tailscale.app` or on
the `PATH`), read the MagicDNS name, offer **Make it reachable from my phone**, which runs `tailscale serve` for the
app's port and sets `TAILSCALE_HOST` and `TRUST_PROXY` for the server, and show the address as a QR code the iPhone
app scans. Never `tailscale funnel`. This keeps the server on loopback and needs no certificates of our own.

**Local network without Tailscale (later, if wanted).** The iOS app accepts `http://` only for localhost, and that
should stay: the passphrase must not cross Wi-Fi in clear text. A LAN mode would need HTTPS with a self-signed
certificate that the Mac app makes, and the iPhone pins it on first pairing (fingerprint in the QR code, so there is
no "trust this certificate" step). Bonjour (`_moneyrill._tcp`) can help the phone find the Mac, but it only finds;
pairing still happens by QR. Server side, `ALLOW_LAN` binds a **specific private address**, never `0.0.0.0`. It is
about a week more work and a second path to keep secure, so do it only if Tailscale is a deal-breaker for someone.

**Data size over the phone link.** The API has no response compression today and `/overview` is 8.4 MB (1.1 MB
gzipped) in the profiling notes; `tailscale serve` does not compress either. Fix that (the API performance work)
before relying on the phone over mobile data. On a Mac the blocking JSON build is less of a problem than on a NAS,
but every phone refresh still pays for it.

**Sleep and wake.** A sleeping Mac answers nothing: the phone shows its existing "can't reach the server" screen.
Options for the app, all user choices in Settings:

- **Keep the Mac awake while on power** (`IOPMAssertionCreateWithName`, `PreventUserIdleSystemSleep`): the display
  can sleep; a laptop with its lid closed still sleeps unless on an external display. Off by default; on by default
  for a Mac mini/desktop.
- **Catch up on wake.** The scheduled sync (pg-boss cron, default 13:00 Pacific) only fires while the worker runs. If
  the Mac slept through it, the app hears `NSWorkspace.didWakeNotification` and asks the server to sync when the last
  sync is older than the schedule. Needs one small server endpoint or a worker check ("last successful sync before the
  last scheduled time → run now"). This is worth doing even for Docker installs.
- Say plainly in the app: an always-on Mac (a mini) is the right host; a laptop works for "on the couch, Mac open".

## 4. Secrets and safety

| Secret                            | Today (Docker)                                    | Mac app                                                                                                                                                                        |
| --------------------------------- | ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Token key (encrypts Plaid tokens) | `secrets/production.key`, mounted as a file       | Keychain item (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), generated on first run. Passed to Node on a pipe (fd 3) at start, never in arguments, environment or disk. |
| Backup key                        | `secrets/backup.key`                              | Keychain item. **Export** button (print or save) so it survives losing the Mac: without it, backups are useless.                                                               |
| Plaid client id and secret        | `.env.production`                                 | Keychain items, entered once in the app's settings; passed on the same pipe.                                                                                                   |
| Plaid access tokens               | in the database, encrypted with the token key     | Unchanged.                                                                                                                                                                     |
| Sign-in passphrase                | scrypt hash in `settings`; created in the browser | Unchanged. The app never sees or stores it; the web UI creates it on first run, as today.                                                                                      |
| Database password                 | generated in `.env*`                              | Not needed: socket in a `0700` folder with `peer` auth, plus a generated password in the Keychain for defence in depth.                                                        |

Server changes this needs (all small, testable, and harmless for Docker):

- **Bind address.** Add `HOST` (default `127.0.0.1` outside Docker) and refuse anything that is not loopback or a
  private address, the same rule `deploy.sh` applies today. Never `0.0.0.0` natively. Add a test.
- **Secrets on a pipe.** `token-crypto.ts` reads `KEY_FILE`; add reading the key (and Plaid keys) from an inherited
  file descriptor, keep `KEY_FILE` for Docker.
- **Paths.** `dist` and the migrations folder from configurable paths instead of the working directory.
- **No secrets in logs** stays as it is (`server/lib/log.ts`); the app's log viewer shows the same JSON lines.

The **"first person to open the page sets the passphrase"** window gets smaller: the server is on loopback until the
user turns on phone access, so nobody else can reach it before the passphrase exists.

The app must also refuse to start a second copy against the same data folder (Postgres's own `postmaster.pid` lock
does most of this; the shell checks first and says so).

## 5. Distribution

- **Direct download, Developer ID, notarized** (recommended). Needs the Apple Developer Program ($99/year). Hardened
  runtime on every binary; Node's V8 needs the `com.apple.security.cs.allow-jit` entitlement. A DMG on GitHub
  Releases, built by CI from a tag like the Docker image.
- **Updates with Sparkle** (EdDSA-signed appcast on GitHub Pages or Releases). The update flow: backup → swap app →
  restart → migrations run → health check; on failure, offer the previous version (migrations stay backward
  compatible, as the Docker upgrade notes already promise).
- **Mac App Store: not now.** The sandbox forces everything into the app container (fine), but Postgres's shared
  memory and child processes in the sandbox need testing (POSIX shared-memory names must carry the app group prefix;
  `dynamic_shared_memory_type=mmap` may be required), the app needs the incoming-network entitlement, and review of a
  finance app that runs a server and talks to Plaid is unpredictable. Revisit once the direct version is stable.
- Universal (Intel + Apple silicon) doubles the Postgres and Node size; ship arm64 only unless someone asks.

## 6. Moving the current installation

The current installation is Docker, named `stillwater-*`, with production on 3003 and staging on 3002. Staging stays
Docker (it is the dev gate and uses Plaid Sandbox). Only production would move, and only when the owner decides.
Nothing in this exploration touched it.

1. **Rehearse first, on a copy.** `./scripts/backup.sh production` makes the encrypted dump as today. The Mac app's
   **Import a Moneyrill backup** takes the `.dump.enc`, `backup.key`, the production token key and the Plaid keys
   (from `.env.production`), restores with `pg_restore --no-owner` (so the `stillwater` database user does not matter),
   runs migrations, and shows counts per table next to the counts `restore-check.sh` prints. Do the rehearsal in a
   separate data folder (a debug flag), compare, delete it.
2. **Cut over.** Stop the Docker worker and app (`docker compose -p stillwater-production stop`, never `down -v`),
   take a fresh backup, import it, sign in with the same passphrase (the hash comes along; sessions do not, because
   the port changes), check accounts and balances.
3. **Never let both sync.** Plaid's `transactions/sync` keeps a cursor per Item. If the old Docker worker and the Mac
   app both sync the same Items, each advances the cursor and each misses what the other fetched. After the cut-over
   the Docker stack stays stopped (keep its volume and the dump for a few weeks, then remove it deliberately). The
   existing Items keep working, so **no new Plaid Items** are needed; reconnect if a bank asks.
4. **Plaid settings.** If `PLAID_REDIRECT_URI` is set (OAuth banks), it must match the Mac app's address; check the
   Plaid dashboard before the cut-over.

The import is the same feature a new user needs to move from Docker, so it is not throwaway work.

## 7. Effort and phases

Rough, for one person working with an assistant; each phase ends usable and reviewed on its own branch.

| Phase                           | What                                                                                                                                                                                                                                                                                          | Effort    |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------- |
| 0. Exploration                  | This document and the spikes.                                                                                                                                                                                                                                                                 | done      |
| 1. Server ready to run natively | `HOST` with the loopback/private rule; secrets on a pipe; configurable `dist`/migrations paths; optional in-process worker; esbuild bundle in CI; catch-up sync. Tests for each. Benefits Docker too (catch-up sync).                                                                         | 3-5 days  |
| 2. Mac app MVP (for the owner)  | SwiftUI menu bar + window with WKWebView; Postgres built from source and bundled; child supervision; first run (Keychain items, `initdb`); daily encrypted backups + restore check; log view; Safari pass on the UI; Plaid Link check. Signed and notarized DMG, run in a Sandbox mode first. | 2 weeks   |
| 3. iPhone access                | Tailscale detection and `tailscale serve` button; QR pairing in the iOS app; keep-awake option; wake handling.                                                                                                                                                                                | 1 week    |
| 4. Import from Docker           | Import flow, count comparison, rehearsal on a copy, then (owner's call) the production cut-over.                                                                                                                                                                                              | 3-5 days  |
| 5. Releases                     | CI: build Postgres, bundle Node, sign, notarize, Sparkle appcast; update flow with backup and rollback; Postgres major-upgrade path.                                                                                                                                                          | 1-2 weeks |
| 6. Later, optional              | Native Mac screens from `MoneyrillKit`; LAN mode with a pinned self-signed certificate; App Store study.                                                                                                                                                                                      | open      |

First usable version for the owner: phases 1-3, about four weeks. Complete for other people: phases 1-5, six to
eight weeks.

## Risks to check early (phase 2, on Sandbox)

- **Plaid Link in WKWebView.** OAuth banks redirect out and back; inside a webview that may need the redirect URI and
  navigation handling, or opening Link in the default browser at `http://localhost:<port>` instead (which already
  works, since Link accepts localhost). Test with Plaid Sandbox before anything else.
- **Safari engine.** The UI has been used in Chrome; check charts, date inputs and the CSP (hashed inline script) in
  WKWebView.
- **Node blocking on `/overview`.** One user on a Mac is fine; a phone refreshing over Tailscale while the Mac is busy
  feels it. Covered by the API performance work, not by this app.
- **Signing a bundled Node and Postgres** with the hardened runtime: known to work (other apps ship both), but every
  dylib must be signed and notarization will find the ones that are not.

## Open questions for the owner

1. Is this for you only, or for other people to download? (Decides phase 5, the Apple Developer account, and how
   much import/upgrade polish is needed.)
2. Which Mac would be the server: an always-on desktop/mini, or a laptop?
3. Is Tailscale on the phone acceptable as the only remote path, or is LAN-without-Tailscale a must?
4. Keep Docker as a supported install alongside the Mac app? (Recommended: yes, same server code.)
5. Should the Mac app have a Sandbox/demo mode for trying it, or production only (staging stays Docker)?
6. When (if ever) to move production off Docker: right after phase 4, or after the app has run on Sandbox data for a
   while?
