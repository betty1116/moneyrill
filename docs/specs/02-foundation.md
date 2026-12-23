# 02 · Foundation

Part of the [specification](README.md). Read [00 · Principles](00-principles.md) first. After this spec you have an
empty but complete skeleton: it builds, starts, migrates its database, refuses strangers, serves a page, and can be
deployed and smoke-tested. Every later feature adds routes, tables and pages to it.

## Deliverables

1. **Project.** Go for the server; Node 22, TypeScript (ES modules), Vite + React 19 + Tailwind v4 for the UI.
   `package.json` scripts: `dev`, `build` (`tsc --noEmit && vite build`), `start` (`go run` the server),
   `test`, `test:ui` (vitest), `test:go` (`go vet` + `go test`), `test:integration` (`scripts/integration.sh`), `format`/`format:check` (prettier),
   `lint` (eslint), `typecheck`, and `check` = format check + lint + typecheck + the TypeScript tests.
   Dependencies the rest of the spec assumes: `pgx`, `tailscale.com/tsnet`, and for the move to SQLite `modernc.org/sqlite` and `shopspring/decimal` (server; Plaid is called over plain HTTPS);
   `decimal.js`, `recharts`, `react-plaid-link`, `lucide-react`, `tailwind-merge`, `class-variance-authority`, `clsx` (UI).
