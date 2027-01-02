# 10 · Operations and release

Part of the [specification](README.md). Read [00 · Principles](00-principles.md) and [02 · Foundation](02-foundation.md)
first. This spec pins **what the delivery process guarantees**: environments, the scripts and the order they run in, the
gates a change passes, backups, rollback and the safety refusals. The day-to-day commands, flags and platform notes are in
[`running/docker.md`](../running/docker.md) and [`development/DEVELOPMENT.md`](../development/DEVELOPMENT.md);
the workflow rules for people and agents are in [`CONTRIBUTING.md`](../../CONTRIBUTING.md) and [`CLAUDE.md`](../../CLAUDE.md).
A rebuild reproduces the guarantees below with scripts of its own choosing.

## Environments

Two Compose projects on one computer, **never sharing a database, key, volume or identifier namespace**
([00](00-principles.md#database)):

|               | Staging                                            | Production                                         |
| ------------- | -------------------------------------------------- | -------------------------------------------------- |
| URL           | `http://localhost:3002` (`STAGING_PORT`)           | `http://localhost:3003` (`PRODUCTION_PORT`)        |
| Configuration | `.env` (from `.env.example`)                       | `.env.production` (from `.env.production.example`) |
| Plaid         | Sandbox (fake banks)                               | Production (the owner's own keys)                  |
| Token key     | `secrets/token.key`                                | `secrets/production.key`                           |
| Data          | fake data plus Sandbox only; seeded on first start | real data only; never seeded; empty at first       |
| Sign-in       | always required; its own passphrase                | always required; its own passphrase                |

- The table is for Docker. The **Mac app** ([`src/app/macOS/`](../../src/app/macOS/README.md)) is the same server with the same two kinds of data, sandbox
  (`:3041`) and production (`:3043`), each with its own database and keys (in the Keychain). Real data lives in one installation only:
  two must never sync the same bank connections.
- Both may run at once. Staging shows an amber strip, `STAGING` badge and tab title; production shows none
  ([02](02-foundation.md#the-page-shell)).
- A database stores its environment identity; pointing an app at the other environment's database fails before start-up, and
  production rejects sandbox tokens, sample generation and archives containing simulated records
  ([02](02-foundation.md#database)). **No environment copies data into the other.** Production data is never copied into staging.
- **Network exposure.** The app listens only on `127.0.0.1` and, with `BIND_ADDRESS` + `ALLOW_LAN=true`, one private address
  (`10.x`, `172.16-31.x`, `192.168.x`); `deploy.sh` **refuses any other bind address** (never `0.0.0.0`, never a tunnel or port
  forward), and sign-in is always required. Other devices may also reach it through `tailscale serve` (HTTPS on the private
  tailnet, forwarding to `127.0.0.1`) when `TAILSCALE_HOST` is set; never `tailscale funnel`. There is no database port: the database is a file on the volume.

## Setup (`scripts/setup.sh [staging|production]`)

Idempotent and never replaces an existing file: creates `.env` / `.env.production` from the templates, a random 64-hex-character
token key (`openssl rand -hex 32`, mode 600). Secrets live in `secrets/`
(never committed). The sign-in passphrase has no script: it is created on the sign-in page and changed in Settings → Sign-in ([02](02-foundation.md#sign-in)).

## The release path

```
branch -> change + tests -> push -> verify.sh -> (something to see: ship.sh --stage-only) -> pull request -> (owner approves) -> merge
       -> (owner asks) -> on main: verify.sh --full -> Mac app: install-local.sh
                                                    -> Docker: ship.sh --stage-only -> ship.sh --promote-only --yes
```

**Rules that make it safe** (enforced by hooks and scripts, stated in `CLAUDE.md` for agents):

1. **Nothing is committed or pushed on `main`** (a `pre-commit` hook, bypassable only with `ALLOW_MAIN_COMMIT=1`, and a `pre-push`
   hook; GitHub branch protection where the plan allows, checked with `python3 scripts/gh.py protection`). `./scripts/branch.sh
name` starts `feature/name` from the latest `origin/main`; `./scripts/pr.sh "Title"` pushes and opens the pull request.
2. **A pre-commit hook runs `npm run check`** (format, lint, typecheck, server and UI tests); skipping it is an emergency measure.
3. **`./scripts/verify.sh`** is the local gate. It refuses uncommitted changes and a branch behind `origin/main`, picks the checks from
   the files changed since `origin/main` (the table in `CONTRIBUTING.md`; an unknown kind of file gets `npm run check`), and runs
   them side by side. It uses disposable databases on loopback ports only and never touches staging, production or the installed Mac app. When all
   pass it records `VERIFIED <commit>` in `.releases/history.log` of the main checkout: **the gate is per commit**.
   **`./scripts/ship.sh --stage-only`** puts a clean, pushed commit on staging to try: the checks (`npm run check`, `integration.sh`) unless the
   commit is `VERIFIED`, the image build with the Go tests inside it, the deploy, and the smoke test
   ([02](02-foundation.md#acceptance-checks)), which must report this commit. It then records `VERIFIED` too.
4. **A pull request is opened, then the owner approves the merge.** `./scripts/merge-pr.sh N` squash-merges a commit that has
   `VERIFIED` without waiting for a GitHub runner, never one whose CI has failed (`--wait` waits for green CI), then returns to an
   updated `main`. A request to build something is **not** approval to merge, and approval of one pull request does not cover the next.
5. **CI** (`.github/workflows/ci.yml`; every pushed branch and `main`, and pull requests from forks; a newer push to a branch cancels its older
   run; 10-minute timeout): checkout, Node 22 and Go, `npm ci`, `npm run check`, `npm run build`, the server tests on an empty PostgreSQL 17,
   the API integration test against a started server, and the secret scan. Both jobs must pass. `apps.yml` builds and tests the Mac and iPhone apps when they are
   touched, the iPhone app also as a Release build. **It never receives Plaid credentials.**
6. **Promotion is only on the owner's explicit word** ("promote", "ship it"): on `main`, `ship.sh --stage-only` again, then
   `ship.sh --promote-only` shows what will change (the commits since the running version, the new migrations), reads CI for the
   commit (a failed CI blocks; a running one is only a notice) and asks for the exact word `promote` (`--yes` skips the question
   for automation; anything else, or no terminal, declines). `deploy.sh production IMAGE` **never rebuilds**: the image must be
   the staging image that was validated (compared by image id), it takes a **backup and runs the migration rehearsal** first
   (below), keeps the previous image for rollback, and starts the new one. Then production is smoke-tested; on failure the
   output says to run `./scripts/rollback.sh`. Every step is logged in `.releases/history.log` (`STAGED`, `VERIFIED`, `DECLINED`,
   `RELEASED`, `PRODUCTION SMOKE FAILED`, `STOPPED …`).
7. After a release, say plainly what changed, what was verified and what could not be.

Never done on an agent's own initiative: production deploys, rollbacks, restores, changes to `.env.production`, skipping hooks
or the rehearsal (`SKIP_REHEARSAL=1`), or merging without approval.

## Migration rehearsal (`scripts/rehearse-migrations.sh [IMAGE]`)

Takes a fresh encrypted backup, unpacks it in a **throwaway container** (no network, the plain copy only in memory), applies the candidate image's pending migrations
there and checks: every table keeps its row count, the overview endpoint still loads and the latest net worth is reproduced
(`src/server/internal/rehearsal`). Production is only read. If anything fails the deploy stops. A migration that
intentionally changes row counts fails the rehearsal on purpose and must update the check for that release. Migrations are
additive and backward compatible so an image rollback stays safe ([02](02-foundation.md#database)).

## Backups and restore

- **The Mac app** has its own release step, `src/app/scripts/install-local.sh`: only from a clean `origin/main`, after the same
  rehearsal on a copy of each database (`src/app/scripts/rehearse-update.sh`), keeping the previous app and the data from before
  the update. Its server also makes an encrypted backup before it applies a migration, and does not start without one.
  The updater (Check for Updates, only in builds with a feed and key) has no rehearsal: it makes a backup before it installs.
- `scripts/backup.sh [production|staging]`: a copy of the SQLite database made by the running server (`make-backup`), **AES-256 encrypted with `secrets/backup.key`**, written to
  `backups/encrypted/*.db.enc`, **decrypted, checked for damage and counted before it is kept**, newest 14 kept (`BACKUP_KEEP`;
  PostgreSQL dumps, `*.dump.enc`, are counted apart and so never rotated away by newer SQLite backups). Also run
  before every production deploy and rollback, and daily at 02:30 (`install-daily-backup.sh` on macOS launchd, cron elsewhere).
- `scripts/restore-check.sh [env] [file]`: restores the newest backup in a throwaway container and shows its row counts beside the
  live ones; never changes the live database.
- The keys (`secrets/backup.key`, `secrets/production.key`) are **not in the database backup** and must be kept separately; a
  backup alone cannot decrypt connections. Backups and exported archives are not otherwise protected.
- `docker compose down` preserves volumes; `down -v` deletes data and is never used on data to keep.

## Rollback (`scripts/rollback.sh`)

Backs up production, then restarts the previously recorded production image and swaps the recorded current and previous images.
The **database is retained**, so this is safe only because migrations are backward compatible. A restore from backup is a
separate, deliberate operation.

It refuses an image from before SQLite: that one keeps its data elsewhere, so going back to it is the next section's `--back`.

## The move from PostgreSQL

For an installation from before SQLite, once ([plan](../plans/sqlite-storage.md#moving-the-real-data)). `deploy.sh` refuses to
start beside a PostgreSQL volume whose data was not moved, or when the app last ran on PostgreSQL, unless `MOVE_TO_SQLITE=1`.
Then `scripts/move-to-sqlite.sh`:

1. stops the app and worker, so nothing changes any more;
2. takes a last backup into `backups/before-sqlite/` (never rotated), restores it and compares every row with the live database;
3. converts the restored copy into a new volume (`export-sqlite`), comparing every value and opening every bank token;
4. takes the first SQLite backup, and rehearses the new version on it.

A failure or interruption at any step, or a new version that does not become healthy, starts the old version again on its
untouched data. After a crash that leaves no time for that, a leftover SQLite file is never used: the next move sets it aside.
Nothing is deleted by any script: not the old volume, its container or the backup, and a SQLite file is only renamed
(`set-aside-database`). `move-to-sqlite.sh ENV --back` returns to PostgreSQL on purpose.

## Secrets and sharing

- Never commit `.env*`, `secrets/` or `backups/`; secrets travel through stdin or files, never arguments or logs.
- `scripts/scan-secrets.sh [--history] [--terms FILE]` looks for secrets and personal data in the files (and every commit),
  printing where, never the value (and runs gitleaks if installed).
- Personal files stay out of git: `CLAUDE.local.md` (the maintainer's own agent rules) and `private/` (their notes) are in
  `.gitignore`, so they live only in the maintainer's own clone.
- CI runs a **secret scan** (gitleaks, with the false positives in `.gitleaks.toml`) on every file, and on a branch on
  every commit it adds.
- `SECURITY.md` says how to report a vulnerability privately.

## Versions

Each image carries the commit and build time (`COMMIT_SHA`, `BUILT_AT`, set by `deploy.sh` as build arguments; `-dirty` when the
tree has uncommitted changes): shown in the footer and sign-in page and in `GET /api/health`; `ship.sh` checks each environment
reports the commit it just deployed. Versions are tags (`v0.1.0`): each publishes a container image and drafts a GitHub release with the Mac DMG (`release.yml`,
[how](../development/APP-RELEASES.md#releasing-a-version)); the changelog follows
Keep a Changelog ([`CHANGELOG.md`](../../CHANGELOG.md)).

## Acceptance checks

- A clean clone runs `./scripts/setup.sh staging && ./scripts/deploy.sh staging` and the smoke test passes on `:3002`.
- `deploy.sh` refuses a bind address that is not loopback or private, refuses to deploy production an image that is not the
  validated staging image (or whose id changed), and refuses production without its configuration and key.
- `ship.sh` refuses a dirty or unpushed tree, a feature branch without `--stage-only`, a `main` with unmerged commits and an image
  not built from this commit; it declines on anything but `promote` and stops before production when staging fails.
- `verify.sh` runs the checks a change needs (`tests/verify.test.ts`), refuses a dirty tree and a branch behind `origin/main`, and records
  nothing when a check fails.
- The merge script refuses a commit that did not pass the local gate and one whose CI failed (`tests/merge-gate.test.ts`).
- A backup is encrypted, verified and rotated; `restore-check` reproduces the row counts; the rehearsal fails on a lost row and
  on a changed applied migration.
- `install-local.sh` refuses unmerged or uncommitted work; a failed rehearsal leaves the installed app and its database unchanged
  (`tests/install-local.test.ts`). The Mac app's server backs up before a migration, and changes nothing when it cannot.
- An update through Sparkle makes a backup first and keeps every row; without a backup, or with a wrong signature, nothing is
  installed, not even after quitting (`src/app/scripts/test-update.sh`, by hand).
- A release carries `appcast.xml`, signed in a job of its own; a private key that does not match the app's public key stops the
  release before anything is published (`tests/appcast.test.ts`).
- `rollback.sh` restores the previous image with the database intact, and refuses one from before SQLite.
- The move: refused unless asked for; the same API answers before and after; a wrong token key, a version that does not start and
  an interruption each end with the old version running and unchanged answers; a stale SQLite file is not used.
- Production smoke (`tests/smoke.ts URL production`) reports mode `production` and the deployed commit, blocks data without a session and
  refuses foreign Host and Origin.

Mac Settings → Backups supports a per-environment second folder. Selecting it copies the latest verified encrypted backup into Moneyrill Backups. An unavailable destination must leave local backups running and be retried while Settings is closed. Stopping copies preserves existing files. Check recovery by importing the second copy into an empty installation with only the recovery key.
