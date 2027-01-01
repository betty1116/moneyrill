# TODO

Open items, roughly by priority. What the app does today is specified in `docs/specs/`.

## Remote access (future)

- [x] Sign-in with a single passphrase (done: session cookies, lockout, sign-out, first passphrase created in the browser, changed in Settings → Sign-in). HTTPS through `tailscale serve` is done (below). Still open: optionally a passkey (Face ID / Touch ID).

- [x] **Tailscale** for private phone/laptop access: `TAILSCALE_HOST` + `tailscale serve` (HTTPS on the tailnet, the app stays on localhost; see `docs/running/docker.md`). Still open: check Plaid Link/Reconnect from a phone through it (OAuth banks may need `PLAID_REDIRECT_URI` on the ts.net name).

## iPhone app (`src/app/iOS/`)

- [ ] Owner check on staging: app and web side by side (acceptance checks in `docs/specs/11-ios-app.md`), then on a real iPhone over Tailscale.
- [ ] Connect and Reconnect in the app are built (`/plaid/link` in a sheet). Still to check on a real iPhone: a bank whose own app is installed (such as Chase), which must stay in the pop-up.
- [ ] Later: a demo/connected data switch, iPad and Mac, scroll performance with a few thousand transactions (not measured).

## Public demo server (`src/demo/`)

