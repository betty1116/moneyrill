# Changelog

All notable changes. The format follows [Keep a Changelog](https://keepachangelog.com); versions are tags (`v0.1.0`), and each tag publishes a container image and a Mac app.

## [Unreleased]

### Added

- **A privacy policy** ([PRIVACY.md](PRIVACY.md)), linked from the iPhone app's Settings.

### Changed

- The iPhone app marks a server with made-up data **DEMO** (before: STAGING).

## [0.1.1] - 2026-12-28

### Added

- **Updates in the Mac app** (Settings → General): the version, Check for Updates and a switch for the daily check. It makes a backup before it installs, and installs nothing unasked. Coming from 0.1.0, install this version by hand once.
- **Connect and reconnect banks in the iPhone app**, in a sheet of its own (before: it sent you to the web app).
- **The iPhone app can go to TestFlight**: it carries the privacy and encryption declarations Apple asks for.
- **The Mac app of a release is signed and notarized by Apple**, so macOS opens it without Open Anyway. Coming from 0.1.0 or your own build, macOS asks once about the Keychain: choose Always Allow.

## [0.1.0] - 2026-12-23

Moneyrill is now a Mac app, an iPhone app and a Docker image around one server, written in Go, that keeps everything in one SQLite file.

**Coming from 0.0.2 (Docker)?** The data moves from PostgreSQL to SQLite once, when you say so: read [From PostgreSQL to SQLite](docs/running/docker.md#from-postgresql-to-sqlite) before you update. It is copied and compared, and the old data stays.

### Added

- **A Mac app** with native screens and the server inside: it needs no Docker. A setup guide starts you with your own accounts, demo data or a backup from another Moneyrill. It runs on from the menu bar, can open at login and keep the Mac awake, and connects banks in its own window.
- **An iPhone app** with the web app's pages, over your own server. It connects by scanning a code in the Mac app; you build and install it with Xcode. Banks are connected on the Mac or in the web app.
- **iPhone access without extra software on the Mac:** the Mac app signs in to Tailscale itself (Settings → iPhone).
- **Backups in the Mac app:** encrypted, made each day and before an update changes the database, checked by reading them back, 14 kept. One **recovery key** brings back the data and the bank connections.
- **Moving in:** an encrypted backup of another installation goes into an empty Mac app (Settings → Move in), also straight from Docker's PostgreSQL (`scripts/docker-to-mac.sh`), with every value compared.
- **For development:** one local gate, `./scripts/verify.sh`; CI on every branch, with the Mac and iPhone apps and a secret scan; `src/app/scripts/install-local.sh` tries a new Mac version on a copy of the data before it installs; a Debug build of the iPhone app connects to a test server on the same Wi-Fi.

### Changed

- **The server is written in Go** and replaces the Node one, with the same API, sign-in and token encryption. Checked against it on a restored copy of real data: no differences.
- **Docker keeps the data in one SQLite file**, in one container: no PostgreSQL and no separate worker. Backups are now `.db.enc`, `POSTGRES_PASSWORD` is not used any more, and a forgotten passphrase is reset with `moneyrill-server forget-passphrase`. The example files in `examples/` need image 0.1.0 or later; for an older image use the file from its tag.
- **One place for the code**: `src/server`, `src/app` (Mac, iPhone and what they share) and `src/web`; the running guide is in `docs/running/`. A clone with signing settings in `ios/Local.xcconfig` or `macos/Local.signing` moves them to `src/app/iOS/` and `src/app/macOS/`.
- **Rule preview** lists what would change newest first (before: in no fixed order).
- **An amount that is blank, unreadable or has more than 16 digits** is refused with a message (before: "Request failed"). An imported archive's dates must be `YYYY-MM-DD` or that day's midnight, as the export writes them.

### Removed

- **The Monarch CSV import** (Settings → Data, `POST /api/transactions/import-monarch`). Transactions it brought in earlier stay, with their categories and notes.
- **The Node server** and its dependencies, and the one-off `server/adopt-item.ts`. An installation can go back to its old image and data (`scripts/move-to-sqlite.sh --back`).

### Fixed

- **Investments showed a stale price for today after the US market closed**: prices and benchmarks now take the latest day from Yahoo's regular-market price (the official close once the market has closed), and each sync re-prices the balances of the last 3 days at their own day's close.
- **Chart ranges that start in January were a month short** on Home, Accounts and Investments, and 1M in February covered no days at all.
- **A bank connection whose saved key is gone** only said "Request failed" and could not be disconnected. The server now says what to do, and Disconnect works.
- **A bank that lists an investment account but does not support investments** failed to sync at all (`PRODUCTS_NOT_SUPPORTED`). Its balances are now saved, without holdings.
- **Automatic categories follow a changed category mapping** at start-up; categories you chose never change.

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
