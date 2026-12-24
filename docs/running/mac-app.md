# Running the Mac app

The Mac app holds the server and the data itself: nothing else has to run. What it does and how it is built: [`src/app/macOS/README.md`](../../src/app/macOS/README.md). Backups and the recovery key: [Backups](backups.md). From your iPhone: Settings → iPhone.

## Installing on this Mac

`src/app/scripts/install-local.sh` puts the current `main` in /Applications. It refuses anything but a clean `origin/main`,
builds the app, quits the installed one, and tries the new version on a copy of each database (`rehearse-update.sh`:
migrations applied, no rows lost, same net worth). If that fails the old app opens again, unchanged. Otherwise it installs and
opens the new one, and keeps for the way back, until the next install:

- the app you had: `src/app/macOS/build/previous/Moneyrill.app`;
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
see [From Docker to the Mac app](#from-docker-to-the-mac-app).

## From Docker to the Mac app

Production can also go straight from Docker's PostgreSQL into the Mac app, without moving Docker to SQLite first. Docker's database is copied, never changed, and stays as the way back.

1. Prepare, any time: `./scripts/backup.sh production`, then `./scripts/docker-to-mac.sh`. It converts the newest backup on a throwaway copy, compares every value, opens every bank connection, and leaves a backup the Mac app takes in `backups/for-mac/`. If the Mac app already has production data, it says what that has and the backup lacks (counts only): enter anything you want to keep in Docker first.
2. Stop Docker's production app and worker, but not its database: `docker stop <name>-production-app-1 <name>-production-worker-1`. Two installations must never sync the same bank connections. Then do step 1 again, so nothing is missed.
3. If the Mac app has earlier production data: quit it and run `./scripts/docker-to-mac.sh --set-aside`. It renames that data and deletes nothing.
4. Open the Mac app in production, Settings, Move in: choose the file in `backups/for-mac/` and enter `secrets/backup.key` and `secrets/production.key`. Sign in with the same passphrase and compare net worth, accounts and connections with what you know.
5. Make a backup in the Mac app now (its first one may be from before the import), and save its recovery key (Settings, Backups): it is not Docker's `backup.key`. Do not start or deploy Docker's production again while the Mac app has the data.

**Tailscale:** Docker's device identity cannot be copied into the Mac app. Tailscale sees that the device changed from Linux to macOS and gives it no address, so the app stays at "Connecting". Rename the old device in the admin console, then sign in once from the Mac app (Settings, iPhone): it takes the free name `moneyrill`, and so the same address.

**Going back:** quit the Mac app and start the two containers again. What was synced since comes in with the next sync; edits made in the Mac app since do not.
