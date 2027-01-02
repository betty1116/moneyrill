<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark.png" />
    <img src="docs/logo.png" alt="Moneyrill" width="240" />
  </picture>
</p>

# Moneyrill

Your accounts, net worth, investments and spending in one private app that runs on your own Mac or server, with an iPhone app to look at it anywhere. Connect banks and brokerages through your own Plaid account, or enter everything by hand. No cloud service, no subscription, no telemetry.

**[Try the demo](https://moneyrill.vercel.app)** in your browser: made-up data, nothing is saved. Then [get started](#get-started).

<p align="center"><img src="docs/screenshots/home.webp" alt="Home: net worth, a one-line summary of the month, assets and debt, investments, where the money went and recent transactions" width="860" /></p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/accounts.webp" alt="Accounts: net worth over time and every account" /></td>
    <td width="50%"><img src="docs/screenshots/investments.webp" alt="Investments: portfolio value over time, allocation and holdings" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/reports.webp" alt="Reports: monthly cash flow" /></td>
    <td width="50%"><img src="docs/screenshots/transactions.webp" alt="Transactions grouped by day, with filters" /></td>
  </tr>
</table>

<table>
  <tr>
    <td width="25%"><img src="docs/screenshots/mobile-home.webp" alt="Phone, dark mode: Home" /></td>
    <td width="25%"><img src="docs/screenshots/mobile-transactions.webp" alt="Phone, dark mode: Transactions" /></td>
    <td width="25%"><img src="docs/screenshots/mobile-transaction.webp" alt="Phone, dark mode: a transaction's details" /></td>
    <td width="25%"><img src="docs/screenshots/mobile-accounts.webp" alt="Phone, dark mode: Accounts" /></td>
  </tr>
</table>

_Screenshots of the web app with its made-up demo data (the STAGING badge and strip mark the demo). The Mac and iPhone apps show the same pages in native screens. The screenshots are taken by [`scripts/screenshots.mjs`](scripts/screenshots.mjs), and the Zen design mockups they follow are in [`docs/design/zen/`](docs/design/zen/), which also has the dark desktop versions and the Settings page._

## Features

- **Net worth** over time across cash, cards, loans and investments, with a page and history for each account.
- **Investments**: holdings, allocation, per-security detail, and a return that leaves out deposits and withdrawals, compared with the S&P 500 and Nasdaq-100.
- **Transactions** you can edit (date, category, notes), split, or add yourself (an RSU vest, a 401(k) contribution). A sync never overwrites your edits.
- **Rules** that put transactions in the right category (for example, merchant contains "costco" → Groceries), with a preview and a bulk update of existing transactions. Your own choice always wins over a rule.
- **Brokerage activity** (buys, sells, dividends, deposits) downloaded from your brokerages and shown on the Transactions page with **Show investment accounts**. It counts in Reports only once you give it a category, so nothing is counted twice.
- **Reports**: cash flow, spending and income by category and merchant.
- **Import and export**: a JSON archive, CSV downloads.
- **Private mode** hides every amount; the calm Zen look in light and dark; a phone layout.
- **Local first**: one SQLite file on your machine, bank tokens encrypted at rest, encrypted verified backups.

## Get started

There is one server, which keeps everything in one SQLite file. Run it in one of two ways, and add the iPhone app if you like:

|                               | What you get                                                                  | Needs                                 |
| ----------------------------- | ----------------------------------------------------------------------------- | ------------------------------------- |
| **[Mac app](#mac-app)**       | Native screens with the server inside, a setup guide, daily encrypted backups | A Mac with Apple silicon and macOS 26 |
| **[Docker](#docker)**         | The same server with the web app                                              | Docker, on macOS or Linux             |
| **[iPhone app](#iphone-app)** | The same pages on your phone, from either of them                             | iOS 26 and one of the above           |

Keep your real data in **one** installation: two must never sync the same bank connections. You can [move from Docker to the Mac app](docs/running/mac-app.md#from-docker-to-the-mac-app).

### Mac app

Download `Moneyrill-<version>.dmg` from [Releases](https://github.com/betty1116/moneyrill/releases) and drag Moneyrill to Applications. Version 0.1.0 is not notarized by Apple, so macOS blocks its first start: open System Settings → Privacy & Security and choose **Open Anyway**. Later versions open normally.

Or build it yourself. You need Xcode 26 or later, [Node 22](https://nodejs.org), Go and XcodeGen (`brew install go xcodegen`).

```sh
git clone https://github.com/betty1116/moneyrill.git && cd moneyrill
npm ci
src/app/scripts/install-local.sh   # builds it, puts it in /Applications and opens it
```

The app asks how to start: your own accounts, demo data to look around in, or a backup from another Moneyrill. To update, choose **Check for Updates…** in the Moneyrill menu; from 0.1.0, which does not have it yet, download the new version and replace the app. Either way your data stays, and a backup is made before the database changes. If you build it, run `git pull`, `npm ci` and the script again: that also tries the new version on a copy of your data first ([how, and the way back](docs/running/mac-app.md#installing-on-this-mac)).

In Mac Settings → Backups, choose a second folder in iCloud Drive or on an external drive to keep an encrypted copy away from this Mac.

### Docker

The same server with the web app, on macOS or Linux. This starts it with demo data:

```sh
git clone https://github.com/betty1116/moneyrill.git && cd moneyrill
./scripts/setup.sh staging       # creates .env and a random key; nothing leaves your computer
./scripts/deploy.sh staging      # builds the (Go server) image, starts it
open http://localhost:3002       # Linux: xdg-open
```

You get simulated accounts, holdings, transactions and reports to explore. `docker compose down` stops it; add `-v` to delete the demo data.

Prefer not to build? Run the published image with [`examples/compose.image.yaml`](examples/compose.image.yaml) ([how](docs/running/docker.md#run-the-published-image)).

### iPhone app

You build this one with Xcode too: see [`src/app/iOS/README.md`](src/app/iOS/README.md). It reaches your server over [Tailscale](https://tailscale.com), a private network between your own devices. With the Mac app, open **Settings → iPhone** and scan the code.

## Connect real accounts

- Moneyrill runs no service for you, so you need your own [Plaid](https://plaid.com) keys. Sandbox keys (fake banks) are free; real banks need Plaid Production access, and its free trial allows only a limited number of connections.
- **Mac app:** put the keys in **Settings → General**, then **Settings → Add an account**. Sandbox and real data are kept apart.
- **Docker:** to try Sandbox, put `PLAID_CLIENT_ID` and `PLAID_SECRET` in `.env`, redeploy, then **Settings → Add an account**. Real banks use a separate production setup with its own database and key: see [Running it in Docker](docs/running/docker.md).
- No Plaid? Add accounts and balances by hand and record transactions.

## Docker configuration

Set these in `.env` (demo and Sandbox) or `.env.production`. The Mac app needs none of this: its settings are in the app.

| Variable                          | Default               | Meaning                                                                                                                          |
| --------------------------------- | --------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| `PLAID_CLIENT_ID`, `PLAID_SECRET` | empty                 | Your Plaid keys (Sandbox in `.env`, Production in `.env.production`; never mix them)                                             |
| `SYNC_CRON`                       | `0 13 * * *`          | Default sync time; **Settings → Sync settings & activity** overrides it                                                          |
| `SYNC_TIMEZONE`                   | `America/Los_Angeles` | Default time zone for `SYNC_CRON` (an IANA name, e.g. `Europe/Berlin`)                                                           |
| `MARKET_DATA`                     | on                    | `off` never contacts Yahoo Finance: no benchmark lines or ticker price history                                                   |
| `ALLOW_LAN`, `BIND_ADDRESS`       | off                   | Also serve one private Wi-Fi address; sign-in is always required ([details](docs/running/docker.md))                             |
| `TAILSCALE_HOST`                  | off                   | Also accept this computer's Tailscale name over HTTPS via `tailscale serve` ([details](docs/running/docker.md))                  |
| `STAGING_PORT`, `PRODUCTION_PORT` | `3002`, `3003`        | The port each environment is published on (`http://localhost:<port>`); set either in `.env`, or in `.env.production` to override |
| `TRUST_PROXY`                     | off                   | `true` only behind a reverse proxy you run on this computer: use its `X-Forwarded-*` headers                                     |

## Security

Moneyrill is for one person on a trusted network: one passphrase, no user accounts. Other devices reach it over HTTPS on your private [Tailscale](docs/running/docker.md#reaching-the-app-from-your-phone-or-laptop-tailscale) network. **Do not expose it to the internet.** It listens on `localhost` (optionally one private Wi-Fi address), checks host and origin on every request, sends a Content-Security-Policy, encrypts tokens at rest and, in Docker, runs as an unprivileged container user. See [SECURITY.md](SECURITY.md) to report a problem privately.

## Data sources and limits

- **Plaid** supplies balances, holdings, bank and card transactions (about 90 days for existing connections, up to two years for new ones) and brokerage activity.
- **Yahoo Finance's unofficial chart endpoint** supplies benchmark and ticker prices. It has no published terms and can change or block requests at any time; a failed download keeps what you have. `MARKET_DATA=off` disables it.
- Not financial, tax or investment advice. Not affiliated with Plaid or Yahoo.

## What is in the repository

| Folder               | What is there                                                  |
| -------------------- | -------------------------------------------------------------- |
| `src/server/`        | The server, in Go: API, sync, SQLite                           |
| `src/app/`           | The Mac and iPhone apps, in SwiftUI, and the code they share   |
| `src/web/`           | The web app, in React                                          |
| `docs/`              | Running it, developing it, and a specification of each feature |
| `scripts/`, `tests/` | Checks, deployment and tests that span the parts               |

## Documentation

- [Specifications](docs/specs/README.md): what each feature does, how the numbers are calculated and the rules it keeps, in build order; enough to rebuild the app
- Running it: [the Mac app](docs/running/mac-app.md), [Docker](docs/running/docker.md) (environments, sign-in, Wi-Fi and Tailscale), [backups](docs/running/backups.md)
- How it is built: [Mac app](src/app/macOS/README.md), [iPhone app](src/app/iOS/README.md), [server](src/server/README.md), and [releasing the apps](docs/development/APP-RELEASES.md)
- [Developing Moneyrill](docs/development/DEVELOPMENT.md) and [CONTRIBUTING.md](CONTRIBUTING.md): code layout, the local gate (`./scripts/verify.sh`), how to contribute
- [TODO.md](TODO.md), [CHANGELOG.md](CHANGELOG.md)

## License

[MIT](LICENSE). The software is provided as is; you are responsible for the security of your installation and the financial data in it.
