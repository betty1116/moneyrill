# Instructions for AI assistants working in this repository

Read `CONTRIBUTING.md` and `README.md` first. This is Moneyrill, a personal finance app (React + TypeScript + Vite
UI, Go server, SQLite, Docker). An installation holds someone's real financial data in production, so be careful.
If a `CLAUDE.local.md` exists next to this file, it holds the maintainer's own rules for their installation and wins over
this file where they differ.

## Always follow this workflow (no exceptions unless the maintainer says otherwise)

1. **Never commit or push to `main`.** Start from the latest main: `git fetch`, then `./scripts/branch.sh <name>`.
   If you notice commits you did not write on `origin/main`, read them (`git log origin/main`) before building on them.
   Other sessions may work in this repository at the same time and do not share your context: check `git status`,
   `git branch` and `TODO.md` before you start, and prefer your own worktree (`git worktree add ../moneyrill-<name> -b feature/<name> origin/main`)
   so branch switches and builds do not collide. Staging (3002) is shared: one `ship.sh --stage-only` at a time.
2. Make the change **with tests**, keep `npm run check` green, update docs (README, TODO, the feature's spec in `docs/specs/` with its acceptance checks). For a new feature or a big change keep **all** the docs in sync in the same pull request (see `docs/specs/README.md`, "Keeping the docs in sync").
3. Commit, push the branch and run the local gate: `./scripts/verify.sh`. It picks the checks from the files that changed
   (`--plan` says which), runs them side by side, touches neither staging nor production, and records this exact commit as
   verified. CI runs on the pushed branch too; look at its result.
   **Try it** when the change can be seen or felt: `./scripts/ship.sh --stage-only` puts it on Docker staging (web UI, server, and
   the iPhone app over Wi-Fi or Tailscale); for the Mac app, a copy on its own data (`src/app/macOS/README.md`, Development). Check what
   you can yourself (behind sign-in, ask the maintainer to look) and report what you saw. A change nobody can see
   (tests, scripts, docs, a refactor) needs no staging.
4. Open a pull request with `./scripts/pr.sh "Title"`. **Then stop and ask the maintainer to approve the merge;
   merge with `./scripts/merge-pr.sh <n>` only after the maintainer says so** ("merge it"). It merges a commit that passed the
   local gate (step 3) without waiting for a GitHub runner, never one whose CI has failed, and `--wait` makes it wait for a
   green CI instead. If you push again, verify again: the gate is per commit. A request to build or fix
   something is NOT approval to merge, and approval for one pull request does not cover the next. Do not merge a failing
   or unverified pull request. Say what you verified when you ask, and whether it is on staging to try.
5. Releasing: **only when the maintainer explicitly asks** ("release", "promote", "ship it"), from `main`, and best several
   changes at once. A request to build or fix something is NOT a request to release. First `./scripts/verify.sh --full`, and list the commits
   that will go out, including ones from other sessions. Then, by where the installation runs:
   the Mac app with `src/app/scripts/install-local.sh`; Docker with `./scripts/ship.sh --stage-only` and
   `./scripts/ship.sh --promote-only --yes`. Never start or update Docker production while the Mac app holds the data.
6. After a release, say plainly what changed, what you verified, and anything you could not verify.

## Working agreements

- Follow the code next to yours: naming, comment density, file layout. Make the smallest change that does the job.
- Reuse what exists (helpers in `src/web/lib`, `src/server/internal`, components in `src/web/components/ui`) before adding a new one.
  A new dependency, table or background job needs a sentence of justification in the pull request.
- A refactor must not change behaviour. If behaviour does change, write "before -> after" in the pull request.
- Test the invariants as well as the happy path (for example: an excluded account never counts, a failed provider
  does not break the others, user edits win over synced data).
- `./scripts/verify.sh` scales the checks to the change. When a new kind of file needs a check of its own, teach it there
  (`tests/verify.test.ts`), not in this file.

## Code map

- `src/server/` the server, `src/app/` the Mac and iPhone apps, `src/web/` the web UI (to be removed later). `go.mod` and `embed.go`
  are at the root because the server embeds its migrations and the built web UI.
- `src/app/`: `MoneyrillKit/` (API client, models, calculations) and `Shared/` (screens, components, theme) are in **both** apps;
  `iOS/` and `macOS/` hold what only one has; `scripts/` builds, tests and releases them.
- `src/server/` is the server, one Go binary (package by package in `src/server/README.md`): `internal/httpapi` routes and
  guards, `internal/readapi` and `internal/writeapi` the logic and SQL behind them, `internal/syncer` Plaid and prices,
  `internal/db` the only door to the database (no other package imports a driver),
  `internal/money` the only arithmetic on amounts.
- `src/server/migrations/` are numbered, additive SQL files (`migrations-sqlite/` holds the same schema for SQLite; a test compares them). `internal/seed` is sandbox/staging data only.
- `src/web/lib/*` is pure and unit-tested; `src/web/state/*` are the hooks and context; `src/web/components/*` are UI
  (Tailwind, with shadcn-style primitives in `src/web/components/ui`).
- Tests: `*_test.go` next to the server code, `tests/*.test.ts` pure UI code and scripts, `tests/ui/*` React (vitest), `tests/integration.ts` API against a
  disposable database, `tests/smoke.ts` against a running stack.
- Money is `decimal.js` (UI), exact decimals in SQL or `math/big` (server), or decimal strings, never floating point. Dates are UTC.
- Never log balances, holdings, tokens or account numbers (`internal/applog` is the logger). Persisted keys and
  cookie names are named constants, not repeated strings.

## Safety rules for this project

- **Production data is real.** Do not read, copy or print balances, holdings or tokens unless the task needs it, and then
  only the minimum. Never copy production data into staging. Staging is fake data + Plaid Sandbox only.
- **Never ask for or handle the sign-in passphrase.** The maintainer creates and changes it in the app (sign-in page,
  Settings → Sign-in), separately for staging and production. The gate never needs one: the integration test makes its
  own throwaway passphrase on its disposable database, and the smoke test checks only what works signed out. To see
  staging signed in, ask the maintainer to look (or to give a throwaway passphrase for that session and change it
  afterwards). The recovery command is in `docs/running/docker.md` (Sign-in); never run it on production.
- **Never commit secrets** (`.env*`, `secrets/`, `backups/`) or echo them. Tokens only travel through stdin/files, not arguments.
- **Do not create new real Plaid Items** without being asked (a Plaid trial allows only a few, and deleting one does not
  give a slot back); use Reconnect.
- **Network exposure:** the app may listen only on localhost and the private Wi-Fi address. Never bind `0.0.0.0`, never
  tunnel or port-forward it. `deploy.sh` refuses non-private bind addresses; do not weaken that.
- **Database changes** are new numbered, additive migrations only; the rehearsal on a restored production copy must pass.
  Never edit an applied migration.
- Do not run production deploys, rollbacks or restores, or change `.env.production`, on your own initiative.
- **Never merge a pull request without the maintainer's approval** (see workflow step 4). Opening the pull request is fine.
- Do not skip hooks or checks (`--no-verify`, `SKIP_REHEARSAL`, `ALLOW_MAIN_*`) without the maintainer's say-so.

## Useful commands

```sh
./scripts/verify.sh                # the local gate: the checks this change needs (--plan, --full, --status)
npm run check                      # format, lint, typecheck, UI tests
npm run test:go                    # server tests (needs Go; add TEST_DATABASE_URL for those that need a database)
./scripts/integration.sh           # all server tests + the API test on a disposable PostgreSQL
./scripts/ship.sh --help           # release flow (staging, smoke test, promote)
npx tsx tests/smoke.ts URL MODE [COMMIT]
python3 scripts/api-snapshot.py PORT baseline|compare
python3 scripts/gh.py protection   # is main protected on GitHub?
./scripts/scan-secrets.sh --history  # secrets and personal data in files and history (add --terms FILE)
```

Staging: http://localhost:3002 (sandbox, fake data). Production: http://localhost:3003 (real data). Both require sign-in; each has its own passphrase, created in the app.