2. **Git hooks and gate.** A pre-commit hook runs `npm run check`; no commits or pushes on `main`; `scripts/verify.sh` is the local
   gate (see [CONTRIBUTING.md](../../CONTRIBUTING.md) and [10](10-operations-and-release.md#the-release-path)).
3. **Configuration** (`server-go/internal/config`, one function `Load(getenv)`):

   | Variable                           | Default                             | Rule                                                                                |
   | ---------------------------------- | ----------------------------------- | ----------------------------------------------------------------------------------- |
   | `APP_ENV`                          | `staging`                           | `staging` or `production`; anything else throws                                     |
   | `PLAID_ENV`                        | `sandbox` / `production`            | must match `APP_ENV` (staging = sandbox, production = production) or startup throws |
   | `PUBLIC_ORIGIN`                    | `http://localhost:3002`             | hostname must be `localhost` or `127.0.0.1`                                         |
   | `PLAID_CLIENT_ID`, `PLAID_SECRET`  | empty                               | `hasKeys` is true only when both are set                                            |
   | `PLAID_REDIRECT_URI`               | none                                | passed to Link when set                                                             |
   | `ALLOW_LAN`                        | `false`                             | `true` also accepts private-network hosts (sign-in is always required)              |
   | `TAILSCALE_HOST`                   | empty                               | a `*.ts.net` MagicDNS name, also accepted as Host with an `https://` origin         |
   | `TRUST_PROXY`                      | `false`                             | `true` only behind a proxy you run: use `X-Forwarded-*`                             |
   | `SYNC_CRON`, `SYNC_TIMEZONE`       | `0 13 * * *`, `America/Los_Angeles` | five fields; an IANA zone, both validated at startup                                |
   | `MARKET_DATA`                      | on                                  | `off` never contacts Yahoo Finance                                                  |
   | `COMMIT_SHA`, `BUILT_AT`           | `dev`, none                         | baked into the image; shown in the footer and `/api/health`                         |
   | `DATABASE_URL`, `PORT`, `KEY_FILE` | —                                   | database, listen port (3002), path of the token key (`secrets/token.key`)           |

   A Plaid token is rejected when its prefix is not `<kind>-<plaidEnv>-`.
   Production refuses any archive that is not `environment: 'production'` or that
   holds a row whose `source` or `provenance` is `simulated` or `plaid_sandbox`.

4. **Processes.** One: `app`, the server, with the sync schedule inside it (`RUN_WORKER=true`, see
   [03](03-connections-and-sync.md)). It runs the migrations on start and owns the SQLite file; a second process that writes to it is not supported.
5. **Docker.** A three-stage `Dockerfile` (Node builds the UI; Go runs the server's tests and builds one static binary with
   the UI and migrations inside; the runtime is that binary on distroless, as user 1000, `EXPOSE 3002`).
   Compose files per environment (staging, production, and `lan` overrides) with the `app`
   service, a volume `data` with the database file (`/data/moneyrill.db`), a health check on `/api/health`, the token key mounted as a Docker secret, and the app bound to
   `127.0.0.1` only. Staging is published on `STAGING_PORT` (default 3002), production on `PRODUCTION_PORT` (default 3003; each from its own env file, else `.env`, and `deploy.sh` refuses the same port for both; `PUBLIC_ORIGIN` follows it); they run side by side with separate databases,
   keys and volumes. `INSTANCE_NAME` (default `moneyrill`) names the Compose projects (`<name>-staging`, `<name>-production`), and their
   volumes; `deploy.sh` refuses to start one under a new name when the computer already has
   another installation's data volume, because a changed name would point it at an empty database, and refuses to start beside
   PostgreSQL data that was not moved ([10](10-operations-and-release.md#the-move-from-postgresql)). The scripts that drive them are in
   [`development/OPERATIONS.md`](../development/OPERATIONS.md) ([10 · Operations](10-operations-and-release.md)).

## Start-up sequence (`server-go/cmd/moneyrill-server`)

1. Check the token key and log (never throw) a problem in words that say what to do: manual
   accounts and reports do not need the key.
2. Run the migrations.
3. Seed demo data (staging only; skipped in production); `SEED_DEMO=false` turns it off.
4. Bring automatic categories up to date with the current mapping (`RemapAutoCategories`, see [06 · Transactions](06-transactions-and-categories.md)).
5. Listen on `0.0.0.0:PORT` inside the container (the host binding is the Compose port map;
   outside a container only loopback and private addresses are accepted).
6. On `SIGTERM` close the app and the pool.

## The HTTP shell (`server-go/internal/httpapi`)

- Go's `net/http` with a 12 MB body limit and `TRUST_PROXY` from config. The built UI is served from the binary, and any non-`/api`
  path that is not a file answers `index.html` (so every page has an address). An unknown `/api` path answers 404
  `{error: "Unknown endpoint"}`.
- **Every response** carries a Content-Security-Policy, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`,
  `Referrer-Policy: no-referrer`, a `Permissions-Policy` denying camera, microphone and geolocation, and
  `Cross-Origin-Opener-Policy: same-origin`. The policy is `default-src 'self'`; scripts from `'self'`,
  `https://cdn.plaid.com` and the SHA-256 hash of each inline script in the built `index.html` (computed at start,
  so editing the theme script needs no policy change); styles `'self' 'unsafe-inline'`; images `'self' data: https:`;
  fonts `'self' data:`; `connect-src 'self' https://*.plaid.com`; `frame-src https://cdn.plaid.com`;
  `object-src 'none'`, `base-uri 'self'`, `form-action 'self'`, `frame-ancestors 'none'`.
- **Every `/api` request** gets `Cache-Control: no-store` and three checks, each answering 403 with
  `{error}`: the `Host` must be allowed (`localhost` or `127.0.0.1`, plus private-network hosts only with
  `ALLOW_LAN`: `10.x`, `172.16-31.x`, `192.168.x` and `*.local`, plus the one `TAILSCALE_HOST` name when set); an `Origin`,
  when present, must be the configured origin (or its `127.0.0.1` twin, or, in LAN mode, `http://<the Host the request
came to>`, or, on the Tailscale name, `https://<the Host the request came to>`); and `Sec-Fetch-Site`
  must not be `cross-site`.
- **Errors.** One handler turns any thrown error into `{error: <Plaid error_code or the message>}` with the error's
  status code (default 400) and logs only the method, the route without its query string and the code.
- `GET /api/health` answers `{ok: true, mode: <plaidEnv>, version: {commit, builtAt}}` and is open without a session.
- Request bodies are checked in `server-go/internal/writeapi`: strict (an unknown key is refused), one message per route.

## Database

- One connection pool from `DATABASE_URL`, reached only through `server-go/internal/db`.
- **Migrations** (`server-go/internal/migrate`): numbered files `NNN_name.sql` in `server-go/migrations/`, ordered by name.
  In one transaction holding advisory lock `931879`: create `schema_migrations(version, checksum, applied_at)`; for each
  file, skip it if applied with an identical checksum, **throw** if applied with a different checksum ("was changed
  after it was applied; add a new one"), otherwise run it and record it. Then verify the environment (below).
- **Environment identity.** The `settings` row `environment` holds `sandbox` or `production`. Startup throws if the
  saved value differs from `PLAID_ENV`, if any `connections.environment` differs, or if production finds accounts whose
  `source` is `simulated` or `plaid_sandbox`. First run stores the value.
- **Baseline schema** (`001_baseline.sql`), every table additive and keyed so a repeat never duplicates:
  - `connections(id, institution, token, products jsonb, environment, created_at)`; later `disconnected_at`,
    `last_synced`, `last_error`, `consent_expires_at`.
  - `accounts(id, connection_id, provider_id, name, institution, kind, currency, mask, included, source, last_synced,
last_error)`, unique `(connection_id, provider_id)`; `kind` is `investment`, `cash`, `credit` or `loan`;
    later `provider_as_of`, `holdings_as_of`.
  - `balance_snapshots(account_id, date, current_balance numeric(24,8), provenance, observed_at)`, unique
    `(account_id, date)`, plus `balance_observations`, filled by a trigger on every insert or update so no
    observation is lost.
  - `securities`, `holding_snapshots`, `benchmark_observations`, `daily_net_worth`, `sync_runs`, `settings(key, value jsonb)`.
- Later migrations (`002_sessions` … `013_holdings_adjustment`) are described in the spec that owns the feature.
- **Seed** (`server-go/internal/seed`): staging only, once (guarded by `settings.seeded` under advisory lock `931875`):
  six simulated accounts (brokerage, Roth IRA, checking, savings, two cards), securities, a deterministic simulated
  history, simulated transactions and report history, all with `source`/`provenance` `simulated`, then `recompute`.

## Sign-in

- **One passphrase**, at least 12 characters, normalized NFKC, stored as scrypt (`N=2^15, r=8, p=1`, 64-byte key,
  random 16-byte salt) in `settings.auth_passphrase`. There are no scripts for it: the first one is created on the
  sign-in page and it is changed in **Settings → Sign-in** ([09](09-settings-navigation-and-private-mode.md)).
  Changing it deletes every session except the new one for the browser that changed it. A forgotten passphrase is
  recovered with one documented database command on the host (`docs/development/OPERATIONS.md`).
- **Sessions.** A random 32-byte token (base64url) in the cookie `sw_session` (`HttpOnly`, `SameSite=Strict`, `Path=/`,
  30 days, `Secure` when `X-Forwarded-Proto` is https). Only the SHA-256 of the token is stored in
  `sessions(token_hash, created_at, expires_at)`; expired rows are deleted whenever one is created.
- **Sign-in is always required**, in staging and production, on localhost and on the LAN. Before a passphrase exists
  the sign-in page offers to create one and every data endpoint answers 401.
- **Endpoints:** `GET /api/auth/status` → `{configured, authenticated}` (`configured` false = no passphrase yet);
  `POST /api/auth/login` `{passphrase}` → sets the cookie; `POST /api/auth/setup` `{passphrase}` → creates the first
  passphrase and sets the cookie; `POST /api/auth/passphrase` `{current, passphrase}` → changes it and sets a fresh
  cookie; `POST /api/auth/logout` clears it. Status, login, setup, logout and `/api/health` are open; everything else
  under `/api`, including the change, answers 401 `{error}` without a session.
- **Which requests are `/api` requests.** The sign-in and host checks decide on the route the request is routed to,
  not on the path as written: the router decodes percent-escapes, so `/%61pi/overview` is the `/api/overview` route and
  needs a session like it. A path written as `/api/...` that matches no route is also checked (404 with a session).
- **First-run setup.** Only while no passphrase exists; afterwards `POST /api/auth/setup` answers 409 "A passphrase is
  already set" and changes nothing (the insert is atomic, so two racing setups cannot both win, and it deletes every
  session). A passphrase under 12 characters → 400. It is offered on the sign-in page whenever none exists. **Accepted
  trade-off:** until it exists, whoever opens the page first (on the Wi-Fi too, with `ALLOW_LAN`) chooses it, so create
  it right after the first deploy.
- **Changing it.** Needs a session and the current passphrase. A wrong current passphrase → 401 "Incorrect passphrase"
  and counts toward the lockout below; a new one under 12 characters → 400 and nothing changes. On success every
  session is deleted and the caller gets a new one, so other devices must sign in again.
- **Brute force.** Failed attempts are counted per client address (the forwarded one with `TRUST_PROXY`); the fifth failure locks that address
  for 15 minutes (429, "Too many attempts. Try again in N minutes."); every failure waits 400 ms; at most 1,000
  addresses are tracked, oldest forgotten first; a success clears the address. Sign-in and a wrong current passphrase
  when changing share the count. A wrong passphrase answers 401 "Incorrect passphrase"; no passphrase set answers 503
  ("Open the app in a browser to create one.").

## The page shell

- `index.html` has the inline script that sets `data-theme` from the saved choice before first paint (so there is no
  flash) and sets the browser `theme-color`.
- Footer and sign-in page show `v <commit> · built <time>`; staging also shows an amber top strip, a `STAGING` badge
  and tab title; production shows none of these.
- Routing, the top bar and the pages are added by [08](08-home-and-headings.md) and [09](09-settings-navigation-and-private-mode.md).

## Acceptance checks

- `npm run check` passes from a clean clone after `npm ci`.
- Configuration is refused for: an unknown `APP_ENV`, `APP_ENV`/`PLAID_ENV` mismatch, a non-local `PUBLIC_ORIGIN`, a
  bad `SYNC_TIMEZONE`, a `SYNC_CRON` without five fields (`server-go/internal/config`).
- Host and origin rules: a foreign `Host` or `Origin` and `Sec-Fetch-Site: cross-site` are refused with 403; LAN hosts
  are accepted only with `ALLOW_LAN`; the Tailscale name only when `TAILSCALE_HOST` is set, only that exact name and only
  with an `https://` origin; a `TAILSCALE_HOST` that is not a `*.ts.net` name is refused
  (`server-go/internal/hosts`, `config`, `httpapi`).
- The CSP contains the hash of every inline script in the built page and nothing from other hosts but Plaid
  (`server-go/internal/httpapi`).
- Migrations: a changed applied file is refused; a repeat run applies nothing; an environment mismatch refuses to
  start (`server-go/internal/migrate`).
- Sign-in: wrong passphrase 401 after the delay; five failures lock one address but not another; success sets a
  `HttpOnly` `SameSite=Strict` cookie; changing the passphrase invalidates sessions; with no
  passphrase everything but the open endpoints answers 401 (`server-go/internal/httpapi`).
- An `/api` route written another way (`/%61pi/overview`, `/api/%6fverview`) still answers 401 without a session and
  403 from a foreign `Host`; `/%61pi/health` stays open; an unknown `/api` path is host-checked and needs a session
  (`server-go/internal/httpapi`, and the smoke test against a running stack).
- First-run setup: it stores the passphrase and signs in; a short or missing one is 400 and stores nothing; with a
  passphrase present it answers 409 and neither replaces it nor signs anyone out; two setups at once leave exactly one
  winner (also against the real table, `server-go/internal/auth`).
- Changing it: no session → 401; a wrong current passphrase → 401, counted toward the lockout shared with sign-in; a
  short new one → 400 and the old one still works; on success the new one signs in and the old one does not, other
  sessions are gone and the caller's new cookie works.
- Against a running stack (`tests/smoke.ts URL MODE [COMMIT]`): health answers and reports the mode and commit, auth
  status is sane, data endpoints are blocked without a session, the page and bundle are served, a foreign Host and
  Origin are refused.
- Production starts with the demo seed skipped and refuses a staging database.
