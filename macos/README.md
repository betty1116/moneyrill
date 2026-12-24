# Moneyrill for Mac

A SwiftUI app that carries its own server, which keeps the data in one SQLite file. Its screens are native and shared with the iPhone
app; the server, the API and the data formats are the ones of the Docker version. It can be the installation that holds your real
data. There is no signed, notarized release yet: you build it yourself.

```
Moneyrill.app
 ├─ SwiftUI window ── API ── http://localhost:3041 (sandbox) / 3043 (production)
 └─ Resources/moneyrill-server     the Go server (server-go/), with the web UI inside, listens on 127.0.0.1 only
      └─ SQLite                    ~/Library/Application Support/Moneyrill/<mode>/db/moneyrill.db
```

- **Secrets:** the key that encrypts Plaid tokens is made on first start and kept in the login Keychain
  (`app.moneyrill.mac`), handed to the server as `TOKEN_KEY`; the Plaid client id and secret are saved there from
  Settings → General (⌘, opens Settings). Nothing secret is written to a file.
- **Demo data:** Settings → General → Load demo data (sandbox only) adds the staging web app's fake accounts, history, transactions
  and brokerage activity next to what is there. Production never seeds.
- **Two modes, two databases:** sandbox (fake data) and production never share a database or a key.
- **Plaid Link** opens in a sheet (`createWebViewWith`); bank links open in the browser. The web view identifies as Safari
  (its engine), because Chase refuses an unknown browser. Checked with a real Chase reconnect on production: OAuth in the
  sheet, back to Plaid, sync.
- **iPhone access:** Settings → iPhone signs this Mac in to Tailscale from the app (the server runs `tsnet`; no Tailscale app
  is needed on the Mac), then shows the address as a QR code. Its control routes need a token made for each launch and
  exist only on the loopback listener, never on the tailnet.
- **Keeps running:** with its window open Moneyrill has a Dock icon; with the window closed it lives in the menu bar
  only. Quit from the Dock or ⌘Q closes the window and keeps serving the phone; Quit Moneyrill in the menu bar (or a
  logout, restart or shutdown) really quits. Settings also has keep-awake and open-at-login. A server whose app is gone
  stops itself. Settings
  also has keep-awake and open-at-login. A server whose app disappeared stops itself.
- **Backups:** the server makes an encrypted backup each day while the app runs (and on opening after a missed day),
  keeps 14, and checks each one by reading it back. They are `.db.enc` files; the `.dump.enc` ones from before SQLite stay
  where they are and are never removed. The key that encrypts them is the recovery key, in the Keychain: Settings → Backups
  → Copy key. To restore into an empty Moneyrill: Settings → Move in. To check one: run
  `moneyrill-server check-backup FILE` with `BACKUP_KEY` set.
- **Before an update changes the database** the server makes such a backup first, however the new version got there. If it
  cannot, it does not start and the database stays as it was.
- **Data from before SQLite:** `macos/scripts/convert-data.sh sandbox|production` converts a copy of the old PostgreSQL
  folder (`<mode>/pg`), compares every value, and leaves the old folder as it is. Until then the app refuses to start that
  mode, rather than start empty.
- **Recovery key:** the only key the owner saves. The database holds a copy of the bank key (`TOKEN_KEY`) and the Plaid keys,
  encrypted with the recovery key (`settings.key_copy`, `server-go/internal/backup/keycopy.go`), so it is in every backup too.
  At start, a bank key missing from the Keychain is taken from that copy; when the recovery key is gone as well the app
  asks for it (or for the bank key itself, for data from Docker) instead of making new keys. "I don't have it" makes new
  ones: history stays, banks have to be added again. A key macOS refuses to hand over (Deny) is never replaced. The
  consequence: a backup and the recovery key together open the bank connections, so keep them apart.
- **Starts with the app, not the window:** the server starts at launch, so a relaunch with the window
  closed (it runs on from the menu bar) still serves the phone.
- **Time Machine:** keeps `backups/` but not the live database (`db/`) or the Tailscale keys (`tailscale/`); the app
  marks those two at each start.