- [x] The server as WebAssembly in a Cloudflare Durable Object, with a passphrase of its own and bank connections turned off.
- [ ] Owner check: the iPhone app against it, without Tailscale.
- [x] Keep sign-ins and edits when Cloudflare restarts it (a copy of the database in the Durable Object's storage).
- [ ] `verify.sh` builds the WebAssembly and compares its answers with the real server's.

## Go server and Mac app

- [x] Go server, first slice (`src/server/`): config, bind rule, migrations, token and passphrase formats, `/api/health`, small Docker image. See `src/server/README.md`.
- [x] Go sign-in: sessions, lockout, setup, change, logout, the API gate (same sessions table as Node).
- [x] Go serves the web UI (embedded or from `dist/`) and `GET /api/overview`, identical to Node.
- [x] Go read routes: categories, rules, sync schedule, investment cash flows.
- [x] Go transactions list (filters, splits, brokerage activity, paging).
- [x] Go reports (cash flow, categories).
- [x] Go export (JSON, CSV). Every read route is ported.
- [x] Go writes: accounts, manual holdings, transactions, splits, categories, groups, rules, settings, archive and Monarch imports.
- [x] Go sync, worker, market data and Plaid calls (checked against Plaid Sandbox next to the Node server).
- [x] Mac shell (`src/app/macOS/`): SwiftUI + WKWebView, Postgres on a socket, Go server, Keychain, Plaid Link sheet; builds and starts.
- [x] Mac app: a setup guide that resumes where it was left; iPhone app: scan the Mac's code to connect.
- [ ] Check the iPhone app's scanner on a real phone (the Simulator has no camera).
- [ ] Signed releases from GitHub: the workflows and the owner's Apple secrets are ready (`docs/development/APP-RELEASES.md`). Still to do: the first `v…` release (Mac, notarized) and the first `app-v…` tag (iPhone).
- [x] Moving production into the Mac app (2026-12-22). Docker production stays stopped as the way back.
- [ ] Mac app updates: the app and `release.yml` are ready (`docs/development/APP-RELEASES.md`, Updates). Still to do: the owner's `SPARKLE_PRIVATE_KEY` in the GitHub environment `sparkle`, then try the first real update between two published versions.
- [ ] Mac app: Plaid Link works in Sandbox; still check that an OAuth bank uses the pop-up sheet.
- [ ] Mac app: check the iOS app's screens against the Go server, reconnecting after sleep, and that the first connection after a fresh Tailscale sign-in is fast now that the server fetches the certificate first (the iOS API client already passes against Go); try keep-awake and open-at-login; `tailscale serve` as a fallback; daily encrypted backups.
- [x] Mac app: PostgreSQL built from source for the app, no Homebrew (since replaced by SQLite, and removed).
- [x] Go server: `tests/integration.ts` passes against it (`./scripts/integration.sh`), with the demo seed ported.
- [x] Go server: a Docker image (`Dockerfile`) passing the smoke test; `api-snapshot.py` signs in; Yahoo checked live.
- [x] Go server: production rehearsal on a restored copy (a script since replaced by `scripts/rehearse-sqlite.sh`): 0 differences in 43 checks.
- [x] Go server is the backend: `deploy.sh`/`ship.sh` build and test the Go image; `rehearsal-check` for Go images.
- [x] Go image promoted to production (2026-12-19, `c805b4e`).
- [x] Retire the Node server: its code, image and dependencies are gone, its tests ported to Go.
- [ ] Delete `compose.postgres*.yaml`, `scripts/postgres.sh`, `scripts/move-to-sqlite.sh` and the PostgreSQL half of the server once no installation needs to go back to it.
- [x] Mac app: native SwiftUI screens sharing `src/app/MoneyrillKit`: sidebar, Home, Accounts, Investments, Transactions, Reports, Settings, and Connect/Reconnect a bank in a Link sheet (`/plaid/link`).
- [ ] Mac app: check every native screen on a Mac window (sheet sizes, keyboard shortcuts, toolbars), a real bank through the new Link sheet; then drop the web view code for the app's own pages.
- [ ] SQLite instead of PostgreSQL everywhere (decided; plan and the no-loss cutover: `docs/plans/sqlite-storage.md`). The storage seam (`internal/db`) is in and the whole server runs on SQLite with the same answers and the same stored rows; encrypted backups and "Move in" work there too, and the converter with its rehearsal (`scripts/rehearse-sqlite.sh`) pass on made-up data; next: the rehearsal on a restored production backup (ask first), then moving staging and production. The Mac app is on SQLite, and so is Docker (tried on a throwaway installation, moved from the production image). Before touching real data: a checked production backup and the daily backup job.

## One server, two packages (planned)

The Mac app holds the real data; Docker becomes only a test server with made-up data, reached from the iPhone on the same Wi-Fi.

- [ ] Retire Docker production and PostgreSQL once nobody needs the way back: `ship.sh --promote-only`, `rollback.sh`, `compose.production*.yaml`, the PostgreSQL files listed above, and the second set of migrations. `integration.sh` then needs no Docker.
- [ ] Remove the web UI, last. Before that: the colours (`src/web/theme.css`) and golden values (`src/web/lib`) need a home of their own; `tests/integration.ts` and `tests/smoke.ts` still need Node; and say so to people who run the Docker image. Until then it gets fixes, not features.

## Transactions

- [ ] Manual transactions do not move account balances. If you want a 401(k) or equity-awards balance to follow what you record (contributions, vests), that needs a rule for how a transaction changes a manual account's balance; today you enter the balance yourself.

- [ ] Splits: a per-part merchant name, weighted shares or percentages (even shares only for now), and carrying a split across a pending → posted amount change.

- [x] **Phase 1b: one-off Monarch CSV import** for bank and card accounts (removed again as no longer needed; what it brought in stays).
- [x] **Phase 2: brokerage activity** via `/investments/transactions/get`: downloaded on every sync, listed with the **Show investment accounts** switch, counted in Reports only once you categorise it. See `docs/specs/06-transactions-and-categories.md`.
- [ ] Brokerage activity, next: pair journals and zero-amount share moves between accounts; suggested categories (dividends, interest) and rules on it; activity per security in the security drawer; use deposits and withdrawals as the exact cash-flow source for the portfolio return.
- [x] Rules (Settings → Rules): conditions on merchant, statement, amount, category and account, set the category, preview and bulk update, applied on every sync. See `docs/specs/06-transactions-and-categories.md`.
- [ ] Rules, next: rename merchant, "Create a rule" from the transaction drawer, suggestions from repeated manual edits, optionally replacing your own choices.
- [ ] Tags, owner, review status, attachments, bulk edit, CSV export of transactions, import of `categories`/`transactions` from the JSON archive.
- [ ] Mapping editor for Plaid category -> category (the mapping is fixed in code; existing automatic categories are recomputed at start-up). Drag to reorder groups and categories.

## Reports

- [x] Reports tab: Cash flow, Spending, Income, with Date and Filters (categories, accounts). See `docs/specs/07-reports.md`.
- [ ] **Phase 2:** saved reports (Save / Reports menu; decide browser-only vs a `saved_reports` table), By group and By merchant breakdowns, stacked bars by category, Merchants, Amount and Tags filters, PNG download, "Edit multiple" on the report list, Weekly interval.
- [ ] Brokerage activity counts in Reports only once it has a category, yours or a rule's (no automatic categories yet).

## Data and accuracy

- [ ] Import balance history from another tracker (daily balances per account) to backfill the net-worth chart and enable real performance numbers. The net worth side is in `docs/specs/04-accounts-and-net-worth.md` (`imported_net_worth`).
- [x] Real benchmark history: S&P 500 (SPY) and Nasdaq-100 (QQQ), dividend-adjusted, from Yahoo Finance on every sync.
- [ ] Real price history for held securities so the per-security charts have data (the same Yahoo fetcher could cover held tickers).
- [x] Investment return that excludes deposits/withdrawals: monthly Modified Dietz over cash flow taken live from the Reports lines (see `docs/specs/05-investments.md`).
- [ ] Portfolio return, phase 2: a per-account return (needs transfers assigned to an account), a Settings option for which accounts or categories count as cash flow, and Plaid investment transactions (Phase 2 brokerage activity) as a more exact source.

## Engineering

- [x] Branch workflow with local hooks, one local gate (`scripts/verify.sh`), CI on every branch, helper scripts and CONTRIBUTING.md. Hooks refuse commits and pushes on `main`, and `ship.sh` only releases from an unmodified `main`.
- [ ] Turn on GitHub branch protection for `main`, now that the repository is public: `python3 scripts/gh.py protect` (it requires pull requests, so decide first whether to use them).

- [ ] Silence JSON request/exchange logs during `npm test` (set a quiet flag in tests).
- [ ] Replace the shared React context with narrower hooks if `useAppModel` keeps growing.
- [ ] Add a Playwright smoke test for Link and the add-account flow.

## Product

- [ ] Generic CSV import.
- [ ] Show a clearer message when a sync worker run happens in the background (the page needs a reload today).
- [ ] Replace the README's design mockups with real screenshots of the Zen app (`node scripts/screenshots.mjs` against staging; needs Docker): optional, the mockups illustrate the app until then.
- [ ] Decide whether Reports should leave out transactions of accounts switched off "Include in net worth" (today they count; the investment cash flows and the Transactions page sentence leave them out). Found while writing `docs/specs/07-reports.md`.
