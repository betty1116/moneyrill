# 11 · iPhone app

Part of the [specification](README.md). Read [00 · Principles](00-principles.md) and the feature specs 03 to 09 first:
the app shows the same features over the same API and computes the same figures. Code: [`src/app/iOS/`](../../src/app/iOS/README.md).

## What it is

- SwiftUI on iOS 26 or later, iPhone only, Swift 6, Swift Charts, no third-party packages.
- `src/app/MoneyrillKit` holds the API client, models and calculations (no SwiftUI). Calculations mirror `src/web/lib` and are
  checked against golden values that the web's own functions produce.
- It adds no table, endpoint or background job. The server is the only store.
- System controls come first. Layout may differ from the web; what a page shows and what you can do on it must not. The
  [parity table](../../src/app/iOS/README.md#parity-with-the-web) lists every difference.

## Invariants

1. The passphrase is sent to sign in or change it and is never stored. The session cookie is kept in the Keychain, one per
   server address, and dropped when the server refuses it.
2. `http://` is accepted only for `localhost` and `127.0.0.1`; anything else must be `https://`. A Debug build also takes
   `http://` to a private address (10/8, 172.16/12, 192.168/16, `*.local`), for a test server on the same Wi-Fi.
3. A Debug build refuses a server whose `/api/health` says `mode: production`.
4. The camera is used only to read a code, on request; nothing is recorded, and a scanned address passes the same checks
   as a typed one.
5. Nothing financial is written to disk: no cache; exports are produced only when shared.
6. Private mode hides every amount and share count, in VoiceOver labels and chart axes too.
7. Money is `Decimal` from the API's strings; dates are `YYYY-MM-DD` with UTC calendar maths.
8. Logs never hold amounts, names, cookies or response bodies.
9. A bank is connected or reconnected in a sheet with the server's `/plaid/link` page. It gets the app's sign-in as a cookie
   that is kept in memory and goes away with the sheet, and only that page's own result counts, never a bank's pop-up.
   A bank's sign-in stays in the pop-up even when its app is installed: the app would return to Safari, not here.

## Acceptance checks

Run against the demo server (`./src/app/scripts/demo-server.sh start`) with `./src/app/scripts/test.sh --ui`.

- [ ] Signing in, signing out and relaunching behave as above; a refused session returns to sign-in.
- [ ] A fresh install connects by scanning the Mac app's code or by typing the address; a code that is not a server address
      is refused and says so, and the sign-in screen names the server.
- [ ] A Debug build refuses a production-mode server.
- [ ] On the same Wi-Fi, a Debug build connects to staging at `http://<private address>:3002`; a Release build refuses it.
- [ ] Net worth, returns, reports and sentences match the web's for the same data (golden tests).
- [ ] An account can be excluded, its balance set and holdings typed in; excluded accounts never count.
- [ ] A transaction can be added, edited, split and deleted; the reports follow the change.
- [ ] A category, a group and a rule can be created, edited and deleted; a rule previews what it would change.
- [ ] Sync schedule, sync now, disconnect, export, both imports and a manual account work.
- [ ] Add an account and Reconnect open Plaid Link in a sheet, from Accounts and from Settings; Cancel changes nothing, a
      failure says why, and a bank that signs in on its own page comes back to the app.
- [ ] Settings links to the privacy policy (`PRIVACY.md`), which says what the app keeps and contacts. A change to either updates it.
- [ ] Private mode shows no amount on any page.
- [ ] On staging, the same account, range and filter give the same text in the app and the web, and a change made on one
      side shows on the other. This needs the owner to sign in on both.
