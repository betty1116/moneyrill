# Moneyrill for iPhone

A SwiftUI app that talks to your own Moneyrill server over its API. It has no database of its own: the server does the
work, and the phone shows it. Behaviour and acceptance checks: [`docs/specs/11-ios-app.md`](../docs/specs/11-ios-app.md).

## Build and run

Needs Xcode 26 or later and XcodeGen (`brew install xcodegen`). The Xcode project is generated, not committed.

```sh
cd ios && xcodegen generate && open Moneyrill.xcodeproj
```

```sh
./ios/scripts/demo-server.sh start   # a throwaway server with fake data on :3012
./ios/scripts/test.sh --ui           # package tests, build and UI tests
```

On first launch the app asks for the server address. `http://` is accepted only for `localhost`; a phone needs the
`https://` Tailscale address (see [Operations](../docs/development/OPERATIONS.md)). A Debug build refuses a production
server; use a Release build for that. Signing settings go in `ios/Config.local.xcconfig`, which is not committed.

## Layout

| Path            | What is there                                                                  |
| --------------- | ------------------------------------------------------------------------------ |
| `MoneyrillKit/` | API client, models and calculations, no SwiftUI; checked against golden values |
| `App/`          | Screens, components and the app model                                          |
| `UITests/`      | UI tests against the demo server                                               |
| `Generated/`    | Theme colours generated from the web's `src/theme.css`                         |

## Parity with the web

The app uses system controls, so layout differs from the web. **Same** means the same content and actions.

| Web feature                                                                                        | In the app                                                                               |
| -------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| Sign in, create the first passphrase, change it, sign out                                          | Same                                                                                     |
| Home: net worth, ranges, custom dates, cards, Customize Home                                       | Same; native lists and sheets                                                            |
| Net worth line                                                                                     | Variant: days with no balance are passed over, where the web leaves a gap                |
| Accounts list, account page, include/exclude, balances, typed-in holdings, CSV                     | Same                                                                                     |
| Investments: value, return, contributed, counted-from, allocation, security detail, account picker | Same                                                                                     |
| Transactions: list, search, filters, add, edit, split, delete                                      | Same                                                                                     |
| A transaction's "View N transactions"                                                              | Variant: opens the merchant history page                                                 |
| Reports: cash flow, spending, income, category and merchant pages, CSV                             | Same                                                                                     |
| Categories and rules                                                                               | Same; rules are reordered with **Edit**, not dragged by a handle                         |
| Sync schedule and activity, sync now, disconnect                                                   | Same; **Sync** is in Settings → Connections, not in a top bar                            |
| JSON export and import, Monarch import, manual accounts                                            | Same; files go through the share sheet and the file picker                               |
| Private mode, appearance                                                                           | Same                                                                                     |
| Connecting or reconnecting a bank (Plaid Link)                                                     | Left out: the app explains and opens the web app                                         |
| Load sandbox samples (staging)                                                                     | Left out: a development action, done in the web app                                      |
| Edit navigation and the **More** menu                                                              | Left out: iOS shows the five pages in its tab bar                                        |
| Search button in the top bar                                                                       | Left out: the pages that search have their own field                                     |
| Addresses (bookmarks, deep links)                                                                  | Left out: not needed in this version                                                     |
| Demo/connected data switch                                                                         | Variant: connected data shows after an import or a manual account, as there is no switch |

## Accessibility

Every chart has a spoken summary or per-bar values, amounts are read as amounts, and hidden amounts are read as
"Amount hidden". Text follows the phone's setting up to the second accessibility size; larger settings are held there
so figures still fit the width.
