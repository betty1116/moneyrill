# Changelog

All notable changes. The format follows [Keep a Changelog](https://keepachangelog.com); versions are tags (`v0.0.2`) and each tag publishes a container image.

## [Unreleased]

### Removed

- **The Monarch CSV import** (Settings → Data, `POST /api/transactions/import-monarch`). Transactions it brought in earlier stay, with their categories and notes.

- **The Node server** (`server/`, its image and its dependencies: fastify, zod, pg-boss, the Plaid SDK). The Go server is the only one; the migrations moved to `server-go/migrations/`, unchanged. Its tests are ported to Go. An installation can go back to a Node image (`scripts/move-to-sqlite.sh --back`). `examples/compose.image*.yaml` now need image 0.0.3 or later; for an older image use the file from its tag. The one-off `server/adopt-item.ts` (adopt a Plaid Item from another app) is gone too.

### Changed

- **One place for the code**: `src/server` (was `server-go`), `src/app` (was `ios` and `macos`: shared code, iPhone, Mac, scripts) and `src/web` (was `src`). The running guide is split into `docs/running/` (Mac app, Docker, backups). Nothing changes for an installation. A clone with `ios/Local.xcconfig` or `macos/Local.signing` moves them to `src/app/iOS/` and `src/app/macOS/`.

- **Docker keeps the data in one SQLite file**, in one container: no PostgreSQL and no separate worker. An existing installation is moved once, when you say so (`MOVE_TO_SQLITE=1`), with every value compared and the old data kept; read "From PostgreSQL to SQLite" in `docs/development/OPERATIONS.md`. Backups are now `.db.enc`. `POSTGRES_PASSWORD` is not used any more. A forgotten passphrase is reset with `moneyrill-server forget-passphrase`.
- **The Mac app keeps its data in one SQLite file** and no longer carries PostgreSQL. `macos/scripts/convert-data.sh` brings the data of an earlier version along and leaves the original as it is.
- **Rule preview** lists what would change newest first (before: in no fixed order).
- **An amount that is blank, unreadable or has more than 16 digits** is refused with a message (before: "Request failed"). An imported archive's dates must be `YYYY-MM-DD` or that day's midnight, as the export writes them.

### Fixed

- **Go server: automatic categories are brought up to date at start-up**, as the Node server did. Before: a transaction saved under an older category mapping kept its old automatic category. After: it is remapped on start; categories you chose never change.

### Added

- **One local gate, `./scripts/verify.sh`**: it picks the checks from the changed files, runs them side by side, and needs no staging. CI now runs on every pushed branch, not only after a merge, and a failed secret scan blocks a merge as well.
- **iPhone app: a Debug build connects to a test server on the same Wi-Fi** over `http://` at a private address. Release builds still take only `https://` (or localhost).
- **Mac app: safer updates.** The server makes an encrypted backup before it applies a database migration, and does not start without one. `macos/scripts/install-local.sh` installs only a clean `origin/main`, tries the new version on a copy of the data first, and keeps the previous app and data as the way back.

- **From Docker straight into the Mac app**: `scripts/docker-to-mac.sh` turns a backup of a PostgreSQL installation into one the Mac app's Move in takes, with every value compared, and says what the Mac app's earlier data has that the backup lacks.

- **Mac app: one recovery key** (the former backup key) brings back the backups and the bank connections. The app keeps a copy of its bank key locked with it, in the database and so in every backup, and asks for the recovery key when the Keychain items are gone instead of silently making new ones. Moving in from another Mac needs only that key.

- **An iPhone app** (`ios/`), built in SwiftUI with system controls: the web app's pages over your own server's API. Connecting and reconnecting banks stays in the web app. You build and install it with Xcode; see `ios/README.md`.

- **A first slice of a Go server** (`server-go/`, not used yet): serves the web UI and the read routes overview, categories, rules, sync schedule, investment cash flows, the transactions list, the reports and the export (byte-identical to the Node server), sign-in (sessions, lockout, first-run setup, change, sign-out) that shares sessions and passphrase with the Node server, and the same configuration checks, Host/Origin rules, migrations, token encryption and passphrase format as the Node server, `GET /api/health`, and a ~22 MB Docker image. It reads and writes the same database and secrets formats as the Node server (tested in both directions). It refuses to listen on every network interface outside a container; the writes (accounts, transactions and splits, categories, rules, settings, archive and Monarch imports); and the Plaid link, exchange and disconnect calls, the sync of balances, holdings, transactions and brokerage activity, Yahoo market data and the schedule (`moneyrill-server worker`). Checked against the Node server on copies of one database and against Plaid Sandbox: same answers, same data.

- **A first Mac app shell** (`macos/`, not distributed): a SwiftUI window around the web UI that starts its own PostgreSQL (Unix socket only) and the Go server, keeps the token key in the Keychain and opens Plaid Link in a sheet.

- **The Mac app can sign in to Tailscale itself** (built-in `tsnet` in the Go server, token-gated control routes, a Settings panel with a QR code), keeps the server running from a menu-bar item, and has keep-awake and open-at-login settings. The Go sync schedule catches up a sync it missed while the Mac slept or the app was closed. PostgreSQL is bundled into the app.

- **The Go server seeds the same demo data as the Node server** (staging only, `SEED_DEMO=false` turns it off) and `./scripts/integration.sh` runs the API integration test against it on a disposable database.

- **Daily encrypted backups in the Mac app**: made by the Go server (`internal/backup`) in the `scripts/backup.sh` format, verified by reading them back, 14 kept, with Back up now and the key in Settings; `moneyrill-server decrypt-backup` restores one. The app also restarts its server and database if they stop.

- **The Mac app carries a PostgreSQL built from source** (`macos/scripts/build-postgres.sh`: 17.12, pinned checksum, system libraries only, 19 MB), so building it no longer needs Homebrew.

- **A release pipeline for the Mac app** (`macos/scripts/release.sh`): Release build, every signature checked, the app started once, DMG, notarization and stapling, and Sparkle 2 updates (off unless a feed and key are configured; a backup is made before an update installs). The dry run passes; a real release needs a Developer ID.

- **Move another installation into the Mac app** (Settings → Move in, `moneyrill-server import-backup`): from an encrypted backup of the Docker version, into an empty installation only, after checking the environment and that the token key opens every bank connection. Settings is now in tabs.

- **A Docker image of the Go server** (44.6 MB): passes the smoke test with the demo seed and live Yahoo downloads. `scripts/api-snapshot.py --passphrase-stdin` now signs in and prints only hashes.

- **`scripts/rehearse-go.sh`**: the Go server rehearsed against the Node server on a restored copy of production (throwaway database, no Plaid keys, hashes and names only). `api-snapshot.py` now also covers every page of transactions and the reports, reads header names in any case (Node sends them in lower case) and leaves the build's commit out.

- **The Go server is the backend**: `deploy.sh staging` and `ship.sh` build and test the Go image; the migrations rehearsal runs the image's own `moneyrill-server rehearsal-check`.

- **A native Mac window**: a SwiftUI sidebar whose sections are the iPhone app's screens (shared code, `MoneyrillKit`), with Connect/Reconnect a bank in an in-app Plaid Link sheet served by a new `/plaid/link` page of the Go server.

- **A setup guide for the Mac app**: a new installation asks how to start (own accounts, demo data, or a backup from another Moneyrill), then goes one step at a time and comes back to the same step after a quit. Home lists what was skipped.

- **The iPhone app connects by scanning** the code in the Mac app's Settings; typing the address still works.

### Removed

- **Import from Monarch in the Mac and iPhone apps**.

### Fixed

- **Mac app: connecting a bank closed at once with "Sign in required"**: the bank window did not have the app's sign-in. It is now passed along, and nothing from that window is kept on disk.
- **A bank connection whose saved key is gone** (for example after deleting the Keychain items) only said "Request failed" and could not be disconnected. The Go server now says what to do, and Disconnect works.
- **A bank that lists an investment account but does not support investments** failed to sync at all (`PRODUCTS_NOT_SUPPORTED`). The Go server now saves its balances, without holdings.
- **Mac app: choosing Deny when macOS asked about the Keychain replaced the bank key**, which cut off every bank connection. The app now stops and changes nothing.
- **Mac app: Customize Home was empty**, and "Include in net worth" seemed to need two clicks (it waited for the server before moving). Switches are green when on, also in a window that is not in front.
- **Mac app: a transaction opens in a panel from the right**, as on the web, and the transactions list has the web's cards, "auto"/"rule" tags and a highlight under the pointer.
- **Investments showed a stale price for today after the US market closed**: Yahoo's daily bars lag the closing price, for hours some tickers had no bar for the day at all, so evening syncs kept the previous close, and the day's balance kept the prices of the last sync before the close. Prices and benchmarks now take the latest day from Yahoo's regular-market price (the official close once the market has closed), and each sync re-prices the balances of the last 3 days at their own day's close.
- **Chart ranges that start in January were a month short**: 1M seen in February, 2M in March, 3M in April and 6M in July started in February instead of January, so 1M in February covered no days at all. Home, Accounts and Investments now start them in January.

## [0.0.2] - 2026-11-01

### Added

- **The published image also runs on arm64** (Apple Silicon, Raspberry Pi and other ARM machines): each release now builds for amd64 and arm64. Before, `docker compose up` stopped on an ARM machine with `no matching manifest`.

### Fixed

- **The image instructions name a version that exists**: the docs and example files asked for `0.1.0`, which was never published here. They now use `0.0.2`.

## [0.0.1] - 2026-11-01

First public release, covering everything built so far:

### Added

- **More ranges on Home**: the net worth hero now offers 1W, 1M, 3M, YTD, 1Y and All, plus **Custom**, a From and To picker with shortcuts (This month, Last month, Last year). The change pill shows the percentage next to the amount: `+$3,820.10 (+1.56%) since last month`. Home now keeps its own range: before, a range picked on Home also changed the Accounts page → now each keeps its own. Before, the hero offered 1M, 3M, 6M, 1Y and All; 6M is still on the Accounts and Investments pages.
- **Account picker on the Investments page** (back after the redesign): beside "Portfolio value", all investment accounts are counted by default; pick some to see only their value, chart, allocation and holdings, and **Clear** to go back to all. With only some picked the card shows the value change, since the return needs the whole portfolio.
- **Rules on brokerage activity**: rules now match and categorise brokerage activity too (its name counts as both merchant name and original statement), as it arrives on every sync and through **Update existing transactions**. Your own category still wins. A rule can be limited to an investment account. Migration `016_brokerage_rules.sql` is additive.
- **The rule editor says why a match is skipped**: instead of a bare "0 matching transactions", the footer explains, for example "· 1 skipped because you added it" or "· 43 skipped (40 you categorised, 1 split, 2 you added)". Transactions you added by hand are now counted there too.
- **Brokerage activity**: buys, sells, dividends, fees, deposits and share transfers are downloaded on every sync for connections with investments access (two years the first time, then the last 30 days) and shown on the Transactions page, labelled by what happened ("Buy · 10 VOO @ $500.00"). They count in Reports only once you give a row a category (a dividend → Dividends & Capital Gains), and never in the portfolio return's cash flows. Migration `015_investment_transactions.sql` is additive.
- **Show investment accounts** switch on the Transactions page, off by default. It only changes what is listed, never what counts.

- **Reach the app from your phone or laptop with Tailscale**: set `TAILSCALE_HOST` to this computer's MagicDNS name and run `tailscale serve`, and the app answers on `https://<name>.ts.net` inside your private tailnet. It still listens only on localhost; the passphrase and data travel over HTTPS. See `docs/development/OPERATIONS.md`.

- **Configurable ports**: `STAGING_PORT` (default 3002) and `PRODUCTION_PORT` (default 3003) set the port each environment is published on, in `.env` or, to override it, `.env.production`. The compose files, `deploy.sh`, `ship.sh` (smoke tests) and `rollback.sh` follow them, `PUBLIC_ORIGIN` matches, and `deploy.sh` refuses the same port for both. Defaults are unchanged.
- **An example for the published image**: `examples/compose.image.yaml` runs the app, worker and PostgreSQL from `ghcr.io/betty1116/moneyrill` without cloning or building (demo setup), and `examples/compose.image.production.yaml` does the same for real accounts; documented in Running Moneyrill, with backup, restore and upgrade steps.

- **A Zen logo**: the net-worth line as a small stream on a cream tile, with the serif wordmark. New favicons, app icons and README logo (light and dark), all rendered from `docs/design/logo/icon.svg`.

- **Specification** (`docs/specs/`): principles and the Plaid data contract, the start of a feature-by-feature spec for rebuilding the app. `docs/DEVELOPMENT.md` and `docs/OPERATIONS.md` moved to `docs/development/`.

- **Home → Where it went this month** opens the Spending report on this month, and each row opens its category over this year with this month chosen. Reports now opens on **This year** instead of all time (`range=all-time` for all time; an address with no range means this year) and the Cash flow breakdown opens on the current month.

- **Accounts and net worth** from Plaid (banks, cards, brokerages) or by hand, with history, an account page and private mode that masks amounts.
- **Investments**: holdings, allocation, per-security detail, typed-in holdings where a provider gives none, daily closing prices, and a portfolio return that excludes deposits and withdrawals, with S&P 500 and Nasdaq-100 benchmarks.
- **Transactions** with editable date, category and notes, splits, manual transactions (RSU, 401(k)), pending handling, merchant history, and a one-off Monarch CSV import.
- **Reports**: cash flow, spending and income by category and merchant.
- **Home** page of modules, light and dark themes, phone layout with a configurable tab bar.
- **Sign-in** with one passphrase, encrypted token storage, encrypted verified backups, and opt-in private-Wi-Fi access.
- **Sync schedule** chosen in Settings → Sync settings & activity (every few hours, days, weekly or monthly, a time and time zone, or off; the worker follows it within a minute), with `SYNC_CRON` and `SYNC_TIMEZONE` as the default, and an off switch for Yahoo Finance market data (`MARKET_DATA=off`).
- Security headers (Content-Security-Policy, frame denial, `nosniff`), a non-root multi-stage container image, and sign-in lockout counted per client address.
- A short README with 2x WebP screenshots (`node scripts/screenshots.mjs`, Playwright kept outside the project); the detailed reference moved to `docs/FEATURES.md`, `docs/OPERATIONS.md` and `docs/DEVELOPMENT.md`.
- MIT license, `SECURITY.md`, issue and pull request templates, and scripts to scan for secrets and to export a clean copy.

### Changed

- **`TRUST_PROXY` now reaches the app**: before, setting it in `.env` or `.env.production` had no effect because the Compose files did not pass it on → now they do (default off).

- **Transactions page default list**: before, transactions you added to a manual investment account (a 401(k), equity awards) were listed by default → now they are listed with **Show investment accounts** on. They count in Reports exactly as before. The day totals and the page sentence no longer include them.

- **Rules** (Settings → Rules): "if a transaction looks like this, give it that category". Conditions on merchant name, original statement, amount, category and account; they run top to bottom (drag to reorder) and the last match wins. The editor previews exactly which transactions would change, and **Update existing transactions** applies that preview in bulk. Rules also run on every sync. Your own category choice always wins over a rule, and a rule never touches split transactions or ones you added. Migration `014_rules.sql` is additive.

- **Personal files are ignored by git**: `CLAUDE.local.md` and `private/` (the maintainer's own agent rules and notes) are in `.gitignore`. The export script and its exclude list, which made a public copy of a private repository, are removed.

- **The README shows real screenshots** of the staging demo app (`docs/screenshots/`), taken by `scripts/screenshots.mjs`; the design mockups stay in `docs/design/zen/`.
- **Production has no environment marks**: its top bar shows a round **Sync accounts** button instead of the badge, and the page has no colour strip. Staging keeps both.
- **The Accounts page has an Add an account button** beside its heading (the same Plaid Link as Settings → Connections).
- **Transactions can filter by a custom date range**: Custom range in When, with From and To calendar fields under the presets.
- **Home links match where they go**: This month opens this month's Cash flow report (it opened the default range); the Spending card opens the Spending report; "Where it went" says Spending. Each recent transaction opens its details on Home. The Reports breadcrumb names the page it returns to.

- `vercel.json` turns off Vercel's automatic deployments of this repository's branches; nothing is published from it until that is changed on purpose.
- `INSTANCE_NAME` (default `moneyrill`) names the Docker projects, database volumes and database user, so a new installation is `moneyrill-*` and an existing one keeps its names by setting it; `deploy.sh` refuses to start an installation under a new name when another installation's database volume exists. The release image is now tagged `moneyrill-release`, and the public export no longer rewrites any file.
- Ready to publish: personal agent rules and notes moved to a private overlay (`CLAUDE.local.md`, `private/`) that the export leaves out; the demo data uses only made-up names; CI scans every file and pull request for secrets (gitleaks).
- The container image is smaller (production dependencies only) and runs as the `node` user. Key files mounted into it must be readable by uid 1000.
- `deploy.sh` runs the unit tests in the build stage (the slim runtime image has no tests) and fails if no tests ran.
- An unreadable, missing or malformed token key is reported in plain words at start-up and when a connection needs it.

### Fixed

- **Sign-in could be skipped with a percent-encoded path**: the sign-in and host checks looked at the path as written, but the router decodes it, so a request like `/%61pi/overview` reached the data without a session. The checks now use the route the request is routed to. Upgrade, especially with `ALLOW_LAN`.
- **Docs for the published image**: on Linux and a NAS the key file must be owned by user 1000 (`sudo chown 1000:1000 production.key`), otherwise every connection shows `SYNC_FAILED` with "Cannot read the token key"; the examples and OPERATIONS now say so. The restore steps say to wait for the first-start database setup to finish, and the download commands use `curl -fsSLO` so a 404 fails instead of saving an error page.

- On a phone, a long transaction name (a Zelle line) widened the Transactions page so it scrolled sideways and the amount overlapped the name; long names now end in an ellipsis.
