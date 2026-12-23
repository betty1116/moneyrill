package backup

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/tokencrypto"
)

// ImportOptions moves an installation into this one from one of its encrypted backups (the Docker version's
// scripts/backup.sh, or the Mac app's own). The server must not be running while it works.
type ImportOptions struct {
	File        string // the .dump.enc
	BackupKey   string // the key that encrypted it (secrets/backup.key in Docker)
	TokenKey    string // its token key (secrets/token.key or production.key): opens its bank connections. "" for a backup of the Mac app, which carries a copy locked with the backup key
	DatabaseURL string // this installation's database, which must be empty
	PGBin       string
	PlaidEnv    string // "sandbox" or "production": the backup must be from the same kind of installation
}

// ImportSummary is what came across.
type ImportSummary struct {
	Environment  string           `json:"environment"`
	Counts       map[string]int64 `json:"counts"`
	Connections  int64            `json:"connections"`
	TokensOpened int64            `json:"tokensOpened"`
	// Keys came out of the backup itself, when no token key was given. The Mac app saves them; do not log this.
	Keys *Keys `json:"keys,omitempty"`
}

var countedTables = []string{"accounts", "connections", "transactions", "balance_snapshots", "holding_snapshots", "investment_transactions", "categories", "rules"}

func withDB(raw, name string) (string, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return "", err
	}
	u.Path = "/" + name
	return u.String(), nil
}

func dbName(raw string) (string, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return "", err
	}
	name := strings.TrimPrefix(u.Path, "/")
	if name == "" || strings.ContainsAny(name, `"/\`) {
		return "", errors.New("DATABASE_URL must name the database")
	}
	return name, nil
}

// Import restores the backup into a scratch database, checks it, and only then puts it in place of the empty one.
func Import(ctx context.Context, o ImportOptions) (ImportSummary, error) {
	var sum ImportSummary
	if _, err := tokencrypto.ParseKey(o.BackupKey, "the backup key"); err != nil {
		return sum, err
	}
	if o.TokenKey != "" {
		if _, err := tokencrypto.ParseKey(o.TokenKey, "the token key"); err != nil {
			return sum, err
		}
	}
	target, err := dbName(o.DatabaseURL)
	if err != nil {
		return sum, err
	}
	scratch := target + "_import"
	adminURL, _ := withDB(o.DatabaseURL, "postgres")
	scratchURL, _ := withDB(o.DatabaseURL, scratch)

	// 1. This installation must be empty: an import never merges, and never replaces data.
	if err := mustBeEmpty(ctx, o.DatabaseURL); err != nil {
		return sum, err
	}
	admin, err := pgx.Connect(ctx, adminURL)
	if err != nil {
		return sum, err
	}
	defer admin.Close(ctx)
	quoted := pgx.Identifier{scratch}.Sanitize()
	if _, err := admin.Exec(ctx, "DROP DATABASE IF EXISTS "+quoted); err != nil {
		return sum, err
	}
	if _, err := admin.Exec(ctx, "CREATE DATABASE "+quoted); err != nil {
		return sum, err
	}
	keep := false
	defer func() {
		if !keep {
			_, _ = admin.Exec(context.WithoutCancel(ctx), "DROP DATABASE IF EXISTS "+quoted)
		}
	}()

	// 2. Restore into the scratch database (owners and grants of the other installation are not carried over).
	f, err := os.Open(o.File)
	if err != nil {
		return sum, err
	}
	defer f.Close()
	restore := exec.CommandContext(ctx, filepath.Join(o.PGBin, "pg_restore"), "--no-owner", "--no-acl", "--exit-on-error", "-d", scratchURL)
	in, err := restore.StdinPipe()
	if err != nil {
		return sum, err
	}
	var stderr bytes.Buffer
	restore.Stderr = &stderr
	if err := restore.Start(); err != nil {
		return sum, err
	}
	derr := DecryptDump(in, f, o.BackupKey)
	in.Close()
	rerr := restore.Wait()
	if derr != nil {
		return sum, derr
	}
	if rerr != nil {
		return sum, fmt.Errorf("the backup could not be restored: %s", tail(stderr.String()))
	}

	// 3. Check what came in: the same kind of installation, and a token key that opens its bank connections.
	db, err := pgx.Connect(ctx, scratchURL)
	if err != nil {
		return sum, err
	}
	err = func() error {
		defer db.Close(ctx)
		if err := db.QueryRow(ctx, "SELECT value #>> '{}' FROM settings WHERE key='environment'").Scan(&sum.Environment); err != nil {
			return errors.New("this backup has no Moneyrill environment: it is not a Moneyrill database")
		}
		if sum.Environment != o.PlaidEnv {
			return fmt.Errorf("this backup is from a %s installation and this one is %s: they never mix", sum.Environment, o.PlaidEnv)
		}
		sum.Counts = map[string]int64{}
		for _, t := range countedTables {
			var n int64
			if err := db.QueryRow(ctx, "SELECT count(*) FROM "+pgx.Identifier{t}.Sanitize()).Scan(&n); err != nil {
				return err
			}
			sum.Counts[t] = n
		}
		tokenKey := o.TokenKey
		if tokenKey == "" {
			sealed, err := readKeyCopy(ctx, db)
			if err != nil {
				return err
			}
			k, err := openKeys(o.BackupKey, sealed)
			if err != nil {
				return errors.New("this backup carries no copy of its bank key: enter the bank key of the installation it came from too")
			}
			tokenKey, sum.Keys = k.TokenKey, &k
		}
		opened, all, err := connectionsOpened(ctx, db, tokenKey)
		if err != nil {
			return err
		}
		sum.TokensOpened, sum.Connections = int64(opened), int64(all)
		if sum.TokensOpened < sum.Connections {
			return fmt.Errorf("the token key opens %d of the %d bank connections in this backup: use the key of the installation the backup came from", sum.TokensOpened, sum.Connections)
		}
		return nil
	}()
	if err != nil {
		return sum, err
	}

	// 4. Put it in place of the empty database.
	if err := mustBeEmpty(ctx, o.DatabaseURL); err != nil { // nothing may have arrived meanwhile
		return sum, err
	}
	if _, err := admin.Exec(ctx, "DROP DATABASE "+pgx.Identifier{target}.Sanitize()); err != nil {
		return sum, fmt.Errorf("could not replace the empty database (is the server still running?): %w", err)
	}
	if _, err := admin.Exec(ctx, "ALTER DATABASE "+quoted+" RENAME TO "+pgx.Identifier{target}.Sanitize()); err != nil {
		return sum, err
	}
	keep = true
	return sum, nil
}

// mustBeEmpty refuses a database that holds accounts, transactions or bank connections.
func mustBeEmpty(ctx context.Context, databaseURL string) error {
	db, err := pgx.Connect(ctx, databaseURL)
	if err != nil {
		return err
	}
	defer db.Close(ctx)
	var exists bool
	if err := db.QueryRow(ctx, "SELECT to_regclass('public.accounts') IS NOT NULL").Scan(&exists); err != nil || !exists {
		return err // never migrated: empty
	}
	var n int64
	if err := db.QueryRow(ctx, "SELECT (SELECT count(*) FROM accounts)+(SELECT count(*) FROM transactions)+(SELECT count(*) FROM connections)").Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return errors.New("this Moneyrill already has data: an import only goes into an empty one (it never merges or replaces)")
	}
	return nil
}