- **Restarts:** if the server stops on its own, the app starts it again within about ten seconds, on
  the same port (it gives up and says so after four restarts in five minutes). A server whose app is gone stops itself.
- **First run:** a new installation asks how to start: your own accounts, demo data to look around in, or a backup from another
  Moneyrill. Until then it makes no database and starts no server. Then one step at a time: passphrase, recovery key,
  accounts, iPhone. All but the passphrase can be skipped; Home lists what was. The step is saved on every change
  (`SetupFlow` in `ios/MoneyrillKit`, stored without secrets), so quitting comes back to the same one, and the server has
  the last word on whether there is a passphrase. An installation from before this guide never sees it.
- **Development:** `MONEYRILL_SUPPORT_DIR` and `MONEYRILL_KEYCHAIN_SERVICE` run a second copy on its own data, Keychain
  items, sign-in and preferences (`app.moneyrill.mac.copy`). Each ad hoc rebuild makes macOS ask again for Keychain items an earlier build created: sign with your own Apple Development certificate instead (`macos/Local.signing`, see `release.sh`), and `macos/scripts/install-local.sh` rebuilds and installs (below).
- **Schedule:** the server runs the sync schedule itself (`RUN_WORKER=true`) while the app is open.
- **Quitting** stops the server, which closes the database.

## Native screens

The window follows the web app's layout: a top bar (`MacTopBar`: the wordmark, the pages in a capsule with the current one in a
dark pill, and round buttons for sign out, environment or sync, search, private mode and settings; icons only under 1000
wide) and the page below it. Every section is the
iPhone app's screen, compiled into the Mac app with `ios/MoneyrillKit` (API client, models, calculations) and the shared
model, components, theme and screens from `ios/App`. The Mac app signs in to its own server through `MoneyrillKit`.
`Moneyrill/SharedOnMac.swift` stands in for the few iPhone-only modifiers the shared screens use, so they compile
unchanged; the shared theme picks AppKit or UIKit colours. Needs macOS 26.

**Responsive like the web app.** Home follows the web's rules (`ios/App/Components/Responsive.swift`): content at most
1700 wide, a grid of 1, 2 or 12 columns by the width of the window's content (up to 640, up to 1100, wider), cards placed
densely and stretched to their row, with the web's spans (spending 8 of 12, categories 5, recent transactions 7, the others
4). At phone widths it is the one column it always was. The list screens (Accounts, Investments, Transactions, Reports) keep
to a 980-wide column, and Settings is a list of pages beside the page (`MacSettings`). Not yet like the web: Accounts and
Investments in two columns, and Transactions with a filters rail and a docked detail panel.

**One Settings.** There is no separate settings window. Settings lists the web's pages under "Your money" and the Mac
app's own under "This Mac" (`ThisMacSettings.swift`: General, iPhone, Backups, Move in); the iPhone app and the web do not
have those. ⌘, and the menu bar's Settings… open it in the main window. When nobody is signed in, or the server is not
running, the same four pages open as a sheet, also from "This Mac's settings" on those screens. A control that restarts
the server (Plaid keys, demo data) comes back to its page afterwards; an import shows its result in the sheet, because it
ends the session (`ThisMac.swift`).

**Connecting a bank is native too.** The shared screens' Add an account and Reconnect call `connectBank` from the
environment: on the iPhone it is unset (they send you to the web app), the Mac app sets it and shows `LinkSheet`: a web
view on the server's `/plaid/link` page, which runs Plaid Link and reports the result to the app (a bank's own sign-in
opens in a second sheet, and the web view identifies as Safari). The browser UI is no longer needed by the Mac app.

## Build and run (development)

```sh
brew install xcodegen                 # only to generate the Xcode project
npm ci && npm run build               # the web UI the server still embeds, for a browser
cd macos && xcodegen generate
xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -configuration Debug build
```

The build compiles the Go server into the app (`scripts/build-server.sh`). Logs: `~/Library/Application Support/Moneyrill/logs`.

## Installing on this Mac

