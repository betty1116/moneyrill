# Backups

Every backup is one encrypted file (`.db.enc`) of the whole database. It opens only with its backup key, and the bank connections in it only with the token key: keep the keys apart from the backups.

## The Mac app

The app makes a backup each day while it runs, and one before an update changes the database. It keeps 14 and checks each one. They are encrypted with the **recovery key**, the only key to save yourself: Settings → Backups → Copy key. To restore, open an empty Moneyrill and use [Move in](mac-app.md#moving-an-installation-in). Details: [`src/app/macOS/README.md`](../../src/app/macOS/README.md).

In Mac Settings → Backups, choose **Second copy → Choose Folder…** and select a folder in iCloud Drive or on an external drive. Moneyrill immediately looks for the newest verified local backup and checks again every minute while running, including in the menu bar. It copies the encrypted file into **Moneyrill Backups** and checks the copy before publishing it. The date shown is when the file was copied to the folder. For iCloud Drive, upload depends on iCloud sync. Keep the recovery key in your password manager.

Local backups continue if the selected folder is unavailable. Reconnect the drive to retry the latest backup. **Stop copying** leaves existing copies in place. The local 14-file limit applies only on this Mac. Manage older second copies in Finder.

**Restore drill:** On a spare Mac or an isolated test installation, retrieve a copied file and use **Move in** with the recovery key. For iCloud, retrieve it from the other Mac after sync completes. Verify a known account and an edited transaction. Use demo data for a drill and leave its original installation untouched.

## A Docker installation from a source checkout

```sh
./scripts/backup.sh production        # encrypted, verified, keeps newest 14 (BACKUP_KEEP)
./scripts/restore-check.sh production # restores the newest backup in a throwaway container and shows its counts beside the live ones
./scripts/install-daily-backup.sh     # macOS launchd job, daily 02:30 (see note below)
```

Backups are AES-256 encrypted with `secrets/backup.key` and stored in `backups/encrypted/`. The server copies its database while it runs and encrypts the copy itself, so nothing unencrypted leaves the container. Each backup is decrypted, checked for damage and counted before it is kept. Keep copies of `secrets/backup.key` and `secrets/production.key` in a separate secure place; neither is in the database backup.

**Linux:** `install-daily-backup.sh` is macOS-only (launchd). Use cron instead, for example `30 2 * * * cd /path/to/moneyrill && ./scripts/backup.sh production >> backups/backup.log 2>&1`. A key file mounted into the container must be readable by uid 1000 : `chmod 644 secrets/*.key` is acceptable on a single-user machine, or `chown 1000 secrets/*.key`.

**macOS note:** launchd cannot read project files under `~/Documents` or `~/Desktop` without Full Disk Access (the job exits with "Operation not permitted"). Either grant it to `/bin/sh`, or keep the project outside those folders, then run `launchctl kickstart gui/$(id -u)/com.<name>.backup` and check `backups/backup.log`.

Back up the matching token key and configuration separately. A database backup alone cannot decrypt connections. Backup files and exported financial archives are not encrypted automatically. Normal `docker compose down` preserves volumes; do not use `down -v` on data you want to keep.

To look inside the database, open a copy, never the live file:

```sh
BACKUP_KEY="$(cat secrets/backup.key)" go run ./src/server/cmd/moneyrill-server decrypt-backup backups/encrypted/production-….db.enc > copy.db
sqlite3 copy.db .tables      # copy.db is not encrypted: delete it when you are done
```

`docker exec <instance>-production-app-1 /moneyrill-server check-database` checks the live file for damage and prints row counts.

Settings offers a portable versioned JSON archive and account CSV; Investments exports holdings CSV. Archives exclude connection credentials. Re-imports are deduplicated by source IDs/dates. Generic bank/Monarch CSV mapping is not included.

## Back up and restore everything (migration)

To move to another computer (a NAS, say) or recover one, you need all of these; the database alone is not enough:

- **The database**, as an encrypted backup (`.db.enc`).
- **`production.key`**: it decrypts the bank tokens inside it.
- **`.env.production`**: your Plaid keys and `INSTANCE_NAME`.
- **`backup.key`**: it encrypts the backup.

**Back up** on the old computer:

```sh
./scripts/backup.sh production    # source checkout: backups/encrypted/production-*.db.enc (keys are in secrets/)
# image install: once, make a backup key; then a backup, also while the app runs
[ -s backup.key ] || (umask 077 && openssl rand -hex 32 > backup.key)
docker compose --env-file .env.production -f compose.image.production.yaml exec -T app \
  /moneyrill-server make-backup < backup.key > moneyrill.db.enc
```

Carry the backup and the files above over a private channel (`scp`, a USB drive), keep the keys apart from the backup, and delete the copies afterwards.

**Restore** on the new computer, in a new folder holding the example compose file, `production.key` and `.env.production` (`INSTANCE_NAME` can be anything; add `BIND_ADDRESS=<its private LAN address>` and `ALLOW_LAN=true` to reach it from other devices, never `0.0.0.0`), before the app has any data:

```sh
export MONEYRILL_VERSION=0.1.0       # at least the version that made the backup
c() { docker compose --env-file .env.production -f compose.image.production.yaml "$@"; }
BACKUP_KEY="$(cat backup.key)" c run --rm -T -e BACKUP_KEY app import-backup - < moneyrill.db.enc
c up -d
```

`import-backup` checks the backup, that `production.key` opens every bank connection in it, and that the installation is still empty; only then does it put the database in place. It prints row counts. In a source checkout use `./scripts/setup.sh production`, put your keys in `secrets/`, and run the same command with `APP_IMAGE=<image> docker compose --env-file .env.production -f compose.production.yaml`.

Sign in with your old passphrase and compare accounts and balances with the old computer. Then stop the old stack (`docker compose -p <name>-production down`, never `-v`) and keep its volume and the dump until the new one has run a few days and been backed up itself. Existing Plaid connections keep syncing; to connect or reconnect an account, open the app at `localhost` on the machine that runs it (Plaid Link needs `localhost` or HTTPS).
