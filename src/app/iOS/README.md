# Moneyrill for iPhone

A SwiftUI app that talks to your own Moneyrill server over its API. It has no database of its own: the server does the
work, and the phone shows it. Behaviour and acceptance checks: [`docs/specs/11-ios-app.md`](../../../docs/specs/11-ios-app.md).

## Build and run

Needs Xcode 26 or later and XcodeGen (`brew install xcodegen`). The Xcode project is generated, not committed.

```sh
cd src/app/iOS && xcodegen generate && open Moneyrill.xcodeproj
```

```sh
./src/app/scripts/demo-server.sh start   # a throwaway server with fake data on :3012
./src/app/scripts/test.sh --smoke        # package tests, build, and the launch and sign-in UI tests (what verify.sh runs)
./src/app/scripts/test.sh --ui           # the same with every UI test (over 10 minutes)
```

With the demo server running, `--ui` ends with a second run on amounts 40 times bigger: it reads each page's pixels and
fails if an amount wraps or is cut off. `demo-server.sh large` and `small` switch the amounts by hand.

On first launch the app offers to scan the code from the Mac app (Settings → iPhone), or to type the server address. The
Simulator has no camera, so it goes straight to typing; `-ui-scan <text>` stands in for a scanned code in a Debug build. `http://` is accepted only for `localhost`; a phone needs the
`https://` Tailscale address (see [Operations](../../../docs/running/docker.md)). Only a Debug build also takes `http://` to a
private address, to try Docker staging from a phone on the same Wi-Fi
([how](../../../docs/running/docker.md#testing-the-iphone-app-on-the-same-wi-fi)). A Debug build refuses a production
server; use a Release build for that. Signing settings go in `src/app/iOS/Local.xcconfig`, which is not committed.

App Store screenshots, with the demo server running: `./src/app/scripts/screenshots.sh <folder>`. It uses a simulator of its own
and leaves out the **DEMO** badge, which the app shows with any server that holds made-up data.

## Layout

Paths are in [`src/app/`](..), which holds both apps:

| Path            | What is there                                                                                               |
| --------------- | ----------------------------------------------------------------------------------------------------------- |
| `MoneyrillKit/` | API client, models and calculations, no SwiftUI; checked against golden values. Both apps                   |
| `Shared/`       | Screens, components, the app model, fonts and theme. Both apps                                              |
| `iOS/`          | iPhone only: `App/` (start, tab shell, bank sheet, privacy cover, icon), `UITests/` against the demo server |
| `macOS/`        | Mac only: the window, the server it runs, setup and backups ([README](../macOS/README.md))                  |
| `scripts/`      | Build, test, demo server, install on this Mac, release; `palette.py` writes the colours from the web theme  |

## Parity with the web

The app uses system controls, so layout differs from the web. **Same** means the same content and actions.

| Web feature                                                                                        | In the app                                                                                                                                                                                                                                                                    |
| -------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Sign in, create the first passphrase, change it, sign out                                          | Same                                                                                                                                                                                                                                                                          |
| Home: net worth, ranges, cards, Customize Home                                                     | Same; no custom dates and no greeting, and the net worth is larger                                                                                                                                                                                                            |
| Chart ranges                                                                                       | Variant: 1M, 3M, YTD, 1Y and All on every page; no 1W, 2M or 6M. Under the chart, except on Home                                                                                                                                                                              |
| Net worth line                                                                                     | Variant: days with no balance are passed over, where the web leaves a gap                                                                                                                                                                                                     |
| Accounts list, account page, include/exclude, balances, typed-in holdings, CSV                     | Same actions, plus a filter for one kind of account; the CSV is in Settings → Data; the list has a small net worth card (the full chart is on Home), and a balance's date only when it is over 3 days old                                                                     |
| Investments: value, return, contributed, counted-from, allocation, security detail, account picker | Variant: the account picker is the filter icon in the top bar; a fall in a sentence is in the colour of a loss. No Allocation card (by asset class or account): each holding shows its part of the portfolio as a bar and a number; the share count is on the security's page |
| Transactions: list, search, filters, add, edit, split, delete                                      | Same; the card's digits and how a category was chosen are on the transaction's own page. Days read "Today", "Yesterday" or "Thu, Dec 10". Adding starts on money out                                                                                                          |
| A transaction's "View N transactions"                                                              | Variant: the merchant's history row on the transaction's page opens the merchant history page                                                                                                                                                                                 |
| Reports: cash flow, spending, income, category and merchant pages, CSV                             | Same; expenses point down below $0 in the cash-flow chart, with a dotted average for each side and its figure in the axis, the date range is beside the title and the filter icon in the top bar, also on a category's or merchant's page                                     |
| Categories and rules                                                                               | Same; rules are reordered with **Edit**, not dragged by a handle                                                                                                                                                                                                              |
| Sync schedule and activity, sync now, disconnect                                                   | Same; **Sync now** is at the top of Settings → Connections, not in a top bar. Choose a bank there for its dates, Reconnect and Disconnect                                                                                                                                     |
| JSON export and import, manual accounts                                                            | Same; files go through the share sheet and the file picker                                                                                                                                                                                                                    |
| Private mode, appearance                                                                           | Same; no eye button, use Settings → Display or tap Home's net worth                                                                                                                                                                                                           |
| Connecting or reconnecting a bank (Plaid Link)                                                     | Same, in a sheet of the app's own; a bank's own sign-in page opens in a second sheet                                                                                                                                                                                          |
| Load sandbox samples (staging)                                                                     | Left out: a development action, done in the web app                                                                                                                                                                                                                           |
| Edit navigation and the **More** menu                                                              | Left out: iOS shows the five pages in an icon-only tab bar                                                                                                                                                                                                                    |
| Search button in the top bar                                                                       | Left out: the pages that search have their own field                                                                                                                                                                                                                          |
| Addresses (bookmarks, deep links)                                                                  | Left out: not needed in this version                                                                                                                                                                                                                                          |
| Demo/connected data switch                                                                         | Variant: connected data shows after an import or a manual account, as there is no switch                                                                                                                                                                                      |

## Accessibility

Every chart has a spoken summary or per-bar values, amounts are read as amounts, and hidden amounts are read as
"Amount hidden". Text follows the phone's setting up to the second accessibility size; larger settings are held there
so figures still fit the width.

## Releasing

A tag builds the `.ipa` for the App Store on GitHub: see [APP-RELEASES.md](../../../docs/development/APP-RELEASES.md). By hand:
`./src/app/scripts/release-ios.sh`, or with `--upload` to send it straight to App Store Connect.