`macos/scripts/install-local.sh` puts the current `main` in /Applications. It refuses anything but a clean `origin/main`,
builds the app, quits the installed one, and tries the new version on a copy of each database (`rehearse-update.sh`:
migrations applied, no rows lost, same net worth). If that fails the old app opens again, unchanged. Otherwise it installs and
opens the new one, and keeps for the way back, until the next install:

- the app you had: `macos/build/previous/Moneyrill.app`;
- the data as it was: `<mode>/db/before-update/` in `~/Library/Application Support/Moneyrill`. Like the database next to it, it
  is not encrypted and not in Time Machine.

To go back: quit Moneyrill (menu bar, Quit Moneyrill) and put the previous app in /Applications. Migrations are additive, so
it runs on the updated database. Only if the data itself is wrong, also move `moneyrill.db`, `moneyrill.db-wal` and
`moneyrill.db-shm` out of `<mode>/db` (keep them) and copy the files of `before-update` there; what was synced or edited since the
update is then missing.

## Moving an installation in

Settings → Move in takes an encrypted backup of another installation (another Mac, or the Docker
version once it runs on SQLite) and its keys: only the recovery key for a backup of the Mac app, which carries the others and whose recovery key this
Mac goes on with; `backup.key` and `production.key` (or `token.key`) for Docker. It goes only into an empty Moneyrill: the server stops, `moneyrill-server
import-backup` restores the backup into a scratch file, checks it is the same kind of installation (sandbox or
production) and that the token key opens every bank connection in it, then puts it in place; the token key goes to the
Keychain and the server starts again. Stop the other installation's syncing first: two installations must never sync
the same bank connections. From a Docker installation still on PostgreSQL, `scripts/docker-to-mac.sh` makes that backup:
see [From Docker to the Mac app](../docs/development/OPERATIONS.md#from-docker-to-the-mac-app).

## Releasing

GitHub builds the app on each push that touches it, on any branch, and signs and notarizes it for a tag: see
[APP-RELEASES.md](../docs/development/APP-RELEASES.md). By hand:

`macos/scripts/release.sh --dry-run` builds Release ad hoc signed, checks that every executable and library inside is
signed, starts the app once on throwaway data, and makes `macos/build/release/Moneyrill-<version>.dmg` (20 MB).
Without `--dry-run` it signs with Developer ID and the hardened runtime, notarizes and staples the DMG, and with Sparkle's
tools writes the appcast. It needs, from the owner's Apple Developer account: `DEVELOPER_ID`, `TEAM_ID`,
`NOTARY_PROFILE` (`xcrun notarytool store-credentials`), and for updates `SPARKLE_FEED_URL`, `SPARKLE_PUBLIC_KEY`
(Sparkle's `generate_keys`) and `SPARKLE_BIN`. Updates use Sparkle 2 (Swift package); a build without a feed URL and key
has no updater, and before an update installs the app asks the server for a backup.

## Checked

Checked (2026-12-22): installed over the PostgreSQL version, the converted sandbox data shows, the first backup is made, a
killed server comes back, quitting leaves nothing running. Before SQLite (2026-12-19): `tests/integration.ts` passes on the source-built PostgreSQL with the app's own server binary, and
the app starts it and makes its backup with it. On an isolated copy: killing the server, or the database's postmaster, brought both back on the
same port; a plain `kill` with the first-run sheet open stopped everything. Earlier: built with Xcode 27 and started: Postgres came up on its socket only, the server answered on 127.0.0.1:3041, the web UI
rendered in the window (create-passphrase screen), the token key was in the Keychain, and closing the window stopped
the server and the database.

## Not done

- A real release: signing with Developer ID, notarization and a Sparkle feed need the owner's Apple account and a
  place to host the DMG and the appcast. `release.sh --dry-run` passes. The app is built for arm64
  only; an Intel build needs `ARCH=x86_64` and a universal app.
  A development build is signed ad hoc, so macOS asks again for Keychain access after each rebuild.
- Tailscale after a real sign-in (the running state, the QR code and the iPhone), keep-awake and open-at-login.
